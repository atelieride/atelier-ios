// This phone's ears and mouth for voice mode: the microphone through Apple's on-device recognizer, which ends each
// sentence by the same rules as the computer's speech helper, and the speakers, for the voice the computer sends and
// the phone's own system voice. The computer drives it with speech commands and decides everything else.
import AtelierCore
import AVFAudio
import Foundation
import Observation
import Speech
import UIKit

/// The real `SpeechEngine`. Recognition commands (`prepare`, `start`, `context`, `stop`, `cancel`, `mute`, `unmute`)
/// are handled one at a time, in order, as the computer's speech helper handles them: each may wait for words to
/// settle or for a model to download. Playback commands act at once, so a reply or a cue never waits behind a
/// download.
///
/// The audio session (recording and playback together, tuned for a conversation) goes active as soon as the engine
/// needs the audio hardware, and stays active until `shutDown`: across a dropped connection it keeps the app running
/// with the phone locked. A call or Siri closes the microphone as the system's mute would (`muted` by the system) and
/// silences the voice; their end opens it again when the system says to resume.
@available(iOS 26, *)
@MainActor
@Observable
final class VoiceEngine: SpeechEngine {
    @ObservationIgnored var onEvent: ((SpeechEvent) -> Void)?
    /// How loud whoever has the floor is now, 0…1: the voice while a reply plays, the microphone while it is open;
    /// nil when neither is.
    private(set) var level: Double? = nil

    /// Whether voice mode can run on this phone: Apple's on-device recognizer is there.
    nonisolated static var isSupported: Bool { SpeechTranscriber.isAvailable }

    private enum Job {
        case command(SpeechCommand)
        case suspend
        /// A call or Siri took the audio (`began`) or gave it back: in line with the commands, so the end never
        /// overtakes a beginning still closing the microphone.
        case interruption(began: Bool, resume: Bool)
    }

    @ObservationIgnored private let outlet: SpeechOutlet
    @ObservationIgnored private let levels: VoiceLevels
    @ObservationIgnored private let host: VoiceAudioHost
    @ObservationIgnored private let playback: VoicePlayback
    @ObservationIgnored private let recognizer: VoiceRecognizer
    @ObservationIgnored private let jobs: AsyncStream<Job>.Continuation
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var sessionActive = false
    @ObservationIgnored private var over = false
    /// Everything is closed: the microphone, the engine, the audio session (unless another voice holds it).
    @ObservationIgnored private(set) var down = false
    /// How long an ending voice waits for a cue that plays (the computer's stop cue) to be heard.
    static let cueTail: Duration = .milliseconds(700)
    /// The engines holding the audio session active: a voice can start while the one before still plays its stop cue.
    static var holders = SessionHolders()

    /// `source`: where a capture's audio comes from, the microphone unless a test gives a file
    /// (`VoiceFileSource.maker`). `usesMicrophone`: captures need the microphone's permission and follow the system's
    /// input mute; false for a file.
    init(source: @escaping VoiceRecognizer.MakeSource = VoiceMicCapture.make, usesMicrophone: Bool = true) {
        let outlet = SpeechOutlet()
        let levels = VoiceLevels()
        let host = VoiceAudioHost()
        let playback = VoicePlayback(host: host, outlet: outlet, levels: levels)
        self.outlet = outlet
        self.levels = levels
        self.host = host
        self.playback = playback
        recognizer = VoiceRecognizer(outlet: outlet, levels: levels, host: host, playback: playback,
                                     systemMute: usesMicrophone ? VoiceAppInputMute() : nil,
                                     usesMicrophone: usesMicrophone, makeSource: source)
        let (stream, jobs) = AsyncStream<Job>.makeStream()
        self.jobs = jobs
        outlet.deliver = { [weak self] in self?.onEvent?($0) }
        levels.changed = { [weak self] in self?.levelArrived($0, $1) }
        host.prepareSession = { [weak self] in try self?.activateSession() }
        playback.onFloor = { [weak self] in self?.floorChanged() }
        recognizer.onFloor = { [weak self] in self?.floorChanged() }
        loop = Task { [weak self] in
            for await job in stream {
                guard let self else { return }
                await self.run(job)
            }
        }
        observe()
    }

    func handle(_ command: SpeechCommand) {
        guard !over else { return }
        switch command {
        case .play, .playEnd, .stopPlayback, .say, .voices:
            playback.handle(command, locale: recognizer.preparedLocale)
        case .prepare, .start, .context, .stop, .cancel, .mute, .unmute:
            jobs.yield(.command(command))
        }
    }

    /// The connection dropped: the voice stops at once and the microphone closes (after a command under way), while
    /// the audio session and an output-only engine stay up, so the app keeps running with the phone locked.
    func suspend() {
        guard !over else { return }
        playback.stop()
        jobs.yield(.suspend)
    }

    /// Voice mode is over on this phone: the commands still queued are dropped and the voice stops; once a cue that
    /// plays has been heard (at most `cueTail`), the microphone and the engine close, and the audio session goes,
    /// letting other apps' audio back (`down`).
    func shutDown() {
        guard !over else { return }
        over = true
        jobs.finish()
        loop?.cancel()
        loop = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        level = nil
        // The reply stops at once; a cue that plays is heard to its end first, with what the microphone hears
        // meanwhile going nowhere.
        Task { [self] in
            await playback.finish(within: Self.cueTail)
            recognizer.shutDown()
            if sessionActive {
                sessionActive = false
                if Self.holders.letGo() {
                    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                }
            }
            down = true
        }
    }

    private func run(_ job: Job) async {
        guard !over else { return }
        switch job {
        case .command(let command): await recognizer.handle(command)
        case .suspend: await recognizer.suspend()
        case .interruption(let began, let resume):
            if began { await recognizer.interruptionBegan() } else { await recognizer.interruptionEnded(resume: resume) }
        }
        floorChanged()
    }

    // MARK: The audio session

    /// Recording and playback together, in the mode tuned for a conversation (the system's echo canceller and gain);
    /// a Bluetooth headset's microphone allowed, and the loud speaker rather than the earpiece when nothing else is
    /// connected. Made active once, before the first engine is built, and again after an interruption.
    private func activateSession() throws {
        guard !sessionActive, !over else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP, .defaultToSpeaker])
        try session.setActive(true)
        sessionActive = true
        Self.holders.took()
    }

    /// The system took the audio session from this engine (a call, its media services restarting).
    private func sessionTaken() {
        guard sessionActive else { return }
        sessionActive = false
        _ = Self.holders.letGo()
    }

    private func observe() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session,
                                            queue: .main) { [weak self] note in
            let info = note.userInfo
            let raw = info?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard let kind = raw.flatMap({ AVAudioSession.InterruptionType(rawValue: $0) }) else { return }
            let options = AVAudioSession.InterruptionOptions(
                rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            let resume = options.contains(.shouldResume)
            MainActor.assumeIsolated { self?.interruption(began: kind == .began, resume: resume) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.mediaServicesReset() }
        })
        // An interruption need not end with a word (another app's audio that stopped): back in front, the app takes
        // the audio back if it can.
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.backInFront() }
        })
    }

    private func backInFront() {
        guard !over, host.interrupted else { return }
        jobs.yield(.interruption(began: false, resume: false))
    }

    /// A call or Siri took the audio (`began`), or gave it back: the voice stops and the microphone closes as the
    /// system's mute would; at the end, with `resume`, the microphone the interruption closed opens again.
    private func interruption(began: Bool, resume: Bool) {
        guard !over else { return }
        if began {
            sessionTaken()
            host.interrupt()
            playback.stop()
        }
        jobs.yield(.interruption(began: began, resume: resume))
    }

    /// The system's media services restarted: every audio object from before is dead, so the session is set up again
    /// and the engine built anew for what is wanted; a microphone that can't come back is lost.
    private func mediaServicesReset() {
        guard !over else { return }
        sessionTaken()
        do {
            try host.mediaReset()
        } catch {
            host.lost?("the audio system restarted and the microphone did not come back: \(error)")
        }
    }

    // MARK: The level

    /// Who has the floor: the voice while a reply plays, else the microphone while it is open and heard.
    private var floor: VoiceLevels.Source? {
        if playback.voicePlaying { return .playback }
        return recognizer.hearing ? .microphone : nil
    }

    /// A new measure from the microphone or the voice, at most 15 a second each: it moves the level when its source
    /// has the floor, eased a little so the blob never jumps.
    private func levelArrived(_ source: VoiceLevels.Source, _ db: Double) {
        guard !over, source == floor else { return }
        let target = VoiceLevels.unit(db)
        let now = level ?? target
        level = now + (target - now) * 0.6
    }

    private func floorChanged() {
        if floor == nil, level != nil { level = nil }
    }
}

/// How many engines hold the audio session active. Only the last to let go makes it inactive, which gives other apps'
/// audio back: one ending while the next voice starts must not take the session from it.
struct SessionHolders: Equatable {
    private(set) var count = 0

    mutating func took() { count += 1 }

    /// One let go: true when none holds it any more.
    mutating func letGo() -> Bool {
        count = max(0, count - 1)
        return count == 0
    }
}

/// Where the engine's events go: sent from the main actor, from audio threads (the microphone announced, speech
/// starting) and from a model's download, delivered on the main actor in the order they were sent.
final class SpeechOutlet: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [SpeechEvent] = []
    private var scheduled = false
    /// Read and written on the main actor only, through `deliver`.
    nonisolated(unsafe) private var sink: ((SpeechEvent) -> Void)?
    /// Who gets the events, on the main actor.
    @MainActor var deliver: ((SpeechEvent) -> Void)? {
        get { sink }
        set { sink = newValue }
    }

    func send(_ event: SpeechEvent) {
        let schedule: Bool = lock.withLock {
            queue.append(event)
            if scheduled { return false }
            scheduled = true
            return true
        }
        guard schedule else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.drain() } }
    }

    @MainActor private func drain() {
        let events: [SpeechEvent] = lock.withLock {
            defer {
                queue = []
                scheduled = false
            }
            return queue
        }
        for event in events { deliver?(event) }
    }
}

/// The loudness of the microphone and of the voice, measured on audio threads in windows of 1/15 s and handed to the
/// main actor, the latest of each at most once a turn, for the blob.
final class VoiceLevels: @unchecked Sendable {
    enum Source: Sendable { case microphone, playback }

    private let lock = NSLock()
    private var latest: [Source: Double] = [:]
    private var scheduled = false
    /// Read and written on the main actor only, through `changed`.
    nonisolated(unsafe) private var sink: ((Source, Double) -> Void)?
    /// Who gets the levels (in dB RMS), on the main actor.
    @MainActor var changed: ((Source, Double) -> Void)? {
        get { sink }
        set { sink = newValue }
    }

    func put(_ db: Double, from source: Source) {
        let schedule: Bool = lock.withLock {
            latest[source] = db
            if scheduled { return false }
            scheduled = true
            return true
        }
        guard schedule else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.drain() } }
    }

    @MainActor private func drain() {
        let all: [Source: Double] = lock.withLock {
            defer {
                latest = [:]
                scheduled = false
            }
            return latest
        }
        for source in [Source.microphone, .playback] {
            if let db = all[source] { changed?(source, db) }
        }
    }

    /// A level in dB RMS as the blob takes it, 0…1: a quiet room is 0, a voice at arm's length most of the way up.
    static func unit(_ db: Double) -> Double {
        min(1, max(0, (db + 55) / 45))
    }
}
