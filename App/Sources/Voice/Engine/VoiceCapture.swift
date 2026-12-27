// Audio for the recognizer: where a capture's audio comes from (the microphone, or a file in tests), and the way from
// its buffers to the analyzer (VoiceFeed).
import AVFAudio
import CoreMedia
import Speech

/// Where a voice capture's audio comes from: the microphone, or (Debug builds, tests) a file played at real-time pace.
@available(iOS 26, *)
@MainActor
protocol VoiceAudioSource: AnyObject {
    /// Starts sending audio to `feed`; returns the device's name and its sample rate.
    func start(into feed: VoiceFeed) throws -> (device: String, rate: Double)
    /// Stops sending audio. Once it returns, nothing more reaches the feed from this source.
    func stop()
    /// Closes the audio for a mute while the capture goes on (the microphone, really).
    func suspend() throws
    /// Reopens it.
    func resume() throws
    /// Whether the audio comes through voice processing's echo canceller, which removes the voice that plays.
    var voiceProcessing: Bool { get }
    /// The device the audio comes from now and its sample rate, which change when another device takes the place of the
    /// one `start` named (a headset connected or gone mid-capture). Nil when the source can't tell.
    var current: (device: String, rate: Double)? { get }
}

struct VoiceCaptureError: Error, CustomStringConvertible {
    let description: String
}

/// From captured buffers to the analyzer: each buffer is measured (the blob's level, the end of utterance's energy),
/// converted to the analyzer's format and yielded to its input. Buffers arrive on audio threads, so everything here is
/// behind a lock; once `close()` returns, no buffer reaches the analyzer until the next `open()`.
///
/// Audio reaches the analyzer from the first buffer, but levels and energy wait for the announcement (`mic` and
/// `listening`, sent under the same lock): the computer always hears that the microphone is open before it hears
/// speech.
///
/// The last seconds of audio given are kept, so an analyzer that takes the place of another in the middle of a capture
/// (`retarget`) hears again what came after a given moment: nothing said meanwhile is lost.
@available(iOS 26, *)
final class VoiceFeed: @unchecked Sendable {
    private let lock = NSLock()
    let format: AVAudioFormat
    private var input: AsyncStream<AnalyzerInput>.Continuation
    private let levels: VoiceLevels?
    private let broken: @Sendable (String) -> Void
    private var isOpen = false
    /// Whether `recent` keeps the audio given: while a capture is open.
    private var keeping = false
    /// Half duplex: while a reply plays, the audio goes nowhere (no analyzer, no levels, no energy).
    private var gated = false
    private var levelsOn = false
    /// An announcement waiting for the microphone's sound (`VoiceReadyGate`); nil once sent, or when none waits.
    private var pending: (@Sendable () -> Void)?
    /// Whether `pending` still goes out if the feed closes first (an unmute's answer), rather than with it (a start's).
    private var pendingOnClose = false
    private var ready = VoiceReadyGate()
    /// Counts announcements set to wait: a fallback meant for one never sends a later one.
    private var announcements = 0
    private var energy: (@Sendable (Double) -> Void)?
    private var converter: AVAudioConverter?
    private var converterFormat: AVAudioFormat?
    private var frames: AVAudioFramePosition = 0
    /// The audio given lately, each buffer with where it starts on the analyzer's timeline. Kept only while `keeping`,
    /// and let go at `close()`: a capture's audio is never held once it ends.
    private var recent: [(at: AVAudioFramePosition, buffer: AVAudioPCMBuffer)] = []
    /// How much audio `recent` keeps, in frames.
    private let keep: AVAudioFramePosition
    private var levelSum: Float = 0
    private var levelCount = 0
    /// Energy windows per second of audio, whatever size the buffers come in.
    static let windowsPerSecond = 15.0

    /// `keep`: how much of the audio given lately stays for `retarget`. `levels`: where the microphone's loudness goes,
    /// for the blob. `broken` is called once, from an audio thread, when a buffer can't be converted: capture is then
    /// useless.
    init(format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation, levels: VoiceLevels?, keep: Duration,
         broken: @escaping @Sendable (String) -> Void) {
        self.format = format
        self.input = input
        self.levels = levels
        let seconds = Double(keep.components.seconds) + Double(keep.components.attoseconds) / 1e18
        self.keep = AVAudioFramePosition((seconds * format.sampleRate).rounded(.up))
        self.broken = broken
    }

    /// `energy` gets the RMS (dB) of each window of 1/15 s, from an audio thread, under the feed's lock: it must be
    /// quick and must not call back into the feed. The end of utterance finds the start and the end of speech with it.
    func onEnergy(_ energy: (@Sendable (Double) -> Void)?) {
        lock.withLock { self.energy = energy }
    }

    /// `keeping`: the audio given is kept for `retarget`. The audio starts afresh: the converter lets go of what it
    /// still holds from before the last close (the end of a muted word, of the capture before).
    /// The system's media services restarted: the converter from before is dead, and the next buffer makes a new one.
    func renew() {
        lock.withLock {
            converter = nil
            converterFormat = nil
        }
    }

    func open(keeping: Bool = false) {
        lock.withLock {
            isOpen = true
            self.keeping = keeping
            levelsOn = false
            pending = nil
            levelSum = 0
            levelCount = 0
            converter?.reset()
        }
    }

    /// Runs `send` with no buffer in between, then lets levels and energy through.
    func announce(_ send: () -> Void) {
        lock.withLock {
            send()
            levelsOn = true
        }
    }

    /// Like `announce`, once the microphone gives sound (`VoiceReadyGate`): sent from the audio thread, with the
    /// buffer that makes it ready, before that buffer's level. `orOnClose`: sent when the feed closes first, rather
    /// than let go with it. Returns the announcement's number, for `announceNow`.
    func announceOnSound(orOnClose: Bool = false, _ send: @escaping @Sendable () -> Void) -> Int {
        lock.withLock {
            announcements += 1
            pending = send
            pendingOnClose = orOnClose
            ready = VoiceReadyGate()
            return announcements
        }
    }

    /// The capture opened again after a mute. `answer`: the app's own unmute, answered once the microphone gives sound
    /// (`announceOnSound`, sent even if the feed closes first); nil: the system's, which needs no answer. Returns the
    /// answer's number, for `announceNow`.
    func unmuted(answering answer: (@Sendable () -> Void)?) -> Int? {
        // Levels and energy wait for the answer: the burst AirPods give as they settle isn't speech heard before it.
        guard let answer else {
            announce {}
            return nil
        }
        return announceOnSound(orOnClose: true, answer)
    }

    /// Sends announcement `number` now if it still waits: the microphone gave no audio in time.
    func announceNow(_ number: Int) {
        lock.withLock { if number == announcements { release() } }
    }

    /// Under the lock.
    private func release() {
        guard let send = pending else { return }
        pending = nil
        send()
        levelsOn = true
    }

    /// `announcing`: an announcement still waiting for the microphone's sound goes out first, whatever it is (a mute:
    /// the capture goes on, only closed); otherwise only one that must (an unmute's answer), and a start's is let go
    /// with it.
    func close(announcing: Bool = false) {
        lock.withLock {
            if announcing || pendingOnClose { release() }
            isOpen = false
            levelsOn = false
            pending = nil
            keeping = false
            recent = []
        }
    }

    /// Stops (or lets through again) the audio while the capture stays open: the microphone hears nothing meanwhile. A
    /// change starts afresh: the level window begun before it and the audio the converter still holds from before it
    /// are let go, so a word the gate cut in two is neither taken for speech nor heard by the analyzer once it reopens.
    func gate(_ on: Bool) {
        lock.withLock {
            guard on != gated else { return }
            gated = on
            levelSum = 0
            levelCount = 0
            converter?.reset()
        }
    }

    /// The end of all the audio given to the analyzer so far, on its own timeline (results' ranges are on it too).
    var fedTime: CMTime {
        lock.withLock { CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(format.sampleRate)) }
    }

    /// From now on the audio goes to `input`, a new analyzer's, which first gets again the audio given since `from`, a
    /// moment on the old timeline: the end of the audio fed, or the end of the words sent last, which may fall inside a
    /// buffer. Only whole buffers are given again, those that start at or after `from`: the one that holds it is
    /// skipped, so up to one buffer after `from` goes unheard rather than words already sent being heard twice. The
    /// new timeline starts at the first buffer given again (at the end of the audio fed when there is none). Under the
    /// lock, so no buffer goes to the old analyzer once the new one has its share.
    func retarget(_ input: AsyncStream<AnalyzerInput>.Continuation, from: CMTime) {
        lock.withLock {
            let start = AVAudioFramePosition((from.seconds * format.sampleRate).rounded())
            let again = recent.filter { $0.at >= start }
            let origin = again.first?.at ?? frames
            for piece in again { input.yield(AnalyzerInput(buffer: piece.buffer)) }
            recent = again.map { (at: $0.at - origin, buffer: $0.buffer) }
            frames -= origin
            self.input = input
        }
    }

    func push(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard isOpen, !gated, buffer.frameLength > 0 else { return }
        if pending != nil,
           ready.take(peak: Self.peak(buffer), seconds: Double(buffer.frameLength) / buffer.format.sampleRate) {
            release()
        }
        measure(buffer)
        if converterFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            // The first channel, the one `measure` reads. Voice processing can give the same voice in several channels
            // that say nothing of what they are: left to choose, the converter takes none of them, and the analyzer
            // hears silence while the level goes on moving.
            if buffer.format.channelCount > 1 {
                converter?.channelMap = Array(repeating: 0, count: Int(format.channelCount))
            }
            converterFormat = buffer.format
        }
        guard let converter else {
            isOpen = false
            broken("no converter from \(buffer.format) to \(format)")
            return
        }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        let given = VoiceGiven(buffer)
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, inputStatus in
            guard let b = given.take() else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            inputStatus.pointee = .haveData
            return b
        }
        if status == .error {
            isOpen = false
            broken("conversion failed: \(error.map { "\($0)" } ?? "unknown")")
            return
        }
        guard converted.frameLength > 0 else { return }
        if keeping { recent.append((at: frames, buffer: converted)) }
        frames += AVAudioFramePosition(converted.frameLength)
        let oldest = frames - keep
        recent.removeAll { $0.at + AVAudioFramePosition($0.buffer.frameLength) <= oldest }
        input.yield(AnalyzerInput(buffer: converted))
    }

    /// The loudest sample of `buffer`'s first channel; a format with no float samples counts as sound.
    private static func peak(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0] else { return 1 }
        var loudest: Float = 0
        for i in 0..<Int(buffer.frameLength) { loudest = max(loudest, abs(samples[i])) }
        return loudest
    }

    /// The RMS (dB) of each 1/15 s of audio, once announced: the blob's level and the end of utterance's energy.
    private func measure(_ buffer: AVAudioPCMBuffer) {
        guard levelsOn, let samples = buffer.floatChannelData?[0] else { return }
        let window = max(1, Int(buffer.format.sampleRate / Self.windowsPerSecond))
        for i in 0..<Int(buffer.frameLength) {
            levelSum += samples[i] * samples[i]
            levelCount += 1
            if levelCount >= window {
                let db = Double(10 * log10(max(levelSum / Float(levelCount), 1e-16)))
                levels?.put(db, from: .microphone)
                energy?(db)
                levelSum = 0
                levelCount = 0
            }
        }
    }
}

/// When a capture's microphone is announced, from its buffers' loudest samples: with the first buffer that carries
/// sound. A Bluetooth headset switching to its microphone's profile as it opens gives digital silence for a while
/// (AirPods: about 0.4 s), and its speaker loses what plays meanwhile: the start cue, played as the microphone is
/// announced, would come out cut. A microphone that starts silent is announced once its sound has run `settle` (the
/// link settling: AirPods put out a burst there that would be taken for speech); one that stays silent (muted in
/// hardware) after `cap` of silence anyway.
struct VoiceReadyGate {
    static let settle = 0.5
    static let cap = 2.0
    /// Below this a sample is silence: digital zeros, or dither far under any microphone's noise (-120 dBFS).
    static let floor: Float = 1e-6
    /// The longest the announcement waits on the clock, for a microphone that gives no audio at all.
    static let longest: Duration = .milliseconds(2500)
    private var silent = 0.0
    private var sinceSound: Double?

    /// One buffer, by its loudest sample and its length: whether the microphone is announced with it.
    mutating func take(peak: Float, seconds: Double) -> Bool {
        // Sums of tenths of a second fall a hair short of the round number they make.
        let slack = 1e-9
        if let s = sinceSound {
            sinceSound = s + seconds
            return s + seconds >= Self.settle - slack
        }
        if peak > Self.floor {
            if silent == 0 { return true }
            sinceSound = seconds
            return seconds >= Self.settle - slack
        }
        silent += seconds
        return silent >= Self.cap - slack
    }
}

/// A buffer handed to a converter exactly once: a converter asks for more input until told there is none for now.
final class VoiceGiven: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}

/// The microphone, through the audio engine's input node.
@available(iOS 26, *)
@MainActor
final class VoiceMicCapture: VoiceAudioSource {
    private let host: VoiceAudioHost
    /// Voice processing asked for; the input may refuse it.
    private let wantsVoiceProcessing: Bool

    init(host: VoiceAudioHost, voiceProcessing: Bool) {
        self.host = host
        wantsVoiceProcessing = voiceProcessing
    }

    /// The source a real capture uses.
    static func make(host: VoiceAudioHost, voiceProcessing: Bool) -> any VoiceAudioSource {
        VoiceMicCapture(host: host, voiceProcessing: voiceProcessing)
    }

    func start(into feed: VoiceFeed) throws -> (device: String, rate: Double) {
        try host.openInput(feed, voiceProcessing: wantsVoiceProcessing)
    }

    func stop() {
        host.closeInput()
    }

    func suspend() throws { try host.suspendInput() }
    func resume() throws { try host.resumeInput() }
    var voiceProcessing: Bool { host.voiceProcessingOn }
    var current: (device: String, rate: Double)? { host.currentInput }
}

#if DEBUG
/// An audio file in place of the microphone, played on a thread of its own at real-time pace: tests hear a capture
/// without opening the microphone. A mute closes nothing (the feed, closed by the mute, takes none of it); after the
/// file, silence goes on until the source is stopped (a minute at most), as a live microphone keeps feeding when nobody
/// speaks: the end of an utterance is placed on the audio fed, which must keep pace with the clock.
@available(iOS 26, *)
@MainActor
final class VoiceFileSource: VoiceAudioSource {
    private let url: URL
    private let player = VoiceFilePlayer()

    init(_ url: URL) {
        self.url = url
    }

    /// A maker for `VoiceEngine(source:usesMicrophone:)`: every capture plays `url` from its start.
    static func maker(_ url: URL) -> VoiceRecognizer.MakeSource {
        { _, _ in VoiceFileSource(url) }
    }

    func start(into feed: VoiceFeed) throws -> (device: String, rate: Double) {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let player = self.player
        let reader = VoiceFileReader(file)
        Thread.detachNewThread { player.play(reader, into: feed) }
        return (url.lastPathComponent, rate)
    }

    func stop() { player.stop() }
    func suspend() throws {}
    func resume() throws {}
    var voiceProcessing: Bool { false }
    var current: (device: String, rate: Double)? { nil }
}

/// The file, handed to the player's thread.
private final class VoiceFileReader: @unchecked Sendable {
    let file: AVAudioFile
    init(_ file: AVAudioFile) { self.file = file }
}

private final class VoiceFilePlayer: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var isStopped: Bool { lock.withLock { stopped } }

    func stop() { lock.withLock { stopped = true } }

    /// The longest the silence after the file goes on, in tenths of a second.
    private static let longestSilence = 600

    @available(iOS 26, *)
    func play(_ reader: VoiceFileReader, into feed: VoiceFeed) {
        let file = reader.file
        let format = file.processingFormat
        let chunk = AVAudioFrameCount(format.sampleRate / 10)
        while !isStopped, file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
            do { try file.read(into: buffer, frameCount: chunk) } catch { return }
            if buffer.frameLength == 0 { return }
            feed.push(buffer)
            Thread.sleep(forTimeInterval: Double(buffer.frameLength) / format.sampleRate)
        }
        for _ in 0..<Self.longestSilence where !isStopped {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
            buffer.frameLength = chunk
            for channel in 0..<Int(format.channelCount) {
                buffer.floatChannelData?[channel].update(repeating: 0, count: Int(chunk))
            }
            feed.push(buffer)
            Thread.sleep(forTimeInterval: Double(chunk) / format.sampleRate)
        }
    }
}
#endif
