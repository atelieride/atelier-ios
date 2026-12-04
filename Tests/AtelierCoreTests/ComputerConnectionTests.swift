import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("Computer connection: status, state, reconnects, requests")
struct ComputerConnectionTests {
    static let computer = PairedComputer(
        id: UUID(), name: "Studio", platform: "darwin", roomId: String(repeating: "R", count: 43),
        relay: try! RelayEndpoint(validating: "https://relay.example.org", policy: .release),
        hostKey: Data(repeating: 9, count: 32), pairedAt: Date(timeIntervalSince1970: 1_763_800_000))

    static func connection(_ factory: ScriptedLinkFactory, backoff: Backoff = Backoff(base: 0.02, cap: 0.05),
                           saved: (@MainActor (PairedComputer) -> Void)? = nil) -> ComputerConnection {
        ComputerConnection(record: VaultRecord(computer: computer, deviceKey: Data(repeating: 1, count: 32)),
                           factory: factory, deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"),
                           backoff: backoff, requestTimeout: .seconds(2), onComputerChanged: saved ?? { _ in })
    }

    static let projects = [Project(id: "p1", name: "aurora-web", color: 1, open: true)]
    static let sessions = [
        Session(id: "t1", project: "p1", title: "Refactor", claude: true, state: .waiting, waitingFor: .permission, createdAt: 1),
        Session(id: "t2", project: "p1", title: "zsh", claude: false, state: .idle, createdAt: 2),
    ]

    @Test("connects with the pinned host key and the device channel, then goes online with the state")
    func online() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        #expect(link.request.channel.kind == .device(roomId: Self.computer.roomId))
        #expect(link.request.channel.pinnedHostKey == Self.computer.hostKey)
        #expect(link.request.channel.deviceStaticKey == Data(repeating: 1, count: 32))
        #expect(await eventually { link.started })
        #expect(connection.status == .connecting)

        link.emit(.hostPresence(online: false))
        #expect(await eventually { connection.status == .waitingForComputer })
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        #expect(!connection.hasState)
        link.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: []))
        #expect(await eventually { connection.hasState })
        #expect(connection.projects == Self.projects)
        #expect(connection.sessions == Self.sessions)
        #expect(connection.waitingCount == 1)
    }

    @Test("remembers a renamed computer and when it was last reached")
    func persistsName() async throws {
        let factory = ScriptedLinkFactory()
        var saved: [PairedComputer] = []
        let connection = Self.connection(factory) { saved.append($0) }
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline(name: "Studio Pro")
        #expect(await eventually { connection.status == .online })
        #expect(connection.computer.name == "Studio Pro")
        #expect(saved.last?.name == "Studio Pro")
        #expect(saved.last?.lastConnectedAt != nil)
    }

    @Test("retries after a dropped connection, with backoff")
    func retries() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let first = try #require(await factory.link(1))
        first.comeOnline()
        first.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: []))
        #expect(await eventually { connection.hasState })
        first.emit(.closed(.network("lost")))
        #expect(await eventually { if case .retrying = connection.status { true } else { false } })
        // The last state stays visible while reconnecting.
        #expect(connection.sessions == Self.sessions)
        let second = try #require(await factory.link(2))
        second.comeOnline()
        #expect(await eventually { connection.status == .online })
    }

    @Test("stops for good when the computer removed this device, or its identity changed", arguments: [
        (LinkClosure.relay(code: 4401), ComputerConnection.Problem.removed),
        (LinkClosure.hostKeyMismatch, ComputerConnection.Problem.identityChanged),
    ])
    func stops(closure: LinkClosure, problem: ComputerConnection.Problem) async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.emit(.closed(closure))
        #expect(await eventually { connection.status == .stopped(problem) })
        try await Task.sleep(for: .milliseconds(150))
        #expect(factory.links.count == 1)
    }

    @Test("bye: revoked and disabled stop, quitting retries")
    func bye() async throws {
        for (reason, expected) in [(HostMessage.ByeReason.revoked, ComputerConnection.Status.stopped(.removed)),
                                   (.disabled, .stopped(.remoteAccessOff))] {
            let factory = ScriptedLinkFactory()
            let connection = Self.connection(factory)
            connection.start()
            let link = try #require(await factory.link(1))
            link.comeOnline()
            link.host(.bye(reason))
            link.emit(.closed(.relay(code: 4410)))
            #expect(await eventually { connection.status == expected })
        }
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        link.host(.bye(.quitting))
        link.emit(.closed(.relay(code: 4410)))
        #expect(await factory.link(2) != nil)
    }

    @Test("pausing closes the link without retrying; resuming connects again")
    func pause() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        connection.pause()
        #expect(await eventually { link.closed })
        #expect(await eventually { connection.status == .paused })
        try await Task.sleep(for: .milliseconds(120))
        #expect(factory.links.count == 1)
        connection.resume()
        #expect(await factory.link(2) != nil)
    }

    @Test("create answers with the new session's id")
    func create() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        async let created = connection.create(project: "p1", kind: .claude)
        #expect(await eventually { !link.sent.isEmpty })
        guard case .create(let rid, "p1", .claude, nil, nil)? = link.sent.last else {
            Issue.record("expected create, got \(link.sent)")
            return
        }
        link.host(.created(rid: rid, id: "t9"))
        #expect(try await created == "t9")
    }

    @Test("a failed request throws the host's message; a lost connection fails what's pending")
    func requestFailures() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })

        let refused = Task { try await connection.create(project: "p1", kind: .terminal) }
        #expect(await eventually { !link.sent.isEmpty })
        guard case .create(let rid, _, _, _, _)? = link.sent.last else { Issue.record("no create"); return }
        link.host(.error(rid: rid, code: .busy, message: "Too many sessions"))
        await #expect(throws: RequestError.host(code: .busy, message: "Too many sessions")) { try await refused.value }

        let lost = Task { try await connection.create(project: "p1", kind: .terminal) }
        #expect(await eventually { link.sent.count == 2 })
        link.emit(.closed(.network("gone")))
        await #expect(throws: RequestError.connectionLost) { try await lost.value }
    }

    @Test("an error with rid 0 (a message that had no rid) leaves pending requests alone")
    func ridZero() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        let created = Task { try await connection.create(project: "p1", kind: .claude) }
        #expect(await eventually { !link.sent.isEmpty })
        guard case .create(let rid, _, _, _, _)? = link.sent.last else { Issue.record("no create"); return }
        link.host(.error(rid: 0, code: .invalid, message: "Not attached"))
        link.host(.created(rid: rid, id: "t9"))
        #expect(try await created.value == "t9")
    }

    @Test("requests while offline fail at once")
    func offlineRequest() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        await #expect(throws: RequestError.notConnected) { try await connection.create(project: "p1", kind: .claude) }
    }

    static func online() async throws -> (ComputerConnection, ScriptedLink) {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        return (connection, link)
    }

    @Test("keeps resumables, each project's layout and the accounts' usage")
    func sidebarState() async throws {
        let (connection, link) = try await Self.online()
        let resumable = Resumable(id: "r1", project: "p1", title: "Old", endedAt: 5)
        link.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: [resumable]))
        let layout = Layout(groupByState: false, pins: ["t2"])
        link.host(.layout(project: "p1", layout: layout))
        link.host(.usage(accounts: [Account(id: "a", name: "Personal", isDefault: true)]))
        #expect(await eventually { !connection.accounts.isEmpty })
        #expect(connection.resumables == [resumable])
        #expect(connection.layouts["p1"] == layout)
        #expect(connection.accounts.map(\.id) == ["a"])
        let arrangement = connection.arrangement(for: Self.projects[0])
        #expect(arrangement.groups[0].sections.map(\.kind) == [.sessions, .resume, .terminals])
        #expect(arrangement.groups[0].sections[2].rows.first?.isPinned == true)

        link.host(.layout(project: "p1", layout: nil))
        #expect(await eventually { connection.layouts["p1"] == nil })
        #expect(connection.arrangement(for: Self.projects[0]).groups[0].sections.first?.kind == .needs)
    }

    @Test("a session's account is the one it names, else the default one, and none while the named one isn't listed")
    func sessionAccount() async throws {
        let (connection, link) = try await Self.online()
        #expect(connection.account(nil) == nil)
        link.host(.usage(accounts: [Account(id: "work", name: "Work"),
                                    Account(id: "me", name: "Personal", isDefault: true)]))
        #expect(await eventually { !connection.accounts.isEmpty })
        #expect(connection.account(nil)?.id == "me")
        #expect(connection.account("work")?.id == "work")
        #expect(connection.account("gone") == nil)
    }

    @Test("keeps Atelier's switches from the state and offers New Workspace and New Activity by them")
    func features() async throws {
        let (connection, link) = try await Self.online()
        #expect(connection.features == nil)
        let everywhere = HostFeatures(workspacesEverywhere: true, activities: false)
        link.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: [], features: everywhere))
        #expect(await eventually { connection.features == everywhere })
        #expect(connection.offersWorkspace(in: Self.projects[0]))
        #expect(!connection.offersActivity(in: Self.projects[0]))

        let layout = Layout(workspaces: Layout.Workspaces(active: "w1", activities: true,
                                                          places: [Layout.Place(id: "w1", name: "Main", color: 1)]))
        link.host(.layout(project: "p1", layout: layout))
        link.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: [],
                         features: HostFeatures(workspacesEverywhere: false, activities: true)))
        #expect(await eventually { connection.features?.activities == true })
        #expect(connection.offersWorkspace(in: Self.projects[0]))
        #expect(connection.offersActivity(in: Self.projects[0]))
        #expect(!connection.offersWorkspace(in: Project(id: "p2", name: "notes", color: 2, open: true)),
                "a project without workspaces")

        // An older computer: no switches, the layouts say.
        link.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: []))
        #expect(await eventually { connection.features == nil })
        #expect(connection.offersActivity(in: Self.projects[0]))
    }

    @Test("offers voice only when the computer can do it and has it on, keeps the voice view, and passes on speech")
    func voice() async throws {
        let (connection, link) = try await Self.online()
        #expect(!connection.offersVoice, "nothing said yet")
        link.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: [],
                         features: HostFeatures(voice: true)))
        #expect(await eventually { connection.offersVoice })
        link.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: [],
                         features: HostFeatures(voice: false)))
        #expect(await eventually { !connection.offersVoice }, "voice turned off on the computer")
        link.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: [],
                         features: HostFeatures(activities: true)))
        #expect(await eventually { connection.features?.activities == true })
        #expect(!connection.offersVoice, "a computer that never said voice")

        var heard: [SpeechCommand] = []
        connection.onSpeech = { heard.append($0) }
        let view = VoiceView(phase: .listening, id: "t1", title: "Alfa", device: "iPhone")
        link.host(.voice(view))
        #expect(await eventually { connection.voice == view })
        link.host(.speech(.say(id: "s1", text: "Ciao.", voice: "")))
        #expect(await eventually { heard == [.say(id: "s1", text: "Ciao.", voice: "")] })
        link.host(.voice(nil))
        #expect(await eventually { connection.voice == nil })
    }

    @Test("in the background a connection pauses, unless voice mode holds it open; let go there, it pauses then")
    func heldOpen() async throws {
        let (plain, _) = try await Self.online()
        plain.background()
        #expect(plain.status == .paused)

        let (held, link) = try await Self.online()
        held.heldOpen = true
        held.background()
        try await Task.sleep(for: .milliseconds(100))
        #expect(held.status == .online, "voice mode keeps talking with the locked phone")
        #expect(!link.closed)
        held.heldOpen = false
        #expect(held.status == .paused)
        held.resume()
        held.heldOpen = true
        held.heldOpen = false
        #expect(held.status != .paused, "back in the foreground, letting go changes nothing")
    }

    @Test("notes when each row entered its section, with its own clock")
    func entered() async throws {
        let factory = ScriptedLinkFactory()
        let clock = TestClock(1000)
        let connection = ComputerConnection(
            record: VaultRecord(computer: Self.computer, deviceKey: Data(repeating: 1, count: 32)), factory: factory,
            deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"), now: { clock.now },
            onComputerChanged: { _ in })
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        link.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: []))
        #expect(await eventually { connection.hasState })
        #expect(connection.sectionEntries["t1"] == SectionTracker.Entry(section: .needs, at: 1000))
        clock.now = 5000
        var moved = Self.sessions
        moved[0].state = .running
        moved[0].section = .working
        link.host(.state(projects: Self.projects, sessions: moved, resumables: []))
        #expect(await eventually { connection.sectionEntries["t1"]?.section == .working })
        #expect(connection.sectionEntries["t1"]?.at == 5000)
        #expect(connection.sectionEntries["t2"]?.at == 1000)
    }

    @Test("Allow and Deny repeat the row's wait; a changed request comes back as the host's error")
    func answer() async throws {
        let (connection, link) = try await Self.online()
        let session = Session(id: "t1", project: "p1", title: "Refactor", claude: true, state: .waiting,
                              waitingFor: .permission, createdAt: 1, permission: "Bash npm test", wait: "w-1")
        let allowed = Task { try await connection.answer(session, .allow) }
        #expect(await eventually { !link.sent.isEmpty })
        guard case .answer(let rid, "t1", "w-1", .allow)? = link.sent.last else {
            Issue.record("expected answer, got \(link.sent)")
            return
        }
        link.host(.ok(rid: rid))
        try await allowed.value

        let denied = Task { try await connection.answer(session, .deny) }
        #expect(await eventually { link.sent.count == 2 })
        guard case .answer(let rid2, "t1", "w-1", .deny)? = link.sent.last else { Issue.record("no deny"); return }
        link.host(.error(rid: rid2, code: .busy, message: "The request changed"))
        await #expect(throws: RequestError.host(code: .busy, message: "The request changed")) { try await denied.value }

        // A row that isn't waiting for a permission has nothing to answer.
        var question = session
        question.waitingFor = .question
        await #expect(throws: RequestError.unexpectedReply) { try await connection.answer(question, .allow) }
        #expect(link.sent.count == 2)
    }

    @Test("rename, close, resume and dismiss")
    func rowActions() async throws {
        let (connection, link) = try await Self.online()
        let renamed = Task { try await connection.rename("t1", to: "Docs pass") }
        #expect(await eventually { link.sent.count == 1 })
        guard case .rename(let rid, "t1", "Docs pass")? = link.sent.last else { Issue.record("no rename"); return }
        link.host(.ok(rid: rid))
        try await renamed.value

        let closed = Task { try await connection.close("t1") }
        #expect(await eventually { link.sent.count == 2 })
        guard case .close(let rid2, "t1")? = link.sent.last else { Issue.record("no close"); return }
        link.host(.ok(rid: rid2))
        try await closed.value

        let resumed = Task { try await connection.resume("r1") }
        #expect(await eventually { link.sent.count == 3 })
        guard case .resume(let rid3, "r1")? = link.sent.last else { Issue.record("no resume"); return }
        link.host(.created(rid: rid3, id: "t7"))
        #expect(try await resumed.value == "t7")

        let dismissed = Task { try await connection.dismiss("r2") }
        #expect(await eventually { link.sent.count == 4 })
        guard case .dismiss(let rid4, "r2")? = link.sent.last else { Issue.record("no dismiss"); return }
        link.host(.ok(rid: rid4))
        try await dismissed.value

        let created = Task { try await connection.create(project: "p1", kind: .claude, place: "w2", account: "a-work") }
        #expect(await eventually { link.sent.count == 5 })
        guard case .create(let rid5, "p1", .claude, "w2", "a-work")? = link.sent.last else { Issue.record("no create"); return }
        link.host(.created(rid: rid5, id: "t8"))
        #expect(try await created.value == "t8")
    }

    @Test("a new workspace and activity answer with the new place's id; rename and move answer ok")
    func places() async throws {
        let (connection, link) = try await Self.online()
        let workspace = Task { try await connection.createWorkspace(in: "p1", name: "Backend") }
        #expect(await eventually { link.sent.count == 1 })
        guard case .workspace(let rid, "p1", "Backend")? = link.sent.last else { Issue.record("no workspace"); return }
        link.host(.created(rid: rid, id: "w9"))
        #expect(try await workspace.value == "w9")

        let activity = Task { try await connection.createActivity(in: "p1", workspace: "w9") }
        #expect(await eventually { link.sent.count == 2 })
        guard case .activity(let rid2, "p1", "w9", nil)? = link.sent.last else { Issue.record("no activity"); return }
        link.host(.created(rid: rid2, id: "a3"))
        #expect(try await activity.value == "a3")

        let renamed = Task { try await connection.renamePlace("a3", in: "p1", to: "Hotfix") }
        #expect(await eventually { link.sent.count == 3 })
        guard case .renamePlace(let rid3, "p1", "a3", "Hotfix")? = link.sent.last else { Issue.record("no rename"); return }
        link.host(.ok(rid: rid3))
        try await renamed.value

        let moved = Task { try await connection.move("t2", to: "a3") }
        #expect(await eventually { link.sent.count == 4 })
        guard case .move(let rid4, "t2", "a3")? = link.sent.last else { Issue.record("no move"); return }
        link.host(.error(rid: rid4, code: .notFound, message: "No such workspace or activity."))
        await #expect(throws: RequestError.host(code: .notFound, message: "No such workspace or activity.")) {
            try await moved.value
        }

        // A new place answered with a bare ok is a reply this app can't use.
        let odd = Task { try await connection.createWorkspace(in: "p1") }
        #expect(await eventually { link.sent.count == 5 })
        guard case .workspace(let rid5, "p1", nil)? = link.sent.last else { Issue.record("no workspace"); return }
        link.host(.ok(rid: rid5))
        await #expect(throws: RequestError.unexpectedReply) { try await odd.value }
    }

    @Test("closing a place, opening and closing a window answer ok; an older computer's refusal says to update it")
    func windows() async throws {
        let (connection, link) = try await Self.online()
        let place = Task { try await connection.closePlace("w2", in: "p1", sessions: .stop) }
        #expect(await eventually { link.sent.count == 1 })
        guard case .closePlace(let rid, "p1", "w2", .stop)? = link.sent.last else { Issue.record("no closePlace"); return }
        link.host(.ok(rid: rid))
        try await place.value

        let opened = Task { try await connection.openWindow("p2") }
        #expect(await eventually { link.sent.count == 2 })
        guard case .openWindow(let rid2, "p2")? = link.sent.last else { Issue.record("no openWindow"); return }
        link.host(.ok(rid: rid2))
        try await opened.value

        let closed = Task { try await connection.closeWindow("p1", sessions: .keep) }
        #expect(await eventually { link.sent.count == 3 })
        guard case .closeWindow(let rid3, "p1", .keep)? = link.sent.last else { Issue.record("no closeWindow"); return }
        link.host(.error(rid: rid3, code: .invalid, message: "This message is not one Atelier understands."))
        await #expect(throws: RequestError.host(code: .invalid, message: "This message is not one Atelier understands.")) {
            try await closed.value
        }
        #expect(RequestError.host(code: .invalid, message: "This message is not one Atelier understands.").needsNewerHost)
        #expect(!RequestError.host(code: .invalid, message: "It has unsaved files.").needsNewerHost)
    }

    @Test("each state says the online period it came in: a new one once the computer is back, on the same link or not")
    func statePeriods() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let first = try #require(await factory.link(1))
        #expect(connection.statePeriod == nil)
        first.comeOnline()
        first.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: []))
        #expect(await eventually { connection.statePeriod != nil })
        let firstPeriod = try #require(connection.statePeriod)
        // States that follow, online all along, are of the same period.
        first.host(.state(projects: Self.projects, sessions: [Self.sessions[1]], resumables: []))
        #expect(await eventually { connection.sessions.count == 1 })
        #expect(connection.statePeriod == firstPeriod)

        // The computer leaves the relay and comes back on the same link: its next state starts a new period, which
        // the welcome alone doesn't.
        first.emit(.hostPresence(online: false))
        #expect(await eventually { connection.status == .waitingForComputer })
        first.comeOnline()
        #expect(await eventually { connection.status == .online })
        #expect(connection.statePeriod == firstPeriod)
        first.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: []))
        #expect(await eventually { connection.statePeriod != firstPeriod })
        let secondPeriod = try #require(connection.statePeriod)

        // A new link (a reconnect, back from the background): a new period again.
        first.emit(.closed(.network("lost")))
        let second = try #require(await factory.link(2))
        second.comeOnline()
        second.host(.state(projects: Self.projects, sessions: Self.sessions, resumables: []))
        #expect(await eventually { connection.statePeriod != secondPeriod })
        #expect(connection.statePeriod != firstPeriod)
    }

    @Test("every time the computer comes online, the app hears of it (to register for push)")
    func onOnline() async throws {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        var count = 0
        connection.onOnline = { _ in count += 1 }
        connection.start()
        let first = try #require(await factory.link(1))
        first.comeOnline()
        #expect(await eventually { count == 1 })
        first.emit(.closed(.network("lost")))
        let second = try #require(await factory.link(2))
        second.comeOnline()
        #expect(await eventually { count == 2 })

        let registered = Task {
            try await connection.registerPush(PushRegistration(token: "ab", environment: .sandbox, key: "k"))
        }
        #expect(await eventually { !second.sent.isEmpty })
        guard case .push(let rid, let registration?)? = second.sent.last else { Issue.record("no push"); return }
        #expect(registration.token == "ab")
        second.host(.ok(rid: rid))
        try await registered.value
    }
}

/// A clock a test moves by hand (milliseconds since 1970).
@MainActor
final class TestClock {
    var now: Double

    init(_ now: Double) {
        self.now = now
    }
}

@MainActor
@Suite("Terminal streams: attach, output, size ownership (protocol §6.2, §6.3)")
struct TerminalStreamTests {
    static func online() async throws -> (ComputerConnection, ScriptedLink, ScriptedLinkFactory) {
        let factory = ScriptedLinkFactory()
        let connection = ComputerConnectionTests.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        return (connection, link, factory)
    }

    final class Sink {
        var events: [TerminalEvent] = []
    }

    @Test("attaches once the view knows its size, then shows the snapshot and the output")
    func attach() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        #expect(link.sent.isEmpty)
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, "t1", 50, 30, _)? = link.sent.first else {
            Issue.record("expected attach, got \(link.sent)")
            return
        }
        #expect(stream.phase == .attaching)
        link.host(.snapshot(id: "t1", cols: 50, rows: 30, data: "hello"))
        link.host(.output(id: "t1", data: " world"))
        link.host(.output(id: "t2", data: "not mine"))
        link.host(.ok(rid: rid))
        #expect(await eventually { stream.phase == .live })
        #expect(sink.events == [.reset(TerminalSize(cols: 50, rows: 30), "hello"), .output(" world")])
        #expect(stream.ownsSize)
    }

    @Test("output that arrives before the view is ready is kept for it")
    func buffers() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        stream.setViewSize(TerminalSize(cols: 40, rows: 20))
        #expect(await eventually { !link.sent.isEmpty })
        link.host(.snapshot(id: "t1", cols: 40, rows: 20, data: "a"))
        link.host(.output(id: "t1", data: "b"))
        #expect(await eventually { stream.pendingEventCount == 2 })
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        #expect(sink.events == [.reset(TerminalSize(cols: 40, rows: 20), "a"), .output("b")])
    }

    @Test("another view taking the size shows it scaled; typing or Fit to iPhone takes it back")
    func sizeOwnership() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        link.host(.size(id: "t1", cols: 120, rows: 40))
        #expect(await eventually { !stream.ownsSize })
        #expect(stream.hostSize == TerminalSize(cols: 120, rows: 40))
        #expect(sink.events.last == .resize(TerminalSize(cols: 120, rows: 40), owned: false))

        // The view resizing while it doesn't own the size sends nothing.
        stream.setViewSize(TerminalSize(cols: 50, rows: 20))
        try await Task.sleep(for: .milliseconds(30))
        #expect(link.sent.count == 1)

        // Typing takes the size back (§6.3). The host would restore the last size it was told, so the device first
        // says its current one.
        stream.send("x")
        #expect(await eventually { link.sent.count == 3 })
        #expect(Array(link.sent.suffix(2)) == [.resize(id: "t1", cols: 50, rows: 20), .input(id: "t1", data: "x")])
        #expect(stream.ownsSize)
        #expect(sink.events.last == .resize(TerminalSize(cols: 50, rows: 20), owned: true))

        link.host(.size(id: "t1", cols: 100, rows: 30))
        #expect(await eventually { !stream.ownsSize })
        stream.takeSize()
        #expect(await eventually { link.sent.last == .resize(id: "t1", cols: 50, rows: 20) })
        #expect(stream.ownsSize)
        #expect(sink.events.last == .resize(TerminalSize(cols: 50, rows: 20), owned: true))
    }

    @Test("a snapshot that comes on its own (the terminal daemon reconnected) redraws the screen")
    func unsolicitedSnapshot() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, _, _, _, _)? = link.sent.first else { Issue.record("no attach"); return }
        // The Mac's order: snapshot, ok, then output.
        link.host(.snapshot(id: "t1", cols: 50, rows: 30, data: "one"))
        link.host(.ok(rid: rid))
        link.host(.output(id: "t1", data: "+"))
        link.host(.snapshot(id: "t1", cols: 50, rows: 30, data: "two"))
        #expect(await eventually { sink.events.count == 3 })
        #expect(sink.events == [.reset(TerminalSize(cols: 50, rows: 30), "one"), .output("+"),
                                .reset(TerminalSize(cols: 50, rows: 30), "two")])
        #expect(stream.phase == .live)
    }

    @Test("resizing the view while owning the size tells the host")
    func resize() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        stream.setViewSize(TerminalSize(cols: 50, rows: 18))
        #expect(await eventually { link.sent.last == .resize(id: "t1", cols: 50, rows: 18) })
        stream.setViewSize(TerminalSize(cols: 50, rows: 18))
        try await Task.sleep(for: .milliseconds(30))
        #expect(link.sent.count == 2)
    }

    @Test("closing detaches; exit ends the stream")
    func detachAndExit() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("t1")
        let sink = Sink()
        stream.sink = { sink.events.append($0) }
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        link.host(.exit(id: "t1"))
        #expect(await eventually { stream.phase == .ended })
        #expect(sink.events.last == .ended)
        connection.closeTerminal(stream)
        #expect(await eventually { link.sent.last == .detach(id: "t1") })
    }

    @Test("a session the host doesn't know fails the attach")
    func notFound() async throws {
        let (connection, link, _) = try await Self.online()
        let stream = connection.openTerminal("gone")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !link.sent.isEmpty })
        guard case .attach(let rid, _, _, _, _)? = link.sent.first else { Issue.record("no attach"); return }
        link.host(.error(rid: rid, code: .notFound, message: "No such terminal"))
        #expect(await eventually { stream.phase == .failed("No such terminal") })
    }

    @Test("after a reconnect the open terminal attaches again and gets a fresh snapshot")
    func reattach() async throws {
        let (connection, first, factory) = try await Self.online()
        let stream = connection.openTerminal("t1")
        stream.setViewSize(TerminalSize(cols: 50, rows: 30))
        #expect(await eventually { !first.sent.isEmpty })
        first.emit(.closed(.network("lost")))
        #expect(await eventually { stream.phase == .waiting })
        let second = try #require(await factory.link(2))
        second.comeOnline()
        #expect(await eventually { second.sent.first.map { if case .attach(_, "t1", 50, 30, _) = $0 { true } else { false } } ?? false })
    }
}

@MainActor
@Suite("One terminal, several screens: holders and the view that draws it")
struct TerminalHoldersTests {
    static let size = TerminalSize(cols: 50, rows: 30)

    final class Owner {}

    static func attaches(_ link: ScriptedLink) -> [DeviceMessage] {
        link.sent.filter { if case .attach = $0 { true } else { false } }
    }

    static func detaches(_ link: ScriptedLink) -> Int {
        link.sent.filter { $0 == .detach(id: "t1") }.count
    }

    /// A live terminal: attached, its snapshot and `ok` in.
    static func live(_ stream: TerminalStream, on link: ScriptedLink, data: String = "one") async throws {
        stream.setViewSize(size)
        #expect(await eventually { !attaches(link).isEmpty })
        guard case .attach(let rid, "t1", _, _, _)? = attaches(link).last else {
            Issue.record("no attach: \(link.sent)")
            return
        }
        link.host(.snapshot(id: "t1", cols: 50, rows: 30, data: data))
        link.host(.ok(rid: rid))
        #expect(await eventually { stream.phase == .live })
    }

    @Test("two screens hold one terminal: the first to close leaves it attached and live, the last detaches it")
    func twoHolders() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let stream = connection.openTerminal("t1")
        #expect(connection.openTerminal("t1") === stream)
        let sink = TerminalStreamTests.Sink()
        stream.sink = { sink.events.append($0) }
        try await Self.live(stream, on: link)

        connection.closeTerminal(stream)
        try await Task.sleep(for: .milliseconds(30))
        #expect(Self.detaches(link) == 0)
        #expect(stream.phase == .live)
        link.host(.output(id: "t1", data: "still"))
        #expect(await eventually { sink.events.last == .output("still") })

        connection.closeTerminal(stream)
        #expect(await eventually { Self.detaches(link) == 1 })
        // A close past the last holder changes nothing.
        connection.closeTerminal(stream)
        try await Task.sleep(for: .milliseconds(30))
        #expect(Self.detaches(link) == 1)
    }

    @Test("opened again after the last holder closed it, the terminal is a new stream and attaches again")
    func reopenAfterTheLastClose() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let first = connection.openTerminal("t1")
        try await Self.live(first, on: link)
        connection.closeTerminal(first)
        #expect(await eventually { Self.detaches(link) == 1 })

        let second = connection.openTerminal("t1")
        #expect(second !== first)
        second.setViewSize(Self.size)
        #expect(await eventually { Self.attaches(link).count == 2 })
    }

    @Test("with two holders the fit rule holds: the newest asks fitted, it stays fitted once one holder goes")
    func fitAcrossHolders() async throws {
        let (connection, link, _) = try await TerminalFitTests.online(follows: true)
        let plain = connection.openTerminal("t1")
        try await Self.live(plain, on: link)
        // A second holder asks fitted while a plain one holds it (two of the session's screens, one coming as the
        // other goes): attached again, fitted.
        #expect(connection.openTerminal("t1", fit: true) === plain)
        #expect(await eventually { Self.attaches(link).count == 2 })
        guard case .attach(_, "t1", _, _, true)? = Self.attaches(link).last else {
            Issue.record("expected a fitted attach, got \(Self.attaches(link))")
            return
        }
        connection.closeTerminal(plain)
        try await Task.sleep(for: .milliseconds(30))
        #expect(Self.attaches(link).count == 2)
        #expect(Self.detaches(link) == 1)
        #expect(plain.fit)
        connection.closeTerminal(plain)
        #expect(await eventually { Self.detaches(link) == 2 })
    }

    @Test("a second view takes the terminal over with a fresh screen; when it goes, the first gets it back with one")
    func aViewTakesOverAndHandsBack() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let stream = connection.openTerminal("t1")
        let (first, second) = (Owner(), Owner())
        let (seenFirst, seenSecond) = (TerminalStreamTests.Sink(), TerminalStreamTests.Sink())
        stream.show(in: first) { seenFirst.events.append($0) }
        try await Self.live(stream, on: link)
        #expect(seenFirst.events == [.reset(Self.size, "one")])

        // The second view has drawn nothing: the computer is asked for the screen again (detach, attach).
        stream.show(in: second) { seenSecond.events.append($0) }
        #expect(await eventually { Self.attaches(link).count == 2 })
        #expect(Self.detaches(link) == 1)
        try await Self.live(stream, on: link, data: "two")
        link.host(.output(id: "t1", data: "+"))
        #expect(await eventually { seenSecond.events == [.reset(Self.size, "two"), .output("+")] })
        #expect(seenFirst.events == [.reset(Self.size, "one")])

        // The second goes: the first draws again, from a fresh screen.
        stream.stopShowing(in: second)
        #expect(await eventually { Self.attaches(link).count == 3 })
        try await Self.live(stream, on: link, data: "three")
        #expect(await eventually { seenFirst.events.last == .reset(Self.size, "three") })
        #expect(seenSecond.events.count == 2)
    }

    @Test("an older view going changes nothing for the newest")
    func anOlderViewGoes() async throws {
        let (connection, link, _) = try await TerminalStreamTests.online()
        let stream = connection.openTerminal("t1")
        let (first, second) = (Owner(), Owner())
        let seen = TerminalStreamTests.Sink()
        stream.show(in: first) { _ in }
        try await Self.live(stream, on: link)
        stream.show(in: second) { seen.events.append($0) }
        #expect(await eventually { Self.attaches(link).count == 2 })
        try await Self.live(stream, on: link, data: "two")

        stream.stopShowing(in: first)
        link.host(.output(id: "t1", data: "+"))
        #expect(await eventually { seen.events.last == .output("+") })
        try await Task.sleep(for: .milliseconds(30))
        #expect(Self.attaches(link).count == 2)
    }

    @Test("a session the computer hasn't listed yet attaches fitted when asked, on a computer that follows")
    func notListedYetFits() async throws {
        let (connection, link, _) = try await TerminalFitTests.online(follows: true)
        let stream = connection.openTerminal("t9", fit: true)
        stream.setViewSize(Self.size)
        #expect(await eventually { !Self.attaches(link).isEmpty })
        guard case .attach(_, "t9", 50, 30, true)? = Self.attaches(link).first else {
            Issue.record("expected a fitted attach, got \(Self.attaches(link))")
            return
        }
    }
}
