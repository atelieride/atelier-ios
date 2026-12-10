import Foundation
import Observation

/// This phone's ears and mouth as voice mode drives them: the speech helper's commands in, its events out
/// (protocol §6.7). The app's engine runs the microphone, the recognizer and the speakers; tests use a fake.
@MainActor
public protocol SpeechEngine: AnyObject {
    /// Where the engine's events go, in the order they happened.
    var onEvent: ((SpeechEvent) -> Void)? { get set }
    func handle(_ command: SpeechCommand)
    /// The connection dropped: playback stops and the microphone closes, while the audio session stays (it keeps the
    /// app running with the phone locked) until the voice resumes or ends.
    func suspend()
    /// Voice mode is over on this phone: everything closes, the audio session too.
    func shutDown()
    /// How loud whoever has the floor is now, 0…1 (the microphone while the person speaks, the playback while the voice
    /// does), for the blob; nil when the engine measures none.
    var level: Double? { get }
}

extension SpeechEngine {
    public var level: Double? { nil }
}

/// The phone's side of voice mode for one Claude session on one computer. It takes the voice (the computer then has
/// the engine prepare and start, and answers once it listens), hands the computer's speech commands to the engine and
/// the engine's events back, pauses while the connection is down and resumes the same voice when it is back, and
/// ends: by End, by the computer's `stop` (the voice moved elsewhere or ended there), by the voice view going off, by a
/// start or resume the computer refuses, or after waiting longer than the computer would.
@MainActor
@Observable
public final class VoiceSession {
    public enum Phase: Sendable, Equatable {
        /// Asked for the voice; the computer is getting the engine ready.
        case starting
        case live
        /// The connection is down: silent, waiting for it to come back.
        case paused
        case ended
    }

    public private(set) var phase: Phase = .starting
    /// Why it ended, when this phone knows better than the computer's view; nil when the person ended it, or when the
    /// computer's own notice (`view?.error`) says why.
    public private(set) var notice: String?
    /// The words of the sentence this phone hears, as its recognizer gives them, before the computer has them.
    public private(set) var heard = ""
    /// The Claude session's terminal.
    public let id: String
    @ObservationIgnored public let connection: ComputerConnection

    @ObservationIgnored private let engine: any SpeechEngine
    @ObservationIgnored private let volatileEvery: Duration
    @ObservationIgnored private let pausedFor: Duration
    @ObservationIgnored private var lastVolatile: ContinuousClock.Instant?
    @ObservationIgnored private var waitingVolatile: String?
    @ObservationIgnored private var flush: Task<Void, Never>?
    @ObservationIgnored private var giveUp: Task<Void, Never>?
    /// The computer has had the engine prepare for this voice: a stop before that was left by the voice before it.
    @ObservationIgnored private var prepared = false
    @ObservationIgnored private var resuming = false

    /// The computer's view of the voice: its captions, the session's state and dialog, the notices.
    /// The computer's voice view, as this voice's: while it starts, one about another session (the voice before, on
    /// the computer or another phone) is not shown as its own.
    public var view: VoiceView? {
        let view = connection.voice
        if phase == .starting, view?.id != id { return nil }
        return view
    }

    /// The engine is the computer's to drive: while the voice is taken, live, or resumed (the computer has the engine
    /// prepare and start again before it answers the resume).
    private var engaged: Bool { phase == .starting || phase == .live || (phase == .paused && resuming) }

    /// `volatileEvery`: the volatile words go up at most this often (the latest each time). `pausedFor`: how long a
    /// paused voice waits for the connection before it ends here, a little longer than the computer waits for it.
    public init(connection: ComputerConnection, id: String, engine: any SpeechEngine,
                volatileEvery: Duration = .milliseconds(200), pausedFor: Duration = .seconds(35)) {
        self.connection = connection
        self.id = id
        self.engine = engine
        self.volatileEvery = volatileEvery
        self.pausedFor = pausedFor
    }

    /// Takes the voice. Returns once the computer answered: live, or ended with the reason.
    public func start() async {
        guard phase == .starting, !resuming else { return }
        // The app may go to the background while the voice goes on: the connection stays.
        connection.heldOpen = true
        connection.onSpeech = { [weak self] in self?.command($0) }
        engine.onEvent = { [weak self] in self?.event($0) }
        watchStatus()
        watchView()
        await take(resume: false)
    }

    public func setMuted(_ muted: Bool) { drive(.voiceMute(muted)) }

    /// Hold to talk: the microphone is open while held, even muted.
    public func hold(_ on: Bool) { drive(.voiceHold(on)) }

    /// Stops the voice mid-sentence.
    public func hush() { drive(.voiceHush) }

    /// Chooses option `n` of the dialog the view showed under `key`.
    public func choose(_ n: Int, key: VoiceDialogKey) { drive(.voiceChoose(n: n, key: key)) }

    public func end() {
        guard phase != .ended else { return }
        connection.send(.voiceStop)
        finish(notice: nil)
    }

    // MARK: Taking the voice

    private func take(resume: Bool) async {
        resuming = true
        defer { resuming = false }
        do {
            try await connection.startVoice(id, resume: resume)
            guard phase == .starting || phase == .paused else { return }
            phase = .live
            giveUp?.cancel()
            giveUp = nil
        } catch {
            guard phase != .ended else { return }
            // The connection went again before the answer: the next time it is back, the resume is asked again.
            if resume, Self.connectionGone(error) { return }
            finish(notice: Self.notice(for: error, view: connection.voice))
        }
    }

    private static func connectionGone(_ error: any Error) -> Bool {
        switch error as? RequestError {
        case .notConnected?, .connectionLost?, .timedOut?: true
        default: false
        }
    }

    /// The reason a start or a resume was refused, in words.
    static func notice(for error: any Error, view: VoiceView?) -> String {
        switch error as? RequestError {
        case .host(.invalid, let reason)?:
            switch reason {
            case "setup": "Finish setting up voice on your computer, in Settings › Voice."
            case "not-claude": "Voice mode works with Claude sessions only."
            case "unsupported": "Voice mode isn't available on this computer."
            case "gone": gone(view)
            case "failed": view?.error ?? "Voice mode couldn't start. Your computer says why."
            default: reason.isEmpty ? "Voice mode couldn't start." : reason
            }
        case .host(.notFound, _)?: "This session isn't on your computer any more."
        case .host(_, let message)?: message.isEmpty ? "Voice mode couldn't start." : message
        case .timedOut?: "Your computer didn't answer. Try again."
        case .notConnected?, .connectionLost?: "Lost the connection to your computer."
        default: "Voice mode couldn't start."
        }
    }

    /// A resume the computer answered `gone`: its notice when the view has one; otherwise a new channel's view says
    /// where the voice is now (it shows notices only once, so a view sent after `state` has none), and no view means
    /// voice mode is off there.
    private static func gone(_ view: VoiceView?) -> String {
        if let error = view?.error { return error }
        guard let view, view.phase != .off else { return "Voice mode ended while you were away." }
        guard let device = view.device else { return "Voice moved to your computer." }
        return "Voice moved to “\(device)”."
    }

    static func notice(for problem: ComputerConnection.Problem) -> String {
        switch problem {
        case .removed: "Voice mode ended: this phone is no longer paired with your computer."
        case .remoteAccessOff: "Voice mode ended: remote access is off on your computer."
        case .identityChanged: "Voice mode ended: your computer changed identity."
        }
    }

    // MARK: The connection

    private func watchStatus() {
        withObservationTracking { _ = connection.status } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.phase != .ended else { return }
                self.statusChanged()
                self.watchStatus()
            }
        }
    }

    private func statusChanged() {
        // A connection that won't come back by itself: waiting for it would only say "Reconnecting…" for nothing.
        if case .stopped(let problem) = connection.status {
            finish(notice: Self.notice(for: problem))
            return
        }
        if connection.status == .online {
            if phase == .paused, !resuming { Task { await take(resume: true) } }
        } else if phase == .live {
            pause()
        }
    }

    private func pause() {
        phase = .paused
        flush?.cancel()
        flush = nil
        waitingVolatile = nil
        engine.suspend()
        giveUp?.cancel()
        giveUp = Task { [weak self, pausedFor] in
            try? await Task.sleep(for: pausedFor)
            guard !Task.isCancelled, let self, self.phase == .paused else { return }
            self.finish(notice: "Voice mode ended: lost the connection to your computer.")
        }
    }

    /// The view going off while this phone has the voice: it ended on the computer.
    private func watchView() {
        withObservationTracking { _ = connection.voice } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.phase != .ended else { return }
                if self.phase == .live, (self.connection.voice?.phase ?? .off) == .off {
                    self.finish(notice: nil)
                } else if self.phase == .live, self.connection.voice?.paused == true, self.connection.status == .online {
                    // The computer let go of this phone with the connection still up (it heard nothing from it for a
                    // while): the voice is asked for again on this channel, as after a drop.
                    self.pause()
                    Task { await self.take(resume: true) }
                }
                self.watchView()
            }
        }
    }

    // MARK: Commands and events

    private func drive(_ message: DeviceMessage) {
        guard phase == .live else { return }
        connection.send(message)
    }

    private func command(_ command: SpeechCommand) {
        guard engaged else { return }
        if case .prepare = command { prepared = true }
        // The computer stops the voice before last on the same channel a moment after this one was asked for.
        if command == .stop || command == .cancel, phase == .starting, !prepared { return }
        engine.handle(command)
        // The computer stops this phone's capture only when the voice ends here: it moved elsewhere, or it is over.
        if command == .stop || command == .cancel { finish(notice: nil) }
    }

    private func event(_ event: SpeechEvent) {
        guard engaged else { return }
        switch event {
        case .speechStart:
            heard = ""
            connection.send(.speech(event))
        case .volatile(let text):
            heard = text
            volatile(text)
        case .utterance(let text, _, _):
            heard = text
            // The utterance carries the words: volatile ones still waiting are superseded.
            flush?.cancel()
            flush = nil
            waitingVolatile = nil
            connection.send(.speech(event))
        default:
            connection.send(.speech(event))
        }
    }

    private func volatile(_ text: String) {
        let now = ContinuousClock.now
        guard let last = lastVolatile, now - last < volatileEvery else {
            lastVolatile = now
            connection.send(.speech(.volatile(text: text)))
            return
        }
        waitingVolatile = text
        guard flush == nil else { return }
        let due = last + volatileEvery
        flush = Task { [weak self] in
            try? await Task.sleep(until: due, clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            self.flush = nil
            guard let text = self.waitingVolatile, self.engaged else { return }
            self.waitingVolatile = nil
            self.lastVolatile = .now
            self.connection.send(.speech(.volatile(text: text)))
        }
    }

    private func finish(notice: String?) {
        phase = .ended
        self.notice = notice
        flush?.cancel()
        flush = nil
        waitingVolatile = nil
        giveUp?.cancel()
        giveUp = nil
        connection.onSpeech = nil
        connection.heldOpen = false
        engine.onEvent = nil
        engine.shutDown()
    }
}
