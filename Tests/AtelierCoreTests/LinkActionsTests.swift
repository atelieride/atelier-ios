import Foundation
import Testing
@testable import Atelier
@testable import AtelierCore

@MainActor
@Suite("Links into the app: the router waits for the computer's fresh state, then acts")
struct LinkActionsTests {
    /// A model paired with a fake host, its connection started unless `started` is false.
    static func paired(unreachable: Bool = false, usageLag: Duration = .zero, createLag: Duration = .zero,
                       started: Bool = true) -> (AppModel, UUID) {
        let (model, ids) = paired(computers: 1, unreachable: unreachable, usageLag: usageLag, createLag: createLag,
                                  started: started)
        return (model, ids[0])
    }

    /// A model paired `computers` times with one fake host (the last one paired is shown), its connection started
    /// unless `started` is false; the computers' ids in the order they were paired.
    static func paired(computers: Int, unreachable: Bool = false, usageLag: Duration = .zero,
                       createLag: Duration = .zero, started: Bool = true) -> (AppModel, [UUID]) {
        var options = FakeHostTests.options()
        options.unreachable = unreachable
        options.usageLag = usageLag
        options.createLag = createLag
        let host = FakeHost(options: options)
        let records = (0..<computers).map { index in
            VaultRecord(
                computer: PairedComputer(id: UUID(), name: host.name, platform: "darwin", roomId: FakeHost.roomId,
                                         relay: try! RelayEndpoint(validating: "http://localhost:8787", policy: .debug),
                                         hostKey: host.hostKey, pairedAt: Date().addingTimeInterval(Double(index))),
                deviceKey: Data(repeating: 7, count: 32))
        }
        let model = FakeHostTests.model(host: host, vault: InMemoryVault(records))
        if started { model.startSelected() }
        return (model, records.map(\.computer.id))
    }

    @Test("needs: the sheet and the terminal go, the list shows")
    func needsShowsTheList() async {
        let (model, _) = Self.paired()
        let router = Router()
        router.sheet = .settings
        router.openSessionID = "s-zsh"
        await router.handle(.needs(computer: nil), model: model)
        #expect(router.sheet == nil)
        #expect(router.openSessionID == nil)
        #expect(router.alert == nil)
    }

    @Test("usage: every account's limits come up in their sheet")
    func usageShowsTheLimits() async {
        let (model, id) = Self.paired()
        let router = Router()
        router.openSessionID = "s-zsh"
        await router.handle(.usage(computer: id), model: model)
        #expect(router.sheet?.id == "usage")
        #expect(router.alert == nil)
    }

    @Test("open: a session the computer no longer lists says it has ended")
    func endedSessionSaysSo() async {
        let (model, id) = Self.paired()
        let router = Router()
        await router.handle(.open(computer: id, session: "s-gone"), model: model)
        #expect(router.openSessionID == nil)
        #expect(router.alert?.message == "That session has ended.")
    }

    @Test("a computer that isn't paired any more says so")
    func unpairedComputerSaysSo() async {
        let (model, _) = Self.paired()
        let router = Router()
        await router.handle(.open(computer: UUID(), session: "s-refactor"), model: model)
        #expect(router.openSessionID == nil)
        #expect(router.alert?.message == "That computer is no longer paired.")
    }

    @Test("a computer that never comes online: after the wait, an alert, and nothing done")
    func unreachableSaysSo() async {
        let (model, id) = Self.paired(unreachable: true)
        let router = Router()
        router.linkWait = .milliseconds(300)
        await router.handle(.new(computer: id, project: "p-notes", kind: .claude, account: nil), model: model)
        #expect(router.alert?.message == "Couldn't reach Studio Mac.")
        #expect(router.openSessionID == nil)
    }

    @Test("a newer link replaces one still waiting for the computer")
    func newerLinkCancelsOlder() async throws {
        let (model, id) = Self.paired()
        let connection = try #require(model.selectedConnection)
        let router = Router()
        router.open(AtelierLink.new(computer: id, project: "p-notes", kind: .terminal, account: nil).url, model: model)
        router.open(AtelierLink.open(computer: id, session: "s-zsh").url, model: model)
        #expect(await eventually { router.openSessionID == "s-zsh" })
        // Long enough for the first link to have created its session, had it gone on.
        try await Task.sleep(for: .milliseconds(300))
        #expect(router.openSessionID == "s-zsh")
        #expect(!connection.sessions.contains { $0.id.hasPrefix("s-new") })
    }

    @Test("a pairing link replaces a waiting link too")
    func pairingLinkCancelsAWaitingOne() async throws {
        let (model, id) = Self.paired(unreachable: true)
        let router = Router()
        router.linkWait = .milliseconds(200)
        router.open(AtelierLink.open(computer: id, session: "s-zsh").url, model: model)
        router.open(try #require(URL(string: "atelier://pair?v=9")), model: model)
        #expect(router.alert?.title == "Can't pair")
        // Past the first link's wait: it doesn't say it couldn't reach the computer.
        try await Task.sleep(for: .milliseconds(400))
        #expect(router.alert?.title == "Can't pair")
    }

    @Test("going to the background drops a waiting link: nothing happens, nothing is said, on coming back")
    func backgroundDropsAWaitingLink() async throws {
        let (model, id) = Self.paired(unreachable: true)
        let router = Router()
        router.linkWait = .milliseconds(200)
        router.open(AtelierLink.open(computer: id, session: "s-zsh").url, model: model)
        router.dropPendingLink()
        try await Task.sleep(for: .milliseconds(400))
        #expect(router.alert == nil)
        #expect(router.openSessionID == nil)
    }

    /// Widgets follow the computer the app shows, but a link names its own (a notice's tap, or a widget drawn before
    /// the app switched computers).
    @Test("a link naming the other paired computer shows that one; the link still waiting on the first is dropped")
    func linkNamingTheOtherComputer() async throws {
        let (model, ids) = Self.paired(computers: 2)
        let shown = try #require(model.selectedComputerID)
        let other = try #require(ids.first { $0 != shown })
        let router = Router()
        router.open(AtelierLink.open(computer: shown, session: "s-zsh").url, model: model)
        router.open(AtelierLink.open(computer: other, session: "s-refactor").url, model: model)
        #expect(await eventually { model.selectedComputerID == other })
        #expect(await eventually { router.openSessionID == "s-refactor" })
        // Long enough for the first link to have opened its session, had it gone on.
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.selectedComputerID == other)
        #expect(router.openSessionID == "s-refactor")
        #expect(router.alert == nil)
    }

    // MARK: New sessions: only in listed projects, on listed accounts

    @Test("new: a project the computer doesn't list is refused, and nothing starts")
    func unknownProjectSaysSo() async throws {
        let (model, id) = Self.paired()
        let connection = try #require(model.selectedConnection)
        let router = Router()
        await router.handle(.new(computer: id, project: "p-gone", kind: .claude, account: nil), model: model)
        #expect(router.alert?.message == "That project isn't on Studio Mac any more.")
        #expect(router.openSessionID == nil)
        #expect(!connection.sessions.contains { $0.id.hasPrefix("s-new") })
    }

    @Test("new: an account the computer doesn't list is refused, and nothing starts on another one")
    func unknownAccountSaysSo() async throws {
        let (model, id) = Self.paired()
        let connection = try #require(model.selectedConnection)
        let router = Router()
        await router.handle(.new(computer: id, project: "p-notes", kind: .claude, account: "a-gone"), model: model)
        #expect(router.alert?.message == "That account isn't set up on Studio Mac.")
        #expect(router.openSessionID == nil)
        #expect(!connection.sessions.contains { $0.id.hasPrefix("s-new") })
    }

    @Test("new: the accounts come after the state; a listed one is waited for, then used")
    func waitsForTheAccounts() async throws {
        let (model, id) = Self.paired(usageLag: .milliseconds(300))
        let connection = try #require(model.selectedConnection)
        let router = Router()
        await router.handle(.new(computer: id, project: "p-notes", kind: .claude, account: "a-work"), model: model)
        #expect(router.alert == nil)
        let opened = try #require(router.openSessionID)
        #expect(await eventually { connection.sessions.first { $0.id == opened }?.account == "a-work" })
    }

    /// A New session control tapped twice from Control Center (the app stays in the foreground): the second link
    /// arrives while the first one's session is being started on the computer.
    @Test("new: the same link again while its session is being started starts no second one")
    func repeatedNewLinkStartsOneSession() async throws {
        // A slow Mac: the create stays in flight for a while.
        let (model, id) = Self.paired(createLag: .milliseconds(400))
        let connection = try #require(model.selectedConnection)
        #expect(await eventually { connection.hasFreshState })
        let router = Router()
        let link = AtelierLink.new(computer: id, project: "p-notes", kind: .terminal, account: nil)
        router.open(link.url, model: model)
        // The first create has gone out and waits for its answer.
        try await Task.sleep(for: .milliseconds(150))
        router.open(link.url, model: model)
        // The first one, not cancelled, opens its session.
        #expect(await eventually { router.openSessionID?.hasPrefix("s-new") == true })
        // Long enough for a second create to have come back.
        try await Task.sleep(for: .milliseconds(1200))
        let started = connection.sessions.filter { $0.id.hasPrefix("s-new") }
        #expect(started.count == 1, "\(started.map(\.id))")
        #expect(router.openSessionID == started.first?.id)
        #expect(router.alert == nil)
    }

    // MARK: The app lock

    @Test("a link waits, with no time limit, for the app lock to open; then the connection's wait starts")
    func waitsForTheAppLock() async throws {
        let (model, id) = Self.paired()
        let connection = try #require(model.selectedConnection)
        let lock = AppLockTests.lock(paired: true)
        #expect(lock.isLocked)
        let router = Router()
        router.lock = lock
        router.linkWait = .milliseconds(300)
        router.open(AtelierLink.new(computer: id, project: "p-notes", kind: .claude, account: nil).url, model: model)
        // Longer than the connection's wait: still nothing done, nothing said.
        try await Task.sleep(for: .milliseconds(600))
        #expect(router.alert == nil)
        #expect(router.openSessionID == nil)
        #expect(!connection.sessions.contains { $0.id.hasPrefix("s-new") })
        await lock.unlock()
        #expect(await eventually { router.openSessionID?.hasPrefix("s-new") == true })
        #expect(router.alert == nil)
    }

    /// A widget's link reaches the app while it is still inactive on its way back from the background, before the
    /// lock has decided whether to come back: it waits for that decision, and then for the unlock.
    @Test("on the way back from the background, a link waits for the relock to be decided, then for the unlock")
    func waitsForTheRelockDecision() async throws {
        let (model, id) = Self.paired()
        let connection = try #require(model.selectedConnection)
        let lock = AppLockTests.lock(paired: true)
        await lock.unlock()
        let router = Router()
        router.lock = lock
        lock.didEnterBackground()
        router.open(AtelierLink.new(computer: id, project: "p-notes", kind: .claude, account: nil).url, model: model)
        // Back from the background but not active yet: nothing done, whatever the connection does meanwhile.
        try await Task.sleep(for: .milliseconds(500))
        #expect(router.openSessionID == nil)
        #expect(!connection.sessions.contains { $0.id.hasPrefix("s-new") }, "the link acted before the relock")
        // Active: past the relock delay, the lock is back; the link still waits.
        lock.willEnterForeground()
        #expect(lock.isLocked)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!connection.sessions.contains { $0.id.hasPrefix("s-new") }, "the link acted behind the lock")
        await lock.unlock()
        #expect(await eventually { router.openSessionID?.hasPrefix("s-new") == true })
        #expect(router.alert == nil)
    }

    @Test("a lock that came back while the link waited for its computer is waited for again before acting")
    func waitsForTheLockAgainBeforeActing() async throws {
        // Not started: the link waits for the connection.
        let (model, id) = Self.paired(started: false)
        let connection = try #require(model.selectedConnection)
        let lock = AppLockTests.lock(paired: true)
        await lock.unlock()
        let router = Router()
        router.lock = lock
        router.open(AtelierLink.new(computer: id, project: "p-notes", kind: .claude, account: nil).url, model: model)
        try await Task.sleep(for: .milliseconds(200))
        // The lock comes back meanwhile, then the computer answers.
        AppLockTests.leaveAndComeBack(lock)
        #expect(lock.isLocked)
        model.startSelected()
        #expect(await eventually { connection.hasFreshState })
        try await Task.sleep(for: .milliseconds(300))
        #expect(router.openSessionID == nil)
        #expect(!connection.sessions.contains { $0.id.hasPrefix("s-new") }, "the link acted behind the lock")
        await lock.unlock()
        #expect(await eventually { router.openSessionID?.hasPrefix("s-new") == true })
    }

    // MARK: Answers: a Face ID confirmation of that very request

    @Test("answer: the confirmation of that very request comes up, and the link alone sends nothing")
    func answerShowsTheConfirmation() async throws {
        let (model, id) = Self.paired()
        let connection = try #require(model.selectedConnection)
        let router = Router()
        await router.handle(.answer(computer: id, session: "s-refactor", wait: "w-refactor-1", choice: .deny),
                            model: model)
        guard case .answer(let request)? = router.sheet else {
            Issue.record("no confirmation: \(router.sheet?.id ?? "no sheet")")
            return
        }
        #expect(request == AnswerRequest(computer: id, session: "s-refactor", wait: "w-refactor-1", choice: .deny))
        #expect(router.alert == nil)
        #expect(router.openSessionID == nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(connection.sessions.first { $0.id == "s-refactor" }?.answerableWait == "w-refactor-1")
    }

    @Test("answer: a session the computer no longer lists says it has ended, and nothing comes up")
    func answerForAnEndedSession() async {
        let (model, id) = Self.paired()
        let router = Router()
        await router.handle(.answer(computer: id, session: "s-gone", wait: "w-gone-1", choice: .allow), model: model)
        #expect(router.sheet == nil)
        #expect(router.alert == Router.Alert(title: "Can't answer", message: "That session has ended."))
    }

    /// Behind the lock, the Face ID that unlocks the app counts for the answer the link brings. The computer may
    /// take a while to answer after the unlock (up to the link's wait): the credit counts from when the link's waits
    /// end, so a slow computer doesn't cost a second Face ID.
    @Test("answer: the unlock's Face ID counts for it however long the computer took after the unlock")
    func unlockCountsAfterASlowComputer() async throws {
        let (model, id) = Self.paired(started: false)
        let asks = AppLockTests.Asks()
        let lock = AppLockTests.counting(asks, confirmGrace: .milliseconds(300))
        let router = Router()
        router.lock = lock
        router.open(AtelierLink.answer(computer: id, session: "s-refactor", wait: "w-refactor-1", choice: .allow).url,
                    model: model)
        await lock.unlock()
        #expect(await asks.count == 1)
        // The computer answers well after the unlock's grace has run out.
        try await Task.sleep(for: .milliseconds(500))
        model.startSelected()
        #expect(await eventually { if case .answer? = router.sheet { true } else { false } })
        // The sheet's own ask as it appears: the unlock counts, once.
        #expect(await lock.confirm(AppLockTests.reason, automatic: true) == .success)
        #expect(await asks.count == 1, "asked for Face ID again")
        #expect(await lock.confirm(AppLockTests.reason, automatic: true) == .success)
        #expect(await asks.count == 2, "the unlock counted twice")
    }

    @Test("answer: a link that arrives while the app is already unlocked asks its own Face ID")
    func answerWhileUnlockedAsks() async throws {
        let (model, id) = Self.paired()
        let asks = AppLockTests.Asks()
        let lock = AppLockTests.counting(asks)
        // Unlocked a moment ago, well inside the grace, then the link arrives.
        await lock.unlock()
        #expect(await asks.count == 1)
        let router = Router()
        router.lock = lock
        await router.handle(.answer(computer: id, session: "s-refactor", wait: "w-refactor-1", choice: .allow),
                            model: model)
        guard case .answer? = router.sheet else {
            Issue.record("no confirmation: \(router.sheet?.id ?? "no sheet")")
            return
        }
        #expect(await lock.confirm(AppLockTests.reason, automatic: true) == .success)
        #expect(await asks.count == 2, "the earlier unlock confirmed this answer")
    }

    @Test("a request is current only while its session waits for that same wait")
    func currentRequest() async throws {
        let (model, id) = Self.paired()
        let connection = try #require(model.selectedConnection)
        #expect(await eventually { connection.hasFreshState })
        let request = AnswerRequest(computer: id, session: "s-refactor", wait: "w-refactor-1", choice: .allow)
        let session = try #require(request.current(in: connection))
        #expect(session.id == "s-refactor")
        #expect(AnswerRequest(computer: id, session: "s-refactor", wait: "w-stale", choice: .allow)
            .current(in: connection) == nil)
        // Working, not waiting.
        #expect(AnswerRequest(computer: id, session: "s-tests", wait: "w-refactor-1", choice: .allow)
            .current(in: connection) == nil)
        // Answered: the request is gone.
        try await connection.answer(session, .deny)
        #expect(await eventually { request.current(in: connection) == nil })
    }

    @Test("the Face ID prompt names the request and the session")
    func reasons() async throws {
        let (model, id) = Self.paired()
        let connection = try #require(model.selectedConnection)
        #expect(await eventually { connection.hasFreshState })
        var session = try #require(
            AnswerRequest(computer: id, session: "s-refactor", wait: "w-refactor-1", choice: .allow)
                .current(in: connection))
        #expect(AnswerRequest.reason(.allow, for: session) == "Allow Bash npm test for Refactor the sidebar?")
        #expect(AnswerRequest.reason(.deny, for: session) == "Deny Bash npm test for Refactor the sidebar?")
        session.permission = nil
        #expect(AnswerRequest.reason(.allow, for: session) == "Answer Refactor the sidebar's request?")
    }
}
