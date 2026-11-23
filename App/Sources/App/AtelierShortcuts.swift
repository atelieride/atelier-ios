import AppIntents

/// What Siri, Spotlight and Shortcuts offer with no setup: starting a session on the Mac the app shows. A phrase names
/// no project, so the app asks which, in its New session sheet; a shortcut built in Shortcuts can name one.
struct AtelierShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartSessionIntent(), phrases: [
            "Start a session in \(.applicationName)",
            "Start a new session in \(.applicationName)",
            "New \(.applicationName) session",
        ], shortTitle: "Start a session", systemImageName: "plus")
    }

    static let shortcutTileColor: ShortcutTileColor = .purple
}
