import AppIntents
import AtelierCore
import Foundation
import WidgetKit

// What Atelier offers the system: the widgets' configurations (a session, shortcuts, an account), the intents behind
// their buttons, the controls and the App Shortcuts, and the entities those name, read from the snapshot the app keeps
// in the App Group (nothing when there is none). Compiled into the widget extension and into the app: the intents that
// open the app run in the app, and hand it a link to follow as a widget's tap would.

// MARK: Entities

/// A project of the computer the widgets follow.
struct ProjectEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Project"
    static let defaultQuery = ProjectQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    static func all(in snapshot: WidgetSnapshot?) -> [ProjectEntity] {
        snapshot?.projects.map { ProjectEntity(id: $0.id, name: $0.name) } ?? []
    }
}

struct ProjectQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ProjectEntity] {
        ProjectEntity.all(in: WidgetStore.shared?.load()).filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [ProjectEntity] {
        ProjectEntity.all(in: WidgetStore.shared?.load())
    }
}

/// A session of the computer the widgets follow, for the Session widget to pin.
struct SessionEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Session"
    static let defaultQuery = SessionQuery()

    let id: String
    let title: String
    /// Its project's name.
    let project: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(project)")
    }

    /// Every session, the latest activity first.
    static func all(in snapshot: WidgetSnapshot?) -> [SessionEntity] {
        guard let snapshot else { return [] }
        return snapshot.recent(snapshot.sessions.count).map { item in
            SessionEntity(id: item.id, title: item.title, project: snapshot.project(item.project)?.name ?? "")
        }
    }
}

struct SessionQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SessionEntity] {
        SessionEntity.all(in: WidgetStore.shared?.load()).filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [SessionEntity] {
        SessionEntity.all(in: WidgetStore.shared?.load())
    }
}

/// A Claude account of the computer the widgets follow.
struct AccountEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Account"
    static let defaultQuery = AccountQuery()

    let id: String
    let name: String
    let isDefault: Bool

    var displayRepresentation: DisplayRepresentation {
        isDefault ? DisplayRepresentation(title: "\(name)", subtitle: "Default account")
            : DisplayRepresentation(title: "\(name)")
    }

    init(id: String, name: String, isDefault: Bool) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
    }

    init(_ account: Account) {
        self.init(id: account.id, name: account.name, isDefault: account.isDefault)
    }

    static func all(in snapshot: WidgetSnapshot?) -> [AccountEntity] {
        snapshot?.accounts.map(AccountEntity.init) ?? []
    }
}

struct AccountQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [AccountEntity] {
        AccountEntity.all(in: WidgetStore.shared?.load()).filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [AccountEntity] {
        AccountEntity.all(in: WidgetStore.shared?.load())
    }
}

/// One tile of a New session widget, or what a New session control starts: Claude or a terminal in a project, and the
/// account Claude starts on. Its id is `<project>|<claude|terminal>|<account or ->`, `-` for the default account.
struct LaunchShortcutEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Shortcut"
    static let defaultQuery = LaunchShortcutQuery()

    let shortcut: LaunchShortcut
    let projectName: String
    /// Said only for another account than the default one.
    let accountName: String?

    var id: String { "\(shortcut.project)|\(shortcut.kind.rawValue)|\(shortcut.account ?? "-")" }

    /// "aurora-web · Claude · Work", as the tiles say it.
    var title: String {
        ([projectName, shortcut.kind == .claude ? "Claude" : "Terminal"] + [accountName].compactMap { $0 })
            .joined(separator: " · ")
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)",
                              image: .init(systemName: shortcut.kind == .claude ? "folder" : "terminal"))
    }

    /// The shortcut an id names; nil for an id this format doesn't make. A terminal runs on no account.
    static func shortcut(from id: String) -> LaunchShortcut? {
        let parts = id.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, !parts[0].isEmpty, !parts[2].isEmpty,
              let kind = SessionKind(rawValue: parts[1]) else { return nil }
        return LaunchShortcut(project: parts[0], kind: kind, account: parts[2] == "-" || kind == .terminal ? nil : parts[2])
    }

    /// `shortcut` as the snapshot lists it: nil once its project is gone, or its account (while the accounts are
    /// known: they arrive after the projects, and the app checks the account itself when it starts the session).
    static func resolve(_ shortcut: LaunchShortcut, in snapshot: WidgetSnapshot) -> LaunchShortcutEntity? {
        guard let project = snapshot.project(shortcut.project) else { return nil }
        var accountName: String?
        if shortcut.kind == .claude, let id = shortcut.account, !snapshot.accounts.isEmpty {
            guard let account = snapshot.accounts.first(where: { $0.id == id }) else { return nil }
            accountName = account.isDefault ? nil : account.name
        }
        return LaunchShortcutEntity(shortcut: shortcut, projectName: project.name, accountName: accountName)
    }

    static func entities(for identifiers: [String], in snapshot: WidgetSnapshot?) -> [LaunchShortcutEntity] {
        guard let snapshot else { return [] }
        return identifiers.compactMap { shortcut(from: $0).flatMap { resolve($0, in: snapshot) } }
    }

    /// What the configuration offers: in each project, Claude on the default account, Claude on each other account,
    /// and a terminal.
    static func suggestions(in snapshot: WidgetSnapshot?) -> [LaunchShortcutEntity] {
        guard let snapshot else { return [] }
        let others = snapshot.accounts.filter { $0.id != snapshot.defaultAccount?.id }
        return snapshot.projects.flatMap { project in
            [LaunchShortcutEntity(shortcut: LaunchShortcut(project: project.id, kind: .claude),
                                  projectName: project.name, accountName: nil)]
                + others.map { account in
                    LaunchShortcutEntity(shortcut: LaunchShortcut(project: project.id, kind: .claude, account: account.id),
                                         projectName: project.name, accountName: account.name)
                }
                + [LaunchShortcutEntity(shortcut: LaunchShortcut(project: project.id, kind: .terminal),
                                        projectName: project.name, accountName: nil)]
        }
    }
}

struct LaunchShortcutQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [LaunchShortcutEntity] {
        LaunchShortcutEntity.entities(for: identifiers, in: WidgetStore.shared?.load())
    }

    func suggestedEntities() async throws -> [LaunchShortcutEntity] {
        LaunchShortcutEntity.suggestions(in: WidgetStore.shared?.load())
    }
}

/// Claude or a terminal, as Shortcuts and Siri name them.
enum LaunchKind: String, AppEnum {
    case claude
    case terminal

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Kind"
    static let caseDisplayRepresentations: [LaunchKind: DisplayRepresentation] = [
        .claude: "Claude",
        .terminal: "Terminal",
    ]

    init(_ kind: SessionKind) {
        switch kind {
        case .claude: self = .claude
        case .terminal: self = .terminal
        }
    }

    var sessionKind: SessionKind {
        switch self {
        case .claude: .claude
        case .terminal: .terminal
        }
    }
}

// MARK: Widget configurations

/// A widget's configuration, applied to what it draws.
protocol SnapshotConfiguration: WidgetConfigurationIntent {
    /// `entry` as this configuration has it drawn: what it names while the snapshot still lists it, the widget's own
    /// default once that is gone (never an empty widget).
    func configured(_ entry: SnapshotEntry) -> SnapshotEntry
}

/// The Session widget's session; none: the latest working one.
struct SessionWidgetConfig: SnapshotConfiguration {
    static let title: LocalizedStringResource = "Session"
    static let description = IntentDescription("Choose the session the widget shows.")
    /// Set up in the widget's editor only: in Shortcuts it would be an action that does nothing.
    static let isDiscoverable = false

    @Parameter(title: "Session")
    var session: SessionEntity?

    func configured(_ entry: SnapshotEntry) -> SnapshotEntry {
        var entry = entry
        entry.pinned = session.flatMap { entry.snapshot?.item($0.id)?.id }
        return entry
    }
}

/// The New session widget's tiles, as many as its size holds; none: Claude in the first projects.
struct LauncherConfig: SnapshotConfiguration {
    static let title: LocalizedStringResource = "New session"
    static let description = IntentDescription("Choose the shortcuts the widget shows.")
    static let isDiscoverable = false

    @Parameter(title: "Shortcuts", size: [.systemSmall: 4, .systemMedium: 5, .accessoryCircular: 1])
    var shortcuts: [LaunchShortcutEntity]?

    func configured(_ entry: SnapshotEntry) -> SnapshotEntry {
        var entry = entry
        guard let snapshot = entry.snapshot, let shortcuts else { return entry }
        // One picked twice shows once: a widget with one shortcut is one big button.
        let listed = shortcuts.map(\.shortcut).uniqued()
            .filter { LaunchShortcutEntity.resolve($0, in: snapshot) != nil }
        entry.shortcuts = listed.isEmpty ? nil : listed
        return entry
    }
}

/// The Claude usage widget's account; none: the default one.
struct UsageConfig: SnapshotConfiguration {
    static let title: LocalizedStringResource = "Claude usage"
    static let description = IntentDescription("Choose the account the widget shows first.")
    static let isDiscoverable = false

    @Parameter(title: "Account")
    var account: AccountEntity?

    func configured(_ entry: SnapshotEntry) -> SnapshotEntry {
        var entry = entry
        entry.account = account.flatMap { chosen in entry.snapshot?.accounts.first { $0.id == chosen.id }?.id }
        return entry
    }
}

// MARK: Control configurations

/// What a New session control starts; none: the app asks.
struct NewSessionControlConfig: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "New session"
    static let description = IntentDescription("Choose what the control starts.")
    /// Set up in the control's editor only: in Shortcuts it would be an action that does nothing.
    static let isDiscoverable = false

    @Parameter(title: "Shortcut")
    var shortcut: LaunchShortcutEntity?
}

/// The project a New terminal control opens a terminal in; none: the app asks.
struct NewTerminalControlConfig: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "New terminal"
    static let description = IntentDescription("Choose the project the control opens a terminal in.")
    static let isDiscoverable = false

    @Parameter(title: "Project")
    var project: ProjectEntity?
}

/// What a New session or New terminal control starts, and the project it names under its title.
struct LaunchControlValue: Sendable {
    static let ask = "Choose a project"

    let intent: StartSessionIntent
    let subtitle: String

    /// A New session control's: its shortcut while the snapshot lists the project; the app's own sheet, which asks,
    /// without one or once the project is gone. Its account is always the one it was set up with, never another: one
    /// the computer no longer lists is refused by the app, which says so.
    init(shortcut: LaunchShortcutEntity?, in snapshot: WidgetSnapshot?) {
        self.init(shortcut?.shortcut ?? LaunchShortcut(project: "", kind: .claude), name: shortcut?.projectName,
                  in: snapshot)
    }

    /// A New terminal control's, likewise.
    init(terminalIn project: ProjectEntity?, in snapshot: WidgetSnapshot?) {
        self.init(LaunchShortcut(project: project?.id ?? "", kind: .terminal), name: project?.name, in: snapshot)
    }

    private init(_ shortcut: LaunchShortcut, name: String?, in snapshot: WidgetSnapshot?) {
        var project: ProjectEntity?
        var account: AccountEntity?
        if !shortcut.project.isEmpty {
            if let snapshot {
                if let listed = snapshot.project(shortcut.project) {
                    project = ProjectEntity(id: listed.id, name: listed.name)
                }
            } else {
                // Nothing to check against: as it was set up; the app checks it all when it starts the session.
                project = ProjectEntity(id: shortcut.project, name: name ?? shortcut.project)
            }
        }
        if project != nil, let id = shortcut.account {
            // Passed on as it was set up, whether the computer still lists it or not (not known yet, or gone): the
            // app's own check refuses one that isn't set up any more, rather than starting on another account.
            account = snapshot?.accounts.first { $0.id == id }.map(AccountEntity.init)
                ?? AccountEntity(id: id, name: id, isDefault: false)
        }
        intent = StartSessionIntent(project: project, kind: LaunchKind(shortcut.kind), account: account)
        subtitle = project?.name ?? Self.ask
    }
}

/// How many sessions wait, for the Needs you control; nil: nothing paired.
struct NeedsYouControlValue: Sendable {
    let count: Int?

    init(count: Int?) {
        self.count = count
    }

    init(snapshot: WidgetSnapshot?) {
        count = snapshot?.count(.needs)
    }

    /// "Needs you · 2".
    var label: String { count.map { "Needs you · \($0)" } ?? "Needs you" }
}

// MARK: Action intents

/// The Needs you widget's arrow: the next waiting request, past the last one the first again. It runs in the widget
/// extension and changes nothing on the computer.
struct NextRequestIntent: AppIntent {
    static let title: LocalizedStringResource = "Next request"
    static let description = IntentDescription("Shows the next session waiting for you in the Needs you widget.")
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        Self.advance(WidgetStore.shared)
        return .result()
    }

    /// Moves the widget on by one (`WidgetSnapshot.position(of:)` wraps it round).
    static func advance(_ store: WidgetStore?) {
        guard let store else { return }
        store.requestIndex += 1
    }
}

/// Starts Claude or a terminal in a project on the computer the app shows, then opens it: from Shortcuts, Siri, the
/// New session and New terminal controls and the Action button. Without a project the app asks, in its New session
/// sheet. It runs in the app, through the same path as a widget's link: the app lock, the wait for the computer, and
/// only in a project and on an account the computer lists.
struct StartSessionIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a session"
    static let description = IntentDescription(
        "Starts Claude or a terminal in a project on your computer, then opens it. Without a project, Atelier asks which.")
    static let openAppWhenRun = true

    @Parameter(title: "Project")
    var project: ProjectEntity?

    @Parameter(title: "Kind", default: .claude)
    var kind: LaunchKind

    @Parameter(title: "Account", description: "The Claude account it starts on; empty for the default one.")
    var account: AccountEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Start \(\.$kind) in \(\.$project)") {
            \.$account
        }
    }

    init() {}

    init(project: ProjectEntity?, kind: LaunchKind, account: AccountEntity?) {
        self.project = project
        self.kind = kind
        self.account = account
    }

    /// The link a New session tile opens, on the computer the app shows (the one the widgets follow). A terminal
    /// runs on no account.
    var link: AtelierLink {
        .new(computer: nil, project: project?.id ?? "", kind: kind.sessionKind,
             account: kind == .claude ? account?.id : nil)
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        LinkInbox.shared.send(link)
        return .result()
    }
}

/// Opens the app on the list, what waits for the person on top: the Needs you control's action.
struct OpenNeedsYouIntent: AppIntent {
    static let title: LocalizedStringResource = "Show what needs you"
    static let description = IntentDescription("Opens Atelier on your computer's sessions, those waiting for you on top.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LinkInbox.shared.send(.needs(computer: nil))
        return .result()
    }
}

/// Where the intents that open the app leave their link, for the app to follow as a widget's tap. One sent before the
/// app listens (the intent that launched it) waits here, the latest only. In the widget extension nobody listens: the
/// system runs these intents in the app.
@MainActor
final class LinkInbox {
    static let shared = LinkInbox()

    private var pending: AtelierLink?
    private var listener: ((AtelierLink) -> Void)?

    func send(_ link: AtelierLink) {
        if let listener {
            listener(link)
        } else {
            pending = link
        }
    }

    /// From now on every link goes to `listener`, the one waiting first.
    func listen(_ listener: @escaping (AtelierLink) -> Void) {
        self.listener = listener
        if let pending {
            self.pending = nil
            listener(pending)
        }
    }
}
