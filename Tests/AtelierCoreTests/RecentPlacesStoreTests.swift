import Foundation
import Testing
@testable import AtelierCore

@Suite("The places this device remembers starting from")
struct RecentPlacesStoreTests {
    static func store() -> RecentPlacesStore {
        RecentPlacesStore(defaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!)
    }

    static func ref(_ project: String, _ place: String? = nil) -> PlaceRef {
        PlaceRef(project: project, place: place)
    }

    @Test("most recent first, each place once")
    func order() {
        let store = Self.store()
        let computer = UUID()
        let a = Self.ref("p1", "w1"), b = Self.ref("p2")
        store.record(a, for: computer)
        store.record(b, for: computer)
        store.record(a, for: computer)
        #expect(store.places(for: computer) == [a, b])
    }

    @Test("at most eight places are kept")
    func limit() {
        let store = Self.store()
        let computer = UUID()
        for n in 1...9 { store.record(Self.ref("p\(n)"), for: computer) }
        let kept = store.places(for: computer)
        #expect(kept.count == 8)
        #expect(kept.first == Self.ref("p9"))
        #expect(kept.last == Self.ref("p2"))
    }

    @Test("each computer has its own list, kept across stores on the same defaults")
    func perComputer() {
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let first = UUID(), second = UUID()
        RecentPlacesStore(defaults: defaults).record(Self.ref("p1"), for: first)
        RecentPlacesStore(defaults: defaults).record(Self.ref("p2"), for: second)
        let store = RecentPlacesStore(defaults: defaults)
        #expect(store.places(for: first) == [Self.ref("p1")])
        #expect(store.places(for: second) == [Self.ref("p2")])
        #expect(store.places(for: UUID()).isEmpty)
    }

    @Test("a damaged value reads as no memory")
    func damaged() {
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let computer = UUID()
        defaults.set(Data("not json".utf8), forKey: "recentPlaces.\(computer.uuidString)")
        #expect(RecentPlacesStore(defaults: defaults).places(for: computer).isEmpty)
    }

    @Test("forgetting a computer drops its places and keeps the other computers'")
    func forget() throws {
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let store = RecentPlacesStore(defaults: defaults)
        let gone = UUID(), kept = UUID()
        store.record(Self.ref("p1", "w1"), for: gone)
        store.record(Self.ref("p2"), for: kept)
        store.forget(gone)
        #expect(store.places(for: gone).isEmpty)
        #expect(defaults.object(forKey: "recentPlaces.\(gone.uuidString)") == nil)
        #expect(store.places(for: kept) == [Self.ref("p2")])
    }

    @MainActor
    @Test("unpairing a computer leaves nothing of where the device was on it")
    func unpairForgets() throws {
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let model = AppModelLookTests.model(ScriptedLinkFactory(), defaults: defaults)
        let id = ComputerConnectionTests.computer.id
        model.recentPlaces.record(Self.ref("p1", "w1"), for: id)
        model.unpair(id)
        #expect(defaults.object(forKey: "recentPlaces.\(id.uuidString)") == nil)
    }
}
