import Foundation
import Testing
@testable import AtelierCore

@Suite("Control center: the counters' sessions and the accounts' headline")
struct ControlCenterTests {
    static func session(_ id: String, project: String = "p1", claude: Bool = true, state: SessionState,
                        waitingFor: WaitingFor? = nil, unread: Bool = false, last: Double? = nil,
                        created: Double = 0) -> Session {
        Session(id: id, project: project, title: id, claude: claude, state: state, waitingFor: waitingFor,
                createdAt: created, unread: unread, lastMessageAt: last)
    }

    static func ids(_ sessions: [Session]) -> [String] { sessions.map(\.id) }

    @Test("counts Claude sessions of open windows by section")
    func bySection() {
        let sessions = [
            Self.session("wait", state: .waiting, waitingFor: .permission),
            Self.session("fail", state: .error),
            Self.session("run", state: .running),
            Self.session("done", state: .done, unread: true),
            Self.session("seen", state: .done),
            Self.session("idle", state: .idle),
            Self.session("shell", claude: false, state: .running),
            Self.session("closed", project: "p2", state: .waiting, waitingFor: .question),
        ]
        let counts = ControlCounts(sessions: sessions, open: ["p1"])
        #expect(Set(Self.ids(counts[.needs])) == ["wait", "fail"])
        #expect(Self.ids(counts[.working]) == ["run"])
        #expect(Self.ids(counts[.review]) == ["done"])
    }

    @Test("needs puts waits before errors, the longest waiting first")
    func needsOrder() {
        let sessions = [
            Self.session("error-old", state: .error, last: 10),
            Self.session("question-new", state: .waiting, waitingFor: .question, last: 300),
            Self.session("permission-old", state: .waiting, waitingFor: .permission, last: 100),
            Self.session("no-time", state: .waiting, waitingFor: .permission, created: 200),
        ]
        let counts = ControlCounts(sessions: sessions, open: ["p1"])
        #expect(Self.ids(counts[.needs]) == ["permission-old", "no-time", "question-new", "error-old"])
    }

    @Test("working and review put the newest activity first")
    func newestFirst() {
        let sessions = [
            Self.session("run-old", state: .running, last: 10),
            Self.session("run-new", state: .running, last: 50),
            Self.session("done-old", state: .done, unread: true, last: 5),
            Self.session("done-new", state: .done, unread: true, created: 40),
        ]
        let counts = ControlCounts(sessions: sessions, open: ["p1"])
        #expect(Self.ids(counts[.working]) == ["run-new", "run-old"])
        #expect(Self.ids(counts[.review]) == ["done-new", "done-old"])
    }

    static let now = 1_000_000.0

    static func account(_ id: String, five: Double?, seven: Double? = nil, fiveResets: Double = now + 3_600_000,
                        sevenResets: Double = now + 86_400_000) -> Account {
        Account(id: id, name: id, fiveHour: five.map { Account.Window(pct: $0, resetsAt: fiveResets) },
                sevenDay: seven.map { Account.Window(pct: $0, resetsAt: sevenResets) })
    }

    @Test("the headline is an account at its limit, else the one closest to a limit, its week counted too")
    func headline() {
        let calm = [Self.account("a", five: 34, seven: 70), Self.account("b", five: 82)]
        #expect(AccountsHeadline.of(calm, now: Self.now) == .busiest(calm[1], pct: 82, window: .fiveHour))
        // A week nearly used up counts as much as five hours: it is the closer limit here.
        let week = [Self.account("a", five: 34, seven: 95), Self.account("b", five: 82)]
        #expect(AccountsHeadline.of(week, now: Self.now) == .busiest(week[0], pct: 95, window: .sevenDay))

        // A week at its limit counts as much as five hours at theirs; the soonest back comes first.
        let spent = [Self.account("a", five: 62),
                     Self.account("b", five: 40, seven: 100, sevenResets: Self.now + 7_200_000),
                     Self.account("c", five: 100, fiveResets: Self.now + 2_280_000)]
        #expect(AccountsHeadline.of(spent, now: Self.now) == .atLimit(spent[2], resetsAt: Self.now + 2_280_000))
        #expect(spent[1].limit(now: Self.now)?.resetsAt == Self.now + 7_200_000)
        // Both windows used up: the account is back only once both have reset.
        let both = Self.account("d", five: 100, seven: 100, fiveResets: Self.now + 2_280_000,
                                sevenResets: Self.now + 172_800_000)
        #expect(both.limit(now: Self.now)?.resetsAt == Self.now + 172_800_000)
        #expect(spent[0].limit(now: Self.now) == nil)
    }

    @Test("a reset's clock time: today's alone, then tomorrow, then the weekday, in English and 24 hours")
    func resetClock() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Rome"))
        // Thursday 2026-11-26, 10:00 in Rome.
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 10)))
        func at(_ days: Int, _ hour: Int, _ minute: Int) -> Double {
            let day = calendar.date(byAdding: .day, value: days, to: now)!
            let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
            return date.timeIntervalSince1970 * 1000
        }
        #expect(ResetClock.text(at(0, 16, 40), now: now, calendar: calendar) == "at 16:40")
        #expect(ResetClock.text(at(1, 9, 5), now: now, calendar: calendar) == "tomorrow at 09:05")
        #expect(ResetClock.text(at(3, 9, 0), now: now, calendar: calendar) == "Sunday at 09:00")
        // A week from now falls on today's weekday: "next", so it doesn't read as today.
        #expect(ResetClock.text(at(7, 9, 0), now: now, calendar: calendar) == "next Thursday at 09:00")
    }

    @Test("a project's name in a narrow row: whole up to 16 characters, else cut with an ellipsis")
    func shortProjectName() {
        #expect(ProjectLabel.short("aurora-web") == "aurora-web")
        #expect(ProjectLabel.short("sixteen-chars-ok") == "sixteen-chars-ok")
        #expect(ProjectLabel.short("a-very-long-project-name") == "a-very-long-pro…")
    }

    @Test("no headline when no account has a live window")
    func noHeadline() {
        let gone = [Self.account("a", five: 100, seven: 50, fiveResets: Self.now - 1, sevenResets: Self.now - 1)]
        #expect(AccountsHeadline.of(gone, now: Self.now) == nil)
        #expect(gone[0].limit(now: Self.now) == nil)
        #expect(AccountsHeadline.of([], now: Self.now) == nil)
        // Only the week still running (the five hours reset, so a new window starts empty): the week is the closer.
        let weekOnly = [Self.account("a", five: 90, seven: 30, fiveResets: Self.now - 1)]
        #expect(AccountsHeadline.of(weekOnly, now: Self.now) == .busiest(weekOnly[0], pct: 30, window: .sevenDay))
    }
}
