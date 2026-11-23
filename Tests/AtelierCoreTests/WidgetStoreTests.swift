import Foundation
import Testing
@testable import AtelierCore

@Suite("The widget store: one snapshot file, readable while the phone is locked")
struct WidgetStoreTests {
    /// A store in a folder of its own; the test removes it.
    static func store() -> WidgetStore {
        WidgetStore(directory: FileManager.default.temporaryDirectory
            .appending(path: "widget-store-\(UUID().uuidString)", directoryHint: .isDirectory))
    }

    static func remove(_ store: WidgetStore) {
        try? FileManager.default.removeItem(at: store.directory)
    }

    static let snapshot = WidgetSnapshotTests.snapshot(
        [WidgetSnapshotTests.session("t1", .working, last: 10), WidgetSnapshotTests.session("t2", .needs, wait: "w1")],
        entries: ["t1": 100, "t2": 200])

    /// Lock Screen widgets read the store's files while the phone is locked, once it was unlocked after a restart.
    /// The Simulator keeps no protection classes (the attribute is absent): there, only what the store asks for can
    /// be checked.
    static func expectReadableWhileLocked(_ url: URL) throws {
        #expect(WidgetStore.writing == [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #if !targetEnvironment(simulator)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.protectionKey] as? FileProtectionType == .completeUntilFirstUserAuthentication)
        #endif
    }

    @Test func saveThenLoad() throws {
        let store = Self.store()
        defer { Self.remove(store) }
        try store.save(Self.snapshot)
        #expect(store.load() == Self.snapshot)
        try Self.expectReadableWhileLocked(store.snapshotURL)
        // A later save replaces it.
        var next = Self.snapshot
        next.computer.online = false
        try store.save(next)
        #expect(store.load() == next)
    }

    @Test func loadMissingIsNil() throws {
        let store = Self.store()
        defer { Self.remove(store) }
        #expect(store.load() == nil)
        // A damaged file reads as no snapshot.
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: store.snapshotURL)
        #expect(store.load() == nil)
    }

    @Test func clearRemovesIt() throws {
        let store = Self.store()
        defer { Self.remove(store) }
        try store.save(Self.snapshot)
        store.requestIndex = 2
        try store.clear()
        #expect(store.load() == nil)
        #expect(store.requestIndex == 0)
        // Nothing left to clear: not an error.
        try store.clear()
    }

    @Test func requestIndexPersists() throws {
        let store = Self.store()
        defer { Self.remove(store) }
        #expect(store.requestIndex == 0)
        store.requestIndex = 3
        #expect(WidgetStore(directory: store.directory).requestIndex == 3)
        try Self.expectReadableWhileLocked(store.requestIndexURL)
    }

    @Test func patchWritesOnlyWhenSomethingChanged() throws {
        let store = Self.store()
        defer { Self.remove(store) }
        let notice = WidgetSnapshotTests.notice(.waiting)
        let computer = WidgetSnapshotTests.computer.id
        // Nothing stored: nothing to patch.
        #expect(try store.patch(with: notice, from: computer, now: WidgetSnapshotTests.now) == false)
        #expect(store.load() == nil)

        try store.save(Self.snapshot)
        let first = WidgetSnapshotTests.now.addingTimeInterval(60)
        #expect(try store.patch(with: notice, from: computer, now: first))
        let patched = try #require(store.load())
        #expect(patched.item("t1")?.section == .needs)
        #expect(patched.updatedAt == first)

        // The same notice again changes nothing but the time: not written.
        #expect(try store.patch(with: notice, from: computer, now: first.addingTimeInterval(60)) == false)
        #expect(store.load() == patched)
        // Nor does a notice of a kind this version doesn't know.
        #expect(try store.patch(with: WidgetSnapshotTests.notice(.other("later")), from: computer,
                                now: first.addingTimeInterval(120)) == false)
        #expect(store.load() == patched)
    }

    /// Widgets follow the computer the app shows; another paired computer's notices are about sessions they don't
    /// list, and would add a waiting row there that can't be opened.
    @Test func patchIgnoresAnotherComputersNotices() throws {
        let store = Self.store()
        defer { Self.remove(store) }
        try store.save(Self.snapshot)
        let other = UUID()
        // A session this computer doesn't list…
        #expect(try store.patch(with: WidgetSnapshotTests.notice(.waiting, id: "b1"), from: other,
                                now: WidgetSnapshotTests.now.addingTimeInterval(60)) == false)
        #expect(store.load() == Self.snapshot)
        // …and one whose id happens to be one of its sessions'.
        #expect(try store.patch(with: WidgetSnapshotTests.notice(.done, id: "t2"), from: other,
                                now: WidgetSnapshotTests.now.addingTimeInterval(60)) == false)
        #expect(store.load() == Self.snapshot)
    }
}
