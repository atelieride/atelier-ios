import Foundation
import Testing
@testable import AtelierCore

/// The phone's side of voice mode against a scripted computer: taking the voice, the commands to the engine and its
/// events back, a dropped connection and the resume, and every way it ends.
@MainActor
@Suite("Voice session: the phone as ears and mouth")
struct VoiceSessionTests {
    /// The engine as the session sees it: what it was told, and events the test makes it report.
    final class Engine: SpeechEngine {
        var onEvent: ((SpeechEvent) -> Void)?
        var handled: [SpeechCommand] = []
        var suspended = 0
        var shutDowns = 0

        func handle(_ command: SpeechCommand) { handled.append(command) }
        func suspend() { suspended += 1 }
        func shutDown() { shutDowns += 1 }
        func report(_ event: SpeechEvent) { onEvent?(event) }
    }

    static func online() async throws -> (ComputerConnection, ScriptedLink, ScriptedLinkFactory) {
        let factory = ScriptedLinkFactory()
        let connection = ComputerConnectionTests.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        return (connection, link, factory)
    }

    /// The rid of the last `voiceStart` the link carried, once there is one with that `resume`.
    static func voiceStart(on link: ScriptedLink, resume: Bool = false) async -> Int? {
        var rid: Int?
        _ = await eventually {
            rid = link.sent.compactMap { if case .voiceStart(let r, "t1", resume) = $0 { r } else { nil } }.last
            return rid != nil
        }
        return rid
    }

    static func speech(_ link: ScriptedLink) -> [SpeechEvent] {
        link.sent.compactMap { if case .speech(let e) = $0 { e } else { nil } }
    }

    /// A session that has the voice: started, prepared, answered `ok`. `pausedFor`: how long it waits for the
    /// connection.
    static func live(pausedFor: Duration = .seconds(30))
        async throws -> (VoiceSession, Engine, ComputerConnection, ScriptedLink, ScriptedLinkFactory) {
        let (connection, link, factory) = try await online()
        let engine = Engine()
        let session = VoiceSession(connection: connection, id: "t1", engine: engine, pausedFor: pausedFor)
        Task { await session.start() }
        let rid = try #require(await voiceStart(on: link))
        link.host(.voice(VoiceView(phase: .starting, id: "t1", title: "Alfa", device: "iPhone")))
        link.host(.ok(rid: rid))
        #expect(await eventually { session.phase == .live })
        return (session, engine, connection, link, factory)
    }

    @Test("takes the voice: the computer's commands reach the engine and its events go back, then ok makes it live")
    func takes() async throws {
        let (connection, link, _) = try await Self.online()
        let engine = Engine()
        let session = VoiceSession(connection: connection, id: "t1", engine: engine)
        #expect(session.phase == .starting)
        Task { await session.start() }
        let rid = try #require(await Self.voiceStart(on: link))
        link.host(.speech(.prepare(locale: "it-IT", words: ["Claude"])))
        link.host(.speech(.start(voiceProcessing: true, eou: EndOfUtterance(min: 500, max: 800))))
        #expect(await eventually { engine.handled.count == 2 })
        #expect(engine.handled == [.prepare(locale: "it-IT", words: ["Claude"]),
                                   .start(voiceProcessing: true, eou: EndOfUtterance(min: 500, max: 800))])
        engine.report(.ready(locale: "it-IT"))
        engine.report(.listening)
        #expect(await eventually { Self.speech(link) == [.ready(locale: "it-IT"), .listening] })
        #expect(session.phase == .starting)
        link.host(.ok(rid: rid))
        #expect(await eventually { session.phase == .live })
        #expect(session.notice == nil)
    }

    @Test("volatile words go up at most 5 a second, the latest each time; an utterance drops the words still waiting")
    func volatileWords() async throws {
        let (session, engine, _, link, _) = try await Self.live()
        _ = session
        engine.report(.speechStart)
        engine.report(.volatile(text: "con"))
        engine.report(.volatile(text: "contr"))
        engine.report(.volatile(text: "controlla"))
        #expect(await eventually { Self.speech(link).count == 3 })
        #expect(Self.speech(link) == [.speechStart, .volatile(text: "con"), .volatile(text: "controlla")])
        engine.report(.volatile(text: "controlla i"))
        engine.report(.volatile(text: "controlla i costi"))
        engine.report(.utterance(text: "Controlla i costi.", speechEnd: 1000, finalizeMs: 20))
        try await Task.sleep(for: .milliseconds(400))
        let sent = Self.speech(link)
        #expect(sent.last == .utterance(text: "Controlla i costi.", speechEnd: 1000, finalizeMs: 20))
        #expect(!sent.contains(.volatile(text: "controlla i costi")), "superseded by the utterance")
    }

    @Test("the words this phone hears are there at once, every one, before they go up; a new sentence starts empty")
    func heardHere() async throws {
        let (session, engine, _, _, _) = try await Self.live()
        engine.report(.speechStart)
        engine.report(.volatile(text: "con"))
        engine.report(.volatile(text: "contr"))
        #expect(session.heard == "contr")
        engine.report(.utterance(text: "Controlla.", speechEnd: 1000, finalizeMs: 20))
        #expect(session.heard == "Controlla.")
        engine.report(.speechStart)
        #expect(session.heard == "")
    }

    @Test("from the start to its end the voice holds its connection open, so it goes on with the app in the background")
    func holdsTheConnection() async throws {
        let (connection, link, _) = try await Self.online()
        let session = VoiceSession(connection: connection, id: "t1", engine: Engine())
        #expect(!connection.heldOpen)
        Task { await session.start() }
        let rid = try #require(await Self.voiceStart(on: link))
        #expect(connection.heldOpen)
        link.host(.ok(rid: rid))
        #expect(await eventually { session.phase == .live })
        link.emit(.closed(.network("lost")))
        #expect(await eventually { session.phase == .paused })
        #expect(connection.heldOpen, "paused, it still waits for the computer")
        session.end()
        #expect(!connection.heldOpen)
    }

    @Test("a refused start ends it, saying why in words", arguments: [
        ("setup", "Finish setting up voice on your computer, in Settings › Voice."),
        ("not-claude", "Voice mode works with Claude sessions only."),
        ("unsupported", "Voice mode isn't available on this computer."),
    ])
    func refused(reason: String, notice: String) async throws {
        let (connection, link, _) = try await Self.online()
        let engine = Engine()
        let session = VoiceSession(connection: connection, id: "t1", engine: engine)
        Task { await session.start() }
        let rid = try #require(await Self.voiceStart(on: link))
        link.host(.error(rid: rid, code: .invalid, message: reason))
        #expect(await eventually { session.phase == .ended })
        #expect(session.notice == notice)
        #expect(engine.shutDowns == 1)
    }

    @Test("a stop from the computer ends it here: the voice moved or ended there")
    func stoppedByComputer() async throws {
        let (session, engine, _, link, _) = try await Self.live()
        link.host(.speech(.stop))
        #expect(await eventually { session.phase == .ended })
        #expect(engine.handled.last == .stop)
        #expect(engine.shutDowns == 1)
        link.host(.speech(.say(id: "s1", text: "Ciao.", voice: "")))
        try await Task.sleep(for: .milliseconds(100))
        #expect(engine.handled.last == .stop, "nothing reaches the engine once it ended")
    }

    @Test("the voice view going off ends it: none, or one whose phase is off as the computer sends it", arguments: [
        nil,
        VoiceView(phase: .off, id: nil, title: "Alfa", state: .ended),
    ])
    func viewOff(view: VoiceView?) async throws {
        let (session, engine, _, link, _) = try await Self.live()
        link.host(.voice(view))
        #expect(await eventually { session.phase == .ended })
        #expect(engine.shutDowns == 1)
    }

    @Test("End stops the voice on the computer and closes the engine")
    func end() async throws {
        let (session, engine, _, link, _) = try await Self.live()
        session.end()
        #expect(session.phase == .ended)
        #expect(session.notice == nil)
        #expect(await eventually { link.sent.contains(.voiceStop) })
        #expect(engine.shutDowns == 1)
        engine.report(.played(id: "r1"))
        try await Task.sleep(for: .milliseconds(100))
        #expect(!Self.speech(link).contains(.played(id: "r1")), "nothing goes up once it ended")
    }

    @Test("the controls go to the computer while live: mute, hold to talk, hush, a dialog's option")
    func controls() async throws {
        let (session, _, _, link, _) = try await Self.live()
        session.setMuted(true)
        session.hold(true)
        session.hush()
        let key = VoiceDialogKey(ask: "w7", page: "Ab3-x_9Z")
        session.choose(2, key: key)
        #expect(await eventually {
            link.sent.suffix(4) == [.voiceMute(true), .voiceHold(true), .voiceHush, .voiceChoose(n: 2, key: key)]
        })
    }

    @Test("a dropped connection pauses it: the engine suspends; back online, it resumes the same voice")
    func resumes() async throws {
        let (session, engine, connection, link, factory) = try await Self.live()
        link.emit(.closed(.network("lost")))
        #expect(await eventually { session.phase == .paused })
        #expect(engine.suspended == 1)
        let second = try #require(await factory.link(2))
        second.comeOnline()
        #expect(await eventually { connection.status == .online })
        #expect(connection.voice == nil, "a new channel's view comes from the computer, not the last one")
        let rid = try #require(await Self.voiceStart(on: second, resume: true))
        second.host(.speech(.prepare(locale: "it-IT", words: [])))
        #expect(await eventually { engine.handled.last == .prepare(locale: "it-IT", words: []) })
        second.host(.ok(rid: rid))
        #expect(await eventually { session.phase == .live })
        engine.report(.listening)
        #expect(await eventually { Self.speech(second) == [.listening] })
    }

    @Test("a resume the computer answers gone ends it with the computer's notice")
    func gone() async throws {
        let (session, engine, _, link, factory) = try await Self.live()
        link.emit(.closed(.network("lost")))
        #expect(await eventually { session.phase == .paused })
        let second = try #require(await factory.link(2))
        second.comeOnline()
        let rid = try #require(await Self.voiceStart(on: second, resume: true))
        second.host(.voice(VoiceView(phase: .off, id: nil, title: "Alfa", state: .ended,
                                     error: "Voice mode ended: lost the connection to “iPhone”.")))
        second.host(.error(rid: rid, code: .invalid, message: "gone"))
        #expect(await eventually { session.phase == .ended })
        #expect(session.notice == "Voice mode ended: lost the connection to “iPhone”.")
        #expect(engine.shutDowns == 1)
    }

    @Test("a resume answered gone with no notice says where the voice is, from the view the new channel got", arguments: [
        (nil, "Voice mode ended while you were away."),
        (VoiceView(phase: .listening, id: "t1", title: "Alfa", device: "iPad"), "Voice moved to “iPad”."),
        (VoiceView(phase: .speaking, id: "t2", title: "Beta"), "Voice moved to your computer."),
    ])
    func goneWithoutNotice(view: VoiceView?, notice: String) async throws {
        let (session, _, _, link, factory) = try await Self.live()
        link.emit(.closed(.network("lost")))
        #expect(await eventually { session.phase == .paused })
        let second = try #require(await factory.link(2))
        second.comeOnline()
        let rid = try #require(await Self.voiceStart(on: second, resume: true))
        if let view { second.host(.voice(view)) }
        second.host(.error(rid: rid, code: .invalid, message: "gone"))
        #expect(await eventually { session.phase == .ended })
        #expect(session.notice == notice)
    }

    @Test("a stop the last voice left on the channel, before the computer prepares this one, does not end it")
    func staleStop() async throws {
        let (connection, link, _) = try await Self.online()
        let engine = Engine()
        let session = VoiceSession(connection: connection, id: "t1", engine: engine)
        Task { await session.start() }
        let rid = try #require(await Self.voiceStart(on: link))
        link.host(.speech(.stop))
        try await Task.sleep(for: .milliseconds(100))
        #expect(session.phase == .starting)
        #expect(engine.handled.isEmpty, "an old voice's stop is nothing to this one's engine")
        link.host(.speech(.prepare(locale: "it-IT", words: [])))
        link.host(.ok(rid: rid))
        #expect(await eventually { session.phase == .live })
        #expect(engine.handled == [.prepare(locale: "it-IT", words: [])])
        #expect(engine.shutDowns == 0)
    }

    @Test("a stop once the computer prepared this voice ends it, even before it is live")
    func stopWhileStarting() async throws {
        let (connection, link, _) = try await Self.online()
        let engine = Engine()
        let session = VoiceSession(connection: connection, id: "t1", engine: engine)
        Task { await session.start() }
        _ = try #require(await Self.voiceStart(on: link))
        link.host(.speech(.prepare(locale: "it-IT", words: [])))
        link.host(.speech(.stop))
        #expect(await eventually { session.phase == .ended })
        #expect(engine.shutDowns == 1)
    }

    @Test("the computer pausing the voice while the connection stays up: it asks for the voice again on that channel")
    func pausedByComputer() async throws {
        let (session, engine, _, link, _) = try await Self.live()
        link.host(.voice(VoiceView(phase: .listening, id: "t1", title: "Alfa", device: "iPhone", paused: true)))
        let rid = try #require(await Self.voiceStart(on: link, resume: true))
        #expect(session.phase == .paused)
        #expect(engine.suspended == 1)
        link.host(.speech(.prepare(locale: "it-IT", words: [])))
        #expect(await eventually { engine.handled.last == .prepare(locale: "it-IT", words: []) })
        link.host(.voice(VoiceView(phase: .listening, id: "t1", title: "Alfa", device: "iPhone")))
        link.host(.ok(rid: rid))
        #expect(await eventually { session.phase == .live })
    }

    @Test("another computer shown while the voice is on leaves the voice's connection up; it pauses once the voice ends")
    func otherComputer() async throws {
        // Paired before the voice's computer, which, paired last, is the one shown first.
        let other = PairedComputer(
            id: UUID(), name: "Laptop", platform: "darwin", roomId: String(repeating: "S", count: 43),
            relay: try RelayEndpoint(validating: "https://relay.example.org", policy: .release),
            hostKey: Data(repeating: 8, count: 32), pairedAt: Date(timeIntervalSince1970: 1_763_700_000))
        let factory = ScriptedLinkFactory()
        let model = AppModelPushTests.model(factory, keys: InMemoryPushKeyStore(),
                                            computers: [other, ComputerConnectionTests.computer])
        #expect(model.selectedComputerID == ComputerConnectionTests.computer.id)
        model.startSelected()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        let connection = try #require(model.selectedConnection)
        #expect(await eventually { connection.status == .online })
        let session = VoiceSession(connection: connection, id: "t1", engine: Engine())
        Task { await session.start() }
        let rid = try #require(await Self.voiceStart(on: link))
        link.host(.ok(rid: rid))
        #expect(await eventually { session.phase == .live })
        // A notification or a widget for the other computer, with the voice on.
        model.select(other.id)
        try await Task.sleep(for: .milliseconds(100))
        #expect(connection.status == .online, "the voice still needs its computer")
        #expect(session.phase == .live)
        session.end()
        #expect(await eventually { connection.status == .paused })
    }

    @Test("while it starts, the view of another voice is not shown as this one's")
    func startingShowsItsOwnView() async throws {
        let (connection, link, _) = try await Self.online()
        link.host(.voice(VoiceView(phase: .speaking, id: "t9", title: "Beta", claude: "Altro.")))
        #expect(await eventually { connection.voice?.id == "t9" })
        let session = VoiceSession(connection: connection, id: "t1", engine: Engine())
        Task { await session.start() }
        let rid = try #require(await Self.voiceStart(on: link))
        #expect(session.view == nil)
        link.host(.voice(VoiceView(phase: .starting, id: "t1", title: "Alfa", device: "iPhone")))
        #expect(await eventually { session.view?.id == "t1" })
        link.host(.ok(rid: rid))
        #expect(await eventually { session.phase == .live })
        #expect(session.view?.title == "Alfa")
    }

    @Test("a connection that won't come back ends it at once, saying why", arguments: [
        (HostMessage.ByeReason.revoked, "Voice mode ended: this phone is no longer paired with your computer."),
        (.disabled, "Voice mode ended: remote access is off on your computer."),
    ])
    func endsForGood(reason: HostMessage.ByeReason, notice: String) async throws {
        let (session, engine, _, link, _) = try await Self.live()
        link.host(.bye(reason))
        link.emit(.closed(.relay(code: 4410)))
        #expect(await eventually { session.phase == .ended })
        #expect(session.notice == notice)
        #expect(engine.shutDowns == 1)
    }

    @Test("away longer than the computer waits, it ends on its own")
    func awayTooLong() async throws {
        let (session, engine, _, link, _) = try await Self.live(pausedFor: .seconds(1))
        link.emit(.closed(.network("lost")))
        #expect(await eventually { session.phase == .paused })
        #expect(await eventually(timeout: .seconds(5)) { session.phase == .ended })
        #expect(session.notice == "Voice mode ended: lost the connection to your computer.")
        #expect(engine.shutDowns == 1)
    }
}
