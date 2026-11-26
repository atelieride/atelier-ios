import Foundation
import notify
import Testing
@testable import AtelierCore

@MainActor
@Suite("The in-app fake host, through the real stores")
struct FakeHostTests {
    static func options() -> FakeHost.Options {
        var options = FakeHost.Options()
        options.latency = .milliseconds(5)
        options.approvalDelay = .milliseconds(20)
        options.windowTakesSize = false
        return options
    }

    static func model(host: FakeHost, vault: InMemoryVault = InMemoryVault(),
                      defaults: UserDefaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!) -> AppModel {
        AppModel(environment: AppEnvironment(
            vault: vault, linkFactory: FakeHostLinkFactory(host: host),
            deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"), defaults: defaults,
            relayPolicy: .debug, backoff: Backoff(base: 0.02, cap: 0.05)))
    }

    static func pair(_ model: AppModel, code: String) -> PairingFlow {
        model.beginPairing(PairingRequest(code: PairingCode(code)!,
                                          relay: try! RelayEndpoint(validating: "http://localhost:8787", policy: .debug)))
    }

    @Test("pairing by code stores the computer, selects it and keeps the channel")
    func pairs() async throws {
        let host = FakeHost(options: Self.options())
        let vault = InMemoryVault()
        let model = Self.model(host: host, vault: vault)
        #expect(model.computers.isEmpty)
        let flow = Self.pair(model, code: "7K4Q9MXD2HTR")
        #expect(await eventually { if case .paired = flow.phase { true } else { false } })
        #expect(model.computers.map(\.name) == ["Studio Mac"])
        #expect(try vault.load().first?.computer.roomId == FakeHost.roomId)
        let connection = try #require(model.selectedConnection)
        #expect(connection.status == .online)
        #expect(await eventually { connection.hasState })
        #expect(connection.sessions.count == 13)
        #expect(connection.waitingCount == 3)
    }

    @Test("pairing codes steer the fake outcome", arguments: [
        ("DENY00000000", PairingFlow.Failure.declined),
        ("EXPD00000000", .expired),
        ("000000000000", .codeNotFound),
    ])
    func outcomes(code: String, failure: PairingFlow.Failure) async throws {
        let model = Self.model(host: FakeHost(options: Self.options()))
        let flow = Self.pair(model, code: code)
        #expect(await eventually { flow.phase == .failed(failure) })
        #expect(model.computers.isEmpty)
    }

    @Test("a computer that never comes online keeps the pairing waiting")
    func waiting() async throws {
        let model = Self.model(host: FakeHost(options: Self.options()))
        let flow = Self.pair(model, code: "PEND00000000")
        #expect(await eventually { flow.phase == .waitingForComputer })
        model.endPairing()
        #expect(flow.phase == .cancelled)
    }

    @Test("attach shows the screen, typing echoes, resize redraws")
    func terminal() async throws {
        let host = FakeHost(options: Self.options())
        let model = Self.model(host: host)
        let flow = Self.pair(model, code: "7K4Q9MXD2HTR")
        #expect(await eventually { if case .paired = flow.phase { true } else { false } })
        let connection = try #require(model.selectedConnection)
        let stream = connection.openTerminal("s-zsh")
        var screen = ""
        stream.sink = { event in
            switch event {
            case .reset(_, let data): screen = data
            case .output(let data): screen += data
            default: break
            }
        }
        stream.setViewSize(TerminalSize(cols: 44, rows: 30))
        #expect(await eventually { stream.phase == .live })
        #expect(screen.contains("~/mobile"))
        stream.send("echo hello\r")
        #expect(await eventually { screen.contains("echo hello\r\nhello\r\n") })
        stream.setViewSize(TerminalSize(cols: 44, rows: 20))
        #expect(await eventually { screen.components(separatedBy: "\u{1b}[2J").count == 3 })
    }

    @Test("creating a session answers with its id and lists it")
    func create() async throws {
        let model = Self.model(host: FakeHost(options: Self.options()))
        let flow = Self.pair(model, code: "7K4Q9MXD2HTR")
        #expect(await eventually { if case .paired = flow.phase { true } else { false } })
        let connection = try #require(model.selectedConnection)
        #expect(await eventually { connection.hasState })
        let id = try await connection.create(project: "p-notes", kind: .claude)
        #expect(await eventually { connection.sessions.contains { $0.id == id && $0.project == "p-notes" && $0.claude } })
        await #expect(throws: RequestError.host(code: .notFound, message: "No such project.")) {
            try await connection.create(project: "nope", kind: .terminal)
        }
    }

    static func online(_ adjust: (inout FakeHost.Options) -> Void = { _ in }) async throws -> (FakeHost, ComputerConnection) {
        var options = Self.options()
        adjust(&options)
        let host = FakeHost(options: options)
        let model = Self.model(host: host)
        let flow = Self.pair(model, code: "7K4Q9MXD2HTR")
        #expect(await eventually { if case .paired = flow.phase { true } else { false } })
        let connection = try #require(model.selectedConnection)
        #expect(await eventually { connection.hasState && !connection.accounts.isEmpty })
        return (host, connection)
    }

    @Test("after the state: each project's layout and the usage of two accounts")
    func sidebarWorld() async throws {
        let (_, connection) = try await Self.online()
        #expect(connection.layouts["p-aurora"]?.workspaces?.places.map(\.id) == ["w-main", "w-sidebar", "a-review", "w-docs"])
        #expect(connection.layouts["p-relay"] == nil)
        #expect(connection.layouts["p-mobile"]?.groupByState == false)
        #expect(connection.accounts.map(\.name) == ["Personal", "Work"])
        #expect(connection.resumables.map(\.id) == ["r-auth", "r-storage"])
        let aurora = connection.arrangement(for: connection.projects[0])
        #expect(aurora.groups.map(\.id) == ["w-main", "w-sidebar", "w-docs"])
        #expect(aurora.groups[1].activities.map(\.id) == ["a-review"])
        #expect(aurora.groups[2].dot == GroupDot(kind: .done, count: 1))
        // Every section shows somewhere.
        let kinds = Set(connection.projects.flatMap { connection.arrangement(for: $0).groups }
            .flatMap { [$0] + $0.activities }.flatMap(\.sections).map(\.kind))
        #expect(kinds == Set(SidebarSection.Kind.allCases))
    }

    @Test("Allow from the list: the session works on; a request that changed is refused, then shows; a prompt without a plain Yes is refused")
    func answers() async throws {
        let (_, connection) = try await Self.online()
        let refactor = try #require(connection.sessions.first { $0.id == "s-refactor" })
        try await connection.answer(refactor, .allow)
        #expect(await eventually { connection.sessions.first { $0.id == "s-refactor" }?.state == .running })

        let migrate = try #require(connection.sessions.first { $0.id == "s-migrate" })
        await #expect(throws: RequestError.host(code: .busy, message: "The request changed")) {
            try await connection.answer(migrate, .deny)
        }
        #expect(await eventually { connection.sessions.first { $0.id == "s-migrate" }?.wait == "w-migrate-2" })
        let caughtUp = try #require(connection.sessions.first { $0.id == "s-migrate" })
        // Its prompt offers no plain "Yes": Allow has to happen on the session itself; Deny still works.
        await #expect(throws: RequestError.host(code: .invalid, message: "Open the session to answer")) {
            try await connection.answer(caughtUp, .allow)
        }
        try await connection.answer(caughtUp, .deny)
        #expect(await eventually { connection.sessions.first { $0.id == "s-migrate" }?.section == .idle })
    }

    @Test("rename, close, resume, dismiss and a new session in a workspace with an account")
    func rowActions() async throws {
        let (host, connection) = try await Self.online()
        try await connection.rename("s-zsh", to: "build shell")
        #expect(await eventually { connection.sessions.first { $0.id == "s-zsh" }?.title == "build shell" })
        try await connection.close("s-zsh")
        #expect(await eventually { !connection.sessions.contains { $0.id == "s-zsh" } })

        let resumed = try await connection.resume("r-auth")
        #expect(await eventually { connection.sessions.first { $0.id == resumed }?.title == "Auth token rotation" })
        #expect(!connection.resumables.contains { $0.id == "r-auth" })
        #expect(await eventually { connection.layouts["p-aurora"]?.workspaces?.members[resumed] == "w-main" })
        try await connection.dismiss("r-storage")
        #expect(await eventually { connection.resumables.isEmpty })

        let created = try await connection.create(project: "p-aurora", kind: .claude, place: "a-review", account: "a-work")
        #expect(await eventually { connection.layouts["p-aurora"]?.workspaces?.members[created] == "a-review" })
        #expect(connection.sessions.first { $0.id == created }?.account == "a-work")

        try await connection.registerPush(PushRegistration(token: "ab", environment: .sandbox, key: "k"))
        #expect(host.pushRegistration?.token == "ab")
        try await connection.registerPush(nil)
        #expect(host.pushRegistration == nil)
    }

    @Test("only the computer turns workspaces and activities on: off, a new one is refused in words")
    func featuresOff() async throws {
        let (_, connection) = try await Self.online { $0.activities = false }
        #expect(connection.features == HostFeatures(workspacesEverywhere: false, activities: false))
        await #expect(throws: RequestError.host(code: .invalid, message: "Workspaces are off in this project. Turn them on in Atelier on this computer.")) {
            try await connection.createWorkspace(in: "p-relay")
        }
        await #expect(throws: RequestError.host(code: .invalid, message: "Activities are off. Turn them on in Atelier on this computer.")) {
            try await connection.createActivity(in: "p-aurora", workspace: "w-main")
        }
        #expect(connection.layouts["p-relay"] == nil)
    }

    @Test("Workspaces in every project: a new workspace where there were none, Workspace 1 keeps the rows, the new one comes to the front")
    func newWorkspace() async throws {
        let (_, connection) = try await Self.online { $0.workspacesEverywhere = true }
        #expect(connection.layouts["p-relay"] == nil)
        let id = try await connection.createWorkspace(in: "p-relay")
        // The answer comes first; the layout follows, as the real host's does.
        #expect(connection.layouts["p-relay"] == nil)
        #expect(await eventually { connection.layouts["p-relay"]?.workspaces != nil })
        let workspaces = try #require(connection.layouts["p-relay"]?.workspaces)
        #expect(workspaces.places.map(\.name) == ["Workspace 1", "Workspace 2"])
        #expect(workspaces.places.last?.id == id)
        #expect(workspaces.active == id)
        // Every row of relay stays together in Workspace 1, the new one is empty.
        let relay = try #require(connection.projects.first { $0.id == "p-relay" })
        let arrangement = connection.arrangement(for: relay)
        #expect(arrangement.groups.map(\.rowCount) == [5, 0])
        // Its own color: none of the others'.
        #expect(Set(workspaces.places.compactMap(\.color)).count == 2)

        let named = try await connection.createWorkspace(in: "p-relay", name: "Backend")
        #expect(await eventually { connection.layouts["p-relay"]?.workspaces?.places.last?.name == "Backend" })
        #expect(connection.layouts["p-relay"]?.workspaces?.active == named)

        // Mobile: what it had besides workspaces stays.
        _ = try await connection.createWorkspace(in: "p-mobile", name: "Release")
        #expect(await eventually { connection.layouts["p-mobile"]?.workspaces?.places.count == 2 })
        #expect(connection.layouts["p-mobile"]?.groupByState == false)

        // design-system's window was closed: it opens to make the change.
        #expect(connection.projects.first { $0.id == "p-design" }?.open == false)
        _ = try await connection.createWorkspace(in: "p-design", name: "Tokens")
        #expect(await eventually { connection.projects.first { $0.id == "p-design" }?.open == true })

        await #expect(throws: RequestError.host(code: .notFound, message: "No such project.")) {
            try await connection.createWorkspace(in: "nope")
        }
    }

    @Test("a new activity, renamed, and a session moved into it")
    func newActivityRenameAndMove() async throws {
        let (_, connection) = try await Self.online()
        let id = try await connection.createActivity(in: "p-aurora", workspace: "w-main")
        #expect(await eventually { connection.layouts["p-aurora"]?.workspaces?.places.contains { $0.id == id } == true })
        let workspaces = try #require(connection.layouts["p-aurora"]?.workspaces)
        let activity = try #require(workspaces.places.first { $0.id == id })
        #expect(activity.name == "New activity")
        #expect(activity.parent == "w-main")
        // As Atelier makes it: folded, in front, after its workspace's own places, in a color nobody wears.
        #expect(activity.open == false)
        #expect(workspaces.active == id)
        #expect(workspaces.places.map(\.id) == ["w-main", id, "w-sidebar", "a-review", "w-docs"])
        #expect(!workspaces.places.filter { $0.id != id }.contains { $0.color == activity.color })

        try await connection.renamePlace(id, in: "p-aurora", to: "Hotfix")
        #expect(await eventually {
            connection.layouts["p-aurora"]?.workspaces?.places.first { $0.id == id }?.name == "Hotfix"
        })
        await #expect(throws: RequestError.host(code: .invalid, message: "A name needs 1 to 60 characters.")) {
            try await connection.renamePlace(id, in: "p-aurora", to: "  ")
        }

        try await connection.move("s-polish", to: id)
        #expect(await eventually { connection.layouts["p-aurora"]?.workspaces?.members["s-polish"] == id })
        let aurora = try #require(connection.projects.first { $0.id == "p-aurora" })
        let main = try #require(connection.arrangement(for: aurora).groups.first { $0.id == "w-main" })
        #expect(main.activities.first?.allSessions.map(\.id) == ["s-polish"])
        // A resumable moves too.
        try await connection.move("r-auth", to: "w-docs")
        #expect(await eventually { connection.layouts["p-aurora"]?.workspaces?.members["r-auth"] == "w-docs" })

        await #expect(throws: RequestError.host(code: .notFound, message: "No such workspace or activity.")) {
            try await connection.move("s-polish", to: "a-nowhere")
        }
        // Only places of the row's own project.
        await #expect(throws: RequestError.host(code: .notFound, message: "No such workspace or activity.")) {
            try await connection.move("s-limits", to: id)
        }
        await #expect(throws: RequestError.host(code: .notFound, message: "No such workspace.")) {
            try await connection.createActivity(in: "p-aurora", workspace: "a-review")
        }
    }

    @Test("closing a workspace moves its rows to the one above, an activity's to its workspace; the last one stays")
    func closePlaces() async throws {
        let (_, connection) = try await Self.online()
        // Sidebar v2 holds the refactor session and the Review activity (with the tests session): both go to Main.
        try await connection.closePlace("w-sidebar", in: "p-aurora")
        #expect(await eventually {
            connection.layouts["p-aurora"]?.workspaces?.places.map(\.id) == ["w-main", "a-review", "w-docs"]
        })
        let workspaces = try #require(connection.layouts["p-aurora"]?.workspaces)
        #expect(workspaces.members["s-refactor"] == "w-main")
        #expect(workspaces.places.first { $0.id == "a-review" }?.parent == "w-main")
        // It was in front: the one its rows went to is now.
        #expect(workspaces.active == "w-main")
        #expect(connection.sessions.contains { $0.id == "s-refactor" })

        // Stopping instead: Review's session ends, and waits under Resume in Main.
        try await connection.closePlace("a-review", in: "p-aurora", sessions: .stop)
        #expect(await eventually { !connection.sessions.contains { $0.id == "s-tests" } })
        #expect(connection.resumables.contains { $0.id == "s-tests" && $0.project == "p-aurora" })
        #expect(await eventually { connection.layouts["p-aurora"]?.workspaces?.members["s-tests"] == "w-main" })

        try await connection.closePlace("w-docs", in: "p-aurora")
        #expect(await eventually { connection.layouts["p-aurora"]?.workspaces?.places.map(\.id) == ["w-main"] })
        await #expect(throws: RequestError.host(code: .invalid, message: "A project's last workspace stays.")) {
            try await connection.closePlace("w-main", in: "p-aurora")
        }
        await #expect(throws: RequestError.host(code: .notFound, message: "No such workspace or activity.")) {
            try await connection.closePlace("w-docs", in: "p-aurora")
        }
    }

    @Test("a window opens and closes: closed, its busy rows keep running or stop as asked")
    func windows() async throws {
        let (_, connection) = try await Self.online()
        try await connection.openWindow("p-notes")
        #expect(await eventually { connection.projects.first { $0.id == "p-notes" }?.open == true })

        // relay has sessions working: asked to keep them, they keep running with the window closed.
        try await connection.closeWindow("p-relay", sessions: .keep)
        #expect(await eventually { connection.projects.first { $0.id == "p-relay" }?.open == false })
        #expect(connection.sessions.contains { $0.id == "s-limits" })
        // A session resumed there opens the window again, as on the Mac.
        _ = try await connection.resume("r-storage")
        #expect(await eventually { connection.projects.first { $0.id == "p-relay" }?.open == true })

        // mobile, asked to stop them: its Claude sessions wait under Resume, its shell ends.
        try await connection.closeWindow("p-mobile", sessions: .stop)
        #expect(await eventually { connection.projects.first { $0.id == "p-mobile" }?.open == false })
        #expect(!connection.sessions.contains { $0.project == "p-mobile" })
        #expect(connection.resumables.contains { $0.id == "s-pairing" })
        #expect(!connection.resumables.contains { $0.id == "s-zsh" })

        // Without an answer, the setting (ask) keeps what is busy: aurora's working session goes on.
        try await connection.closeWindow("p-aurora")
        #expect(await eventually { connection.projects.first { $0.id == "p-aurora" }?.open == false })
        #expect(connection.sessions.contains { $0.id == "s-tests" })
        // Nothing busy in notes: its window closes, and what was idle in it stops.
        try await connection.closeWindow("p-notes")
        #expect(await eventually { connection.projects.first { $0.id == "p-notes" }?.open == false })
        // Already closed: nothing to do.
        try await connection.closeWindow("p-notes")
        await #expect(throws: RequestError.host(code: .notFound, message: "No such project.")) {
            try await connection.openWindow("nope")
        }
    }

    @Test("a paired computer reconnects from the vault, and unpairing forgets it")
    func reconnectAndUnpair() async throws {
        let host = FakeHost(options: Self.options())
        let vault = InMemoryVault()
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let first = Self.model(host: host, vault: vault, defaults: defaults)
        let flow = Self.pair(first, code: "7K4Q9MXD2HTR")
        #expect(await eventually { if case .paired = flow.phase { true } else { false } })
        first.selectedConnection?.stop()

        let second = Self.model(host: host, vault: vault, defaults: defaults)
        let connection = try #require(second.selectedConnection)
        #expect(connection.status == .idle)
        second.startSelected()
        #expect(await eventually { connection.status == .online })
        let id = connection.id
        second.unpair(id)
        #expect(second.computers.isEmpty)
        #expect(second.selectedConnection == nil)
        #expect(try vault.load().isEmpty)
        #expect(connection.status == .idle)
    }

    @Test("the background pauses the connection and the foreground resumes it")
    func scenePhases() async throws {
        let model = Self.model(host: FakeHost(options: Self.options()))
        let flow = Self.pair(model, code: "7K4Q9MXD2HTR")
        #expect(await eventually { if case .paired = flow.phase { true } else { false } })
        let connection = try #require(model.selectedConnection)
        model.setActive(false)
        #expect(connection.status == .paused)
        model.setActive(true)
        #expect(await eventually { connection.status == .online })
    }

    @Test("a script armed by a signal counts its delay from the signal, however late it comes after the first state")
    func scriptStartsOnItsSignal() async throws {
        var options = Self.options()
        options.script = .states
        options.scriptDelay = .milliseconds(20)
        let signal = "dev.useatelier.ios.tests.script.\(UUID().uuidString)"
        options.scriptSignal = signal
        let host = FakeHost(options: options)
        let tests = { host.sessions.first { $0.id == "s-tests" }?.state }
        host.stateSent()
        try await Task.sleep(for: .milliseconds(300))
        #expect(tests() == .running)
        notify_post(signal)
        #expect(await eventually { tests() == .done })
    }

    @Test("a create held by a signal is answered only once the signal is posted, however long that takes")
    func createWaitsForItsSignal() async throws {
        let signal = "dev.useatelier.ios.tests.create.\(UUID().uuidString)"
        let (_, connection) = try await Self.online { $0.createSignal = signal }
        var answered: String?
        Task { answered = try await connection.create(project: "p-notes", kind: .claude) }
        try await Task.sleep(for: .milliseconds(400))
        #expect(answered == nil, "answered before the signal")
        #expect(!connection.sessions.contains { $0.project == "p-notes" && $0.claude })
        notify_post(signal)
        #expect(await eventually { answered != nil })
        #expect(await eventually { connection.sessions.contains { $0.id == answered } })
    }

    /// Listens, from before any request goes, for the fake host's word that it holds a create (`<signal>.held`).
    final class HeldCreate {
        private var token: Int32 = 0

        init(_ signal: String) {
            notify_register_check("\(signal).held", &token)
            // A token's first check always reports a post: it is spent here.
            var posted: Int32 = 0
            notify_check(token, &posted)
        }

        deinit { notify_cancel(token) }

        /// Whether the host has said so since the last time this was asked.
        var said: Bool {
            var posted: Int32 = 0
            notify_check(token, &posted)
            return posted != 0
        }
    }

    /// A link's create shows nothing while it is out (the New session sheet's says "Starting…"): a test learns from
    /// the host that the request has gone out before it goes elsewhere.
    @Test("a create held by a signal says so as the host holds it")
    func heldCreateSaysSo() async throws {
        let signal = "dev.useatelier.ios.tests.create.\(UUID().uuidString)"
        let held = HeldCreate(signal)
        let (_, connection) = try await Self.online { $0.createSignal = signal }
        #expect(!held.said, "said before any create")
        Task { _ = try await connection.create(project: "p-notes", kind: .claude) }
        #expect(await eventually { held.said }, "the host didn't say it holds the create")
        notify_post(signal)
    }

    @Test("the Debug relay override is used for typed codes")
    func relayOverride() {
        let model = Self.model(host: FakeHost(options: Self.options()))
        #expect(model.relayForCodes == RelayEndpoint.developmentDefault)
        model.relayForCodes = "http://192.168.1.20:8787"
        #expect(model.relayForCodes == "http://192.168.1.20:8787")
        model.relayForCodes = RelayEndpoint.developmentDefault
        #expect(model.environment.defaults.string(forKey: "relayOverride") == nil)
    }
}
