import Foundation

/// When each session entered the section it is in, as this device saw it (protocol §6.5): kept while it stays there,
/// renewed when it moves. Rows seen for the first time in the same update share that update's time, and the
/// arrangement orders them by their last message.
public struct SectionTracker: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public var section: SessionSection
        /// Milliseconds since 1970.
        public var at: Double

        public init(section: SessionSection, at: Double) {
            self.section = section
            self.at = at
        }
    }

    public private(set) var entries: [String: Entry] = [:]

    public init() {}

    /// The sessions of a new `state`; `now` in milliseconds. Rows that are gone are forgotten.
    public mutating func update(_ sessions: [Session], now: Double) {
        var next: [String: Entry] = [:]
        for session in sessions {
            if let was = entries[session.id], was.section == session.section {
                next[session.id] = was
            } else {
                next[session.id] = Entry(section: session.section, at: now)
            }
        }
        entries = next
    }
}

/// One row of the list: a session or terminal, or a session to resume.
public enum SidebarRow: Hashable, Identifiable, Sendable {
    case session(Session, pinned: Bool)
    case resumable(Resumable, pinned: Bool)

    public var id: String {
        switch self {
        case .session(let session, _): session.id
        case .resumable(let resumable, _): resumable.id
        }
    }

    public var isPinned: Bool {
        switch self {
        case .session(_, let pinned), .resumable(_, let pinned): pinned
        }
    }
}

/// A labelled run of rows inside a group.
public struct SidebarSection: Hashable, Identifiable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        /// Grouping by state.
        case needs, review, working, idle
        /// Not grouping by state: every Claude session.
        case sessions
        case resume, terminals
    }

    public var kind: Kind
    public var rows: [SidebarRow]
    public var id: String { kind.rawValue }

    public init(kind: Kind, rows: [SidebarRow]) {
        self.kind = kind
        self.rows = rows
    }
}

/// What a folded group shows of its rows: the most pressing kind, and how many rows are of it.
public struct GroupDot: Hashable, Sendable {
    public enum Kind: String, Sendable {
        /// A row in Needs you.
        case waiting
        case working
        /// A row in Ready for review.
        case done
        /// Something to resume.
        case resume
    }

    public var kind: Kind
    public var count: Int

    public init(kind: Kind, count: Int) {
        self.kind = kind
        self.count = count
    }
}

/// A project's group of rows: the project itself (no workspaces), a workspace, or an activity inside one.
public struct SidebarGroup: Hashable, Identifiable, Sendable {
    public enum Head: Hashable, Sendable {
        /// The project's only group: no head of its own.
        case plain
        case workspace(Layout.Place)
        case activity(Layout.Place)
    }

    /// The place's id; the project's for a plain group.
    public var id: String
    public var head: Head
    /// Its own rows, sectioned.
    public var sections: [SidebarSection]
    /// A workspace's activities, each a group of its own.
    public var activities: [SidebarGroup]
    /// This very place is the one in front.
    public var isActive: Bool
    /// Where its fold starts (the place's `open`); folding on the device is the device's own.
    public var startsOpen: Bool
    /// Its rows and its activities' rows.
    public var rowCount: Int
    public var dot: GroupDot?

    /// The place in front is this one or one of its activities.
    public var containsActive: Bool { isActive || activities.contains { $0.isActive } }

    public var place: Layout.Place? {
        switch head {
        case .plain: nil
        case .workspace(let place), .activity(let place): place
        }
    }
}

/// A project's rows, arranged as Atelier's sidebar arranges them.
public struct ProjectArrangement: Hashable, Sendable {
    public var project: Project
    public var groups: [SidebarGroup]
    /// Groups have heads (workspaces are on in that project).
    public var hasWorkspaces: Bool
    /// No sessions, terminals or resumables at all.
    public var isEmpty: Bool

    /// Nothing in it and no more than one place: the list names it among the other projects instead of showing
    /// its groups. A project whose places someone made (two workspaces, an activity) shows them even while empty.
    public var isBare: Bool {
        isEmpty && groups.count + groups.reduce(0) { $0 + $1.activities.count } <= 1
    }

    /// What the project's head shows while folded: the most pressing of all its rows, as a group's dot.
    public var dot: GroupDot? {
        let all = groups.flatMap { [$0] + $0.activities }
        return SidebarArrangement.dot(all.flatMap(\.allSessions), resumables: all.reduce(0) { $0 + $1.resumableCount })
    }
}

/// The grouping of protocol §6.5, from `layout`, `sessions` and `resumables`. Pure: the views only draw it.
public enum SidebarArrangement {
    /// `entered`: when each session entered its section (`SectionTracker`). Rows of other projects are ignored, and
    /// so are ids in `layout` that no longer exist. `features`: Atelier's switches (nil from an older computer).
    public static func arrange(project: Project, layout: Layout?, sessions: [Session], resumables: [Resumable],
                               entered: [String: SectionTracker.Entry], features: HostFeatures? = nil) -> ProjectArrangement {
        var layout = layout ?? Layout()
        // Activities show as Atelier's switch says now, over a layout its window sent before that changed.
        if let features { layout.workspaces?.activities = features.activities }
        let rows = sessions.filter { $0.project == project.id }
        let resumes = resumables.filter { $0.project == project.id }
        let builder = Builder(layout: layout, entered: entered)
        let isEmpty = rows.isEmpty && resumes.isEmpty

        guard let places = Places(layout.workspaces) else {
            let group = builder.group(id: project.id, head: .plain, sessions: rows, resumables: resumes,
                                      isActive: true, startsOpen: true, activities: [])
            return ProjectArrangement(project: project, groups: [group], hasWorkspaces: false, isEmpty: isEmpty)
        }
        let sessionsByPlace = Dictionary(grouping: rows) { places.home(of: $0.id) }
        let resumablesByPlace = Dictionary(grouping: resumes) { places.home(of: $0.id) }
        let groups = places.workspaces.map { workspace -> SidebarGroup in
            let activities = places.activities(of: workspace.id).map { activity in
                builder.group(id: activity.id, head: .activity(activity), sessions: sessionsByPlace[activity.id] ?? [],
                              resumables: resumablesByPlace[activity.id] ?? [], isActive: places.active == activity.id,
                              startsOpen: activity.open, activities: [])
            }
            return builder.group(id: workspace.id, head: .workspace(workspace),
                                 sessions: sessionsByPlace[workspace.id] ?? [],
                                 resumables: resumablesByPlace[workspace.id] ?? [],
                                 isActive: places.active == workspace.id, startsOpen: workspace.open,
                                 activities: activities)
        }
        return ProjectArrangement(project: project, groups: groups, hasWorkspaces: true, isEmpty: isEmpty)
    }

    /// The places Atelier shows and where each row lives.
    struct Places {
        let workspaces: [Layout.Place]
        let shownActivities: [Layout.Place]
        /// The place in front, resolved to one that is shown.
        let active: String
        let members: [String: String]
        private let shown: Set<String>
        private let parents: [String: String]

        init?(_ layout: Layout.Workspaces?) {
            guard let layout else { return nil }
            let workspaces = layout.places.filter { $0.parent == nil }
            guard let first = workspaces.first else { return nil }
            let workspaceIDs = Set(workspaces.map(\.id))
            // An activity counts only under a workspace that exists.
            let activities = layout.places.filter { $0.parent.map(workspaceIDs.contains) ?? false }
            self.workspaces = workspaces
            shownActivities = layout.activities ? activities : []
            shown = workspaceIDs.union(shownActivities.map(\.id))
            parents = Dictionary(activities.map { ($0.id, $0.parent!) }, uniquingKeysWith: { first, _ in first })
            members = layout.members
            // Resolved without `active` itself: a place in front that isn't shown falls back to the first workspace.
            active = Self.resolve(layout.active, shown: shown, parents: parents) ?? first.id
        }

        /// A place as shown: itself, its workspace when activities are hidden, or nil when it doesn't exist.
        private static func resolve(_ id: String, shown: Set<String>, parents: [String: String]) -> String? {
            if shown.contains(id) { return id }
            if let parent = parents[id], shown.contains(parent) { return parent }
            return nil
        }

        func activities(of workspace: String) -> [Layout.Place] {
            shownActivities.filter { $0.parent == workspace }
        }

        /// The workspace an activity belongs to; nil for a workspace.
        func workspace(of activity: String) -> String? {
            parents[activity]
        }

        /// A place as the sidebar shows it: itself, its workspace when activities are hidden, nil when it doesn't exist.
        func shownPlace(_ id: String) -> String? {
            Self.resolve(id, shown: shown, parents: parents)
        }

        /// The group a row is in: its place when that place exists, otherwise the place in front.
        func home(of id: String) -> String {
            members[id].flatMap(shownPlace) ?? active
        }
    }

    private struct Builder {
        let layout: Layout
        let entered: [String: SectionTracker.Entry]

        var pins: [String] { layout.pins }

        func group(id: String, head: SidebarGroup.Head, sessions: [Session], resumables: [Resumable],
                   isActive: Bool, startsOpen: Bool, activities: [SidebarGroup]) -> SidebarGroup {
            let claude = sessions.filter(\.claude)
            let terminals = sessions.filter { !$0.claude }
            var sections: [SidebarSection] = []
            if layout.groupByState {
                for section in SessionSection.allCases {
                    let inSection = claude.filter { $0.section == section }
                    let ordered = section == .idle ? idle(inSection) : byEntry(inSection)
                    sections.append(SidebarSection(kind: Self.kind(section), rows: ordered))
                }
            } else {
                sections.append(SidebarSection(kind: .sessions, rows: manual(claude, order: layout.order.sessions)))
            }
            sections.append(SidebarSection(kind: .resume, rows: resumeOrder(resumables)))
            sections.append(SidebarSection(kind: .terminals, rows: manual(terminals, order: layout.order.terminals)))
            sections.removeAll { $0.rows.isEmpty }

            let ownCount = sessions.count + resumables.count
            let tree = sessions + activities.flatMap { $0.allSessions }
            let treeResumables = resumables.count + activities.reduce(0) { $0 + $1.resumableCount }
            return SidebarGroup(
                id: id, head: head, sections: sections, activities: activities, isActive: isActive,
                startsOpen: startsOpen, rowCount: ownCount + activities.reduce(0) { $0 + $1.rowCount },
                dot: SidebarArrangement.dot(tree, resumables: treeResumables))
        }

        private static func kind(_ section: SessionSection) -> SidebarSection.Kind {
            switch section {
            case .needs: .needs
            case .review: .review
            case .working: .working
            case .idle: .idle
            }
        }

        /// Pinned rows in pin order, then the others in `rest`'s order.
        private func pinnedFirst<T>(_ items: [T], id: (T) -> String, rest: ([T]) -> [T]) -> [(T, Bool)] {
            let pinIndex = Dictionary(pins.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            let pinned = items.filter { pinIndex[id($0)] != nil }.sorted { pinIndex[id($0)]! < pinIndex[id($1)]! }
            let unpinned = rest(items.filter { pinIndex[id($0)] == nil })
            return pinned.map { ($0, true) } + unpinned.map { ($0, false) }
        }

        /// The rows listed in `order`, in that order, then the others oldest first; pinned before all.
        private func manual(_ sessions: [Session], order: [String]) -> [SidebarRow] {
            let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            return pinnedFirst(sessions, id: \.id) { rows in
                let placed = rows.filter { position[$0.id] != nil }.sorted { position[$0.id]! < position[$1.id]! }
                let others = rows.filter { position[$0.id] == nil }.sorted(by: Self.oldestFirst)
                return placed + others
            }.map { .session($0.0, pinned: $0.1) }
        }

        /// The row that entered the section most recently first; rows that entered together by their last message,
        /// newest first; then oldest first, so rows never swap places for nothing.
        private func byEntry(_ sessions: [Session]) -> [SidebarRow] {
            pinnedFirst(sessions, id: \.id) { $0.sorted(by: enteredFirst) }.map { .session($0.0, pinned: $0.1) }
        }

        /// Idle, the one section that doesn't empty by itself: after its pinned rows, the rows never placed by hand
        /// (the latest to enter on top), then the placed ones in their order, as Atelier's sidebar shows it.
        private func idle(_ sessions: [Session]) -> [SidebarRow] {
            let position = Dictionary(layout.order.sessions.enumerated().map { ($1, $0) },
                                      uniquingKeysWith: { first, _ in first })
            return pinnedFirst(sessions, id: \.id) { rows in
                let unplaced = rows.filter { position[$0.id] == nil }.sorted(by: enteredFirst)
                let placed = rows.filter { position[$0.id] != nil }.sorted { position[$0.id]! < position[$1.id]! }
                return unplaced + placed
            }.map { .session($0.0, pinned: $0.1) }
        }

        private func enteredFirst(_ a: Session, _ b: Session) -> Bool {
            let atA = entered[a.id]?.at ?? 0
            let atB = entered[b.id]?.at ?? 0
            if atA != atB { return atA > atB }
            let lastA = a.lastMessageAt ?? -.infinity
            let lastB = b.lastMessageAt ?? -.infinity
            if lastA != lastB { return lastA > lastB }
            return Self.oldestFirst(a, b)
        }

        private func resumeOrder(_ resumables: [Resumable]) -> [SidebarRow] {
            pinnedFirst(resumables, id: \.id) { rows in
                rows.sorted { $0.endedAt != $1.endedAt ? $0.endedAt > $1.endedAt : $0.id < $1.id }
            }.map { .resumable($0.0, pinned: $0.1) }
        }

        private static func oldestFirst(_ a: Session, _ b: Session) -> Bool {
            a.createdAt != b.createdAt ? a.createdAt < b.createdAt : a.id < b.id
        }

    }

    /// A folded group's dot: the first that applies of waiting, working, done, something to resume.
    static func dot(_ sessions: [Session], resumables: Int) -> GroupDot? {
        let counts = Dictionary(grouping: sessions, by: \.section).mapValues(\.count)
        if let n = counts[.needs] { return GroupDot(kind: .waiting, count: n) }
        if let n = counts[.working] { return GroupDot(kind: .working, count: n) }
        if let n = counts[.review] { return GroupDot(kind: .done, count: n) }
        return resumables > 0 ? GroupDot(kind: .resume, count: resumables) : nil
    }
}

extension SidebarGroup {
    /// Every session and terminal in its own sections (not its activities').
    public var allSessions: [Session] {
        sections.flatMap(\.rows).compactMap { if case .session(let session, _) = $0 { session } else { nil } }
    }

    var resumableCount: Int {
        sections.flatMap(\.rows).filter { if case .resumable = $0 { true } else { false } }.count
    }
}
