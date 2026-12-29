import AVFAudio
import Foundation
import Speech
import Testing
import UIKit
@testable import Atelier
@testable import AtelierCore

/// The phone's real speech engine, in the parts that need no microphone: when the microphone is announced, what
/// reaches the analyzer and the end of utterance, how the computer's PCM and voices are read, the order its commands
/// are answered in before anything listens, and what the engine does when the system takes the audio or changes its
/// route. Nothing here opens the microphone; what plays is silence.
@MainActor
@Suite("The phone's speech engine, without its microphone")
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

    /// The same `tone` in `channels` channels that don't say what they are, as voice processing gives a microphone's.
    static func tone(seconds: Double, amplitude: Float, channels: AVAudioChannelCount) throws -> AVAudioPCMBuffer {
        let mono = tone(seconds: seconds, amplitude: amplitude)
        let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels))
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: layout)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: mono.frameLength))
        buffer.frameLength = mono.frameLength
        for channel in 0..<Int(channels) {
            buffer.floatChannelData![channel].update(from: mono.floatChannelData![0], count: Int(mono.frameLength))
        }
        return buffer
    }

    @Test("a microphone with several channels is heard as one with a single channel is", arguments: [1, 2, 3, 5, 7])
    @available(iOS 26, *)
    func severalChannelsAreHeard(channels: AVAudioChannelCount) async throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1,
                                                interleaved: false))
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let feed = VoiceFeed(format: format, input: input, levels: nil, keep: .seconds(5)) { _ in }
        feed.open(keeping: true)
        feed.push(try Self.tone(seconds: 0.5, amplitude: 0.5, channels: channels))
        feed.close()
        input.finish()
        var loudest: Int16 = 0
        for await given in stream {
            // Held while it is read: the samples are gone with the buffer.
            let buffer = given.buffer
            try withExtendedLifetime(buffer) {
                let samples = try #require(buffer.int16ChannelData?[0])
                for i in 0..<Int(buffer.frameLength) { loudest = max(loudest, samples[i]) }
            }
        }
        // Half of full scale, as the tone went in.
        #expect(abs(Int(loudest) - 16_384) < 700, "the analyzer got a peak of \(loudest)")
    }

    /// A feed open for a capture, its energy logged as loud or quiet.
    @available(iOS 26, *)
    static func openFeed(_ log: Log) throws -> (VoiceFeed, AsyncStream<AnalyzerInput>.Continuation) {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1,
                                                interleaved: false))
        let (_, input) = AsyncStream<AnalyzerInput>.makeStream()
        let feed = VoiceFeed(format: format, input: input, levels: nil, keep: .seconds(5)) { _ in }
        feed.onEnergy { db in log.add(db > Endpoint.speechDb ? "loud" : "quiet") }
        feed.open(keeping: true)
        return (feed, input)
    }

    @Test("the app's unmute is answered once the microphone gives sound, and no energy goes out before that answer")
    @available(iOS 26, *)
    func appUnmuteAnsweredBeforeEnergy() throws {
        let log = Log()
        let (feed, input) = try Self.openFeed(log)
        defer { input.finish() }
        #expect(feed.unmuted(answering: { log.add("unmuted") }) != nil)
        // AirPods back from a mute: digital silence, then a settling burst shorter than the half second that counts as
        // sound. Taken for speech, it would reach the computer before the unmute does.
        feed.push(Self.tone(seconds: 0.2, amplitude: 0))
        feed.push(Self.tone(seconds: 0.3, amplitude: 0.3))
        #expect(log.all.isEmpty, "energy went out before the unmute's answer: \(log.all)")
        feed.push(Self.tone(seconds: 0.4, amplitude: 0.3))
        #expect(log.all.first == "unmuted")
        #expect(log.all.dropFirst().contains("loud"))
    }

    @Test("the system's unmute needs no answer: energy goes out at once")
    @available(iOS 26, *)
    func systemUnmuteMeasuresAtOnce() throws {
        let log = Log()
        let (feed, input) = try Self.openFeed(log)
        defer { input.finish() }
        #expect(feed.unmuted(answering: nil) == nil)
        feed.push(Self.tone(seconds: 0.2, amplitude: 0.3))
        #expect(log.all == ["loud", "loud", "loud"])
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
        #expect(await eventually { engine.down })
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

    @Test("a chunk that comes while the system has stopped the engine waits for it, and plays once it runs again")
    @available(iOS 26, *)
    func waitsForTheEngine() async throws {
        let (playback, host, events) = try Self.playback()
        defer { host.shutdown() }
        // As in voice mode, the engine stays up between replies.
        playback.keepOutput = true
        // A tenth of a second of silence at 24 kHz.
        let silence = Data(count: 4800)
        playback.handle(.play(id: "a", pcm: silence, rate: 24_000, cue: false), locale: nil)
        playback.handle(.playEnd(id: "a"), locale: nil)
        #expect(await eventually { events.all.contains(.played(id: "a")) })
        playback.handle(.stopPlayback, locale: nil)
        let engine = try #require(host.engine)
        #expect(engine.isRunning)
        // The route changes rate: the system stops the engine, and says so only after.
        engine.stop()
        playback.handle(.play(id: "b", pcm: silence, rate: 24_000, cue: false), locale: nil)
        playback.handle(.playEnd(id: "b"), locale: nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!events.all.contains(.played(id: "b")), "nothing plays on a stopped engine")
        #expect(host.engine === engine, "the engine stopped is the one that starts again")
        try engine.start()
        host.outputStarted?()
        #expect(await eventually { events.all.contains(.played(id: "b")) })
    }

    /// A playback on an engine of its own, with what it reports. Nothing here asks for the microphone: the host builds an
    /// output-only engine, on the app's default audio session. iOS lets only an app in front start its audio: one sent
    /// to the background during the run (another app opened on the iPhone) fails here, saying so.
    @available(iOS 26, *)
    static func playback() throws -> (VoicePlayback, VoiceAudioHost, Events) {
        try #require(UIApplication.shared.applicationState != .background,
                     "the test app is in the background: keep it in front on the iPhone for the whole run")
        let host = VoiceAudioHost()
        let outlet = SpeechOutlet()
        let playback = VoicePlayback(host: host, outlet: outlet, levels: VoiceLevels())
        let events = Events()
        outlet.deliver = { events.all.append($0) }
        return (playback, host, events)
    }

    /// `seconds` of silence as the computer sends it: 16-bit PCM at 24 kHz.
    static func silence(seconds: Double) -> Data { Data(count: Int(seconds * 24_000) * 2) }

    @Test("voice mode ending stops a reply at once and lets a cue that plays be heard to its end")
    @available(iOS 26, *)
    func endingHearsTheCue() async throws {
        let (playback, host, events) = try Self.playback()
        defer { host.shutdown() }
        playback.handle(.play(id: "r1", pcm: Self.silence(seconds: 3), rate: 24_000, cue: false), locale: nil)
        playback.handle(.play(id: "cue-stop", pcm: Self.silence(seconds: 0.4), rate: 24_000, cue: true), locale: nil)
        playback.handle(.playEnd(id: "cue-stop"), locale: nil)
        #expect(await eventually { events.all.contains(.playing(id: "cue-stop")) })
        let ending = ContinuousClock.now
        let finished = Task { await playback.finish(within: .seconds(2)) }
        #expect(await eventually { events.all.contains(.played(id: "r1")) })
        #expect(!events.all.contains(.played(id: "cue-stop")), "the reply stops at once, the cue goes on")
        await finished.value
        let took = ContinuousClock.now - ending
        #expect(took >= .milliseconds(200) && took < .seconds(2), "\(took)")
        #expect(events.all.filter { $0 == .played(id: "cue-stop") }.count == 1)
        // With nothing playing, it ends at once.
        let quiet = ContinuousClock.now
        await playback.finish(within: .seconds(2))
        #expect(ContinuousClock.now - quiet < .milliseconds(100))
    }

    @Test("an engine that ends lets the audio session go only when no other voice holds it")
    func sessionHolders() {
        var holders = SessionHolders()
        holders.took()
        holders.took()
        let first = holders.letGo()
        let last = holders.letGo()
        let extra = holders.letGo()
        #expect(!first, "the next voice still holds it")
        #expect(last)
        #expect(extra, "one never taken lets nothing be held")
    }

    @Test("a reply this phone cut is not played again when the computer goes on sending it: one playing, one played")
    @available(iOS 26, *)
    func cutReplyStaysCut() async throws {
        let (playback, host, events) = try Self.playback()
        defer { host.shutdown() }
        playback.handle(.play(id: "r1", pcm: Self.silence(seconds: 1), rate: 24_000, cue: false), locale: nil)
        #expect(await eventually { events.all.contains(.playing(id: "r1")) })
        // A call takes the audio: the phone silences everything on its own.
        playback.stop()
        playback.handle(.play(id: "r1", pcm: Self.silence(seconds: 0.2), rate: 24_000, cue: false), locale: nil)
        playback.handle(.playEnd(id: "r1"), locale: nil)
        try await Task.sleep(for: .milliseconds(500))
        #expect(events.all.filter { $0 == .playing(id: "r1") }.count == 1)
        #expect(events.all.filter { $0 == .played(id: "r1") }.count == 1)
        // A cue keeps its name from one time to the next: a new one plays.
        playback.handle(.play(id: "cue-unmute", pcm: Self.silence(seconds: 0.1), rate: 24_000, cue: true), locale: nil)
        playback.handle(.playEnd(id: "cue-unmute"), locale: nil)
        #expect(await eventually { events.all.contains(.played(id: "cue-unmute")) })
        playback.stop()
        playback.handle(.play(id: "cue-unmute", pcm: Self.silence(seconds: 0.1), rate: 24_000, cue: true), locale: nil)
        playback.handle(.playEnd(id: "cue-unmute"), locale: nil)
        #expect(await eventually { events.all.filter { $0 == .played(id: "cue-unmute") }.count == 2 })
    }

    @Test("a reply's audio is played whole: what the rate converter holds at its end goes out with it")
    @available(iOS 26, *)
    func convertedWhole() async throws {
        let (playback, host, events) = try Self.playback()
        defer { host.shutdown() }
        let frames = Frames()
        playback.scheduled = { id, n in frames.by[id, default: 0] += Int(n) }
        // A tenth of a second at 24 kHz, played at 48 kHz: 4800 frames.
        playback.handle(.play(id: "r1", pcm: Self.silence(seconds: 0.1), rate: 24_000, cue: false), locale: nil)
        playback.handle(.playEnd(id: "r1"), locale: nil)
        #expect(await eventually { events.all.contains(.played(id: "r1")) })
        #expect(abs((frames.by["r1"] ?? 0) - 4800) <= 4, "\(frames.by)")
    }

    final class Frames {
        var by: [String: Int] = [:]
    }

    @Test("a buffer the system voice hands over is copied: the synthesizer may write into its own again")
    func handoffCopies() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1))
        let given = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
        given.frameLength = 4
        for i in 0..<4 { given.floatChannelData![0][i] = Float(i) / 4 }
        let handed = try #require(VoiceHandoff(copying: given))
        given.floatChannelData![0][1] = 1
        #expect(handed.buffer !== given)
        #expect((0..<4).map { handed.buffer.floatChannelData![0][$0] } == [0, 0.25, 0.5, 0.75])
    }

    @Test("a system voice that stops rendering ends its reply there; the voices are listed once")
    @available(iOS 26, *)
    func sayHasALimit() async throws {
        let (playback, host, events) = try Self.playback()
        defer { host.shutdown() }
        var listed = 0
        playback.listVoices = {
            listed += 1
            return []
        }
        // Shorter than the synthesizer takes to give its first buffer: each say stalls at once, before a sound.
        playback.sayStall = .milliseconds(1)
        let long = String(repeating: "Questa frase è lunga e dura parecchi secondi. ", count: 6)
        playback.handle(.say(id: "s1", text: long, voice: ""), locale: "it-IT")
        #expect(await eventually(timeout: .seconds(2)) { events.all.contains(.played(id: "s1")) })
        playback.handle(.say(id: "s2", text: long, voice: ""), locale: "it-IT")
        #expect(await eventually(timeout: .seconds(2)) { events.all.contains(.played(id: "s2")) })
        #expect(listed == 1)
    }

    @Test("after the system's media services restart, the nodes are new ones, an interruption is over, and audio plays")
    @available(iOS 26, *)
    func mediaServicesRestart() async throws {
        let (playback, host, events) = try Self.playback()
        defer { host.shutdown() }
        let player = host.player
        let cues = host.cuePlayer
        host.interrupt()
        try host.mediaReset()
        #expect(host.player !== player && host.cuePlayer !== cues)
        #expect(!host.interrupted)
        playback.handle(.play(id: "r1", pcm: Self.silence(seconds: 0.1), rate: 24_000, cue: false), locale: nil)
        playback.handle(.playEnd(id: "r1"), locale: nil)
        playback.handle(.play(id: "cue", pcm: Self.silence(seconds: 0.1), rate: 24_000, cue: true), locale: nil)
        playback.handle(.playEnd(id: "cue"), locale: nil)
        #expect(await eventually { events.all.contains(.played(id: "r1")) && events.all.contains(.played(id: "cue")) })
    }

    @Test("an interruption ends only once the audio session is this app's again; until then it goes on")
    @available(iOS 26, *)
    func interruptionEndsWithTheSession() throws {
        let host = VoiceAudioHost()
        var activations = 0
        var refused = true
        host.prepareSession = {
            activations += 1
            if refused { throw VoiceCaptureError(description: "the session could not be activated") }
        }
        host.interrupt()
        #expect(throws: VoiceCaptureError.self) { try host.endInterruption() }
        #expect(host.interrupted, "another app's audio still has it")
        refused = false
        try host.endInterruption()
        #expect(!host.interrupted)
        #expect(activations == 2)
    }

    /// On an iPhone every start of an engine with voice processing stops it once more, a moment later: an engine built
    /// again for that starts, and is stopped, for ever, and the microphone never hears a whole word.
    @Test("a start that moves the route itself: the same engine starts again, no new one is built")
    @available(iOS 26, *)
    func routeMovedByTheStart() {
        var changes = RouteChanges()
        #expect(changes.changed(voiceProcessing: true, sinceStart: .milliseconds(140)) == .restart)
        // The route the engine settled on moves later: a headset connected or gone.
        #expect(changes.changed(voiceProcessing: true, sinceStart: .seconds(30)) == .rebuild)
        #expect(changes.changed(voiceProcessing: true, sinceStart: .milliseconds(300)) == .restart)
        #expect(changes.changed(voiceProcessing: true, sinceStart: nil) == .rebuild)
    }

    @Test("a route that moves at every start ends without voice processing, not in engines built for ever")
    @available(iOS 26, *)
    func routeMovedByEveryStart() {
        var changes = RouteChanges()
        for _ in 0..<RouteChanges.times {
            #expect(changes.changed(voiceProcessing: true, sinceStart: .milliseconds(300)) == .restart)
        }
        #expect(changes.changed(voiceProcessing: true, sinceStart: .milliseconds(300)) == .withoutVoiceProcessing)
        // A change on its own starts the count over.
        #expect(changes.changed(voiceProcessing: true, sinceStart: RouteChanges.spacing) == .rebuild)
        #expect(changes.changed(voiceProcessing: true, sinceStart: .milliseconds(300)) == .restart)
    }

    @Test("an engine without voice processing starts again in place, whenever the route moves")
    @available(iOS 26, *)
    func routeMovedWithoutVoiceProcessing() {
        var changes = RouteChanges()
        for _ in 0...RouteChanges.times {
            #expect(changes.changed(voiceProcessing: false, sinceStart: .milliseconds(300)) == .restart)
        }
        #expect(changes.changed(voiceProcessing: false, sinceStart: .seconds(30)) == .restart)
    }

    @Test("an engine that went on without voice processing gets it back at a real change, never at its own starts'")
    @available(iOS 26, *)
    func routeMovedAfterVoiceProcessingWent() {
        var changes = RouteChanges()
        for _ in 0...RouteChanges.times { _ = changes.changed(voiceProcessing: true, sinceStart: .milliseconds(300)) }
        for _ in 0...RouteChanges.times {
            #expect(changes.changed(voiceProcessing: false, refused: true, sinceStart: .milliseconds(300)) == .restart)
        }
        #expect(changes.changed(voiceProcessing: false, refused: true, sinceStart: .seconds(30)) == .rebuild)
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
