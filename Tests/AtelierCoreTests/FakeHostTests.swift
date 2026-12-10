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
                      defaults: UserDefaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!,
                      dialogTiming: DialogTiming = DialogTiming()) -> AppModel {
        AppModel(environment: AppEnvironment(
            vault: vault, linkFactory: FakeHostLinkFactory(host: host),
            deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"), defaults: defaults,
            relayPolicy: .debug, backoff: Backoff(base: 0.02, cap: 0.05), dialogTiming: dialogTiming))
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

    static func online(_ adjust: (inout FakeHost.Options) -> Void = { _ in },
                       dialogTiming: DialogTiming = DialogTiming()) async throws -> (FakeHost, ComputerConnection) {
        var options = Self.options()
        adjust(&options)
        let host = FakeHost(options: options)
        let model = Self.model(host: host, dialogTiming: dialogTiming)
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
        // The computer hears it, on a connection of its own, and forgets this device too.
        #expect(await eventually { host.unpaired == 1 })
        #expect(host.pushRegistration == nil)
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

    @Test("the daylight script turns the computer to Daylight while the phone is connected")
    func daylightScript() async throws {
        let (_, connection) = try await Self.online {
            $0.script = .daylight
            $0.scriptDelay = .milliseconds(20)
        }
        #expect(await eventually { connection.look?.theme == "daylight" })
        #expect(connection.look?.current?.appearance == .light)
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

    // MARK: Conversations

    /// Dialogs read again without waiting, so a test sees each page as soon as the fake shows it.
    static let fastTiming = DialogTiming(reread: .milliseconds(10), rereadTries: 6, afterCommand: .milliseconds(30))

    /// Online with a fake Claude that works quickly: a prompt's entry 30 ms after its `ok`, its answer 20 ms later.
    static func conversing(_ change: (inout FakeHost.Options) -> Void = { _ in }) async throws
        -> (FakeHost, ComputerConnection) {
        try await Self.online({ options in
            options.claudeLag = .milliseconds(20)
            options.olderPageLag = .milliseconds(5)
            options.promptLag = .milliseconds(30)
            change(&options)
        }, dialogTiming: Self.fastTiming)
    }

    /// A session's conversation, once its newest page shows.
    static func live(_ connection: ComputerConnection, _ id: String) async -> ConversationStream {
        let stream = connection.openConversation(id)
        #expect(await eventually { stream.phase == .live })
        return stream
    }

    static func answerCard(_ stream: ConversationStream) -> DialogScreen? {
        if case .answer(let screen) = stream.dialog.card { screen } else { nil }
    }

    static func session(_ connection: ComputerConnection, _ id: String) -> Session? {
        connection.sessions.first { $0.id == id }
    }

    static func tool(_ stream: ConversationStream, _ n: Int) -> ToolCall? {
        if case .tool(let call)? = stream.entry(n)?.body { call } else { nil }
    }

    static func kind(_ body: Entry.Body) -> String {
        switch body {
        case .prompt: "prompt"
        case .reply: "reply"
        case .tool: "tool"
        case .agent: "agent"
        case .question: "question"
        case .answer: "answer"
        case .todos: "todos"
        case .compact: "compact"
        }
    }

    @Test("s-refactor's conversation: its newest 40 entries, then older pages back to entry 1, every kind among them")
    func conversationPagesToItsStart() async throws {
        let (_, connection) = try await Self.conversing()
        let stream = await Self.live(connection, "s-refactor")
        #expect(stream.entries.map(\.n) == Array(121...160))
        #expect(Self.tool(stream, 160) == ToolCall(tool: "Bash", target: "npm test -- sidebar", status: .running))
        #expect(!stream.reachedStart)
        for _ in 0..<8 where !stream.reachedStart {
            stream.loadOlder()
            #expect(await eventually { !stream.loadingOlder })
        }
        #expect(stream.reachedStart)
        #expect(stream.entries.map(\.n) == Array(1...160))

        #expect(Set(stream.entries.map { Self.kind($0.body) })
            == ["prompt", "reply", "tool", "agent", "question", "answer", "todos", "compact"])
        let summaries = Set(stream.entries.compactMap { entry -> String? in
            if case .tool(let call) = entry.body { call.summary } else { nil }
        })
        #expect(["214 lines", "+12 −4", "3 files", "Rejected", "Interrupted", "Approved"].allSatisfy {
            summaries.contains($0)
        })
        #expect(stream.entries.contains { if case .question(_, .ok) = $0.body { true } else { false } })
        // A Markdown reply with a heading, a list, a table, a quote and a rule.
        #expect(stream.entries.contains { entry in
            guard case .reply(let text) = entry.body else { return false }
            return ["## ", "\n- ", "\n| ", "\n> ", "\n---\n"].allSatisfy { text.contains($0) }
        })
        #expect(stream.entry(1)?.body
            == .prompt("Split the sidebar into a list and a row component, keep the keyboard behaviour."))
        if case .reply? = stream.entry(150)?.body {} else { Issue.record("150 is not a reply") }
        #expect(stream.entry(150)?.interrupted == true)
        guard case .reply(let fenced)? = stream.entry(152)?.body else {
            Issue.record("152 is not a reply")
            return
        }
        let lines = fenced.components(separatedBy: "\n")
        let fence = try #require(lines.firstIndex { $0.hasPrefix("```") })
        #expect(lines[(fence + 1)...].prefix { !$0.hasPrefix("```") }.contains { $0.count == 200 })
        let edit = try #require(Self.tool(stream, 154))
        #expect(edit.tool == "Edit" && edit.target == "src/sidebar/SidebarRow.tsx" && edit.status == .ok)
        #expect(edit.summary == "+12 −4")
        let diff = try #require(edit.detail).components(separatedBy: "\n")
        #expect(diff.filter { $0.hasPrefix("+") }.count == 12 && diff.filter { $0.hasPrefix("-") }.count == 4)
        #expect(Self.tool(stream, 156) == ToolCall(tool: "Bash", target: "npm test -- --watch", status: .error,
                                                   summary: "Rejected", feedback: "Run it once, without watch mode."))
        #expect(stream.entry(159)?.body == .reply("Running the sidebar tests."))
    }

    @Test("s-refactor's rich reply, when asked for, follows the overview; without it the transcript is as before")
    func richReplyFollowsTheOverview() async throws {
        func entries(_ change: @escaping (inout FakeHost.Options) -> Void) async throws -> [Entry] {
            let (_, connection) = try await Self.conversing(change)
            let stream = await Self.live(connection, "s-refactor")
            for _ in 0..<8 where !stream.reachedStart {
                stream.loadOlder()
                #expect(await eventually { !stream.loadingOlder })
            }
            return stream.entries
        }
        let plain = try await entries { _ in }
        let rich = try await entries { $0.richReply = true }
        #expect(plain.count == rich.count)
        guard case .reply(let overview)? = rich.first(where: { $0.n == 4 })?.body,
              case .reply(let sample)? = rich.first(where: { $0.n == 5 })?.body else {
            Issue.record("entries 4 and 5 are not replies")
            return
        }
        #expect(overview.hasPrefix("## What moves where"))
        #expect(sample.hasPrefix("# Selection sample"))
        if case .reply(let text)? = plain.first(where: { $0.n == 5 })?.body {
            #expect(!text.hasPrefix("# Selection sample"))
        }
    }

    @Test("s-refactor's permission: Yes runs the tests, then the reply; on another computer, No with what to do instead")
    func permissionAnsweredInTheFake() async throws {
        // Slow enough to see the session work on the call before it finishes.
        let (_, connection) = try await Self.conversing { $0.claudeLag = .milliseconds(150) }
        let stream = await Self.live(connection, "s-refactor")
        #expect(await eventually { Self.answerCard(stream) != nil })
        let screen = try #require(Self.answerCard(stream))
        #expect(screen.kind == .permission)
        #expect(screen.ask == "a-refactor-1.page0001")
        #expect(screen.rows == ["Bash command", "Run the sidebar tests", "npm test -- sidebar", "Do you want to proceed?"])
        #expect(screen.options.map(\.label) == ["Yes", "Yes, and don't ask again for npm test commands in this project",
                                                "Yes, and switch to auto mode", "No"])
        #expect(stream.dialog.amendOptions.map(\.n) == [4])
        #expect(screen.entry == 160)

        stream.dialog.choose(screen.options[0])
        #expect(await eventually { Self.session(connection, "s-refactor")?.state == .running })
        #expect(Self.session(connection, "s-refactor")?.detail == "Bash npm test -- sidebar")
        #expect(Self.tool(stream, 160)?.status == .running)
        #expect(await eventually { stream.entry(161)?.body == .reply("All 42 sidebar tests pass.") })
        let ran = try #require(Self.tool(stream, 160))
        #expect(ran.status == .ok && ran.summary == "14 lines")
        #expect(ran.detail?.hasSuffix("Tests: 42 passed") == true)
        #expect(await eventually { Self.session(connection, "s-refactor")?.state == .idle })
        #expect(stream.dialog.card == .none)

        let (_, other) = try await Self.conversing()
        let amended = await Self.live(other, "s-refactor")
        #expect(await eventually { Self.answerCard(amended) != nil })
        let no = try #require(amended.dialog.amendOptions.first)
        amended.dialog.armAmend(no)
        try await amended.dialog.send("Run the fast tests")
        #expect(await eventually { Self.tool(amended, 160)?.status == .error })
        let rejected = try #require(Self.tool(amended, 160))
        #expect(rejected.summary == "Rejected" && rejected.feedback == "Run the fast tests")
        #expect(await eventually { amended.entry(161)?.body == .reply("Understood: Run the fast tests.") })
        #expect(await eventually { Self.session(other, "s-refactor")?.state == .idle })
    }

    @Test("s-question asks one question per page, then a review; answered, it goes on, and old pages are refused")
    func questionsOneAtATime() async throws {
        let (_, connection) = try await Self.conversing()
        let stream = await Self.live(connection, "s-question")
        #expect(await eventually { Self.answerCard(stream)?.ask == "a-question-1.page0001" })
        let first = try #require(Self.answerCard(stream))
        #expect(first.kind == .question && first.entry == 4)
        #expect(first.rows.contains("Which cap should reconnects use?"))
        #expect(first.options.map(\.label) == ["30 seconds", "2 minutes", "Type something.", "Chat about this"])
        #expect(first.options.map(\.field) == [false, false, true, false])
        guard case .question(let questions, .running)? = stream.entry(4)?.body else {
            Issue.record("4 is not a running question")
            return
        }
        #expect(questions.map(\.header) == ["Cap", "Jitter"])
        #expect(questions[0].options.map(\.description)
            == ["Recovers fast; more reconnects at once", "Gentler on the relay; slower back online"])

        stream.dialog.choose(first.options[0])
        #expect(await eventually { Self.answerCard(stream)?.ask == "a-question-1.page0002" })
        #expect(Self.session(connection, "s-question")?.ask == "a-question-1")
        let second = try #require(Self.answerCard(stream))
        #expect(second.rows.contains("Add jitter to each retry?"))
        #expect(second.options.map(\.label) == ["Yes, up to 20%", "No", "Type something.", "Chat about this"])
        // The same wait holds: the page before is answered already.
        await #expect(throws: RequestError.host(code: .busy, message: "This request was answered already")) {
            try await connection.choose("s-question", ask: first.ask ?? "", option: first.options[0])
        }

        let field = try #require(second.options.first { $0.field })
        stream.dialog.choose(field)
        try await stream.dialog.send("Yes, at 25%")
        #expect(await eventually { Self.answerCard(stream)?.ask == "a-question-1.review01" })
        let review = try #require(Self.answerCard(stream))
        #expect(review.rows == ["←  ☒ Cap  ☒ Jitter  ✔ Submit  →", "Review your answers",
                                "● Which cap should reconnects use?", "→ 30 seconds",
                                "● Add jitter to each retry?", "→ Yes, at 25%"])
        #expect(review.options.map(\.label) == ["Submit answers", "Cancel"])

        stream.dialog.choose(review.options[0])
        #expect(await eventually {
            stream.entry(5)?.body
                == .answer("Which cap should reconnects use? → 30 seconds\nAdd jitter to each retry? → Yes, at 25%")
        })
        if case .question(_, let status)? = stream.entry(4)?.body { #expect(status == .ok) }
        #expect(await eventually { Self.session(connection, "s-question")?.state != .waiting })
        // The Session's ask went with the wait: the computer checks it first.
        await #expect(throws: RequestError.host(code: .busy, message: "The request changed")) {
            try await connection.choose("s-question", ask: review.ask ?? "", option: review.options[0])
        }
        #expect(await eventually {
            Self.session(connection, "s-question")?.state == .idle
                && stream.entry(6).map { Self.kind($0.body) } == "reply"
        })
    }

    @Test("a question's next page slower than the re-reads: the page answered stays dimmed, never the terminal's card")
    func aSlowNextQuestionPage() async throws {
        let (_, connection) = try await Self.conversing { $0.questionGap = .milliseconds(400) }
        let stream = await Self.live(connection, "s-question")
        #expect(await eventually { Self.answerCard(stream)?.ask == "a-question-1.page0001" })
        let first = try #require(Self.answerCard(stream))
        stream.dialog.choose(first.options[0])
        #expect(await eventually { stream.dialog.isAnswered })
        // Watched until the next page shows.
        var refused: SessionDialog.Card?
        let next = await eventually {
            if case .terminal = stream.dialog.card { refused = stream.dialog.card }
            return Self.answerCard(stream)?.ask == "a-question-1.page0002"
        }
        #expect(next, "the second question never showed: \(stream.dialog.card)")
        #expect(refused == nil, "the gap showed \(String(describing: refused))")
        #expect(!stream.dialog.isAnswered)
    }

    @Test("a prompt shows pending until its entry comes, then a Read and a reply, and the session is idle")
    func promptConfirmedAndAnswered() async throws {
        let (_, connection) = try await Self.conversing { $0.promptLag = .milliseconds(250) }
        let stream = await Self.live(connection, "s-polish")
        let last = try #require(stream.entries.last?.n)
        try await stream.say("Add a test")
        // Typed into Claude's prompt: the transcript writes its entry a moment later, so the prompt stays pending
        // long enough to be seen.
        try await Task.sleep(for: .milliseconds(40))
        #expect(stream.pendingPrompts.map(\.state) == [.sent])
        #expect(await eventually { stream.pendingPrompts.isEmpty })
        #expect(stream.entry(last + 1)?.body == .prompt("Add a test"))
        #expect(await eventually { stream.entry(last + 3).map { Self.kind($0.body) } == "reply" })
        let read = try #require(Self.tool(stream, last + 2))
        #expect(read.tool == "Read" && read.status == .ok && read.summary == "214 lines")
        #expect(await eventually { Self.session(connection, "s-polish")?.state == .idle })
    }

    @Test("with a prompt signal, a prompt's entry and then its reply each wait for a post of it, however long")
    func promptStepsWaitForTheirSignal() async throws {
        let signal = "dev.useatelier.ios.tests.prompt.\(UUID().uuidString)"
        let (_, connection) = try await Self.conversing { $0.promptSignal = signal }
        let stream = await Self.live(connection, "s-polish")
        let last = try #require(stream.entries.last?.n)
        try await stream.say("Add a test")
        try await Task.sleep(for: .milliseconds(300))
        #expect(stream.pendingPrompts.map(\.state) == [.sent], "the prompt's entry came before the signal")
        #expect(Self.session(connection, "s-polish")?.state == .running)
        notify_post(signal)
        #expect(await eventually { stream.pendingPrompts.isEmpty })
        #expect(stream.entry(last + 1)?.body == .prompt("Add a test"))
        #expect(Self.tool(stream, last + 2)?.status == .running)
        try await Task.sleep(for: .milliseconds(300))
        #expect(stream.entry(last + 3) == nil, "the reply came before the signal")
        notify_post(signal)
        #expect(await eventually { stream.entry(last + 3).map { Self.kind($0.body) } == "reply" })
        #expect(await eventually { Self.session(connection, "s-polish")?.state == .idle })
    }

    @Test("a prompt about steps gets a plan to approve; a slash command opens a menu that closes")
    func planAndMenuFlows() async throws {
        let (_, connection) = try await Self.conversing()
        let stream = await Self.live(connection, "s-polish")
        let last = try #require(stream.entries.last?.n)
        try await stream.say("Prepare the steps")
        #expect(await eventually { Self.answerCard(stream)?.kind == .plan })
        let plan = try #require(Self.answerCard(stream))
        #expect(plan.ask == "a-plan-1.page0001")
        #expect(plan.rows == ["Claude has written up a plan and is ready to execute. Would you like to proceed?"])
        #expect(plan.options.map(\.label) == ["Yes, and use auto mode", "Yes, manually approve edits",
                                              "Tell Claude what to change"])
        #expect(plan.options.map(\.field) == [false, false, true])
        #expect(plan.entry == last + 3)
        #expect(Self.tool(stream, last + 2)?.tool == "Write" && Self.tool(stream, last + 2)?.status == .ok)
        let exit = try #require(Self.tool(stream, last + 3))
        #expect(exit.tool == "ExitPlanMode" && exit.status == .running && exit.detail?.hasPrefix("# Plan") == true)
        let waiting = try #require(Self.session(connection, "s-polish"))
        #expect(waiting.state == .waiting && waiting.waitingFor == .permission)
        #expect(waiting.ask == "a-plan-1" && waiting.wait == nil)

        stream.dialog.choose(plan.options[1])
        #expect(await eventually { Self.tool(stream, last + 3)?.status == .ok })
        #expect(Self.tool(stream, last + 3)?.summary == "Approved")
        #expect(await eventually { Self.session(connection, "s-polish")?.state == .idle })

        try await stream.say("/agents")
        #expect(await eventually { stream.entry(last + 4)?.body == .prompt("/agents") })
        #expect(await eventually { stream.dialog.card == .terminal(.menu) })
        stream.dialog.closeMenu()
        #expect(await eventually { stream.dialog.card == .none })
        // Closed on the computer too.
        await #expect(throws: RequestError.host(code: .invalid, message: "No menu to close.")) {
            try await connection.closeMenu("s-polish")
        }
    }

    @Test("a prompt about the database finds Claude asking something: the text stays on the computer, a permission shows")
    func meanwhileLeavesTheText() async throws {
        let (_, connection) = try await Self.conversing()
        let stream = await Self.live(connection, "s-polish")
        let last = try #require(stream.entries.last?.n)
        await #expect(throws: SayError.leftInClaudesPrompt("Claude asked something meanwhile. Check the terminal.")) {
            try await stream.say("Check the database")
        }
        #expect(stream.pendingPrompts.isEmpty)
        #expect(await eventually { Self.answerCard(stream)?.kind == .permission })
        let screen = try #require(Self.answerCard(stream))
        #expect(screen.ask == "a-db-1.page0001")
        #expect(screen.rows.contains("npm run db:migrate"))
        #expect(screen.entry == last + 1)
        #expect(Self.tool(stream, last + 1) == ToolCall(tool: "Bash", target: "npm run db:migrate", status: .running))
        #expect(Self.session(connection, "s-polish")?.ask == "a-db-1")
        #expect(!stream.entries.contains { $0.body == .prompt("Check the database") })
    }

    @Test("a Claude session started in notes asks to trust the folder first, answered only in its terminal")
    func trustOnANewSessionInNotes() async throws {
        let (_, connection) = try await Self.conversing()
        let id = try await connection.create(project: "p-notes", kind: .claude)
        #expect(await eventually { Self.session(connection, id)?.starting == true })
        let stream = await Self.live(connection, id)
        #expect(stream.awaitingTranscript && stream.entries.isEmpty && stream.reachedStart)
        #expect(await eventually { stream.dialog.card == .terminal(.trust) })
        await #expect(throws: SayError.refused("Answer Claude's request first.")) { try await stream.say("Hey") }
        await #expect(throws: RequestError.host(code: .invalid, message: "Answer in the terminal")) {
            try await connection.closeMenu(id)
        }

        let terminal = connection.openTerminal(id)
        terminal.setViewSize(TerminalSize(cols: 44, rows: 30))
        #expect(await eventually { terminal.phase == .live })
        terminal.send("\r")
        #expect(await eventually { Self.session(connection, id)?.starting == false })
        #expect(await eventually { stream.dialog.card == .none })
        #expect(stream.awaitingTranscript)
    }

    /// A terminal answers its program by itself (a focus report as it is drawn, a colour report when asked): that is
    /// nobody's input, so it neither answers the folder trust question nor types into the prompt.
    @Test("the terminal's own answers leave the trust question asked and type nothing")
    func answersLeaveTheTrustQuestion() async throws {
        let (host, connection) = try await Self.conversing()
        let id = try await connection.create(project: "p-notes", kind: .claude)
        let stream = await Self.live(connection, id)
        #expect(await eventually { stream.dialog.card == .terminal(.trust) })
        let terminal = connection.openTerminal(id)
        var output = ""
        terminal.sink = { event in if case .output(let data) = event { output += data } }
        terminal.setViewSize(TerminalSize(cols: 44, rows: 30))
        #expect(await eventually { terminal.phase == .live })

        terminal.send("\u{1b}[I")
        terminal.send("\u{1b}]11;rgb:0808/0808/0f0f\u{1b}\\")
        // Asked after the answers, on the same link: they reached the host first. Its refusal says the question is
        // still there.
        await #expect(throws: RequestError.host(code: .invalid, message: "Answer in the terminal")) {
            try await connection.closeMenu(id)
        }
        #expect(host.log.counts["answer"] == 2)
        #expect(Self.session(connection, id)?.starting == true)
        #expect(stream.dialog.card == .terminal(.trust))
        #expect(output.isEmpty, "the answers typed into the prompt: \(output.debugDescription)")
    }

    @Test("a prompt or Stop while Claude waits is refused")
    func sayWhileWaitingIsRefused() async throws {
        let (_, connection) = try await Self.conversing()
        let stream = await Self.live(connection, "s-refactor")
        await #expect(throws: SayError.refused("Answer Claude's request first.")) { try await stream.say("x") }
        await #expect(throws: RequestError.host(code: .busy, message: "Answer Claude's request first.")) {
            try await stream.stop()
        }
    }

    @Test("Stop interrupts the running tool, and nothing more comes; with Claude idle it is refused")
    func stopInterrupts() async throws {
        let (_, connection) = try await Self.conversing { $0.claudeLag = .milliseconds(300) }
        let stream = await Self.live(connection, "s-polish")
        let last = try #require(stream.entries.last?.n)
        await #expect(throws: RequestError.host(code: .invalid, message: "Claude isn't working.")) {
            try await stream.stop()
        }
        try await stream.say("Add a test")
        #expect(await eventually { Self.tool(stream, last + 2)?.status == .running })
        try await stream.stop()
        #expect(await eventually { Self.tool(stream, last + 2)?.status == .error })
        #expect(Self.tool(stream, last + 2)?.summary == "Interrupted")
        #expect(stream.entry(last + 2)?.interrupted == true)
        #expect(await eventually { Self.session(connection, "s-polish")?.state == .idle })
        // Past the time Claude would have answered: nothing more.
        try await Task.sleep(for: .milliseconds(450))
        #expect(stream.entry(last + 3) == nil)
        #expect(Self.session(connection, "s-polish")?.state == .idle)
    }

    @Test("a plain terminal isn't a conversation: it shows as its terminal")
    func followAPlainTerminal() async throws {
        let (_, connection) = try await Self.conversing()
        let stream = connection.openConversation("s-zsh")
        #expect(await eventually { stream.phase == .terminal("This is not a Claude session.") })
    }

    @Test("a fitted attach of a Claude session keeps the Mac window's size until the phone types")
    func fittedAttachKeepsTheMacSize() async throws {
        let (host, connection) = try await Self.conversing()
        _ = await Self.live(connection, "s-refactor")
        let stream = connection.openTerminal("s-refactor", fit: true)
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
        #expect(stream.hostSize == TerminalSize(cols: 118, rows: 34))
        #expect(!stream.ownsSize)
        #expect(host.log.counts["resize"] == nil)

        // Typing takes the size: the phone says it with a resize, and the computer redraws at the phone's size.
        stream.send("y")
        #expect(await eventually { screen.components(separatedBy: "\u{1b}[2J").count == 3 })
        #expect(stream.ownsSize)
        #expect(host.log.summary
            == "attach 1 · input 1 · answer 0 · resize 1 · follow 1 · say 0 · choose 0 · unfollow 0 · image 0 · paste 0"
               + " · changes 0 · diff 0 · openWindow 0")
    }

    /// Claude Code turns focus reporting on once, and Atelier's snapshot restores it: a redraw after a resize doesn't
    /// say it again (the phone's terminal would answer it once more).
    @Test("the fake full-screen Claude: focus reporting in the snapshot only, and an answer logged apart from input")
    func fullScreenFocusReportingOnce() async throws {
        let (host, connection) = try await Self.conversing { $0.fullScreenClaude = true }
        _ = await Self.live(connection, "s-refactor")
        let stream = connection.openTerminal("s-refactor", fit: true)
        var snapshot = ""
        var output = ""
        stream.sink = { event in
            switch event {
            case .reset(_, let data): snapshot = data
            case .output(let data): output += data
            default: break
            }
        }
        stream.setViewSize(TerminalSize(cols: 44, rows: 30))
        #expect(await eventually { stream.phase == .live })
        #expect(snapshot.contains("\u{1b}[?1004h"))

        // The terminal's answer reaches the fake host only once the phone has the size; it is no input.
        stream.send("y")
        #expect(await eventually { output.contains("\u{1b}[2J") && output.contains("y") })
        #expect(!output.contains("\u{1b}[?1004h"))
        stream.send("\u{1b}[I")
        #expect(await eventually { host.log.counts["answer"] == 1 })
        #expect(host.log.counts["input"] == 1)
    }

    @Test("after a fitted attach, the fake host takes the size on input as Atelier does: only for what types something")
    func fittedInputTakesTheSizeOnlyWhenTyping() {
        for typing in ["y", "é", "\r", "\u{3}", "\u{7f}", "\u{8}", "\u{1b}\r", "\u{1b}[200~pasted\u{1b}[201~",
                       "\u{1b}[Ay"] {
            #expect(FakeHost.typesSomething(typing), "\(typing.debugDescription)")
        }
        for nothing in ["", "\u{1b}", "\t", "\u{4}", "\u{1b}[A", "\u{1b}OA", "\u{1b}[I", "\u{1b}[<64;10;5M",
                        "\u{1b}[?1;2c", "\u{1b}]11;rgb:0808/0808/0f0f\u{1b}\\", "\u{1b}x", "\u{85}"] {
            #expect(!FakeHost.typesSomething(nothing), "\(nothing.debugDescription)")
        }
    }

    @Test("an Atelier older than conversations: the session shows as its terminal, attached plain; Allow keeps it working")
    func olderAtelier() async throws {
        let (_, connection) = try await Self.conversing { $0.conversations = false }
        #expect(Self.session(connection, "s-refactor")?.ask == nil)
        let stream = connection.openConversation("s-refactor")
        #expect(await eventually { stream.phase == .unsupported })
        let terminal = connection.openTerminal("s-refactor", fit: true)
        terminal.setViewSize(TerminalSize(cols: 44, rows: 30))
        #expect(await eventually { terminal.phase == .live })
        #expect(terminal.ownsSize && terminal.hostSize == TerminalSize(cols: 44, rows: 30))

        let refactor = try #require(Self.session(connection, "s-refactor"))
        try await connection.answer(refactor, .allow)
        #expect(await eventually { Self.session(connection, "s-refactor")?.state == .running })
        try await Task.sleep(for: .milliseconds(150))
        #expect(Self.session(connection, "s-refactor")?.state == .running)
        #expect(Self.session(connection, "s-refactor")?.detail == "Bash npm test")
    }
}
