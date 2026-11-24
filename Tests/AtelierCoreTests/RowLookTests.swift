import AtelierCore
import Foundation
import Testing

/// What a session row says of its background work and its next wake-up, as Atelier's sidebar row does.
@Suite("Row look")
struct RowLookTests {
    private func session(agents: Int? = nil, work: WorkCounts? = nil, wakeAt: Double? = nil) -> Session {
        Session(id: "s", project: "p", title: "t", claude: true, state: .running, createdAt: 0, agents: agents,
                work: work, wakeAt: wakeAt)
    }

    @Test("the host's work counts win; an older host's subagent count stands in; nothing without either")
    func work() {
        #expect(RowLook.work(session(agents: 3, work: WorkCounts(agents: 2, shells: 1))) == WorkCounts(agents: 2, shells: 1))
        #expect(RowLook.work(session(agents: 3)) == WorkCounts(agents: 3))
        #expect(RowLook.work(session()) == nil)
    }

    @Test("the work chip's words: each kind with its count, singular or plural, in the desktop's order")
    func workFull() {
        #expect(RowLook.workFull(WorkCounts(agents: 1, shells: 2)) == "1 agent · 2 shells")
        #expect(RowLook.workFull(WorkCounts(agents: 2, monitors: 1, tasks: 3)) == "2 agents · 1 monitor · 3 tasks")
        #expect(RowLook.workFull(WorkCounts(shells: 1, tasks: 1)) == "1 shell · 1 task")
    }

    @Test("the wake-up's clock time; none once it has passed or when none has a time")
    func wakeTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let day = DateComponents(year: 2026, month: 11, day: 24)
        let now = try #require(calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 8)))
        let wake = try #require(calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                                   hour: 23, minute: 30)))
        let at = wake.timeIntervalSince1970 * 1000
        #expect(RowLook.wakeTime(session(wakeAt: at), now: now, calendar: calendar) == "23:30")
        #expect(RowLook.wakeTime(session(wakeAt: now.timeIntervalSince1970 * 1000 - 60_000), now: now, calendar: calendar) == nil)
        #expect(RowLook.wakeTime(session(), now: now, calendar: calendar) == nil)
    }
}
