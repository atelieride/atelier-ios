import Foundation

/// What widgets show, as one value: the app writes it into the App Group container, the notification extension
/// patches it from each notice it opens, and every widget reads it. It holds no keys and no terminal content.
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    /// The computer the app shows.
    public struct Computer: Codable, Sendable, Equatable {
        public var id: UUID
        public var name: String
        /// Whether the app was connected to it when the snapshot was made.
        public var online: Bool

        public init(id: UUID, name: String, online: Bool) {
            self.id = id
            self.name = name
            self.online = online
        }
    }

    /// A session as a widget needs it: `Session`'s fields that show, plus when it entered its section.
    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        public var project: String
        public var title: String
        public var claude: Bool
        public var state: SessionState
        public var section: SessionSection
        public var waitingFor: WaitingFor?
        public var detail: String?
        public var permission: String?
        /// The key of the wait a permission answer repeats; absent when patched in from a notice.
        public var wait: String?
        /// `#RRGGBB`.
        public var color: String
        public var model: String?
        public var contextPct: Double?
        public var agents: Int?
        /// Milliseconds since 1970.
        public var lastMessageAt: Double?
        /// Milliseconds since 1970: when it entered its section.
        public var enteredAt: Double
        public var added: Int?
        public var removed: Int?

        public init(id: String, project: String, title: String, claude: Bool, state: SessionState,
                    section: SessionSection, waitingFor: WaitingFor? = nil, detail: String? = nil,
                    permission: String? = nil, wait: String? = nil, color: String = WidgetSnapshot.fallbackColor,
                    model: String? = nil, contextPct: Double? = nil, agents: Int? = nil,
                    lastMessageAt: Double? = nil, enteredAt: Double, added: Int? = nil, removed: Int? = nil) {
            self.id = id
            self.project = project
            self.title = title
            self.claude = claude
            self.state = state
            self.section = section
            self.waitingFor = waitingFor
            self.detail = detail
            self.permission = permission
            self.wait = wait
            self.color = color
            self.model = model
            self.contextPct = contextPct
            self.agents = agents
            self.lastMessageAt = lastMessageAt
            self.enteredAt = enteredAt
            self.added = added
            self.removed = removed
        }

        /// The last thing that happened to it, in milliseconds.
        var activityAt: Double { max(lastMessageAt ?? 0, enteredAt) }

        /// The wait an Allow or Deny from a widget repeats: only a permission request that still carries its wait
        /// (one patched in from a notice doesn't, so it can only be opened).
        public var answerableWait: String? {
            guard state == .waiting, waitingFor == .permission, let wait else { return nil }
            return wait
        }
    }

    /// A session without a color of its own: the violet the app's rows use.
    public static let fallbackColor = "#A78BFA"

    /// A snapshot older than this (seconds) is shown as such.
    public static let staleAfter: TimeInterval = 600

    public var computer: Computer
    public var updatedAt: Date
    public var projects: [Project]
    public var sessions: [Item]
    public var accounts: [Account]
    /// The colors the app wears, so widgets wear them too; nil from an app before looks (widgets then wear Aurora).
    public var palette: ThemePalette?

    public init(computer: Computer, updatedAt: Date, projects: [Project], sessions: [Item], accounts: [Account],
                palette: ThemePalette? = nil) {
        self.computer = computer
        self.updatedAt = updatedAt
        self.projects = projects
        self.sessions = sessions
        self.accounts = accounts
        self.palette = palette
    }

    /// The snapshot of what the app shows now. `entries` says when each session entered its section; a session
    /// without an entry entered it at `now`.
    public static func make(computer: PairedComputer, online: Bool, projects: [Project], sessions: [Session],
                            entries: [String: SectionTracker.Entry], accounts: [Account], palette: ThemePalette? = nil,
                            now: Date) -> WidgetSnapshot {
        let nowMs = Self.milliseconds(now)
        let items = sessions.map { session in
            Item(id: session.id, project: session.project, title: session.title, claude: session.claude,
                 state: session.state, section: session.section, waitingFor: session.waitingFor,
                 detail: session.detail, permission: session.permission, wait: session.wait,
                 color: session.color ?? fallbackColor, model: session.model, contextPct: session.contextPct,
                 agents: session.agents, lastMessageAt: session.lastMessageAt,
                 enteredAt: entries[session.id]?.at ?? nowMs, added: session.cost?.added,
                 removed: session.cost?.removed)
        }
        return WidgetSnapshot(computer: Computer(id: computer.id, name: computer.name, online: online),
                              updatedAt: now, projects: projects, sessions: items, accounts: accounts,
                              palette: palette)
    }

    private static func milliseconds(_ date: Date) -> Double { date.timeIntervalSince1970 * 1000 }

    // MARK: Queries

    /// The sessions that need an answer, the newest request first.
    public var waiting: [Item] {
        sessions.filter { $0.section == .needs }.sorted { $0.enteredAt > $1.enteredAt }
    }

    public func count(_ section: SessionSection) -> Int {
        sessions.count { $0.section == section }
    }

    /// The waiting request the Needs you widget shows for `index` (its arrow counts up from 0): past the last one it
    /// comes back to the first. Nil when nobody waits.
    public func request(at index: Int) -> Item? {
        let waiting = waiting
        return waiting.isEmpty ? nil : waiting[position(of: index)]
    }

    /// Where `index` lands among the waiting requests (0 when none waits); a negative one still lands on one.
    public func position(of index: Int) -> Int {
        let n = count(.needs)
        return n == 0 ? 0 : (index % n + n) % n
    }

    /// The `n` sessions with the latest activity.
    public func recent(_ n: Int) -> [Item] {
        Array(sessions.sorted { $0.activityAt > $1.activityAt }.prefix(max(n, 0)))
    }

    public func item(_ id: String) -> Item? { sessions.first { $0.id == id } }

    /// What a widget pinned to nothing shows: the latest working session, else the latest one.
    public var defaultPinned: Item? {
        let latest = { (items: [Item]) in items.max { $0.activityAt < $1.activityAt } }
        return latest(sessions.filter { $0.section == .working }) ?? latest(sessions)
    }

    public func project(_ id: String) -> Project? { projects.first { $0.id == id } }

    /// The shortcuts a New session widget shows before the person picks: Claude, on the default account, in each of
    /// the first `n` projects.
    public func defaultShortcuts(_ n: Int) -> [LaunchShortcut] {
        projects.prefix(max(n, 0)).map { LaunchShortcut(project: $0.id, kind: .claude, account: nil) }
    }

    public var defaultAccount: Account? { accounts.first { $0.isDefault } ?? accounts.first }

    public func isStale(at date: Date) -> Bool {
        date.timeIntervalSince(updatedAt) > Self.staleAfter
    }

    // MARK: Patching

    /// The snapshot after a notice: its session now waiting, finished or stopped. The wait key is dropped (a
    /// notice doesn't carry it, so a widget can't answer a permission from it), and a session the snapshot
    /// doesn't know is added. A notice of a kind this version doesn't know changes nothing.
    public func applying(_ notice: PushNotice, now: Date) -> WidgetSnapshot {
        let state: SessionState
        let section: SessionSection
        switch notice.kind {
        case .waiting: (state, section) = (.waiting, .needs)
        case .done: (state, section) = (.done, .review)
        case .error: (state, section) = (.error, .needs)
        case .other: return self
        }
        var next = self
        next.updatedAt = now
        let nowMs = Self.milliseconds(now)
        if let index = next.sessions.firstIndex(where: { $0.id == notice.id }) {
            var item = next.sessions[index]
            if item.section != section { item.enteredAt = nowMs }
            item.state = state
            item.section = section
            item.waitingFor = nil
            item.permission = nil
            item.wait = nil
            item.detail = notice.body
            item.lastMessageAt = notice.at
            next.sessions[index] = item
        } else {
            next.sessions.append(Item(
                id: notice.id, project: notice.project, title: notice.title, claude: true, state: state,
                section: section, detail: notice.body, lastMessageAt: notice.at, enteredAt: nowMs))
        }
        return next
    }
}

/// One tile of a New session widget: a project, Claude or a terminal there, and the account Claude starts on (nil: the
/// default one).
public struct LaunchShortcut: Hashable, Codable, Sendable {
    public var project: String
    public var kind: SessionKind
    public var account: String?

    public init(project: String, kind: SessionKind, account: String? = nil) {
        self.project = project
        self.kind = kind
        self.account = account
    }
}
