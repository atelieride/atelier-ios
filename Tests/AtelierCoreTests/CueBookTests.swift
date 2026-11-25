import Foundation
import Testing
@testable import AtelierCore

@Suite("The cue book: which rows owe a state cue")
struct CueBookTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    func s(_ id: String, _ state: SessionState, unread: Bool = false) -> Session {
        Session(id: id, project: "p1", title: id, claude: true, state: state, createdAt: 0, unread: unread)
    }

    @Test func firstSightIsSilent() {
        var b = CueBook()
        b.observe([s("a", .done, unread: true)], at: t0, active: true)
        #expect(b.take("a", at: t0) == nil)
    }

    @Test func finishingGivesTheWaveOnce() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .done, unread: true)], at: t0.addingTimeInterval(1), active: true)
        #expect(b.take("a", at: t0.addingTimeInterval(30)) == .done)
        #expect(b.take("a", at: t0.addingTimeInterval(31)) == nil)
    }

    @Test("a look at whether a cue is owed leaves it on the book; taking it clears the look too")
    func owesLooksWithoutTaking() {
        var b = CueBook()
        b.observe([s("a", .running), s("b", .running)], at: t0, active: true)
        b.observe([s("a", .waiting), s("b", .running)], at: t0.addingTimeInterval(1), active: true)
        #expect(b.owes("a") && !b.owes("b") && !b.owes("gone"))
        #expect(b.owes("a"), "looking took it")
        #expect(b.take("a", at: t0.addingTimeInterval(2)) == .waiting)
        #expect(!b.owes("a"))
    }

    @Test func finishingReadGivesNothing() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .done, unread: false)], at: t0.addingTimeInterval(1), active: true)
        #expect(b.take("a", at: t0.addingTimeInterval(2)) == nil)
    }

    @Test func waitingGivesTheBreaths() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .waiting)], at: t0.addingTimeInterval(1), active: true)
        #expect(b.take("a", at: t0.addingTimeInterval(2)) == .waiting)
        // Still waiting: no new transition, no new cue.
        b.observe([s("a", .waiting)], at: t0.addingTimeInterval(3), active: true)
        #expect(b.take("a", at: t0.addingTimeInterval(4)) == nil)
    }

    @Test func cueExpiresAfterTwoMinutes() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .waiting)], at: t0.addingTimeInterval(1), active: true)
        #expect(CueBook.expiry == 120)
        #expect(b.take("a", at: t0.addingTimeInterval(1 + 121)) == nil)
        // The expired cue is gone for good.
        #expect(b.take("a", at: t0.addingTimeInterval(2)) == nil)
    }

    @Test func backgroundChangesAreSilent() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .done, unread: true)], at: t0.addingTimeInterval(1), active: false)
        #expect(b.take("a", at: t0.addingTimeInterval(2)) == nil)
        // The state was recorded, so staying done is no transition either.
        b.observe([s("a", .done, unread: true)], at: t0.addingTimeInterval(3), active: true)
        #expect(b.take("a", at: t0.addingTimeInterval(4)) == nil)
    }

    @Test func aSilentObservationKeepsTheCuesOfUnchangedSessions() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .waiting)], at: t0.addingTimeInterval(1), active: true)
        // A short absence (the app in the background, a reconnect): "a" is still waiting, its cue still owed.
        b.observe([s("a", .waiting)], at: t0.addingTimeInterval(2), active: false)
        #expect(b.take("a", at: t0.addingTimeInterval(3)) == .waiting)
    }

    @Test func aSilentChangeDropsThatSessionsCueOnly() {
        var b = CueBook()
        b.observe([s("a", .running), s("b", .running)], at: t0, active: true)
        b.observe([s("a", .waiting), s("b", .done, unread: true)], at: t0.addingTimeInterval(1), active: true)
        // Meanwhile "a" was answered: its breaths would be about a wait that is over. "b" didn't change.
        b.observe([s("a", .running), s("b", .done, unread: true)], at: t0.addingTimeInterval(2), active: false)
        #expect(b.take("a", at: t0.addingTimeInterval(3)) == nil)
        #expect(b.take("b", at: t0.addingTimeInterval(3)) == .done)
    }

    @Test(arguments: [true, false])
    func aDoneCueGoesOnceItsSessionIsRead(seenLive: Bool) {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .done, unread: true)], at: t0.addingTimeInterval(1), active: true)
        // Looked at on the computer, as it happened or while the app was away: still done, but read.
        b.observe([s("a", .done, unread: false)], at: t0.addingTimeInterval(2), active: seenLive)
        #expect(b.take("a", at: t0.addingTimeInterval(3)) == nil)
    }

    @Test func aSessionGoneWhileAwayTakesItsCue() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .done, unread: true)], at: t0.addingTimeInterval(1), active: true)
        b.observe([], at: t0.addingTimeInterval(2), active: false)
        b.observe([s("a", .done, unread: true)], at: t0.addingTimeInterval(3), active: true)
        #expect(b.take("a", at: t0.addingTimeInterval(4)) == nil)
    }

    @Test func cueGoesWithItsSession() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .done, unread: true)], at: t0.addingTimeInterval(1), active: true)
        b.observe([], at: t0.addingTimeInterval(2), active: true)
        #expect(b.take("a", at: t0.addingTimeInterval(3)) == nil)
        // A new "a" is a first sight: recorded, no cue.
        b.observe([s("a", .done, unread: true)], at: t0.addingTimeInterval(4), active: true)
        #expect(b.take("a", at: t0.addingTimeInterval(5)) == nil)
    }

    @Test func waitingAfterDoneStillBreathes() {
        var b = CueBook()
        b.observe([s("a", .done)], at: t0, active: true)
        b.observe([s("a", .waiting)], at: t0.addingTimeInterval(1), active: true)
        #expect(b.take("a", at: t0.addingTimeInterval(2)) == .waiting)
    }

    @Test func staleCueGoesWhenTheStateMovesOn() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .waiting)], at: t0.addingTimeInterval(1), active: true)
        b.observe([s("a", .running)], at: t0.addingTimeInterval(2), active: true)
        #expect(b.take("a", at: t0.addingTimeInterval(3)) == nil)
    }

    @Test func newerCueReplacesTheOlder() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .waiting)], at: t0.addingTimeInterval(1), active: true)
        b.observe([s("a", .running)], at: t0.addingTimeInterval(2), active: true)
        b.observe([s("a", .done, unread: true)], at: t0.addingTimeInterval(100), active: true)
        // Counted from the newer change: 100 + 100 s is past the older cue's expiry but not the newer's.
        #expect(b.take("a", at: t0.addingTimeInterval(200)) == .done)
    }

    @Test func cueIsTakenAtExactlyTheExpiryAndGoneJustAfter() {
        var b = CueBook()
        b.observe([s("a", .running)], at: t0, active: true)
        b.observe([s("a", .waiting)], at: t0, active: true)
        var late = b
        #expect(b.take("a", at: t0.addingTimeInterval(120)) == .waiting)
        #expect(late.take("a", at: t0.addingTimeInterval(120.001)) == nil)
    }
}
