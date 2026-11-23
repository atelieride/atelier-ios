import AtelierCore
import Foundation
import Testing
@testable import Atelier

@Suite("Widget intents: entities from the snapshot, configurations that fall back, links handed to the app")
struct WidgetIntentsTests {
    static let now = Date(timeIntervalSince1970: 1_763_900_000)
    static var sample: WidgetSnapshot { WidgetFixtures.sample(at: now) }
    static var entry: SnapshotEntry { SnapshotEntry(date: now, snapshot: sample) }

    static let notes = ProjectEntity(id: "p-notes", name: "notes")
    static let relay = ProjectEntity(id: "p-relay", name: "relay")
    static let work = AccountEntity(id: "a-work", name: "Work", isDefault: false)

    static func shortcut(_ project: String, _ kind: SessionKind, _ account: String? = nil,
                         name: String = "a project") -> LaunchShortcutEntity {
        LaunchShortcutEntity(shortcut: LaunchShortcut(project: project, kind: kind, account: account),
                             projectName: name, accountName: nil)
    }

    // MARK: Launch shortcuts

    @Test("a shortcut's id: the project, claude or terminal, the account or - for the default one")
    func shortcutIDs() {
        #expect(Self.shortcut("p-aurora", .claude).id == "p-aurora|claude|-")
        #expect(Self.shortcut("p-relay", .claude, "a-work").id == "p-relay|claude|a-work")
        #expect(Self.shortcut("p-site", .terminal).id == "p-site|terminal|-")
        #expect(LaunchShortcutEntity.shortcut(from: "p-relay|claude|a-work")
            == LaunchShortcut(project: "p-relay", kind: .claude, account: "a-work"))
        #expect(LaunchShortcutEntity.shortcut(from: "p-aurora|claude|-")
            == LaunchShortcut(project: "p-aurora", kind: .claude, account: nil))
        #expect(LaunchShortcutEntity.shortcut(from: "p-aurora|vim|-") == nil)
        #expect(LaunchShortcutEntity.shortcut(from: "p-aurora|claude") == nil)
        #expect(LaunchShortcutEntity.shortcut(from: "|claude|-") == nil)
    }

    @Test("suggestions: each project with Claude on the default account, on each other one, and a terminal")
    func shortcutSuggestions() {
        let suggested = LaunchShortcutEntity.suggestions(in: Self.sample)
        #expect(suggested.count == 4 * 3)
        #expect(suggested.prefix(3).map(\.title)
            == ["aurora-web · Claude", "aurora-web · Claude · Work", "aurora-web · Terminal"])
        #expect(suggested.prefix(3).map(\.id) == ["p-aurora|claude|-", "p-aurora|claude|a-work", "p-aurora|terminal|-"])
        #expect(LaunchShortcutEntity.suggestions(in: nil).isEmpty)
    }

    @Test("a stored shortcut is found while its project and account are listed")
    func shortcutEntities() {
        let found = LaunchShortcutEntity.entities(
            for: ["p-relay|claude|a-work", "p-gone|claude|-", "p-site|claude|a-gone", "p-ios|terminal|-", "damaged"],
            in: Self.sample)
        #expect(found.map(\.id) == ["p-relay|claude|a-work", "p-ios|terminal|-"])
        #expect(found.map(\.title) == ["relay · Claude · Work", "ios-app · Terminal"])
        // The default account by its id is the default account.
        #expect(LaunchShortcutEntity.entities(for: ["p-relay|claude|a-personal"], in: Self.sample).map(\.title)
            == ["relay · Claude"])
        #expect(LaunchShortcutEntity.entities(for: ["p-relay|claude|-"], in: nil).isEmpty)
    }

    // MARK: Projects, sessions, accounts

    @Test("projects, sessions (the latest first) and accounts come from the snapshot; nothing without one")
    func entitiesFromTheSnapshot() {
        #expect(ProjectEntity.all(in: Self.sample).map(\.name) == ["aurora-web", "relay", "ios-app", "site"])
        let sessions = SessionEntity.all(in: Self.sample)
        #expect(sessions.count == 5)
        #expect(sessions.first?.title == "Snapshot tests for rows")
        #expect(sessions.first?.project == "aurora-web")
        #expect(AccountEntity.all(in: Self.sample).map(\.name) == ["Personal", "Work"])
        #expect(AccountEntity.all(in: Self.sample).map(\.isDefault) == [true, false])
        #expect(ProjectEntity.all(in: nil).isEmpty)
        #expect(SessionEntity.all(in: nil).isEmpty)
        #expect(AccountEntity.all(in: nil).isEmpty)
    }

    // MARK: Configurations

    @Test("no configuration: the widgets' defaults")
    func noConfiguration() {
        #expect(SessionWidgetConfig().configured(Self.entry).pinned == nil)
        #expect(LauncherConfig().configured(Self.entry).shortcuts == nil)
        #expect(UsageConfig().configured(Self.entry).account == nil)
    }

    @Test("a configured session, account or shortcut is shown while it exists, the default once it is gone")
    func configurationsFallBack() {
        let session = SessionWidgetConfig()
        session.session = SessionEntity(id: "s-reconnect", title: "Fix the reconnect loop", project: "relay")
        #expect(session.configured(Self.entry).pinned == "s-reconnect")
        session.session = SessionEntity(id: "s-gone", title: "Ended", project: "relay")
        #expect(session.configured(Self.entry).pinned == nil)

        let launcher = LauncherConfig()
        launcher.shortcuts = [Self.shortcut("p-relay", .claude, "a-work"), Self.shortcut("p-gone", .claude),
                              Self.shortcut("p-site", .claude, "a-gone"), Self.shortcut("p-ios", .terminal)]
        #expect(launcher.configured(Self.entry).shortcuts == [
            LaunchShortcut(project: "p-relay", kind: .claude, account: "a-work"),
            LaunchShortcut(project: "p-ios", kind: .terminal, account: nil),
        ])
        launcher.shortcuts = [Self.shortcut("p-gone", .claude)]
        #expect(launcher.configured(Self.entry).shortcuts == nil)

        let usage = UsageConfig()
        usage.account = Self.work
        #expect(usage.configured(Self.entry).account == "a-work")
        usage.account = AccountEntity(id: "a-gone", name: "Gone", isDefault: false)
        #expect(usage.configured(Self.entry).account == nil)
    }

    @Test("a shortcut set up twice shows once")
    func duplicateShortcuts() {
        let launcher = LauncherConfig()
        launcher.shortcuts = [Self.shortcut("p-relay", .claude), Self.shortcut("p-ios", .terminal),
                              Self.shortcut("p-relay", .claude)]
        #expect(launcher.configured(Self.entry).shortcuts == [
            LaunchShortcut(project: "p-relay", kind: .claude, account: nil),
            LaunchShortcut(project: "p-ios", kind: .terminal, account: nil),
        ])
        // However they come, the tiles are each a link of their own.
        let twice = [LaunchShortcut(project: "p-aurora", kind: .claude),
                     LaunchShortcut(project: "p-relay", kind: .terminal),
                     LaunchShortcut(project: "p-aurora", kind: .claude)]
        let tiles = LaunchTile.tiles(twice, in: Self.sample)
        #expect(tiles.map(\.name) == ["aurora-web", "relay"])
        #expect(Set(tiles.map(\.id)).count == tiles.count)
    }

    @Test("before the accounts arrive, a shortcut on an account is kept: the app checks it when it starts")
    func shortcutsBeforeTheAccounts() {
        var snapshot = Self.sample
        snapshot.accounts = []
        let launcher = LauncherConfig()
        launcher.shortcuts = [Self.shortcut("p-relay", .claude, "a-work")]
        #expect(launcher.configured(SnapshotEntry(date: Self.now, snapshot: snapshot)).shortcuts
            == [LaunchShortcut(project: "p-relay", kind: .claude, account: "a-work")])
    }

    // MARK: Controls

    @Test("a New session control starts its shortcut while the project is listed, else the app asks")
    func launchControl() {
        let configured = LaunchControlValue(shortcut: Self.shortcut("p-relay", .claude, "a-work", name: "relay"),
                                            in: Self.sample)
        #expect(configured.intent.link == .new(computer: nil, project: "p-relay", kind: .claude, account: "a-work"))
        #expect(configured.subtitle == "relay")
        let none = LaunchControlValue(shortcut: nil, in: Self.sample)
        #expect(none.intent.link == .new(computer: nil, project: "", kind: .claude, account: nil))
        #expect(none.subtitle == "Choose a project")
        let gone = LaunchControlValue(shortcut: Self.shortcut("p-gone", .claude, name: "gone"), in: Self.sample)
        #expect(gone.intent.link == .new(computer: nil, project: "", kind: .claude, account: nil))
        #expect(gone.subtitle == "Choose a project")
        // An account no longer listed is still named, never replaced by the default one: the app refuses it and says
        // the account isn't set up on the Mac.
        let noAccount = LaunchControlValue(shortcut: Self.shortcut("p-relay", .claude, "a-gone"), in: Self.sample)
        #expect(noAccount.intent.link == .new(computer: nil, project: "p-relay", kind: .claude, account: "a-gone"))
        // The default account named by its id stays named too: the app knows it is the default one.
        let personal = LaunchControlValue(shortcut: Self.shortcut("p-relay", .claude, "a-personal"), in: Self.sample)
        #expect(personal.intent.link == .new(computer: nil, project: "p-relay", kind: .claude, account: "a-personal"))
        let terminal = LaunchControlValue(terminalIn: Self.relay, in: Self.sample)
        #expect(terminal.intent.link == .new(computer: nil, project: "p-relay", kind: .terminal, account: nil))
        #expect(terminal.subtitle == "relay")
        #expect(LaunchControlValue(terminalIn: nil, in: Self.sample).intent.link
            == .new(computer: nil, project: "", kind: .terminal, account: nil))
    }

    @Test("the Needs you control counts the sessions waiting")
    func needsYouControl() {
        #expect(NeedsYouControlValue(snapshot: Self.sample).count == 2)
        #expect(NeedsYouControlValue(snapshot: Self.sample).label == "Needs you · 2")
        #expect(NeedsYouControlValue(snapshot: nil).label == "Needs you")
    }

    // MARK: Action intents

    @Test("Start a session hands the app the link a widget's tile opens; without a project the app asks")
    func startSessionLink() {
        #expect(StartSessionIntent(project: Self.notes, kind: .claude, account: nil).link
            == .new(computer: nil, project: "p-notes", kind: .claude, account: nil))
        #expect(StartSessionIntent(project: Self.relay, kind: .claude, account: Self.work).link
            == .new(computer: nil, project: "p-relay", kind: .claude, account: "a-work"))
        // A terminal runs on no account.
        #expect(StartSessionIntent(project: Self.relay, kind: .terminal, account: Self.work).link
            == .new(computer: nil, project: "p-relay", kind: .terminal, account: nil))
        #expect(StartSessionIntent(project: nil, kind: .claude, account: nil).link
            == .new(computer: nil, project: "", kind: .claude, account: nil))
    }

    @Test("an intent's link waits in the inbox until the app listens, the latest only; then each goes at once")
    @MainActor func inbox() {
        final class Received { var links: [AtelierLink] = [] }
        let inbox = LinkInbox()
        let received = Received()
        let first = AtelierLink.needs(computer: nil)
        let second = AtelierLink.new(computer: nil, project: "p-notes", kind: .claude, account: nil)
        inbox.send(first)
        inbox.send(second)
        inbox.listen { received.links.append($0) }
        #expect(received.links == [second])
        inbox.send(first)
        #expect(received.links == [second, first])
    }

    @Test("Open Needs you hands the app the list's link")
    @MainActor func openNeedsYou() async throws {
        final class Received { var links: [AtelierLink] = [] }
        let received = Received()
        LinkInbox.shared.listen { received.links.append($0) }
        _ = try await OpenNeedsYouIntent().perform()
        _ = try await StartSessionIntent(project: Self.notes, kind: .terminal, account: nil).perform()
        #expect(received.links == [.needs(computer: nil),
                                   .new(computer: nil, project: "p-notes", kind: .terminal, account: nil)])
    }

    @Test("Next request moves the Needs you widget on by one")
    func nextRequest() {
        let store = WidgetStore(directory: FileManager.default.temporaryDirectory
            .appending(path: "widget-intents-\(UUID().uuidString)", directoryHint: .isDirectory))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        NextRequestIntent.advance(store)
        #expect(store.requestIndex == 1)
        NextRequestIntent.advance(store)
        #expect(store.requestIndex == 2)
    }

    /// A widget's or a control's configuration is only set up in the widget's own editor: in Shortcuts it would be an
    /// action that does nothing. Shortcuts lists Start a session and Show what needs you.
    @Test("Shortcuts lists the intents that do something, never the configurations")
    func configurationsStayOutOfShortcuts() {
        #expect(!SessionWidgetConfig.isDiscoverable)
        #expect(!LauncherConfig.isDiscoverable)
        #expect(!UsageConfig.isDiscoverable)
        #expect(!NewSessionControlConfig.isDiscoverable)
        #expect(!NewTerminalControlConfig.isDiscoverable)
        #expect(!NextRequestIntent.isDiscoverable)
        #expect(StartSessionIntent.isDiscoverable)
        #expect(OpenNeedsYouIntent.isDiscoverable)
    }

    // MARK: Lock Screen

    @Test("the inline line: who waits and who works; All clear when nobody waits")
    func inlineLine() {
        #expect(NeedsYouInline.line(Self.sample) == "2 waiting · 2 working")
        #expect(NeedsYouInline.line(WidgetFixtures.allClear(at: Self.now)) == "All clear")
        #expect(NeedsYouInline.line(WidgetFixtures.crowded(at: Self.now)) == "30 waiting · 12 working")
        var nobodyWorks = Self.sample
        nobodyWorks.sessions.removeAll { $0.section == .working }
        #expect(NeedsYouInline.line(nobodyWorks) == "2 waiting")
        #expect(NeedsYouInline.line(nil) == "Pair your Mac")
    }
}
