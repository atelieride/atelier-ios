import AtelierCore
import Foundation
import Testing

/// What a session row says of its background work and its next wake-up, as Atelier's sidebar row does.
@Suite("Row look")
struct RowLookTests {
    private func session(agents: Int? = nil, work: WorkCounts? = nil, scheduled: Int? = nil,
                         wakeAt: Double? = nil) -> Session {
        Session(id: "s", project: "p", title: "t", claude: true, state: .running, createdAt: 0, agents: agents,
                work: work, scheduled: scheduled, wakeAt: wakeAt)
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

    @Test("background work or a wake-up shows; neither, nothing")
    func showsBackground() {
        #expect(RowLook.showsBackground(session(work: WorkCounts(shells: 1))))
        #expect(RowLook.showsBackground(session(agents: 1)))
        #expect(RowLook.showsBackground(session(scheduled: 1)))
        #expect(!RowLook.showsBackground(session()))
    }

    @Test("the background in words: what runs, whether it still counts, the next wake-up")
    func backgroundWords() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 8)))
        let wake = now.addingTimeInterval(10.5 * 3600).timeIntervalSince1970 * 1000
        func words(_ s: Session) -> String { RowLook.backgroundWords(s, now: now, calendar: calendar) }
        #expect(words(session(work: WorkCounts(agents: 2, shells: 1))) == "In background: 2 agents, 1 shell")
        #expect(words(session(work: WorkCounts(shells: 1, idle: true)))
                == "Still running, no longer counted as work: 1 shell")
        #expect(words(session(work: WorkCounts(agents: 1), scheduled: 2, wakeAt: wake))
                == "In background: 1 agent. Wakes up at 18:30")
        #expect(words(session(scheduled: 1)) == "A wake-up is set")
        #expect(words(session(scheduled: 3)) == "3 wake-ups are set")
        #expect(words(session()) == "")
    }
}
