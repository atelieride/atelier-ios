import Foundation

/// A workspace or one of its activities, as the device offers it to choose from: where a new session starts, where a
/// row moves to.
public struct PlaceChoice: Hashable, Identifiable, Sendable {
    public var place: Layout.Place
    public var isActivity: Bool
    public var id: String { place.id }

    public init(place: Layout.Place, isActivity: Bool) {
        self.place = place
        self.isActivity = isActivity
    }
}

extension Layout {
    /// The places Atelier's sidebar shows, in its order: each workspace, then its activities when activities are on.
    /// Empty without workspaces.
    public var placeChoices: [PlaceChoice] {
        guard let places = SidebarArrangement.Places(workspaces) else { return [] }
        return places.workspaces.flatMap { workspace in
            [PlaceChoice(place: workspace, isActivity: false)]
                + places.activities(of: workspace.id).map { PlaceChoice(place: $0, isActivity: true) }
        }
    }

    /// The place a row (session, terminal or resumable) shows in: its own when that place is shown, else the place
    /// in front, as the sidebar puts it (protocol §6.5). nil without workspaces.
    public func home(of id: String) -> String? {
        SidebarArrangement.Places(workspaces)?.home(of: id)
    }
}

/// A workspace or an activity about to close, and where what is in it goes, as Atelier's Close… does.
public struct PlaceClose: Hashable, Sendable {
    public var place: Layout.Place
    /// Where its rows move: the workspace above (below, for the first); an activity's workspace.
    public var target: Layout.Place
    public var isActivity: Bool

    public init(place: Layout.Place, target: Layout.Place, isActivity: Bool) {
        self.place = place
        self.target = target
        self.isActivity = isActivity
    }
}

extension Layout {
    /// Closing a shown workspace or activity: where its rows go. nil for a place that isn't shown, and for the
    /// project's last workspace, which stays (Atelier offers no Close for it).
    public func closing(_ id: String) -> PlaceClose? {
        guard let places = SidebarArrangement.Places(workspaces) else { return nil }
        if let index = places.workspaces.firstIndex(where: { $0.id == id }) {
            guard places.workspaces.count > 1 else { return nil }
            let target = places.workspaces[index == 0 ? 1 : index - 1]
            return PlaceClose(place: places.workspaces[index], target: target, isActivity: false)
        }
        guard let activity = places.shownActivities.first(where: { $0.id == id }),
              let workspace = places.workspaces.first(where: { $0.id == activity.parent }) else { return nil }
        return PlaceClose(place: activity, target: workspace, isActivity: true)
    }
}

/// What Atelier gives a new place: its default name when the device leaves the name out (protocol §6.2), and its
/// color, by Atelier's own rules (the device shows it before the host answers).
public enum NewPlace {
    public static let activityName = "New activity"

    /// "Workspace N" for a project with this layout: the workspaces it will have with the new one, counting the
    /// "Workspace 1" that turning workspaces on makes (it holds the project's rows) when they are off.
    public static func workspaceName(after layout: Layout?) -> String {
        "Workspace \(max(workspaces(layout).count, 1) + 1)"
    }

    /// Whether this device offers New Workspace in a project with this layout: only where Atelier has workspaces on,
    /// in that project (its layout has one) or in every project. The device never turns them on.
    public static func offersWorkspace(_ layout: Layout?, features: HostFeatures?) -> Bool {
        !workspaces(layout).isEmpty || features?.workspacesEverywhere == true
    }

    /// Whether this device offers New Activity in the workspaces of a project with this layout: only while Atelier has
    /// activities on (its switch, over a layout that may be older; an older computer sends none: the layout says).
    public static func offersActivity(_ layout: Layout?, features: HostFeatures?) -> Bool {
        guard !workspaces(layout).isEmpty else { return false }
        return features?.activities ?? layout?.workspaces?.activities ?? false
    }

    /// Whether a new workspace in a project with this layout comes after the "Workspace 1" that holds its rows: its
    /// layout has no workspace yet (Workspaces in every project, its window not shown since that went on).
    public static func turnsWorkspacesOn(_ layout: Layout?) -> Bool {
        workspaces(layout).isEmpty
    }

    /// A new workspace's color: one no place wears yet, else one no workspace wears, else round again. With
    /// workspaces off, after the "Workspace 1" (color 1) that turning them on makes.
    public static func workspaceColor(after layout: Layout?) -> Int {
        let places = turnsWorkspacesOn(layout)
            ? [Layout.Place(id: "", name: "Workspace 1", color: 1)] : layout?.workspaces?.places ?? []
        return workspaceColor(places)
    }

    static func workspaceColor(_ places: [Layout.Place]) -> Int {
        let all = Set(places.compactMap(\.color))
        if let free = (1...Palette.placeCount).first(where: { !all.contains($0) }) { return free }
        let workspaces = places.filter { $0.parent == nil }
        let heads = Set(workspaces.compactMap(\.color))
        return (1...Palette.placeCount).first { !heads.contains($0) } ?? (workspaces.count % Palette.placeCount) + 1
    }

    /// A new activity's color, so it parts from its neighbours: one nothing wears yet; else one no workspace and no
    /// sibling wears; else one its workspace and siblings don't; else round again, never its workspace's own. The
    /// search starts after the workspace's color.
    public static func activityColor(in workspace: Layout.Place, places: [Layout.Place]) -> Int {
        let own = workspace.color ?? 1
        let siblings = places.filter { $0.parent == workspace.id }
        let near = Set(([workspace] + siblings).compactMap(\.color))
        let heads = Set(places.filter { $0.parent == nil }.compactMap(\.color))
        let all = Set(places.compactMap(\.color))
        let after = (0..<(Palette.placeCount - 1)).map { (own + $0) % Palette.placeCount + 1 }
        return after.first { !all.contains($0) }
            ?? after.first { !near.contains($0) && !heads.contains($0) }
            ?? after.first { !near.contains($0) }
            ?? after[siblings.count % after.count]
    }

    private static func workspaces(_ layout: Layout?) -> [Layout.Place] {
        layout?.workspaces?.places.filter { $0.parent == nil } ?? []
    }
}
