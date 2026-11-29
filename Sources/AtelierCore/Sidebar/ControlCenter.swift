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

/// What the folded accounts row says: an account at one of its limits (the soonest back), else the one that used the
/// most of its 5 hours. Nothing when no account has a window still running.
public enum AccountsHeadline: Equatable, Sendable {
    case atLimit(Account, resetsAt: Double)
    /// `pct`: its 5 hours used, 0 once that window has reset.
    case busiest(Account, pct: Double)

    public static func of(_ accounts: [Account], now: Double) -> AccountsHeadline? {
        let live = accounts.filter { $0.hasUsage(at: now) }
        let spent = live.compactMap { account in account.limit(now: now).map { (account, $0.resetsAt) } }
        if let first = spent.min(by: { $0.1 < $1.1 }) { return .atLimit(first.0, resetsAt: first.1) }
        let used = live.map { ($0, $0.fiveHourUsed(now: now)) }
        guard let top = used.max(by: { $0.1 < $1.1 }) else { return nil }
        // `max` keeps the last of equals: the first listed wins a tie, as on the computer.
        let first = used.first { $0.1 == top.1 } ?? top
        return .busiest(first.0, pct: first.1)
    }
}

extension Account {
    /// A window still running and used up, the soonest to reset when both are.
    public func limit(now: Double) -> Window? {
        [fiveHour, sevenDay].compactMap { $0 }
            .filter { $0.resetsAt > now && $0.pct >= 100 }
            .min { $0.resetsAt < $1.resetsAt }
    }

    /// How much of the 5 hours is used: 0 once the window has reset (a new one starts empty).
    public func fiveHourUsed(now: Double) -> Double {
        guard let window = fiveHour, window.resetsAt > now else { return 0 }
        return window.pct
    }
}
