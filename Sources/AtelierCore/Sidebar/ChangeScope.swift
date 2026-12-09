import Foundation

/// Which of a project's changed files the Changes sheet lists.
public enum ChangeScope: Hashable, Sendable {
    /// The files this Claude session is named on.
    case session(String)
    /// The files any session of this activity is named on.
    case activity(String)
    /// The files of this workspace: all but those only sessions placed in other workspaces changed.
    case workspace(String)
    /// Every changed file.
    case project
}

/// One scope the Changes sheet offers, with its name.
public struct ScopeChoice: Hashable, Sendable, Identifiable {
    public var scope: ChangeScope
    public var title: String

    public init(scope: ChangeScope, title: String) {
        self.scope = scope
        self.title = title
    }

    public var id: ChangeScope { scope }
}

/// The scopes of a session's Changes and the files each one lists, by the same rules Atelier's sidebar applies.
public enum ChangeScopes {
    public static let sessionTitle = "This session"
    public static let projectTitle = "Whole project"

    /// This session always; its activity only while Atelier has activities on and the session is in one; its
    /// workspace only where the project has workspaces; the whole project always. Narrowest first.
    public static func offered(session: Session, layout: Layout?, features: HostFeatures?) -> [ScopeChoice] {
        var choices = [ScopeChoice(scope: .session(session.id), title: sessionTitle)]
        if let places = SidebarArrangement.Places(layout?.workspaces) {
            let home = places.home(of: session.id)
            let activity = places.shownActivities.first { $0.id == home }
            let workspaceID = activity?.parent ?? home
            if features?.activities == true, let activity {
                choices.append(ScopeChoice(scope: .activity(activity.id), title: activity.name))
            }
            if let workspace = places.workspaces.first(where: { $0.id == workspaceID }) {
                choices.append(ScopeChoice(scope: .workspace(workspace.id), title: workspace.name))
            }
        }
        choices.append(ScopeChoice(scope: .project, title: projectTitle))
        return choices
    }

    /// The files of `list` a scope shows, in the list's order. `liveSessions` are the Claude sessions running now: one
    /// that no place names sits in the place in front.
    public static func files(_ list: ChangeList, scope: ChangeScope, layout: Layout?,
                             liveSessions: Set<String>) -> [ChangedFile] {
        switch scope {
        case .project:
            return list.files
        case .session(let id):
            return list.files.filter { file in file.by.contains { $0.id == id } }
        case .activity(let place):
            let finder = Finder(layout: layout, liveSessions: liveSessions)
            return list.files.filter { file in file.by.contains { finder.place(of: $0.id) == place } }
        case .workspace(let workspace):
            let finder = Finder(layout: layout, liveSessions: liveSessions)
            // Only a file every author of which the layout places in another workspace is not this workspace's: one
            // nobody placed (a hand edit, a session that left, a new one not placed yet) stays.
            return list.files.filter { file in
                guard !file.by.isEmpty else { return true }
                return file.by.contains { author in
                    finder.workspace(of: author.id).map { $0 == workspace } ?? true
                }
            }
        }
    }

    /// How many of the files the computer left out a scope may be missing: all of them for the whole project and a
    /// workspace (which keeps hand edits). A session's or an activity's files are among those some session changed,
    /// which the computer lists first: none of them was left out unless the list ends on one, and never one of those
    /// git's status itself left out (`truncated`), which no session is known to have made.
    public static func leftOut(_ list: ChangeList, scope: ChangeScope) -> Int {
        switch scope {
        case .project, .workspace: list.more
        case .session, .activity: list.files.last?.by.isEmpty == false ? max(list.more - list.truncated, 0) : 0
        }
    }

    /// Where each session sits in a project's layout.
    private struct Finder {
        let placeIDs: Set<String>
        let parents: [String: String]
        let members: [String: String]
        let active: String?
        let live: Set<String>

        init(layout: Layout?, liveSessions: Set<String>) {
            let workspaces = layout?.workspaces
            let places = workspaces?.places ?? []
            placeIDs = Set(places.map(\.id))
            parents = Dictionary(places.compactMap { place in place.parent.map { (place.id, $0) } },
                                 uniquingKeysWith: { first, _ in first })
            members = workspaces?.members ?? [:]
            active = SidebarArrangement.Places(workspaces)?.active
            live = liveSessions
        }

        /// The place a session is in: the one the layout names when it exists, else the place in front for a session
        /// running now, else none.
        func place(of id: String) -> String? {
            if let place = members[id], placeIDs.contains(place) { return place }
            return live.contains(id) ? active : nil
        }

        /// The workspace the layout places a session in (an activity's is its parent's); nil when it names no existing
        /// place, whether or not the session is running: the place in front doesn't count here.
        func workspace(of id: String) -> String? {
            guard let place = members[id], placeIDs.contains(place) else { return nil }
            return parents[place] ?? place
        }
    }
}
