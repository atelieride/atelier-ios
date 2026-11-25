import Foundation
import Testing
@testable import AtelierCore

@Suite("Live changes: which changes of the sessions were seen as they happened")
struct LiveChangesTests {
    func s(_ id: String, _ section: SessionSection) -> Session {
        Session(id: id, project: "p1", title: id, claude: true, state: .running, createdAt: 0, section: section)
    }

    @Test func theFirstSessionsAreNoChangeSeenLive() {
        var changes = LiveChanges()
        #expect(changes.update([s("a", .working)], period: 1, active: true) == .init(live: false, moves: [:]))
    }

    @Test func changesInTheSameOnlinePeriodAreLiveWithTheRowsThatMoved() {
        var changes = LiveChanges()
        _ = changes.update([s("a", .working), s("b", .idle)], period: 1, active: true)
        let change = changes.update([s("a", .review), s("b", .idle), s("c", .needs)], period: 1, active: true)
        // "c" is new, not moved; "b" stayed.
        #expect(change == .init(live: true, moves: ["a": .review]))
    }

    @Test func nothingNewIsNoChange() {
        var changes = LiveChanges()
        _ = changes.update([s("a", .working)], period: 1, active: true)
        #expect(changes.update([s("a", .working)], period: 1, active: true) == nil)
    }

    @Test func theFirstStateOfANewOnlinePeriodIsSilent() {
        var changes = LiveChanges()
        _ = changes.update([s("a", .working)], period: 1, active: true)
        // The computer was out of reach meanwhile: what changed then wasn't seen as it happened.
        #expect(changes.update([s("a", .review)], period: 2, active: true) == .init(live: false, moves: [:]))
        // The next state of that period is seen as it happens again.
        #expect(changes.update([s("a", .needs)], period: 2, active: true) == .init(live: true, moves: ["a": .needs]))
    }

    @Test func anUnchangedFirstStateStillOpensItsPeriod() {
        var changes = LiveChanges()
        _ = changes.update([s("a", .working)], period: 1, active: true)
        // Back with nothing new: no change, but the period is the current one from now on.
        #expect(changes.update([s("a", .working)], period: 2, active: true) == nil)
        #expect(changes.update([s("a", .review)], period: 2, active: true) == .init(live: true, moves: ["a": .review]))
    }

    @Test func changesWhileNotInFrontAreSilent() {
        var changes = LiveChanges()
        _ = changes.update([s("a", .working)], period: 1, active: true)
        #expect(changes.update([s("a", .review)], period: 1, active: false) == .init(live: false, moves: [:]))
    }
}
