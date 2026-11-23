import AtelierCore
import Foundation

/// Snapshots to draw widgets from without a computer: the widget's placeholder, the system's widget gallery before
/// any pairing, and the app's Debug gallery. `sample` is the everyday case every widget is designed around; the
/// others are the cases a widget must survive.
enum WidgetFixtures {
    /// Every fixture's name, in the order the gallery shows them.
    static let names = ["sample", "patchedWaiting", "allClear", "crowded", "stale", "empty"]

    /// The fixture called `name` as it is at `now`; nil for `empty` (nothing paired) and for a name it doesn't know.
    static func named(_ name: String, at now: Date) -> WidgetSnapshot? {
        switch name {
        case "sample": sample(at: now)
        case "patchedWaiting": patchedWaiting(at: now)
        case "allClear": allClear(at: now)
        case "crowded": crowded(at: now)
        case "stale": stale(at: now)
        case "noSessions": noSessions(at: now)
        case "longNames": longNames(at: now)
        case "nearLimit": nearLimit(at: now)
        case "oneWindow": oneWindow(at: now)
        case "noLimits": noLimits(at: now)
        case "oneAccount": oneAccount(at: now)
        default: nil
        }
    }

    static var sample: WidgetSnapshot { sample(at: .now) }

    /// Studio Mac with four projects: Refactor the sidebar waiting on `Bash npm test` (answerable: it has its wait),
    /// Pick a backoff cap asking a question, Snapshot tests for rows and Docs for pairing working, Fix the reconnect
    /// loop ready for review; the Personal and Work accounts.
    static func sample(at now: Date) -> WidgetSnapshot {
        let ms = milliseconds(now)
        return WidgetSnapshot(
            computer: WidgetSnapshot.Computer(id: computerID, name: "Studio Mac", online: true),
            updatedAt: now, projects: projects,
            sessions: [
                .init(id: "s-refactor", project: "p-aurora", title: "Refactor the sidebar", claude: true,
                      state: .waiting, section: .needs, waitingFor: .permission,
                      detail: "Needs permission: Bash npm test", permission: "Bash npm test", wait: "w-refactor-1",
                      color: "#A78BFA", model: "Opus 5.5", contextPct: 64, lastMessageAt: ms - 2 * minute,
                      enteredAt: ms - 2 * minute),
                .init(id: "s-backoff", project: "p-relay", title: "Pick a backoff cap", claude: true,
                      state: .waiting, section: .needs, waitingFor: .question,
                      detail: "Cap the retry backoff at 30 s or at 60 s?", color: "#F2A766", model: "Sonnet 5",
                      contextPct: 47, lastMessageAt: ms - 6 * minute, enteredAt: ms - 6 * minute),
                .init(id: "s-snapshots", project: "p-aurora", title: "Snapshot tests for rows", claude: true,
                      state: .running, section: .working, detail: "Edit SidebarRow.test.tsx", color: "#4FC3D9",
                      model: "Sonnet 5", contextPct: 38, agents: 2, lastMessageAt: ms - minute,
                      enteredAt: ms - 4 * minute),
                .init(id: "s-docs", project: "p-site", title: "Docs for pairing", claude: true, state: .running,
                      section: .working, detail: "Write docs/pairing.md", color: "#A3D977", model: "Haiku 5",
                      contextPct: 22, lastMessageAt: ms - 3 * minute, enteredAt: ms - 11 * minute),
                .init(id: "s-reconnect", project: "p-relay", title: "Fix the reconnect loop", claude: true,
                      state: .done, section: .review, color: "#F28FAD", model: "Opus 5.5", contextPct: 58,
                      lastMessageAt: ms - 18 * minute, enteredAt: ms - 18 * minute, added: 86, removed: 21),
            ],
            accounts: [
                Account(id: "a-personal", name: "Personal", color: 2, isDefault: true,
                        fiveHour: .init(pct: 34, resetsAt: ms + 2 * hour + 14 * minute),
                        sevenDay: .init(pct: 61, resetsAt: ms + 76 * hour), updatedAt: ms - minute),
                Account(id: "a-work", name: "Work", color: 5,
                        fiveHour: .init(pct: 82, resetsAt: ms + 47 * minute),
                        sevenDay: .init(pct: 40, resetsAt: ms + 120 * hour), updatedAt: ms - 2 * minute),
            ])
    }

    /// The sample after a notice said Refactor the sidebar waits: a notice carries no wait, so the widget can only
    /// open that session.
    static func patchedWaiting(at now: Date) -> WidgetSnapshot {
        let notice = PushNotice(kind: .waiting, title: "Refactor the sidebar", subtitle: "aurora-web",
                                body: "Needs permission · Bash npm test", project: "p-aurora", id: "s-refactor",
                                at: milliseconds(now) - minute)
        return sample(at: now).applying(notice, now: now)
    }

    /// Nobody waits: Refactor the sidebar was allowed and works on, Pick a backoff cap was answered and rests.
    static func allClear(at now: Date) -> WidgetSnapshot {
        var snapshot = sample(at: now)
        let ms = milliseconds(now)
        for index in snapshot.sessions.indices {
            var item = snapshot.sessions[index]
            switch item.id {
            case "s-refactor":
                (item.state, item.section, item.detail) = (.running, .working, "Bash npm test")
                item.enteredAt = ms - minute
            case "s-backoff":
                (item.state, item.section, item.detail) = (.idle, .idle, nil)
                item.enteredAt = ms - 3 * minute
            default:
                continue
            }
            (item.waitingFor, item.permission, item.wait) = (nil, nil, nil)
            snapshot.sessions[index] = item
        }
        return snapshot
    }

    /// Thirty sessions waiting with 60-character titles and long commands, a dozen working, eight ready for review.
    static func crowded(at now: Date) -> WidgetSnapshot {
        let ms = milliseconds(now)
        let titles = ["Make the reconnect loop back off properly after a relay drop",
                      "Refactor the sidebar so every row keeps its long title whole",
                      "Split the pairing screen into steps that each fit one screen"]
        let projectIDs = projects.map(\.id)
        let colors = ["#A78BFA", "#5EEAD4", "#F472B6", "#FBBF24", "#60A5FA", "#34D399", "#FB923C", "#C4B5FD"]
        func item(_ n: Int, _ state: SessionState, _ section: SessionSection, ago: Double) -> WidgetSnapshot.Item {
            let question = section == .needs && n % 3 == 2
            return .init(id: "s-\(section.rawValue)-\(n)", project: projectIDs[n % projectIDs.count],
                         title: titles[n % titles.count], claude: true, state: state, section: section,
                         waitingFor: section == .needs ? (question ? .question : .permission) : nil,
                         detail: question ? "Should the backoff cap apply to every room, or only to busy ones?" : nil,
                         permission: section == .needs && !question
                             ? "Bash npm run test -- --runInBand --coverage --watchAll=false" : nil,
                         wait: section == .needs && !question ? "w-\(n)" : nil, color: colors[n % colors.count],
                         lastMessageAt: ms - ago, enteredAt: ms - ago)
        }
        let waiting = (0..<30).map { item($0, .waiting, .needs, ago: Double($0 * $0) * minute) }
        let working = (0..<12).map { item($0, .running, .working, ago: Double($0 + 1) * 7 * minute) }
        let review = (0..<8).map { item($0, .done, .review, ago: Double($0 + 1) * 5 * hour) }
        var snapshot = sample(at: now)
        snapshot.sessions = waiting + working + review
        return snapshot
    }

    /// A computer with projects and nothing running yet.
    static func noSessions(at now: Date) -> WidgetSnapshot {
        var snapshot = sample(at: now)
        snapshot.sessions = []
        return snapshot
    }

    /// Projects with long names, and a long account name: tiles must truncate, not overflow.
    static func longNames(at now: Date) -> WidgetSnapshot {
        var snapshot = sample(at: now)
        snapshot.projects = [
            Project(id: "p-aurora", name: "aurora-web-design-system", color: 1, open: true),
            Project(id: "p-relay", name: "relay", color: 2, open: true),
            Project(id: "p-ios", name: "ios-app-for-the-whole-team", color: nil, open: true),
            Project(id: "p-site", name: "site", color: 3, open: false),
        ]
        snapshot.accounts[1].name = "Work account with a long name"
        return snapshot
    }

    /// The default account close to both limits: past 95% on five hours (rose), at 80% on seven days (amber).
    static func nearLimit(at now: Date) -> WidgetSnapshot {
        var snapshot = sample(at: now)
        snapshot.accounts[0].fiveHour?.pct = 96
        snapshot.accounts[0].sevenDay?.pct = 80
        return snapshot
    }

    /// The default account without its seven-day limit.
    static func oneWindow(at now: Date) -> WidgetSnapshot {
        var snapshot = sample(at: now)
        snapshot.accounts[0].sevenDay = nil
        return snapshot
    }

    /// Accounts that reported no limit yet.
    static func noLimits(at now: Date) -> WidgetSnapshot {
        var snapshot = sample(at: now)
        for index in snapshot.accounts.indices {
            snapshot.accounts[index].fiveHour = nil
            snapshot.accounts[index].sevenDay = nil
        }
        return snapshot
    }

    /// One account only.
    static func oneAccount(at now: Date) -> WidgetSnapshot {
        var snapshot = sample(at: now)
        snapshot.accounts = [snapshot.accounts[0]]
        return snapshot
    }

    /// A New session widget's six tiles: Claude in three projects (one on the Work account), terminals in two.
    static let mediumShortcuts = [
        LaunchShortcut(project: "p-aurora", kind: .claude, account: nil),
        LaunchShortcut(project: "p-relay", kind: .claude, account: "a-work"),
        LaunchShortcut(project: "p-ios", kind: .claude, account: nil),
        LaunchShortcut(project: "p-site", kind: .terminal, account: nil),
        LaunchShortcut(project: "p-aurora", kind: .terminal, account: nil),
    ]

    /// The sample as it was 25 minutes ago, the computer offline since.
    static func stale(at now: Date) -> WidgetSnapshot {
        var snapshot = sample(at: now.addingTimeInterval(-25 * 60))
        snapshot.computer.online = false
        return snapshot
    }

    // MARK: Pieces

    /// Fixed, so a link a fixture's widget makes always names the same computer.
    static let computerID = UUID(uuidString: "3F2A9C4E-7B1D-4E8A-9C6F-2D5B8E1A4C7F")!

    static let projects = [
        Project(id: "p-aurora", name: "aurora-web", color: 1, open: true),
        Project(id: "p-relay", name: "relay", color: 2, open: true),
        Project(id: "p-ios", name: "ios-app", color: 6, open: true),
        Project(id: "p-site", name: "site", color: 3, open: false),
    ]

    private static let minute = 60_000.0
    private static let hour = 60 * minute

    private static func milliseconds(_ date: Date) -> Double { date.timeIntervalSince1970 * 1000 }
}
