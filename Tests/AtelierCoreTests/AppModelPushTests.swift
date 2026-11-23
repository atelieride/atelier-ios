import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("Registering for push notifications with each computer (protocol §6.2 push, §7)")
struct AppModelPushTests {
    static func model(_ factory: ScriptedLinkFactory, keys: InMemoryPushKeyStore,
                      computers: [PairedComputer] = [ComputerConnectionTests.computer]) -> AppModel {
        let vault = InMemoryVault(computers.map { VaultRecord(computer: $0, deviceKey: Data(repeating: 1, count: 32)) })
        return AppModel(environment: AppEnvironment(
            vault: vault, linkFactory: factory, deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"),
            defaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!, relayPolicy: .debug,
            backoff: Backoff(base: 0.02, cap: 0.05), pushKeys: keys, pushEnvironment: .sandbox))
    }

    static func registrations(_ link: ScriptedLink) -> [PushRegistration?] {
        link.sent.compactMap { if case .push(_, let registration) = $0 { registration } else { nil } }
    }

    static func pushCount(_ link: ScriptedLink) -> Int {
        link.sent.filter { if case .push = $0 { true } else { false } }.count
    }

    @Test("nothing is registered until notifications are allowed and the token is known; then on every connection")
    func registers() async throws {
        let factory = ScriptedLinkFactory()
        let keys = InMemoryPushKeyStore()
        let model = Self.model(factory, keys: keys)
        model.startSelected()
        let first = try #require(await factory.link(1))
        first.comeOnline()
        let connection = try #require(model.selectedConnection)
        #expect(await eventually { connection.status == .online })
        try await Task.sleep(for: .milliseconds(40))
        #expect(Self.pushCount(first) == 0, "permission not decided yet: nothing to say")

        model.setPushAuthorization(.allowed)
        try await Task.sleep(for: .milliseconds(40))
        #expect(Self.pushCount(first) == 0, "no token yet")

        // The token arrives while online: registered at once.
        model.setPushToken(Data([0xAB, 0x01, 0xFF]))
        #expect(await eventually { Self.pushCount(first) == 1 })
        let key = try keys.key(for: ComputerConnectionTests.computer.id)
        #expect(Self.registrations(first).last == PushRegistration(token: "ab01ff", environment: .sandbox, key: key.encoded))

        // Every new connection registers again (tokens change).
        first.emit(.closed(.network("lost")))
        let second = try #require(await factory.link(2))
        second.comeOnline()
        #expect(await eventually { Self.pushCount(second) == 1 })
        #expect(Self.registrations(second).last == PushRegistration(token: "ab01ff", environment: .sandbox,
                                                                     key: key.encoded))
    }

    @Test("notifications turned off: the computer is told to forget this device's token")
    func denied() async throws {
        let factory = ScriptedLinkFactory()
        let model = Self.model(factory, keys: InMemoryPushKeyStore())
        model.setPushToken(Data([1, 2]))
        model.setPushAuthorization(.denied)
        model.startSelected()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { Self.pushCount(link) == 1 })
        guard case .push(_, nil)? = link.sent.last else {
            Issue.record("expected an unregistration, got \(link.sent)")
            return
        }
    }

    @Test("each computer gets its own key; unpairing forgets it; a notification's key finds its computer")
    func keysPerComputer() async throws {
        let factory = ScriptedLinkFactory()
        let keys = InMemoryPushKeyStore()
        var other = ComputerConnectionTests.computer
        other = PairedComputer(id: UUID(), name: "Laptop", platform: "darwin", roomId: other.roomId, relay: other.relay,
                               hostKey: other.hostKey, pairedAt: other.pairedAt.addingTimeInterval(10))
        let model = Self.model(factory, keys: keys, computers: [ComputerConnectionTests.computer, other])
        let a = try keys.key(for: ComputerConnectionTests.computer.id)
        let b = try keys.key(for: other.id)
        #expect(a != b)
        #expect(model.computer(forKeyId: a.keyId) == ComputerConnectionTests.computer.id)
        #expect(model.computer(forKeyId: b.keyId) == other.id)
        model.unpair(other.id)
        #expect(try keys.find(keyId: b.keyId) == nil)
        #expect(model.computer(forKeyId: b.keyId) == nil)
    }
}
