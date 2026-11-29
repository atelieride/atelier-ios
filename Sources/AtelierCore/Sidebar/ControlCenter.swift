import Foundation

/// One of the home's counters, by the sidebar section it counts (protocol §6.1 `section`).
public enum ControlKind: String, CaseIterable, Identifiable, Sendable {
    /// A permission, a question, or an error other than a usage limit.
    case needs
    /// Running, or paused at a usage limit.
    case working
    /// Done and not looked at yet.
    case review

    public var id: String { rawValue }

    var section: SessionSection {
        switch self {
        case .needs: .needs
        case .working: .working
        case .review: .review
        }
    }
}

/// The sessions behind each of the home's counters: the Claude sessions of the windows the list shows (a plain
/// terminal running a server would "work" for good), in the order their popup lists them. Waits come before errors,
/// the longest waiting first; working and finished sessions put the newest activity first.
public struct ControlCounts: Equatable, Sendable {
    private var lists: [ControlKind: [Session]]

    /// `open`: the projects whose window the list shows.
    public init(sessions: [Session], open: Set<String>) {
        let shown = sessions.filter { $0.claude && open.contains($0.project) }
        var lists: [ControlKind: [Session]] = [:]
        for kind in ControlKind.allCases {
            let mine = shown.filter { $0.section == kind.section }
            switch kind {
            case .needs:
                lists[kind] = mine.sorted { a, b in
                    let (aWaits, bWaits) = (a.state == .waiting, b.state == .waiting)
                    if aWaits != bWaits { return aWaits }
                    return Self.when(a) < Self.when(b)
                }
            case .working, .review:
                lists[kind] = mine.sorted { Self.when($0) > Self.when($1) }
            }
        }
        self.lists = lists
    }

    public subscript(kind: ControlKind) -> [Session] { lists[kind] ?? [] }

    /// When the session last moved: its last prompt or reply, else its start.
    private static func when(_ session: Session) -> Double { session.lastMessageAt ?? session.createdAt }
}

/// One of an account's two usage windows.
public enum UsageWindow: Sendable {
    case fiveHour, sevenDay
}

/// What the folded accounts row says: an account at one of its limits (the soonest back), else the one closest to a
/// limit, its 5 hours or its week, whichever is used the more. Nothing when no account has a window still running.
public enum AccountsHeadline: Equatable, Sendable {
    case atLimit(Account, resetsAt: Double)
    /// `pct`: how much of `window` is used (the 5 hours count 0 once their window has reset).
    case busiest(Account, pct: Double, window: UsageWindow)

    public static func of(_ accounts: [Account], now: Double) -> AccountsHeadline? {
        let live = accounts.filter { $0.hasUsage(at: now) }
        let spent = live.compactMap { account in account.limit(now: now).map { (account, $0.resetsAt) } }
        if let first = spent.min(by: { $0.1 < $1.1 }) { return .atLimit(first.0, resetsAt: first.1) }
        let closest = live.map { account in (account, account.closestLimit(now: now)) }
        guard let top = closest.max(by: { $0.1.pct < $1.1.pct }) else { return nil }
        // `max` keeps the last of equals: the first listed wins a tie, as on the computer.
        let first = closest.first { $0.1.pct == top.1.pct } ?? top
        return .busiest(first.0, pct: first.1.pct, window: first.1.window)
    }
}

extension Account {
    /// A window still running and used up; with both used up, the later to reset: the account is back only then.
    public func limit(now: Double) -> Window? {
        [fiveHour, sevenDay].compactMap { $0 }
            .filter { $0.resetsAt > now && $0.pct >= 100 }
            .max { $0.resetsAt < $1.resetsAt }
    }

    /// How much of the 5 hours is used: 0 once the window has reset (a new one starts empty).
    public func fiveHourUsed(now: Double) -> Double {
        guard let window = fiveHour, window.resetsAt > now else { return 0 }
        return window.pct
    }

    /// The window nearer its limit, the 5 hours on a tie (they come back sooner).
    public func closestLimit(now: Double) -> (pct: Double, window: UsageWindow) {
        let five = fiveHourUsed(now: now)
        guard let week = sevenDay, week.resetsAt > now, week.pct > five else { return (five, .fiveHour) }
        return (week.pct, .sevenDay)
    }
}

/// A project's name in a narrow row, beside a title that gives way first.
public enum ProjectLabel {
    /// Up to 16 characters, else its first 15 and "…".
    public static func short(_ name: String) -> String {
        name.count > 16 ? name.prefix(15) + "…" : name
    }
}

/// When a limit resets, by the clock: "at 16:40" today, "tomorrow at 09:05", then the weekday ("Sunday at 09:00").
/// English words and a 24-hour clock, as the rows' wake-up times.
public enum ResetClock {
    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    public static func text(_ resetsAt: Double, now: Date, calendar: Calendar = .current) -> String {
        let date = Date(timeIntervalSince1970: resetsAt / 1000)
        let parts = calendar.dateComponents([.hour, .minute, .weekday], from: date)
        let clock = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        if calendar.isDate(date, inSameDayAs: now) { return "at \(clock)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "tomorrow at \(clock)"
        }
        let weekday = weekdays[((parts.weekday ?? 1) - 1) % 7]
        // A week from now falls on today's weekday: said plainly, it would read as today.
        let sameWeekday = calendar.component(.weekday, from: now) == parts.weekday
        return "\(sameWeekday ? "next " : "")\(weekday) at \(clock)"
    }
}
