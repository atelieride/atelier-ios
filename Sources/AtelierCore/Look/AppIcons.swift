import Foundation

/// Which icon the phone wears on the Home Screen (Settings › Appearance › App icon).
public enum AppIconChoice: Sendable, Hashable, Codable {
    /// The icon of the theme the phone wears.
    case matchTheme
    /// One theme's icon, by the theme's id, whatever the phone wears.
    case theme(String)

    /// Aurora's, the app's own icon.
    public static let original = AppIconChoice.theme("aurora")
}

/// An icon to pick: every Atelier theme has one, drawn in its colours (`scripts/theme_icons.py`), whether or not the
/// computer has sent that theme yet.
public struct AppIconStyle: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String

    public static let all: [AppIconStyle] = [
        AppIconStyle(id: "aurora", name: "Aurora"),
        AppIconStyle(id: "ember", name: "Ember"),
        AppIconStyle(id: "tide", name: "Tide"),
        AppIconStyle(id: "daylight", name: "Daylight"),
        AppIconStyle(id: "ink", name: "Minimal · Ink"),
        AppIconStyle(id: "paper", name: "Minimal · Paper"),
        AppIconStyle(id: "docsy", name: "Docsy"),
        AppIconStyle(id: "docsy-night", name: "Docsy Night"),
    ]
}

/// The icons a build ships, as its Info.plist lists them: Aurora's is the primary icon (`AppIconDev`, `AppIconLocal`),
/// every other theme's an alternate named `<primary>-<theme id>`.
public struct AppIcons: Sendable, Equatable {
    public let primary: String?
    public let alternates: Set<String>

    public init(infoDictionary: [String: Any]) {
        let icons = infoDictionary["CFBundleIcons"] as? [String: Any]
        let primaryIcon = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        primary = primaryIcon?["CFBundleIconName"] as? String
        alternates = Set((icons?["CFBundleAlternateIcons"] as? [String: Any])?.keys.map { $0 } ?? [])
    }

    /// This app's.
    public static let main = AppIcons(infoDictionary: Bundle.main.infoDictionary ?? [:])

    /// The alternate icon that shows `theme`; nil for the primary icon: Aurora's, and the icon of any theme this
    /// build has none for (one Atelier added later).
    public func name(forTheme theme: String) -> String? {
        guard let primary else { return nil }
        let name = "\(primary)-\(theme)"
        return alternates.contains(name) ? name : nil
    }
}
