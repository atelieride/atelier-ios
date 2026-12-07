import AVFAudio
import Foundation
import Speech
import Testing
@testable import Atelier
@testable import AtelierCore

/// The phone's real speech engine, in the parts that need no microphone and no speakers: when the microphone is
/// announced, what reaches the analyzer and the end of utterance, how the computer's PCM and voices are read, and the
/// order its commands are answered in before anything listens. Nothing here opens the microphone or plays a sound.
@MainActor
@Suite("The phone's speech engine, without its audio")
struct VoiceEngineTests {
    /// What a feed's callbacks said, in order, from whatever thread.
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        var all: [String] { lock.withLock { lines } }
        func add(_ line: String) { lock.withLock { lines.append(line) } }
    }

    /// The engine's events, in order.
    @MainActor
    final class Events {
        var all: [SpeechEvent] = []
    }

    /// `seconds` of a 440 Hz tone at `amplitude` (0: digital silence), 48 kHz mono, as a microphone's tap gives it.
    static func tone(seconds: Double, amplitude: Float) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let frames = AVAudioFrameCount(seconds * 48_000)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        for i in 0..<Int(frames) { samples[i] = amplitude * sin(Float(i) * 2 * .pi * 440 / 48_000) }
        return buffer
    }

    /// Whether each buffer, given as its loudest sample and its length, announces the microphone.
    static func verdicts(_ buffers: [(peak: Float, seconds: Double)]) -> [Bool] {
        var gate = VoiceReadyGate()
        return buffers.map { gate.take(peak: $0.peak, seconds: $0.seconds) }
    }

    @Test("a microphone that gives sound at once is announced with its first buffer")
    func readyAtOnce() {
        #expect(Self.verdicts([(0.2, 0.1)]) == [true])
    }

    @Test("a microphone that starts silent is announced once its sound has run half a second")
    func readyAfterSettling() {
        #expect(Self.verdicts([(0, 0.4), (0.2, 0.2), (0.2, 0.2), (0.2, 0.1)]) == [false, false, false, true])
    }

    @Test("a microphone that stays silent is announced after two seconds anyway")
    func readyWhenSilent() {
        let verdicts = Self.verdicts(Array(repeating: (0, 0.1), count: 20))
        #expect(verdicts == Array(repeating: false, count: 19) + [true])
    }

    @Test("levels map from a quiet room to a voice at arm's length")
    func levels() {
        #expect(VoiceLevels.unit(-90) == 0)
        #expect(VoiceLevels.unit(-55) == 0)
        #expect(VoiceLevels.unit(-32.5) == 0.5)
        #expect(VoiceLevels.unit(-10) == 1)
        #expect(VoiceLevels.unit(0) == 1)
    }

    @Test("the feed announces the microphone on its sound, then lets energy through, and stops it all behind the gate")
    @available(iOS 26, *)
    func feedAnnouncesThenMeasures() async throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1,
                                                interleaved: false))
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let feed = VoiceFeed(format: format, input: input, levels: nil, keep: .seconds(5)) { _ in }
        let log = Log()
        feed.onEnergy { db in log.add(db > Endpoint.speechDb ? "loud" : "quiet") }
        feed.open(keeping: true)
        _ = feed.announceOnSound { log.add("announced") }

        feed.push(Self.tone(seconds: 0.1, amplitude: 0))
        #expect(log.all.isEmpty)
        // Sound after silence: announced once it has run half a second, its energy right after, 15 windows a second.
        feed.push(Self.tone(seconds: 0.6, amplitude: 0.3))
        #expect(log.all == ["announced"] + Array(repeating: "loud", count: 9))
        let fed = feed.fedTime
        #expect(fed.seconds > 0.5)

        // Half duplex: nothing goes anywhere while a reply plays.
        feed.gate(true)
        feed.push(Self.tone(seconds: 0.2, amplitude: 0.3))
        #expect(log.all.count == 10)
        #expect(feed.fedTime == fed)
        feed.gate(false)
        feed.push(Self.tone(seconds: 0.2, amplitude: 0))
        #expect(log.all.suffix(3) == ["quiet", "quiet", "quiet"])

        feed.close()
        feed.push(Self.tone(seconds: 0.2, amplitude: 0.3))
        #expect(log.all.count == 13)
        input.finish()
        var given = 0
        for await _ in stream { given += 1 }
        #expect(given == 3)
    }

    @Test("PCM chunks are read as 16-bit little-endian samples, an odd byte kept for the next chunk")
    @available(iOS 26, *)
    func pcmAcrossChunks() {
        let first = VoicePlayback.samples(Data([0x00, 0x40, 0x00]), after: nil)
        #expect(first.samples == [0.5])
        #expect(first.carry == 0x00)
        let second = VoicePlayback.samples(Data([0xC0]), after: first.carry)
        #expect(second.samples == [-0.5])
        #expect(second.carry == nil)
    }

    @Test("a say speaks in the voice named, a language's best voice, or the prepared language's")
    @available(iOS 26, *)
    func sayVoice() {
        let voices = [
            VoicePlayback.Candidate(id: "it-default", language: "it-IT", rank: 1),
            VoicePlayback.Candidate(id: "it-premium", language: "it-IT", rank: 3),
            VoicePlayback.Candidate(id: "it-swiss", language: "it-CH", rank: 3),
            VoicePlayback.Candidate(id: "en-enhanced", language: "en-US", rank: 2),
        ]
        #expect(VoicePlayback.pick("", prepared: "it-IT", among: voices) == "it-premium")
        #expect(VoicePlayback.pick("", prepared: "it_IT", among: voices) == "it-premium")
        #expect(VoicePlayback.pick("en-US", prepared: "it-IT", among: voices) == "en-enhanced")
        #expect(VoicePlayback.pick("en-GB", prepared: "it-IT", among: voices) == "en-enhanced")
        #expect(VoicePlayback.pick("com.example.voice.missing", prepared: "it-IT", among: voices) == "it-premium")
        #expect(VoicePlayback.pick("", prepared: "fr-FR", among: voices) == nil)
        #expect(VoicePlayback.pick("", prepared: nil, among: voices) == nil)
    }

    @Test("before anything listens, commands are answered in the order they came: a mute, a start before a prepare")
    @available(iOS 26, *)
    func answersInOrder() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-voice.caf")
        let engine = VoiceEngine(source: VoiceFileSource.maker(missing), usesMicrophone: false)
        let events = Events()
        engine.onEvent = { events.all.append($0) }
        engine.handle(.mute(send: false))
        engine.handle(.start(voiceProcessing: true, eou: EndOfUtterance(min: 500, max: 800)))
        engine.handle(.unmute)
        #expect(await eventually { events.all.count == 3 })
        #expect(events.all == [
            .muted(true, by: .app),
            .error(code: .internal, text: "start before prepare", locale: nil),
            .muted(false, by: .app),
        ])
        #expect(engine.level == nil)
        engine.shutDown()
    }

    @Test("the voices are listed once each")
    @available(iOS 26, *)
    func voicesOnce() async throws {
        let engine = VoiceEngine(source: VoiceFileSource.maker(URL(fileURLWithPath: "/dev/null")),
                                 usesMicrophone: false)
        let events = Events()
        engine.onEvent = { events.all.append($0) }
        engine.handle(.voices)
        #expect(await eventually { !events.all.isEmpty })
        guard case .voices(let list)? = events.all.first else {
            Issue.record("expected the voices, got \(events.all)")
            return
        }
        #expect(Set(list.map(\.id)).count == list.count)
        engine.shutDown()
    }

    @Test("the microphone is announced as it is when that goes out, then again when the echo canceller comes or goes")
    func micAnnouncedAsItIs() {
        let mic = MicReport(device: "iPhone Microphone", rate: 48_000, voiceProcessing: true)
        // The engine was built again before the microphone gave sound, without the echo canceller: nothing yet.
        #expect(mic.changed(device: "iPhone Microphone", rate: 48_000, voiceProcessing: false) == nil)
        #expect(mic.announce() == .mic(device: "iPhone Microphone", rate: 48_000, voiceProcessing: false))
        // Once announced, the echo canceller coming back goes out at once, naming the device in use now.
        #expect(mic.changed(device: "AirPods Pro", rate: 24_000, voiceProcessing: true)
            == .mic(device: "AirPods Pro", rate: 24_000, voiceProcessing: true))
        // An engine built again with the echo canceller as it was says nothing; a source that can't tell its device
        // keeps the name it had.
        #expect(mic.changed(device: nil, rate: nil, voiceProcessing: true) == nil)
        #expect(mic.changed(device: nil, rate: nil, voiceProcessing: false)
            == .mic(device: "AirPods Pro", rate: 24_000, voiceProcessing: false))
    }

    @Test("voice processing lost to a route still changing is asked for again, a few times; one refused is not")
    func voiceProcessingAskedAgain() {
        let again = VoiceProcessingAsks.Verdict.askAgain(after: .milliseconds(500))
        var asks = VoiceProcessingAsks()
        #expect(asks.failed(refusedByInput: false) == again)
        #expect(asks.failed(refusedByInput: false) == again)
        #expect(asks.failed(refusedByInput: false) == again)
        #expect(asks.failed(refusedByInput: false) == .refused)
        // An engine that ran with it starts the count over.
        var built = VoiceProcessingAsks()
        _ = built.failed(refusedByInput: false)
        _ = built.failed(refusedByInput: false)
        built.built()
        #expect(built.failed(refusedByInput: false) == again)
        #expect(built.failed(refusedByInput: false) == again)
        #expect(built.failed(refusedByInput: false) == again)
        var refused = VoiceProcessingAsks()
        #expect(refused.failed(refusedByInput: true) == .refused)
    }

    @Test("a capture starts knowing the system's mute is off: the report saying so as it starts watching is no gesture")
    @available(iOS 26, *)
    func systemMuteAtStart() {
        let start = VoiceRecognizer.systemMuteAtStart
        #expect(VoiceRecognizer.judge(false, known: start, lateUntil: nil, at: .now, open: true) == .known)
        #expect(VoiceRecognizer.judge(true, known: start, lateUntil: nil, at: .now, open: true) == .gesture)
        // A report against the state the app just set is a late one while the microphone is open; with it closed, the
        // person's gesture; once the moment has passed, a gesture too.
        let soon = ContinuousClock.now + .seconds(1)
        #expect(VoiceRecognizer.judge(true, known: false, lateUntil: soon, at: .now, open: true) == .late)
        #expect(VoiceRecognizer.judge(false, known: true, lateUntil: soon, at: .now, open: false) == .gesture)
        let gone = ContinuousClock.now - .seconds(1)
        #expect(VoiceRecognizer.judge(true, known: false, lateUntil: gone, at: .now, open: true) == .gesture)
    }
}
