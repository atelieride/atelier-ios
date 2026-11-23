import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("The widget feed: the app keeps the snapshot current")
struct WidgetFeedTests {
    /// Counts the reloads the feed asks WidgetKit for.
    @MainActor
    final class Reloads {
        var count = 0
    }

    struct Rig {
        let factory: ScriptedLinkFactory
        let model: AppModel
        let store: WidgetStore
        let reloads: Reloads
        let feed: WidgetFeed
    }

    static let main = ComputerConnectionTests.computer
    /// Paired before `main`, so `main` is the one shown.
    static let other = PairedComputer(
        id: UUID(), name: "Laptop", platform: "darwin", roomId: main.roomId, relay: main.relay, hostKey: main.hostKey,
        pairedAt: main.pairedAt.addingTimeInterval(-10))

    static func rig(delay: Duration = .milliseconds(50), computers: [PairedComputer] = [main]) -> Rig {
        let factory = ScriptedLinkFactory()
        let model = AppModelPushTests.model(factory, keys: InMemoryPushKeyStore(), computers: computers)
        let store = WidgetStoreTests.store()
        let reloads = Reloads()
        let feed = WidgetFeed(model: model, store: store, reload: { reloads.count += 1 }, delay: delay)
        return Rig(factory: factory, model: model, store: store, reloads: reloads, feed: feed)
    }

    static func sessions(_ count: Int) -> [Session] {
        (0..<count).map {
            Session(id: "s\($0)", project: "p1", title: "Task \($0)", claude: true, state: .running,
                    createdAt: Double($0))
        }
    }

    /// Starts the feed and the shown computer's connection, and brings it online (no state yet).
    static func online(_ rig: Rig) async throws -> ScriptedLink {
        rig.feed.start()
        rig.model.startSelected()
        let link = try #require(await rig.factory.link(1))
        link.comeOnline()
        #expect(await eventually { rig.model.selectedConnection?.status == .online })
        return link
    }

    static func state(_ link: ScriptedLink, _ sessions: [Session] = ComputerConnectionTests.sessions) {
        link.host(.state(projects: ComputerConnectionTests.projects, sessions: sessions, resumables: []))
    }

    @Test func writesOnceAfterStateArrives() async throws {
        let rig = Self.rig()
        defer { WidgetStoreTests.remove(rig.store) }
        let link = try await Self.online(rig)
        // Online, but nothing to show yet: an empty list would claim "All clear".
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.store.load() == nil)
        #expect(rig.reloads.count == 0)

        Self.state(link)
        #expect(await eventually { rig.reloads.count == 1 })
        let snapshot = try #require(rig.store.load())
        #expect(snapshot.computer == WidgetSnapshot.Computer(id: Self.main.id, name: "Studio", online: true))
        #expect(snapshot.sessions.map(\.id) == ["t1", "t2"])
        #expect(snapshot.projects == ComputerConnectionTests.projects)
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.reloads.count == 1)
    }

    @Test func coalescesChangesWithinTheDelay() async throws {
        let rig = Self.rig(delay: .milliseconds(300))
        defer { WidgetStoreTests.remove(rig.store) }
        let link = try await Self.online(rig)
        try await Task.sleep(for: .milliseconds(350))
        let connection = try #require(rig.model.selectedConnection)
        // Three states, each seen by the connection before the next, well within the delay.
        for count in 1...3 {
            Self.state(link, Self.sessions(count))
            #expect(await eventually { connection.sessions.count == count })
        }
        #expect(await eventually { rig.reloads.count == 1 })
        #expect(rig.store.load()?.sessions.count == 3)
        try await Task.sleep(for: .milliseconds(400))
        #expect(rig.reloads.count == 1)
    }

    @Test func skipsWritesWhenOnlyTimeChanged() async throws {
        let rig = Self.rig()
        defer { WidgetStoreTests.remove(rig.store) }
        let link = try await Self.online(rig)
        Self.state(link)
        #expect(await eventually { rig.reloads.count == 1 })
        let written = try #require(rig.store.load())
        let connection = try #require(rig.model.selectedConnection)
        let reached = try #require(connection.computer.lastConnectedAt)

        // The same state again, and a fresh welcome (the computer's last contact changes, nothing widgets show).
        try await Task.sleep(for: .milliseconds(20))
        Self.state(link)
        link.host(.welcome(host: HostInfo(name: "Studio", platform: "darwin"), room: nil))
        #expect(await eventually { connection.computer.lastConnectedAt != reached })
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.reloads.count == 1)
        #expect(rig.store.load() == written)
    }

    @Test func flushWritesWithNowEvenWhenUnchanged() async throws {
        let rig = Self.rig()
        defer { WidgetStoreTests.remove(rig.store) }
        let link = try await Self.online(rig)
        Self.state(link)
        #expect(await eventually { rig.reloads.count == 1 })
        let written = try #require(rig.store.load())

        try await Task.sleep(for: .milliseconds(20))
        let before = Date()
        rig.feed.flush()
        #expect(rig.reloads.count == 2)
        var flushed = try #require(rig.store.load())
        #expect(flushed.updatedAt >= before)
        flushed.updatedAt = written.updatedAt
        #expect(flushed == written)
    }

    /// The computer sends a `state` at every change, so lists are current while it is online, and only as of the
    /// moment it went away once it isn't: going to the background later doesn't make them look fresh.
    @Test func listsKeptSinceTheComputerWentAwayKeepTheirDate() async throws {
        let rig = Self.rig()
        defer { WidgetStoreTests.remove(rig.store) }
        let link = try await Self.online(rig)
        Self.state(link)
        #expect(await eventually { rig.reloads.count == 1 })

        // Asleep behind a live relay: the connection keeps its lists (and its fresh state), now offline.
        let away = Date()
        link.emit(.hostPresence(online: false))
        #expect(await eventually { rig.store.load()?.computer.online == false })
        try await Task.sleep(for: .milliseconds(300))

        // Later, into the background as the app does: paused, then flushed.
        let later = Date()
        rig.model.setActive(false)
        rig.feed.flush()
        let flushed = try #require(rig.store.load())
        #expect(flushed.updatedAt >= away)
        #expect(flushed.updatedAt < later, "the kept lists were dated as fresh")
    }

    @Test func pausingForTheBackgroundKeepsWhetherTheComputerWasOnline() async throws {
        let rig = Self.rig()
        defer { WidgetStoreTests.remove(rig.store) }
        let link = try await Self.online(rig)
        Self.state(link)
        #expect(await eventually { rig.reloads.count == 1 })

        // As the app does on going to the background: the connection is paused, then the feed flushed.
        rig.model.setActive(false)
        rig.feed.flush()
        #expect(rig.store.load()?.computer.online == true)

        // A computer that went away while the app was connected stays shown as offline.
        rig.model.setActive(true)
        let second = try #require(await rig.factory.link(2))
        second.comeOnline()
        Self.state(second)
        second.emit(.hostPresence(online: false))
        #expect(await eventually { rig.store.load()?.computer.online == false })
        rig.model.setActive(false)
        rig.feed.flush()
        #expect(rig.store.load()?.computer.online == false)
    }

    /// What the computer listed before the app went to the background: t1 working.
    static let working = [Session(id: "t1", project: "p1", title: "Refactor", claude: true, state: .running,
                                  createdAt: 1)]

    /// Online with t1 working, then into the background; there a notice marks t1 waiting and the notification
    /// extension patches the snapshot. Returns the patched snapshot.
    static func patchedInTheBackground(_ rig: Rig) async throws -> WidgetSnapshot {
        let link = try await Self.online(rig)
        Self.state(link, working)
        #expect(await eventually { rig.reloads.count == 1 })
        rig.model.setActive(false)
        rig.feed.flush()
        #expect(try rig.store.patch(with: WidgetSnapshotTests.notice(.waiting, id: "t1"), from: Self.main.id,
                                    now: Date()))
        let patched = try #require(rig.store.load())
        #expect(patched.item("t1")?.section == .needs)
        return patched
    }

    @Test func doesNotOverwriteAPatchBeforeFreshStateAfterResume() async throws {
        let rig = Self.rig()
        defer { WidgetStoreTests.remove(rig.store) }
        let patched = try await Self.patchedInTheBackground(rig)

        // Back in the foreground: dialing again, then the computer turns out to be asleep. The connection still
        // lists t1 working, from before the notice: nothing is written over the patch, not even "offline".
        rig.model.setActive(true)
        let second = try #require(await rig.factory.link(2))
        try await Task.sleep(for: .milliseconds(150))
        second.emit(.hostPresence(online: false))
        #expect(await eventually { rig.model.selectedConnection?.status == .waitingForComputer })
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.store.load() == patched)
        #expect(rig.reloads.count == 2)

        // The computer's own word replaces the notice's: t1 was answered there.
        second.comeOnline()
        Self.state(second, Self.working)
        #expect(await eventually { rig.store.load()?.item("t1")?.section == .working })
        #expect(rig.store.load()?.computer.online == true)
    }

    @Test func flushBeforeFreshStateWritesNothing() async throws {
        let rig = Self.rig()
        defer { WidgetStoreTests.remove(rig.store) }
        let patched = try await Self.patchedInTheBackground(rig)

        // Opened and left again before the computer answered: the patch stays, with its own date.
        rig.model.setActive(true)
        _ = try #require(await rig.factory.link(2))
        rig.model.setActive(false)
        rig.feed.flush()
        #expect(rig.store.load() == patched)
        #expect(rig.reloads.count == 2)
    }

    @Test func unpairingTheShownComputerClearsTheSnapshot() async throws {
        let rig = Self.rig(computers: [Self.other, Self.main])
        defer { WidgetStoreTests.remove(rig.store) }
        #expect(rig.model.selectedComputerID == Self.main.id)
        let link = try await Self.online(rig)
        Self.state(link)
        #expect(await eventually { rig.reloads.count == 1 })
        rig.store.requestIndex = 1

        // Another computer is still paired: it becomes the one shown, with nothing to show yet.
        rig.model.unpair(Self.main.id)
        #expect(await eventually { rig.store.load() == nil })
        #expect(rig.store.requestIndex == 0)
        #expect(rig.reloads.count == 2)
        #expect(rig.model.selectedComputerID == Self.other.id)
        rig.feed.flush()
        #expect(rig.store.load() == nil)
    }
}
