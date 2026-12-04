#if DEBUG
import Foundation

/// The fake host's fictional world, at a given time: one of everything Atelier's sidebar shows, so the UI tests and
/// screenshots see it all.
///
/// - aurora-web: changed files (`FakeChanges`: Refactor the sidebar's 3, the project's 7), workspaces (Main; Sidebar
///   v2 with its folder and a Review activity; Docs, folded) and grouping by state: a permission wait, a working
///   session in plan mode with subagents, one ready for review, a pinned idle one in bypass mode, a dev server with a
///   port, a session to resume.
/// - relay: no layout yet (one group): a question, a session on the Work account with a pull request whose checks
///   pass, a finished one, a terminal with a port, a session to resume.
/// - mobile: not grouping by state: an error, a permission wait whose row is a step behind the Mac (answering it says
///   the request changed) and whose prompt has no plain "Yes" (Allow must happen in the session), a shell.
/// - design-system: its window closed, a Storybook server still running in it.
/// - notes: a recent project, its window closed, nothing in it.
struct FakeWorld {
    /// Session colors, as Atelier picks them.
    static let colors = ["#A78BFA", "#5EEAD4", "#F472B6", "#FBBF24", "#60A5FA", "#34D399", "#FB923C", "#C4B5FD"]

    let projects: [Project]
    let sessions: [Session]
    let resumables: [Resumable]
    let layouts: [String: Layout]
    let accounts: [Account]
    /// Sessions whose wait on the Mac has moved on from the one their row shows.
    let staleWaits: [String: String]
    /// Sessions whose permission prompt offers no plain "Yes": Allow has to happen in the session itself.
    let noPlainYes: Set<String>

    /// `dueSoon`: s-tests' wake-up and the Personal account's limits fall due 12 seconds from `now`, to see them leave
    /// the screen while nothing else changes. `manyAccounts`: four more Claude accounts after Personal and Work, one
    /// of them (Acme) at its 5-hour limit, back in 38 minutes.
    init(now: Double, dueSoon: Bool = false, manyAccounts: Bool = false) {
        let minute = 60_000.0
        let hour = 60 * minute
        let due = dueSoon ? now + 12_000 : nil

        projects = [
            Project(id: "p-aurora", name: "aurora-web", color: 1, open: true, changes: FakeChanges.projectCounts),
            Project(id: "p-relay", name: "relay", color: 2, open: true),
            Project(id: "p-mobile", name: "mobile", color: 7, open: true),
            Project(id: "p-design", name: "design-system", color: 4, open: false),
            Project(id: "p-notes", name: "notes", color: nil, open: false),
        ]

        sessions = [
            // aurora-web
            Session(id: "s-refactor", project: "p-aurora", title: "Refactor the sidebar", claude: true, state: .waiting,
                    waitingFor: .permission, createdAt: now - hour, section: .needs, color: "#A78BFA",
                    detail: "Needs permission: Bash npm test", permission: "Bash npm test", wait: "w-refactor-1",
                    lastMessageAt: now - 2 * minute, model: "Opus 5.5", contextPct: 64, account: "a-work",
                    folder: "sidebar-v2", worktree: true,
                    pr: PullRequest(number: 128, title: "Split the sidebar row", state: .draft, checks: .pending),
                    ask: "a-refactor-1", changes: FakeChanges.sessionCounts("s-refactor")),
            Session(id: "s-tests", project: "p-aurora", title: "Snapshot tests for rows", claude: true,
                    state: .running, createdAt: now - 40 * minute, section: .working, color: "#5EEAD4",
                    detail: "Edit SidebarRow.test.tsx", lastMessageAt: now - minute, model: "Sonnet 5",
                    contextPct: 38, mode: .plan, agents: 2, work: WorkCounts(agents: 2, shells: 1), scheduled: 1,
                    wakeAt: due ?? now + 3 * hour,
                    background: BackgroundList(items: [
                        .init(kind: .agent, label: "Write the waiting cases", since: now - 4 * minute),
                        .init(kind: .agent, label: "Write the error cases", since: now - 4 * minute),
                        .init(kind: .shell, label: "Run the row tests", command: "npx vitest --watch src/sidebar",
                              since: now - 12 * minute),
                    ], wakes: [.init(label: "Nightly snapshot check", recurring: true, next: due ?? now + 3 * hour)]),
                    changes: FakeChanges.sessionCounts("s-tests")),
            Session(id: "s-docs", project: "p-aurora", title: "Docs pass", claude: true, state: .done,
                    createdAt: now - 90 * minute, section: .review, color: "#F472B6", unread: true,
                    lastMessageAt: now - 28 * minute, model: "Haiku 5", contextPct: 22,
                    cost: SessionCost(usd: 0.84, added: 212, removed: 40),
                    changes: FakeChanges.sessionCounts("s-docs")),
            Session(id: "s-polish", project: "p-aurora", title: "Polish empty states", claude: true, state: .idle,
                    createdAt: now - 200 * minute, section: .idle, color: "#FBBF24", lastMessageAt: now - 3 * hour,
                    model: "Opus 5.5", contextPct: 12, mode: .bypass, profile: "bash"),
            Session(id: "s-dev", project: "p-aurora", title: "dev server", claude: false, state: .running,
                    createdAt: now - 2 * hour, section: .idle, command: "npm",
                    ports: [ListeningPort(port: 5173, name: "vite")]),
            // relay
            Session(id: "s-limits", project: "p-relay", title: "Rate limits per room", claude: true, state: .running,
                    createdAt: now - 30 * minute, section: .working, color: "#34D399",
                    detail: "Bash npm test -- limits", lastMessageAt: now - minute / 2, model: "Opus 5.5",
                    contextPct: 81, account: "a-work",
                    pr: PullRequest(number: 42, title: "Per-room frame limits", state: .open, checks: .pass),
                    cost: SessionCost(usd: 3.4, added: 1240, removed: 35)),
            Session(id: "s-question", project: "p-relay", title: "Pick a backoff cap", claude: true, state: .waiting,
                    waitingFor: .question, createdAt: now - 20 * minute, section: .needs, color: "#FB923C",
                    detail: "Has a question", lastMessageAt: now - 4 * minute, model: "Sonnet 5", contextPct: 47,
                    ask: "a-question-1"),
            Session(id: "s-flaky", project: "p-relay", title: "Fix the flaky reconnect test", claude: true,
                    state: .done, createdAt: now - 90 * minute, section: .review, color: "#C4B5FD", unread: true,
                    lastMessageAt: now - 12 * minute, model: "Opus 5.5", contextPct: 58,
                    pr: PullRequest(number: 41, title: "Wait for the reconnect itself", state: .merged, checks: .pass)),
            Session(id: "s-logs", project: "p-relay", title: "tail logs", claude: false, state: .running,
                    createdAt: now - 50 * minute, section: .idle, profile: "bash", command: "wrangler",
                    ports: [ListeningPort(port: 8787, name: "wrangler")]),
            // mobile
            Session(id: "s-pairing", project: "p-mobile", title: "Pairing screen polish", claude: true, state: .error,
                    createdAt: now - 15 * minute, section: .needs, color: "#F472B6", detail: "Stopped: API error",
                    lastMessageAt: now - 6 * minute, model: "Opus 5.5", contextPct: 55),
            Session(id: "s-migrate", project: "p-mobile", title: "Migrate keychain items", claude: true,
                    state: .waiting, waitingFor: .permission, createdAt: now - 25 * minute, section: .needs,
                    color: "#60A5FA", detail: "Needs permission: Edit Vault.swift", permission: "Edit Vault.swift",
                    wait: "w-migrate-1", lastMessageAt: now - minute, model: "Sonnet 5", contextPct: 29,
                    ask: "a-migrate-1"),
            Session(id: "s-zsh", project: "p-mobile", title: "zsh", claude: false, state: .idle,
                    createdAt: now - 10 * minute, section: .idle),
            // design-system, its window closed
            Session(id: "s-storybook", project: "p-design", title: "storybook", claude: false, state: .running,
                    createdAt: now - 5 * hour, section: .idle, command: "node",
                    ports: [ListeningPort(port: 6006, name: "storybook")]),
        ]
        staleWaits = ["s-migrate": "w-migrate-2"]
        noPlainYes = ["s-migrate"]

        resumables = [
            Resumable(id: "r-auth", project: "p-aurora", title: "Auth token rotation", color: "#60A5FA",
                      endedAt: now - 26 * hour, lastMessageAt: now - 26 * hour),
            Resumable(id: "r-storage", project: "p-relay", title: "Durable Object storage", color: "#5EEAD4",
                      endedAt: now - 3 * hour, lastMessageAt: now - 3 * hour, account: "a-work"),
        ]

        layouts = [
            "p-aurora": Layout(
                groupByState: true, pins: ["s-polish"],
                workspaces: Layout.Workspaces(
                    active: "w-sidebar", activities: true,
                    places: [
                        Layout.Place(id: "w-main", name: "Main", color: 1, open: true),
                        Layout.Place(id: "w-sidebar", name: "Sidebar v2", color: 4, folder: "sidebar-v2", open: true),
                        Layout.Place(id: "a-review", name: "Review", color: 7, parent: "w-sidebar", open: true),
                        Layout.Place(id: "w-docs", name: "Docs", color: 2, open: false),
                    ],
                    members: ["s-refactor": "w-sidebar", "s-tests": "a-review", "s-docs": "w-docs",
                              "s-polish": "w-main", "s-dev": "w-main", "r-auth": "w-main"])),
            "p-mobile": Layout(groupByState: false, order: Layout.Order(sessions: ["s-migrate", "s-pairing"])),
        ]

        accounts = [
            Account(id: "a-me", name: "Personal", color: 2, isDefault: true,
                    fiveHour: Account.Window(pct: 34, resetsAt: due ?? now + 2 * hour + 14 * minute),
                    sevenDay: Account.Window(pct: 61, resetsAt: due ?? now + 76 * hour), updatedAt: now - minute),
            Account(id: "a-work", name: "Work", color: 5,
                    fiveHour: Account.Window(pct: 82, resetsAt: now + 47 * minute),
                    sevenDay: Account.Window(pct: 40, resetsAt: now + 120 * hour), updatedAt: now - 2 * minute),
        ] + (manyAccounts ? [
            Account(id: "a-acme", name: "Acme", color: 3,
                    fiveHour: Account.Window(pct: 100, resetsAt: now + 38 * minute),
                    sevenDay: Account.Window(pct: 71, resetsAt: now + 50 * hour), updatedAt: now - minute),
            Account(id: "a-studio", name: "Studio", color: 4,
                    fiveHour: Account.Window(pct: 23, resetsAt: now + 4 * hour),
                    sevenDay: Account.Window(pct: 9, resetsAt: now + 140 * hour), updatedAt: now - minute),
            Account(id: "a-research", name: "Research", color: 6,
                    fiveHour: Account.Window(pct: 5, resetsAt: now + 4 * hour + 30 * minute),
                    sevenDay: Account.Window(pct: 3, resetsAt: now + 100 * hour), updatedAt: now - minute),
            Account(id: "a-side", name: "Side project", color: 7,
                    fiveHour: Account.Window(pct: 41, resetsAt: now + 3 * hour),
                    sevenDay: Account.Window(pct: 20, resetsAt: now + 90 * hour), updatedAt: now - minute),
        ] : [])
    }
}
#endif
