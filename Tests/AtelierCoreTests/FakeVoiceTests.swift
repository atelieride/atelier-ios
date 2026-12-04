import Foundation
import Testing
@testable import AtelierCore

/// Voice mode end to end inside the app: the phone's voice session, the fake computer and a silent engine, through the
/// real connection and the protocol's JSON.
@MainActor
@Suite("Voice mode with the fake computer")
struct FakeVoiceTests {
    static func options(_ change: (inout FakeHost.Options) -> Void = { _ in }) -> FakeHost.Options {
        var options = FakeHostTests.options()
        options.voice = true
        options.claudeLag = .milliseconds(150)
        change(&options)
        return options
    }

    static func connected(_ host: FakeHost) async throws -> (AppModel, ComputerConnection) {
        let model = FakeHostTests.model(host: host)
        let flow = FakeHostTests.pair(model, code: "7K4Q9MXD2HTR")
        #expect(await eventually { if case .paired = flow.phase { true } else { false } })
        let connection = try #require(model.selectedConnection)
        #expect(await eventually { connection.hasState })
        return (model, connection)
    }

    /// A voice taken on "Polish empty states", answered: the person says `lines`, in turn.
    static func live(_ options: FakeHost.Options = options(), lines: [String] = [])
        async throws -> (VoiceSession, FakeSpeechEngine, ComputerConnection, FakeHost, AppModel) {
        let host = FakeHost(options: options)
        let (model, connection) = try await connected(host)
        let engine = FakeSpeechEngine(lines: lines, pace: .milliseconds(20))
        let session = VoiceSession(connection: connection, id: "s-polish", engine: engine)
        await session.start()
        #expect(session.phase == .live)
        #expect(session.notice == nil)
        return (session, engine, connection, host, model)
    }

    @Test("offered only while the computer offers it; a start there anyway says it isn't available")
    func offered() async throws {
        let (_, on) = try await Self.connected(FakeHost(options: Self.options()))
        #expect(on.offersVoice)
        let (model, off) = try await Self.connected(FakeHost(options: Self.options { $0.voice = false }))
        #expect(!off.offersVoice)
        let engine = FakeSpeechEngine()
        let session = VoiceSession(connection: off, id: "s-polish", engine: engine)
        await session.start()
        #expect(session.phase == .ended)
        #expect(session.notice == "Voice mode isn't available on this computer.")
        #expect(engine.handled.isEmpty)
        _ = model
    }

    @Test("a session that isn't Claude's has no voice")
    func notClaude() async throws {
        let host = FakeHost(options: Self.options())
        let (model, connection) = try await Self.connected(host)
        let session = VoiceSession(connection: connection, id: "s-dev", engine: FakeSpeechEngine())
        await session.start()
        #expect(session.phase == .ended)
        #expect(session.notice == "Voice mode works with Claude sessions only.")
        _ = model
    }

    @Test("takes the voice: the engine is prepared and started, the start cue plays, every view shows the phone")
    func takes() async throws {
        let (session, engine, connection, _, model) = try await Self.live()
        #expect(Array(engine.handled.prefix(2)) == [.prepare(locale: "en-US", words: ["Claude", "Atelier"]),
                                                    .start(voiceProcessing: true, eou: FakeHost.voiceEnd)])
        #expect(await eventually {
            engine.handled.contains { if case .play(_, _, FakeHost.voiceRate, true) = $0 { true } else { false } }
        })
        // The computer sends the cue, then the view that says it listens.
        #expect(await eventually { connection.voice?.phase == .listening })
        let view = try #require(connection.voice)
        #expect(view.id == "s-polish")
        #expect(view.title == "Polish empty states")
        #expect(view.device == "iPhone")
        #expect(view.firstRun)
        // The voice session hears the computer through a weak reference: it must outlive the checks.
        _ = (session, model)
    }

    @Test("a sentence: the computer thinks, the phone says the reply in its own voice, then listens again")
    func sentence() async throws {
        let (session, engine, connection, _, model) = try await Self.live(lines: ["Check the empty states."])
        #expect(await eventually {
            connection.voice?.you == "Check the empty states." && connection.voice?.claude == FakeHost.voiceReply
        })
        #expect(engine.handled.contains(.say(id: "r1", text: FakeHost.voiceReply, voice: "en-US")))
        #expect(await eventually(timeout: .seconds(6)) {
            connection.voice?.phase == .listening && connection.voice?.firstRun == false
        })
        #expect(connection.voice?.saying == nil)
        // The voice session hears the computer through a weak reference: it must outlive the checks.
        _ = (session, model)
    }

    @Test("a reply the computer made comes as audio: play, then playEnd")
    func plays() async throws {
        let (session, engine, connection, _, model) = try await Self.live(Self.options { $0.voicePlays = true },
                                                                          lines: ["Check."])
        #expect(await eventually { engine.handled.contains(.playEnd(id: "r1")) })
        #expect(engine.handled.contains { if case .play("r1", _, _, false) = $0 { true } else { false } })
        #expect(await eventually { connection.voice?.phase == .listening && connection.voice?.firstRun == false })
        // The voice session hears the computer through a weak reference: it must outlive the checks.
        _ = (session, model)
    }

    @Test("a permission the voice asks: a choice for another dialog does nothing, a tap on Yes answers it")
    func permission() async throws {
        let (session, _, connection, _, model) = try await Self.live(Self.options { $0.voiceAsks = true },
                                                                     lines: ["Run the tests."])
        #expect(await eventually { connection.voice?.dialog != nil })
        let view = try #require(connection.voice)
        let dialog = try #require(view.dialog)
        #expect(view.state == .dialog)
        #expect(view.claude == "Claude wants to run npm test. Allow it?")
        #expect(dialog.options.map(\.label) == ["Yes", "Yes, and don't ask again for npm test", "No"])
        session.choose(1, key: VoiceDialogKey(ask: "a-old", page: "p0"))
        try await Task.sleep(for: .milliseconds(200))
        #expect(connection.voice?.dialog == dialog)
        session.choose(1, key: dialog.key)
        #expect(await eventually { connection.voice?.claude == FakeHost.voiceAllowed })
        #expect(connection.voice?.dialog == nil)
        #expect(connection.voice?.state == .idle)
        _ = model
    }

    @Test("mute closes the microphone; a hold opens it while held, and its release sends what was said")
    func muteAndHold() async throws {
        let (session, engine, connection, _, model) = try await Self.live()
        session.setMuted(true)
        #expect(await eventually { engine.muted && connection.voice?.muted == true })
        #expect(engine.handled.last == .mute(send: false))
        session.hold(true)
        #expect(await eventually { engine.handled.last == .unmute })
        session.hold(false)
        #expect(await eventually { engine.handled.last == .mute(send: true) })
        #expect(connection.voice?.muted == true, "still muted: the hold was for one sentence")
        _ = model
    }

    @Test("hush cuts the reply: it is played at once, and the voice listens again")
    func hush() async throws {
        let (session, engine, connection, _, model) = try await Self.live(lines: ["Check the empty states."])
        #expect(await eventually { connection.voice?.phase == .speaking })
        session.hush()
        #expect(await eventually { engine.handled.contains(.stopPlayback) })
        #expect(await eventually { connection.voice?.phase == .listening })
        _ = model
    }

    @Test("the network drops: the voice pauses here and there; the phone resumes on its new channel, muted as it was")
    func dropAndResume() async throws {
        let (session, engine, connection, host, model) = try await Self.live()
        session.setMuted(true)
        #expect(await eventually { connection.voice?.muted == true })
        host.dropLinks()
        #expect(await eventually { session.phase == .paused || host.log.counts["voiceStart"] == 2 })
        #expect(engine.suspended == 1)
        #expect(await eventually { session.phase == .live })
        #expect(host.log.counts["voiceStart"] == 2)
        #expect(Array(engine.handled.suffix(3)) == [.prepare(locale: "en-US", words: ["Claude", "Atelier"]),
                                                    .start(voiceProcessing: true, eou: FakeHost.voiceEnd),
                                                    .mute(send: false)])
        #expect(await eventually { connection.voice?.paused == false && connection.voice?.muted == true })
        _ = model
    }

    @Test("away longer than the computer waits: the resume finds it ended, and the phone says so")
    func awayTooLong() async throws {
        let (session, engine, connection, host, model) = try await Self.live(Self.options {
            $0.voiceAway = .milliseconds(200)
        })
        connection.pause()
        #expect(await eventually { session.phase == .paused })
        #expect(await eventually { host.voice == nil })
        connection.resume()
        #expect(await eventually { session.phase == .ended })
        #expect(session.notice == "Voice mode ended while you were away.")
        #expect(engine.shutDowns == 1)
        _ = model
    }

    @Test("the person at the computer takes the voice: the phone's ends, and its view says where it went")
    func takenByTheComputer() async throws {
        let (session, engine, connection, _, model) = try await Self.live(Self.options {
            $0.voiceTakeover = .milliseconds(300)
        })
        #expect(await eventually { session.phase == .ended })
        #expect(session.notice == nil)
        #expect(engine.handled.last == .stop)
        #expect(engine.shutDowns == 1)
        #expect(connection.voice?.error == "Voice moved to this Mac.")
        #expect(connection.voice?.device == nil)
        _ = model
    }

    @Test("with the app in the background the voice keeps its computer online; once it ends the connection pauses")
    func background() async throws {
        let (session, _, connection, _, model) = try await Self.live()
        model.setActive(false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(connection.status == .online)
        #expect(session.phase == .live)
        session.end()
        #expect(await eventually { connection.status == .paused })
        model.setActive(true)
        #expect(await eventually { connection.status == .online })
    }

    @Test("End: voice mode goes off on the computer, and every view shows it")
    func end() async throws {
        let (session, engine, connection, host, model) = try await Self.live()
        session.end()
        #expect(await eventually { connection.voice?.phase == .off })
        #expect(host.voice == nil)
        #expect(engine.shutDowns == 1)
        _ = model
    }

    @Test("the fake refuses voice messages Atelier's schemas would", arguments: [
        (#"{"t":"voiceStart","rid":1,"id":"s-polish"}"#, true),
        (#"{"t":"voiceStart","rid":1,"id":"s-polish","resume":true}"#, true),
        (#"{"t":"voiceStart","rid":1,"id":"s-polish","resume":false}"#, false),
        (#"{"t":"voiceMute","muted":true}"#, true),
        (#"{"t":"voiceMute","muted":1}"#, false),
        (#"{"t":"voiceHold","on":false,"muted":true}"#, false),
        (#"{"t":"voiceStop"}"#, true),
        (#"{"t":"voiceHush","now":true}"#, false),
        (#"{"t":"voiceChoose","n":2,"key":{"ask":null,"page":"p1"}}"#, true),
        (#"{"t":"voiceChoose","n":10,"key":{"ask":null,"page":"p1"}}"#, false),
        (#"{"t":"voiceChoose","n":2,"key":{"page":"p1"}}"#, false),
        (#"{"t":"speech","e":{"t":"listening"}}"#, true),
        (#"{"t":"speech","e":"listening"}"#, false),
    ])
    func schema(json: String, taken: Bool) throws {
        let message = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect((FakeHost.schemaProblem(message) == nil) == taken)
    }
}
