import Foundation

/// A project the host lists (protocol §6.1). `id` is opaque: the device never sees paths.
public struct Project: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// The project's window color, 1…8 (Aurora's `--ws-1…8`); nil when project colors are off.
    public var color: Int?
    /// Whether its window is open.
    public var open: Bool
    /// What its changed files add up to; nil without an open window or without changes (absent from a computer older
    /// than the changes view).
    public var changes: ChangeCounts?

    public init(id: String, name: String, color: Int?, open: Bool, changes: ChangeCounts? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.open = open
        self.changes = changes
    }

    private enum CodingKeys: String, CodingKey { case id, name, color, open, changes }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        color = Palette.place(try? c.decodeIfPresent(Int.self, forKey: .color))
        open = (try? c.decodeIfPresent(Bool.self, forKey: .open)) ?? false
        changes = try? c.decodeIfPresent(ChangeCounts.self, forKey: .changes)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(color, forKey: .color)
        try c.encode(open, forKey: .open)
        try c.encodeIfPresent(changes, forKey: .changes)
    }
}

/// The protocol's color indexes: 1…12 for places and projects (`--ws-1…12`), 1…8 for accounts (`--person-1…8`).
public enum Palette {
    /// Workspace, activity and project window colors.
    public static let placeCount = 12
    /// Account colors.
    public static let personCount = 8

    /// A place's or a project's color; one this version doesn't know is no color.
    static func place(_ raw: Int?) -> Int? {
        raw.flatMap { (1...placeCount).contains($0) ? $0 : nil }
    }

    /// An account's color; one this version doesn't know is no color.
    static func person(_ raw: Int?) -> Int? {
        raw.flatMap { (1...personCount).contains($0) ? $0 : nil }
    }
}

/// What Atelier shows for a session.
public enum SessionState: Sendable, Hashable, Codable {
    case idle, running, waiting, done, error
    /// A state this version doesn't know; shown as neutral.
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "idle": self = .idle
        case "running": self = .running
        case "waiting": self = .waiting
        case "done": self = .done
        case "error": self = .error
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .idle: "idle"
        case .running: "running"
        case .waiting: "waiting"
        case .done: "done"
        case .error: "error"
        case .unknown(let value): value
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum WaitingFor: Sendable, Hashable, Codable {
    case permission, question
    case other(String)

    public init(from decoder: any Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "permission": self = .permission
        case "question": self = .question
        case let other: self = .other(other)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .permission: try container.encode("permission")
        case .question: try container.encode("question")
        case .other(let value): try container.encode(value)
        }
    }
}

/// The group Atelier's sidebar puts a session in when grouping by state (protocol §6.1, §6.5).
public enum SessionSection: String, Sendable, Hashable, Codable, CaseIterable {
    /// Waiting for a permission or a question, or stopped with an error other than a usage limit.
    case needs
    /// Done and not looked at yet.
    case review
    /// Running, or paused at a usage limit.
    case working
    case idle

    /// What a host that doesn't say would mean, from the state alone.
    static func derived(state: SessionState, unread: Bool) -> SessionSection {
        switch state {
        case .waiting, .error: .needs
        case .running: .working
        case .done: unread ? .review : .idle
        case .idle, .unknown: .idle
        }
    }
}

/// Plan mode or bypassing permissions (protocol §6.1 `mode`).
public enum PermissionMode: String, Sendable, Hashable, Codable {
    case plan, bypass
}

/// A port a terminal (or what it started) listens on.
public struct ListeningPort: Codable, Sendable, Hashable {
    public var port: Int
    public var name: String?

    public init(port: Int, name: String? = nil) {
        self.port = port
        self.name = name
    }
}

/// The pull request of a session's branch and its checks.
public struct PullRequest: Codable, Sendable, Hashable {
    public enum State: String, Codable, Sendable, Hashable {
        case open, draft, merged, closed
    }

    public enum Checks: String, Codable, Sendable, Hashable {
        case pass, fail, pending
    }

    public var number: Int
    public var title: String
    public var state: State
    public var checks: Checks?

    public init(number: Int, title: String, state: State, checks: Checks? = nil) {
        self.number = number
        self.title = title
        self.state = state
        self.checks = checks
    }

    private enum CodingKeys: String, CodingKey { case number, title, state, checks }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = try c.decode(Int.self, forKey: .number)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        // A state this version doesn't know reads as open.
        state = (try? c.decodeIfPresent(State.self, forKey: .state)) ?? .open
        checks = try? c.decodeIfPresent(Checks.self, forKey: .checks)
    }
}

/// What the session cost and changed.
public struct SessionCost: Codable, Sendable, Hashable {
    public var usd: Double
    public var added: Int
    public var removed: Int

    public init(usd: Double, added: Int, removed: Int) {
        self.usd = usd
        self.added = added
        self.removed = removed
    }

    private enum CodingKeys: String, CodingKey { case usd, added, removed }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        usd = (try? c.decodeIfPresent(Double.self, forKey: .usd)) ?? 0
        added = (try? c.decodeIfPresent(Int.self, forKey: .added)) ?? 0
        removed = (try? c.decodeIfPresent(Int.self, forKey: .removed)) ?? 0
    }
}

/// What runs in a session's background one by one, and its wake-ups, as Atelier's Background popover lists them
/// (protocol §6.1 `background`): agents each followed by what they launched (`nested`), then shells, monitors and
/// other tasks, servers among them. Read leniently: an item or a wake-up that can't be read is left out.
public struct BackgroundList: Codable, Sendable, Hashable {
    public struct Item: Codable, Sendable, Hashable {
        public enum Kind: String, Codable, Sendable { case agent, shell, monitor, other }
        /// running: counts as work; idle: past its cap, still runs; watcher: lasts the whole session; server: listens.
        public enum Status: String, Codable, Sendable { case running, idle, watcher, server }

        public var kind: Kind
        public var label: String
        /// A shell's or monitor's command when the label describes it.
        public var command: String?
        /// Milliseconds since 1970 it started; nil for a subagent only the count knows.
        public var since: Double?
        public var state: Status
        public var ports: [Int]
        /// Launched by the agent above it.
        public var nested: Bool
        /// An agent done with its turn, waiting on work it launched.
        public var waiting: Bool

        public init(kind: Kind, label: String, command: String? = nil, since: Double? = nil, state: Status = .running,
                    ports: [Int] = [], nested: Bool = false, waiting: Bool = false) {
            self.kind = kind
            self.label = label
            self.command = command
            self.since = since
            self.state = state
            self.ports = ports
            self.nested = nested
            self.waiting = waiting
        }

        private enum CodingKeys: String, CodingKey { case kind, label, command, since, state, ports, nested, waiting }

        /// A kind or state this version doesn't know reads as a task or as running; a label is required.
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .other
            label = try c.decode(String.self, forKey: .label)
            command = (try? c.decodeIfPresent(String.self, forKey: .command)).flatMap { $0.isEmpty ? nil : $0 }
            since = try? c.decodeIfPresent(Double.self, forKey: .since)
            state = (try? c.decodeIfPresent(Status.self, forKey: .state)) ?? .running
            ports = (try? c.decodeIfPresent([Int].self, forKey: .ports)) ?? []
            nested = (try? c.decodeIfPresent(Bool.self, forKey: .nested)) ?? false
            waiting = (try? c.decodeIfPresent(Bool.self, forKey: .waiting)) ?? false
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(kind, forKey: .kind)
            try c.encode(label, forKey: .label)
            try c.encodeIfPresent(command, forKey: .command)
            try c.encodeIfPresent(since, forKey: .since)
            try c.encode(state, forKey: .state)
            if !ports.isEmpty { try c.encode(ports, forKey: .ports) }
            if nested { try c.encode(true, forKey: .nested) }
            if waiting { try c.encode(true, forKey: .waiting) }
        }
    }

    public struct Wake: Codable, Sendable, Hashable {
        /// A self-paced loop's task, else the cron's label.
        public var label: String
        public var loop: Bool
        public var recurring: Bool
        /// Milliseconds since 1970; nil without a time (a loop's wake-up that fired).
        public var next: Double?
        /// A loop's fired wake-up Claude is on now; without it, that wake-up passed.
        public var checking: Bool

        public init(label: String, loop: Bool = false, recurring: Bool = false, next: Double? = nil,
                    checking: Bool = false) {
            self.label = label
            self.loop = loop
            self.recurring = recurring
            self.next = next
            self.checking = checking
        }

        private enum CodingKeys: String, CodingKey { case label, loop, recurring, next, checking }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            label = try c.decode(String.self, forKey: .label)
            loop = (try? c.decodeIfPresent(Bool.self, forKey: .loop)) ?? false
            recurring = (try? c.decodeIfPresent(Bool.self, forKey: .recurring)) ?? false
            next = try? c.decodeIfPresent(Double.self, forKey: .next)
            checking = (try? c.decodeIfPresent(Bool.self, forKey: .checking)) ?? false
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(label, forKey: .label)
            if loop { try c.encode(true, forKey: .loop) }
            if recurring { try c.encode(true, forKey: .recurring) }
            try c.encode(next, forKey: .next)
            if checking { try c.encode(true, forKey: .checking) }
        }
    }

    public var items: [Item]
    public var wakes: [Wake]

    public init(items: [Item] = [], wakes: [Wake] = []) {
        self.items = items
        self.wakes = wakes
    }

    public var isEmpty: Bool { items.isEmpty && wakes.isEmpty }

    private enum CodingKeys: String, CodingKey { case items, wakes }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent(Lossy<Item>.self, forKey: .items))?.items ?? []
        wakes = (try? c.decodeIfPresent(Lossy<Wake>.self, forKey: .wakes))?.items ?? []
    }
}

/// What runs in a session's background, per kind, as Atelier's work chip counts it (protocol §6.1 `work`). `idle`: only
/// items past their cap remain, the chip's dot goes grey.
public struct WorkCounts: Codable, Sendable, Hashable {
    public var agents: Int
    public var shells: Int
    public var monitors: Int
    public var tasks: Int
    public var idle: Bool

    public init(agents: Int = 0, shells: Int = 0, monitors: Int = 0, tasks: Int = 0, idle: Bool = false) {
        self.agents = agents
        self.shells = shells
        self.monitors = monitors
        self.tasks = tasks
        self.idle = idle
    }

    public var isEmpty: Bool { agents + shells + monitors + tasks == 0 }

    private enum CodingKeys: String, CodingKey { case agents, shells, monitors, tasks, idle }

    /// Each count leniently: absent, negative or of another type reads as none.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func count(_ key: CodingKeys) -> Int { max((try? c.decodeIfPresent(Int.self, forKey: key)) ?? 0, 0) }
        agents = count(.agents)
        shells = count(.shells)
        monitors = count(.monitors)
        tasks = count(.tasks)
        idle = (try? c.decodeIfPresent(Bool.self, forKey: .idle)) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if agents > 0 { try c.encode(agents, forKey: .agents) }
        if shells > 0 { try c.encode(shells, forKey: .shells) }
        if monitors > 0 { try c.encode(monitors, forKey: .monitors) }
        if tasks > 0 { try c.encode(tasks, forKey: .tasks) }
        if idle { try c.encode(true, forKey: .idle) }
    }
}

/// A terminal Atelier shows in a listed project (protocol §6.1). Only `id`, `project`, `title` and `state` are
/// required to read one; everything else may be absent (an older host, or nothing to say) or of a shape this version
/// doesn't know, and then reads as absent.
public struct Session: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var project: String
    public var title: String
    /// A Claude Code session, as opposed to a plain terminal.
    public var claude: Bool
    public var state: SessionState
    /// Present only while waiting.
    public var waitingFor: WaitingFor?
    /// Milliseconds since 1970.
    public var createdAt: Double
    public var section: SessionSection
    /// The session's own color, `#RRGGBB` (its avatar in Atelier).
    public var color: String?
    /// A Claude session still starting.
    public var starting: Bool
    /// Finished or stopped, not looked at in Atelier yet.
    public var unread: Bool
    /// The second line Atelier shows for it.
    public var detail: String?
    /// While waiting for a permission: what for, e.g. "Bash npm test".
    public var permission: String?
    /// While waiting: an opaque key of this very wait, which `answer` repeats.
    public var wait: String?
    /// While waiting for a permission, a plan approval or an answer: a key of this very wait, for every kind of
    /// request (`wait` stays for the waits a row can answer).
    public var ask: String?
    /// Milliseconds since 1970: the last prompt or reply.
    public var lastMessageAt: Double?
    public var model: String?
    /// 0…100: how much of the context window is used.
    public var contextPct: Double?
    public var mode: PermissionMode?
    /// Subagents running.
    public var agents: Int?
    /// Background work per kind; absent from an older host (`agents` stands in).
    public var work: WorkCounts?
    /// How many wake-ups are set.
    public var scheduled: Int?
    /// Milliseconds since 1970: the soonest wake-up that has a time.
    public var wakeAt: Double?
    /// What runs in the background and the wake-ups one by one; absent from an older host.
    public var background: BackgroundList?
    /// The terminal profile's label when it isn't the default one.
    public var profile: String?
    /// An `Account` id, only when not the default account.
    public var account: String?
    /// The folder or worktree name when it isn't the project's root.
    public var folder: String?
    /// `folder` names a linked git worktree.
    public var worktree: Bool
    /// Plain terminals: the foreground program's name.
    public var command: String?
    public var ports: [ListeningPort]
    public var pr: PullRequest?
    public var cost: SessionCost?
    /// What the changed files this Claude session is named on (sure or as a candidate) add up to; nil when none.
    public var changes: ChangeCounts?

    public init(id: String, project: String, title: String, claude: Bool, state: SessionState,
                waitingFor: WaitingFor? = nil, createdAt: Double, section: SessionSection? = nil,
                color: String? = nil, starting: Bool = false, unread: Bool = false, detail: String? = nil,
                permission: String? = nil, wait: String? = nil, lastMessageAt: Double? = nil, model: String? = nil,
                contextPct: Double? = nil, mode: PermissionMode? = nil, agents: Int? = nil, work: WorkCounts? = nil,
                scheduled: Int? = nil, wakeAt: Double? = nil, profile: String? = nil, account: String? = nil,
                folder: String? = nil, worktree: Bool = false, command: String? = nil, ports: [ListeningPort] = [],
                pr: PullRequest? = nil, cost: SessionCost? = nil, ask: String? = nil,
                background: BackgroundList? = nil, changes: ChangeCounts? = nil) {
        self.id = id
        self.project = project
        self.title = title
        self.claude = claude
        self.state = state
        self.waitingFor = waitingFor
        self.createdAt = createdAt
        self.section = section ?? SessionSection.derived(state: state, unread: unread)
        self.color = color
        self.starting = starting
        self.unread = unread
        self.detail = detail
        self.permission = permission
        self.wait = wait
        self.lastMessageAt = lastMessageAt
        self.model = model
        self.contextPct = contextPct
        self.mode = mode
        self.agents = agents
        self.work = work
        self.scheduled = scheduled
        self.wakeAt = wakeAt
        self.profile = profile
        self.account = account
        self.folder = folder
        self.worktree = worktree
        self.command = command
        self.ports = ports
        self.pr = pr
        self.cost = cost
        self.ask = ask
        self.background = background
        self.changes = changes
    }

    private enum CodingKeys: String, CodingKey {
        case id, project, title, claude, state, waitingFor, createdAt, section, color, starting, unread, detail,
             permission, wait, lastMessageAt, model, contextPct, mode, agents, work, scheduled, wakeAt, profile,
             account, folder, worktree, command, ports, pr, cost, ask, background, changes
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        project = try c.decode(String.self, forKey: .project)
        title = try c.decode(String.self, forKey: .title)
        claude = (try? c.decodeIfPresent(Bool.self, forKey: .claude)) ?? false
        state = try c.decode(SessionState.self, forKey: .state)
        waitingFor = try? c.decodeIfPresent(WaitingFor.self, forKey: .waitingFor)
        createdAt = (try? c.decodeIfPresent(Double.self, forKey: .createdAt)) ?? 0
        starting = (try? c.decodeIfPresent(Bool.self, forKey: .starting)) ?? false
        unread = (try? c.decodeIfPresent(Bool.self, forKey: .unread)) ?? false
        // A section this version doesn't know, or none from an older host: the one its state implies.
        section = (try? c.decodeIfPresent(SessionSection.self, forKey: .section))
            ?? SessionSection.derived(state: state, unread: unread)
        color = (try? c.decodeIfPresent(String.self, forKey: .color)).flatMap { RGB(hex: $0) == nil ? nil : $0 }
        detail = Self.text(c, .detail)
        permission = Self.text(c, .permission)
        wait = Self.text(c, .wait)
        ask = Self.text(c, .ask)
        lastMessageAt = try? c.decodeIfPresent(Double.self, forKey: .lastMessageAt)
        model = Self.text(c, .model)
        contextPct = (try? c.decodeIfPresent(Double.self, forKey: .contextPct)).map { min(max($0, 0), 100) }
        mode = try? c.decodeIfPresent(PermissionMode.self, forKey: .mode)
        agents = (try? c.decodeIfPresent(Int.self, forKey: .agents)).flatMap { $0 > 0 ? $0 : nil }
        work = (try? c.decodeIfPresent(WorkCounts.self, forKey: .work)).flatMap { $0.isEmpty ? nil : $0 }
        scheduled = (try? c.decodeIfPresent(Int.self, forKey: .scheduled)).flatMap { $0 > 0 ? $0 : nil }
        wakeAt = try? c.decodeIfPresent(Double.self, forKey: .wakeAt)
        background = (try? c.decodeIfPresent(BackgroundList.self, forKey: .background)).flatMap { $0.isEmpty ? nil : $0 }
        profile = Self.text(c, .profile)
        account = Self.text(c, .account)
        folder = Self.text(c, .folder)
        worktree = (try? c.decodeIfPresent(Bool.self, forKey: .worktree)) ?? false
        command = Self.text(c, .command)
        ports = (try? c.decodeIfPresent(Lossy<ListeningPort>.self, forKey: .ports))?.items ?? []
        pr = try? c.decodeIfPresent(PullRequest.self, forKey: .pr)
        cost = try? c.decodeIfPresent(SessionCost.self, forKey: .cost)
        changes = try? c.decodeIfPresent(ChangeCounts.self, forKey: .changes)
    }

    /// A string field, absent when empty or of another type.
    private static func text(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> String? {
        (try? c.decodeIfPresent(String.self, forKey: key)).flatMap { $0.isEmpty ? nil : $0 }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(project, forKey: .project)
        try c.encode(title, forKey: .title)
        try c.encode(claude, forKey: .claude)
        try c.encode(state, forKey: .state)
        try c.encodeIfPresent(waitingFor, forKey: .waitingFor)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(section, forKey: .section)
        try c.encodeIfPresent(color, forKey: .color)
        if starting { try c.encode(true, forKey: .starting) }
        if unread { try c.encode(true, forKey: .unread) }
        try c.encodeIfPresent(detail, forKey: .detail)
        try c.encodeIfPresent(permission, forKey: .permission)
        try c.encodeIfPresent(wait, forKey: .wait)
        try c.encodeIfPresent(ask, forKey: .ask)
        try c.encodeIfPresent(lastMessageAt, forKey: .lastMessageAt)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(contextPct, forKey: .contextPct)
        try c.encodeIfPresent(mode, forKey: .mode)
        try c.encodeIfPresent(agents, forKey: .agents)
        try c.encodeIfPresent(work, forKey: .work)
        try c.encodeIfPresent(scheduled, forKey: .scheduled)
        try c.encodeIfPresent(wakeAt, forKey: .wakeAt)
        try c.encodeIfPresent(background, forKey: .background)
        try c.encodeIfPresent(profile, forKey: .profile)
        try c.encodeIfPresent(account, forKey: .account)
        try c.encodeIfPresent(folder, forKey: .folder)
        if worktree { try c.encode(true, forKey: .worktree) }
        try c.encodeIfPresent(command, forKey: .command)
        if !ports.isEmpty { try c.encode(ports, forKey: .ports) }
        try c.encodeIfPresent(pr, forKey: .pr)
        try c.encodeIfPresent(cost, forKey: .cost)
        try c.encodeIfPresent(changes, forKey: .changes)
    }

    /// The wait to repeat in `answer` while this session waits for a permission the list can grant or refuse.
    public var answerableWait: String? {
        guard state == .waiting, waitingFor == .permission, let wait else { return nil }
        return wait
    }

    /// Busy as closing its window asks about it: a Claude session working or waiting for its user, a terminal running
    /// a command.
    public var isBusy: Bool {
        claude ? state == .running || state == .waiting : state == .running
    }

    /// The `detail` Atelier sends while Claude Code compacts the session's context: a fixed word of Atelier's, always
    /// this one, in English (protocol §6.1). It is the phone's only sign of a compaction.
    public static let compactingDetail = "Compacting…"

    /// Claude Code is compacting the session's context. The session needn't be running meanwhile: a `/compact` typed
    /// while Claude waited leaves it idle.
    public var compacting: Bool { detail == Self.compactingDetail }
}

/// A Claude session Atelier offers to resume (protocol §6.1 `resumables`).
public struct Resumable: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var project: String
    public var title: String
    public var color: String?
    /// Milliseconds since 1970.
    public var endedAt: Double
    public var lastMessageAt: Double?
    public var account: String?

    public init(id: String, project: String, title: String, color: String? = nil, endedAt: Double,
                lastMessageAt: Double? = nil, account: String? = nil) {
        self.id = id
        self.project = project
        self.title = title
        self.color = color
        self.endedAt = endedAt
        self.lastMessageAt = lastMessageAt
        self.account = account
    }

    private enum CodingKeys: String, CodingKey { case id, project, title, color, endedAt, lastMessageAt, account }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        project = try c.decode(String.self, forKey: .project)
        title = try c.decode(String.self, forKey: .title)
        color = (try? c.decodeIfPresent(String.self, forKey: .color)).flatMap { RGB(hex: $0) == nil ? nil : $0 }
        endedAt = (try? c.decodeIfPresent(Double.self, forKey: .endedAt)) ?? 0
        lastMessageAt = try? c.decodeIfPresent(Double.self, forKey: .lastMessageAt)
        account = (try? c.decodeIfPresent(String.self, forKey: .account)).flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// Atelier's switches for what this device may use (protocol §6.1 Features). They are turned on and off only on the
/// computer: the device offers New Workspace and New Activity only where they are on.
public struct HostFeatures: Codable, Sendable, Hashable {
    /// Workspaces in every project.
    public var workspacesEverywhere: Bool
    /// Activities inside workspaces: one switch for every project.
    public var activities: Bool
    /// Voice mode with this phone as its ears and mouth: the computer can do it and has it on. Talk shows only then.
    public var voice: Bool

    public init(workspacesEverywhere: Bool = false, activities: Bool = false, voice: Bool = false) {
        self.workspacesEverywhere = workspacesEverywhere
        self.activities = activities
        self.voice = voice
    }

    private enum CodingKeys: String, CodingKey { case workspacesEverywhere, activities, voice }

    /// A switch missing (or of a type this version doesn't read) is off.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workspacesEverywhere = (try? c.decodeIfPresent(Bool.self, forKey: .workspacesEverywhere)) ?? false
        activities = (try? c.decodeIfPresent(Bool.self, forKey: .activities)) ?? false
        voice = (try? c.decodeIfPresent(Bool.self, forKey: .voice)) ?? false
    }
}

/// How a project's sidebar is arranged, as its window last showed it (protocol §6.1 `layout`, §6.5).
public struct Layout: Codable, Sendable, Hashable {
    public struct Order: Codable, Sendable, Hashable {
        public var sessions: [String]
        public var terminals: [String]

        public init(sessions: [String] = [], terminals: [String] = []) {
            self.sessions = sessions
            self.terminals = terminals
        }

        private enum CodingKeys: String, CodingKey { case sessions, terminals }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            sessions = (try? c.decodeIfPresent([String].self, forKey: .sessions)) ?? []
            terminals = (try? c.decodeIfPresent([String].self, forKey: .terminals)) ?? []
        }
    }

    /// A workspace (no `parent`) or one of its activities.
    public struct Place: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        /// 1…8; nil for a color this version doesn't know.
        public var color: Int?
        public var folder: String?
        /// The workspace an activity belongs to.
        public var parent: String?
        /// Whether its group starts open.
        public var open: Bool

        public init(id: String, name: String, color: Int?, folder: String? = nil, parent: String? = nil,
                    open: Bool = true) {
            self.id = id
            self.name = name
            self.color = color
            self.folder = folder
            self.parent = parent
            self.open = open
        }

        private enum CodingKeys: String, CodingKey { case id, name, color, folder, parent, open }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
            color = Palette.place(try? c.decodeIfPresent(Int.self, forKey: .color))
            folder = (try? c.decodeIfPresent(String.self, forKey: .folder)).flatMap { $0.isEmpty ? nil : $0 }
            parent = (try? c.decodeIfPresent(String.self, forKey: .parent)).flatMap { $0.isEmpty ? nil : $0 }
            open = (try? c.decodeIfPresent(Bool.self, forKey: .open)) ?? true
        }
    }

    public struct Workspaces: Codable, Sendable, Hashable {
        /// The place in front.
        public var active: String
        /// Whether Atelier shows activities.
        public var activities: Bool
        /// In sidebar order.
        public var places: [Place]
        /// Row id (session, terminal or resumable) → place id.
        public var members: [String: String]

        public init(active: String, activities: Bool, places: [Place], members: [String: String] = [:]) {
            self.active = active
            self.activities = activities
            self.places = places
            self.members = members
        }

        private enum CodingKeys: String, CodingKey { case active, activities, places, members }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            active = (try? c.decodeIfPresent(String.self, forKey: .active)) ?? ""
            activities = (try? c.decodeIfPresent(Bool.self, forKey: .activities)) ?? false
            places = (try? c.decodeIfPresent(Lossy<Place>.self, forKey: .places))?.items ?? []
            members = (try? c.decodeIfPresent([String: String].self, forKey: .members)) ?? [:]
        }
    }

    public var groupByState: Bool
    /// Session, terminal and resumable ids, in pin order.
    public var pins: [String]
    public var order: Order
    /// Absent when workspaces are off in that project.
    public var workspaces: Workspaces?

    public init(groupByState: Bool = true, pins: [String] = [], order: Order = Order(),
                workspaces: Workspaces? = nil) {
        self.groupByState = groupByState
        self.pins = pins
        self.order = order
        self.workspaces = workspaces
    }

    private enum CodingKeys: String, CodingKey { case groupByState, pins, order, workspaces }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Atelier groups by state unless told otherwise.
        groupByState = (try? c.decodeIfPresent(Bool.self, forKey: .groupByState)) ?? true
        pins = (try? c.decodeIfPresent([String].self, forKey: .pins)) ?? []
        order = (try? c.decodeIfPresent(Order.self, forKey: .order)) ?? Order()
        workspaces = try? c.decodeIfPresent(Workspaces.self, forKey: .workspaces)
    }
}

/// A Claude account and its limits (protocol §6.1 `usage`).
public struct Account: Codable, Sendable, Hashable, Identifiable {
    public struct Window: Codable, Sendable, Hashable {
        /// 0…100.
        public var pct: Double
        /// Milliseconds since 1970.
        public var resetsAt: Double

        public init(pct: Double, resetsAt: Double) {
            self.pct = pct
            self.resetsAt = resetsAt
        }

        private enum CodingKeys: String, CodingKey { case pct, resetsAt }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pct = min(max(try c.decode(Double.self, forKey: .pct), 0), 100)
            resetsAt = try c.decode(Double.self, forKey: .resetsAt)
        }
    }

    public var id: String
    public var name: String
    /// 1…8 (`--person-1…8`); nil without a color.
    public var color: Int?
    public var isDefault: Bool
    public var fiveHour: Window?
    public var sevenDay: Window?
    public var updatedAt: Double?

    public init(id: String, name: String, color: Int? = nil, isDefault: Bool = false, fiveHour: Window? = nil,
                sevenDay: Window? = nil, updatedAt: Double? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.isDefault = isDefault
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, color, isDefault = "default", fiveHour, sevenDay, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        color = Palette.person(try? c.decodeIfPresent(Int.self, forKey: .color))
        isDefault = (try? c.decodeIfPresent(Bool.self, forKey: .isDefault)) ?? false
        fiveHour = try? c.decodeIfPresent(Window.self, forKey: .fiveHour)
        sevenDay = try? c.decodeIfPresent(Window.self, forKey: .sevenDay)
        updatedAt = try? c.decodeIfPresent(Double.self, forKey: .updatedAt)
    }

    /// Whether either window is still running at `now` (ms): an account whose windows all reset has no data.
    public func hasUsage(at now: Double) -> Bool {
        (fiveHour.map { $0.resetsAt > now } ?? false) || (sevenDay.map { $0.resetsAt > now } ?? false)
    }
}

/// A `#RRGGBB` color as a 24-bit value.
public struct RGB: Sendable, Hashable {
    public var value: UInt32

    public init?(hex: String) {
        guard hex.count == 7, hex.first == "#", let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.value = value
    }
}

/// An array that drops the elements it can't read instead of failing whole.
struct Lossy<Element: Decodable>: Decodable {
    var items: [Element]

    /// Reads any JSON value as nothing, so the container moves past an element it couldn't read.
    private struct Skip: Decodable {
        init(from decoder: any Decoder) throws {}
    }

    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var items: [Element] = []
        while !container.isAtEnd {
            if let item = try? container.decode(Element.self) {
                items.append(item)
            } else if (try? container.decode(Skip.self)) == nil {
                break
            }
        }
        self.items = items
    }
}

/// `welcome.host`: who the computer is, said only once this device is let in.
public struct HostInfo: Codable, Sendable, Hashable {
    public var name: String
    public var platform: String?
    /// Atelier's version on the computer.
    public var app: String?

    public init(name: String, platform: String?, app: String? = nil) {
        self.name = name
        self.platform = platform
        self.app = app
    }
}

/// What `create` starts (protocol §6.2).
public enum SessionKind: String, Codable, Sendable, Hashable, CaseIterable {
    case claude
    case terminal
}

/// A permission answer (protocol §6.2 `answer`).
public enum PermissionChoice: String, Codable, Sendable, Hashable {
    case allow, deny
}

/// The APNs environment a build registers for (protocol §6.2 `push`).
public enum PushEnvironment: String, Codable, Sendable, Hashable {
    case sandbox, production
}

public struct TerminalSize: Sendable, Hashable, Codable, CustomStringConvertible {
    public var cols: Int
    public var rows: Int

    public init(cols: Int, rows: Int) {
        self.cols = cols
        self.rows = rows
    }

    /// The protocol's range for both, 2…1000.
    public var clamped: TerminalSize {
        TerminalSize(cols: min(max(cols, 2), 1000), rows: min(max(rows, 2), 1000))
    }

    public var description: String { "\(cols)×\(rows)" }
}
