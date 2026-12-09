import Foundation

/// Where something starts: a project and, when it has workspaces on, a place in it.
public struct PlaceRef: Hashable, Codable, Sendable {
    public var project: String
    /// A workspace or activity id. nil: a project without workspaces; with workspaces, its workspace in front.
    public var place: String?

    public init(project: String, place: String? = nil) {
        self.project = project
        self.place = place
    }
}

/// What the device chooses by itself for a new session: the place, the account, the other places to offer, and an
/// account to switch to when one is nearly spent. Pure: it reads the computer's `state` and decides nothing else.
public struct NewSessionContext: Sendable {
    /// An account whose 5-hour window is this used (percent) or more is nearly spent.
    static let nearLimit = 90.0

    public let projects: [Project]
    public let layouts: [String: Layout]
    public let sessions: [Session]
    public let accounts: [Account]

    public init(projects: [Project], layouts: [String: Layout], sessions: [Session], accounts: [Account]) {
        self.projects = projects
        self.layouts = layouts
        self.sessions = sessions
        self.accounts = accounts
    }

    // MARK: Places

    public struct SuggestedPlace: Hashable, Sendable {
        public enum Reason: Sendable {
            /// Named by a link or a head.
            case given
            /// Where the person last started or opened a session.
            case lastUsed
            /// The first open window's workspace in front.
            case inFront
            /// The first open window, which has no workspaces.
            case none
        }

        public var ref: PlaceRef
        public var reason: Reason

        public init(ref: PlaceRef, reason: Reason) {
            self.ref = ref
            self.reason = reason
        }
    }

    /// `ref` as the sidebar shows it: a nil place on a project with workspaces is the one in front, an activity
    /// hidden by Atelier's switch is its workspace. nil when the project isn't listed or the place doesn't exist.
    public func resolved(_ ref: PlaceRef) -> PlaceRef? {
        guard projects.contains(where: { $0.id == ref.project }) else { return nil }
        guard let places = SidebarArrangement.Places(layouts[ref.project]?.workspaces) else {
            return ref.place == nil ? ref : nil
        }
        guard let place = ref.place else { return PlaceRef(project: ref.project, place: places.active) }
        return places.shownPlace(place).map { PlaceRef(project: ref.project, place: $0) }
    }

    /// The place the sidebar shows a session or terminal in.
    public func home(ofSession id: String) -> PlaceRef? {
        guard let session = sessions.first(where: { $0.id == id }) else { return nil }
        return home(of: session)
    }

    private func home(of session: Session) -> PlaceRef {
        let places = SidebarArrangement.Places(layouts[session.project]?.workspaces)
        return PlaceRef(project: session.project, place: places?.home(of: session.id))
    }

    private func isOpen(_ ref: PlaceRef) -> Bool {
        projects.first { $0.id == ref.project }?.open == true
    }

    /// Where a new session starts when the person chose nothing: a given place, then the most recent one in
    /// `memory` that still exists in an open window, then the first open window with its workspace in front.
    /// nil when no window is open and nothing was given.
    public func suggestedPlace(given: PlaceRef?, memory: [PlaceRef]) -> SuggestedPlace? {
        if let given, let ref = resolved(given) { return SuggestedPlace(ref: ref, reason: .given) }
        if let ref = memory.lazy.compactMap(resolved).first(where: isOpen) {
            return SuggestedPlace(ref: ref, reason: .lastUsed)
        }
        guard let project = projects.first(where: \.open), let ref = resolved(PlaceRef(project: project.id)) else {
            return nil
        }
        return SuggestedPlace(ref: ref, reason: ref.place == nil ? .none : .inFront)
    }

    /// Up to `limit` other places to start in: the remembered ones first, then the homes of the most recently
    /// active sessions. Open windows only, each once, never `current`.
    public func recentPlaces(memory: [PlaceRef], excluding current: PlaceRef, limit: Int = 3) -> [PlaceRef] {
        let current = resolved(current) ?? current
        let byActivity = sessions.sorted { a, b in
            let atA = a.lastMessageAt ?? a.createdAt, atB = b.lastMessageAt ?? b.createdAt
            if atA != atB { return atA > atB }
            return a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.id < b.id
        }
        var found: [PlaceRef] = []
        for ref in memory.compactMap(resolved) + byActivity.map(home) {
            guard found.count < limit else { break }
            if ref != current, isOpen(ref), !found.contains(ref) { found.append(ref) }
        }
        return found
    }

    // MARK: Accounts

    public struct SuggestedAccount: Hashable, Sendable {
        public enum Reason: Hashable, Sendable {
            /// Most Claude sessions in the place use it.
            case sharedHere
            /// The place has no Claude session; most of the nearest ones use it, all in the workspace named.
            case sharedNearby(workspace: String)
            case defaultAccount
        }

        public var account: Account
        public var reason: Reason

        public init(account: Account, reason: Reason) {
            self.account = account
            self.reason = reason
        }
    }

    /// The computer's default account: the one marked so, else the first.
    private var defaultAccount: Account? {
        accounts.first(where: \.isDefault) ?? accounts.first
    }

    /// The account for a new Claude session in `ref`, the most likely one: the account most Claude sessions there use;
    /// with none there, the nearest ones' (an activity: its workspace's own sessions, then its other activities'; a
    /// workspace: its activities'); else the default. A tie goes to the most recently active session's account. A
    /// session without an account uses the default; one on an account the computer no longer lists doesn't count. The
    /// default account, however it was found, gives `.defaultAccount`. nil without accounts.
    public func suggestedAccount(for ref: PlaceRef) -> SuggestedAccount? {
        guard let fallback = defaultAccount else { return nil }
        let place = resolved(ref) ?? ref
        // Only the place's own project has sessions there: its places are worked out once, for its sessions alone.
        let places = SidebarArrangement.Places(layouts[place.project]?.workspaces)
        let claude = sessions.filter { $0.claude && $0.project == place.project }
        let suggest = { (account: Account, reason: SuggestedAccount.Reason) in
            SuggestedAccount(account: account, reason: account.id == fallback.id ? .defaultAccount : reason)
        }
        let here = claude.filter { places?.home(of: $0.id) == place.place }
        if let account = mostUsed(by: here, fallback: fallback) { return suggest(account, .sharedHere) }
        // Nothing here: the nearest sessions, ring by ring, all in the place's workspace.
        if let places, let id = place.place {
            let workspace = places.workspace(of: id) ?? id
            let activities = Set(places.activities(of: workspace).map(\.id)).subtracting([id])
            let rings: [Set<String>] = workspace == id ? [activities] : [[workspace], activities]
            let name = places.workspaces.first { $0.id == workspace }?.name ?? ""
            for ring in rings {
                let nearby = claude.filter { ring.contains(places.home(of: $0.id)) }
                if let account = mostUsed(by: nearby, fallback: fallback) {
                    return suggest(account, .sharedNearby(workspace: name))
                }
            }
        }
        return SuggestedAccount(account: fallback, reason: .defaultAccount)
    }

    /// The account most of `sessions` use (a missing one: `fallback`), a tie going to the most recently active
    /// session's. nil when none of them is on a listed account.
    private func mostUsed(by sessions: [Session], fallback: Account) -> Account? {
        var tally: [String: (count: Int, latest: Double)] = [:]
        for session in sessions {
            let id = session.account ?? fallback.id
            guard accounts.contains(where: { $0.id == id }) else { continue }
            let at = session.lastMessageAt ?? session.createdAt
            let seen = tally[id] ?? (0, -.infinity)
            tally[id] = (seen.count + 1, max(seen.latest, at))
        }
        let best = tally.max { a, b in
            a.value.count != b.value.count ? a.value.count < b.value.count : a.value.latest < b.value.latest
        }
        return best.flatMap { best in accounts.first { $0.id == best.key } }
    }

    /// When `account` has used 90% or more of its 5-hour window: the account with the lowest use that is under 90%.
    /// nil when it isn't nearly spent, or no other account is better placed.
    public func accountToOffer(instead account: Account) -> Account? {
        guard let used = account.fiveHour?.pct, used >= Self.nearLimit else { return nil }
        return accounts
            .filter { $0.id != account.id }
            .compactMap { other in other.fiveHour.map { (other, $0.pct) } }
            .filter { $0.1 < Self.nearLimit }
            .min { $0.1 < $1.1 }?.0
    }
}
