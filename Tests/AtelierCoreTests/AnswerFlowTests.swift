import Foundation
import Testing
@testable import Atelier
@testable import AtelierCore

@MainActor
@Suite("The answer sheet's flow: one Face ID per answer, never behind the lock")
struct AnswerFlowTests {
    /// The fake world's waiting permission: Refactor the sidebar wants `Bash npm test`.
    static func flow(_ choice: PermissionChoice = .allow) async throws -> (AnswerFlow, ComputerConnection) {
        let (model, id) = LinkActionsTests.paired()
        let connection = try #require(model.selectedConnection)
        #expect(await eventually { connection.hasFreshState })
        let request = AnswerRequest(computer: id, session: "s-refactor", wait: "w-refactor-1", choice: choice)
        return (AnswerFlow(request: request, connection: connection), connection)
    }

    /// Whether the prompt came up `count` times within a few seconds.
    static func asked(_ asks: AppLockTests.Asks, _ count: Int) async -> Bool {
        for _ in 0..<300 {
            if await asks.count == count { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await asks.count == count
    }

    @Test("a double tap asks once, and the sheet never stays stuck asking")
    func doubleTapAsksOnce() async throws {
        let (flow, _) = try await Self.flow()
        let asks = AppLockTests.Asks()
        let lock = AppLockTests.counting(asks, answer: .failure("Face not recognised"))
        let router = Router()
        // Both taps land before the first one's ask has started.
        flow.tap(.allow, lock: lock, router: router)
        flow.tap(.allow, lock: lock, router: router)
        #expect(await eventually { !flow.isBusy })
        try await Task.sleep(for: .milliseconds(200))
        #expect(flow.phase == .failed("Couldn't confirm it's you. Try again."), "stuck in \(flow.phase)")
        #expect(await asks.count == 1)
        // Not stuck: another tap asks again.
        flow.tap(.allow, lock: lock, router: router)
        #expect(await Self.asked(asks, 2))
    }

    @Test("a cancelled prompt leaves the sheet waiting for a tap")
    func cancelledPromptWaitsForATap() async throws {
        let (flow, _) = try await Self.flow()
        let asks = AppLockTests.Asks()
        let lock = AppLockTests.counting(asks, answer: .failure(nil))
        flow.tap(.deny, lock: lock, router: Router())
        #expect(await Self.asked(asks, 1))
        #expect(await eventually { flow.phase == .ready })
    }

    /// The lock and the app switcher's cover are drawn beneath sheets: a sheet that appears while the app is locked
    /// would show the session and its command over the lock.
    @Test("behind the lock, the sheet closes as it appears and asks nothing")
    func closesBehindTheLock() async throws {
        let (flow, connection) = try await Self.flow()
        let asks = AppLockTests.Asks()
        let lock = AppLockTests.counting(asks)
        #expect(lock.isLocked)
        #expect(!flow.appear(lock: lock, router: Router()), "the sheet stays over the lock")
        try await Task.sleep(for: .milliseconds(300))
        #expect(await asks.count == 0)
        #expect(flow.phase == .ready)
        #expect(connection.sessions.first { $0.id == "s-refactor" }?.answerableWait == "w-refactor-1")
    }

    @Test("unlocked, the sheet asks by itself as it appears")
    func asksAsItAppears() async throws {
        let (flow, _) = try await Self.flow()
        let asks = AppLockTests.Asks()
        let lock = AppLockTests.counting(asks, paired: false, answer: .failure(nil))
        #expect(!lock.isLocked)
        #expect(flow.appear(lock: lock, router: Router()))
        #expect(await Self.asked(asks, 1))
        #expect(await eventually { flow.phase == .ready })
    }
}
