import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("Unpairing on the device tells the computer (protocol §6.2 unpair, \"Unpairing on the device\")")
struct AppModelUnpairTests {
    static let computer = ComputerConnectionTests.computer
    static let record = VaultRecord(computer: computer, deviceKey: Data(repeating: 1, count: 32))
    static let day: TimeInterval = 24 * 3600

    /// What outlives a launch: the paired computers and the farewells, in the Keychain in the app.
    struct World {
        let vault: InMemoryVault
        let farewells: InMemoryVault
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!

        @MainActor
        func model(_ factory: ScriptedLinkFactory) -> AppModel {
            AppModel(environment: AppEnvironment(
                vault: vault, farewells: farewells, linkFactory: factory,
                deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"), defaults: defaults,
                relayPolicy: .debug, backoff: Backoff(base: 0.02, cap: 0.05), pushKeys: InMemoryPushKeyStore(),
                pushEnvironment: .sandbox))
        }

        var farewellIDs: [UUID] { (try? farewells.load().map(\.computer.id)) ?? [] }
    }

    static func world(paired: [VaultRecord] = [record], farewells: [VaultRecord] = []) -> World {
        World(vault: InMemoryVault(paired), farewells: InMemoryVault(farewells))
    }

    /// The rid of the `unpair` the link sent, once it has.
    static func unpairRid(_ link: ScriptedLink) async -> Int? {
        await eventually { link.sent.contains { if case .unpair = $0 { true } else { false } } }
        return link.sent.lazy.compactMap { if case .unpair(let rid) = $0 { rid } else { nil } }.first
    }

    @Test("an online computer hears it at once, on a connection of its own: nothing of it stays on the device")
    func online() async throws {
        let world = Self.world()
        let factory = ScriptedLinkFactory()
        let model = world.model(factory)
        model.startSelected()
        let first = try #require(await factory.link(1))
        first.comeOnline()
        #expect(await eventually { model.selectedConnection?.status == .online })

        model.unpair(Self.computer.id)
        #expect(model.computers.isEmpty)
        #expect(model.connections.isEmpty)
        #expect(try world.vault.load().isEmpty)
        #expect(await eventually { first.closed })

        let farewell = try #require(await factory.link(2))
        #expect(farewell.request.channel.deviceStaticKey == Self.record.deviceKey, "the key this computer knows")
        farewell.comeOnline()
        let rid = try #require(await Self.unpairRid(farewell))
        #expect(world.farewellIDs == [Self.computer.id], "kept until the computer answers")
        farewell.host(.ok(rid: rid))
        farewell.host(.bye(.revoked))
        #expect(await eventually { world.farewellIDs.isEmpty })
        #expect(await eventually { farewell.closed })
        #expect(model.computers.isEmpty)
        #expect(try world.vault.load().isEmpty, "the farewell's welcome never saves the computer back")
    }

    @Test("a computer out of reach hears it later: the farewell waits in the background and outlives the app")
    func later() async throws {
        let world = Self.world()
        let factory = ScriptedLinkFactory()
        let model = world.model(factory)
        model.startSelected()
        let first = try #require(await factory.link(1))
        first.emit(.hostPresence(online: false))
        #expect(await eventually { model.selectedConnection?.status == .waitingForComputer })

        model.unpair(Self.computer.id)
        let waiting = try #require(await factory.link(2))
        waiting.emit(.hostPresence(online: false))
        #expect(world.farewellIDs == [Self.computer.id])
        let since = try #require(try world.farewells.load().first?.unpairedAt)
        #expect(abs(since.timeIntervalSinceNow) < 60)

        // Into the background: it waits no more. The app is quit there; at the next launch the computer is back.
        model.setActive(false)
        #expect(await eventually { waiting.closed })
        let nextFactory = ScriptedLinkFactory()
        let relaunched = world.model(nextFactory)
        #expect(relaunched.computers.isEmpty, "a farewell is never listed")
        relaunched.startSelected()
        let link = try #require(await nextFactory.link(1))
        link.comeOnline()
        let rid = try #require(await Self.unpairRid(link))
        link.host(.ok(rid: rid))
        #expect(await eventually { world.farewellIDs.isEmpty })
    }

    @Test("a computer that had removed this device already, or isn't the one paired any more, ends the farewell",
          arguments: [LinkClosure.relay(code: 4401), .hostKeyMismatch])
    func nothingToTell(closure: LinkClosure) async throws {
        let world = Self.world()
        let factory = ScriptedLinkFactory()
        let model = world.model(factory)
        model.unpair(Self.computer.id)
        let farewell = try #require(await factory.link(1))
        farewell.emit(.closed(closure))
        #expect(await eventually { world.farewellIDs.isEmpty })
        try await Task.sleep(for: .milliseconds(150))
        #expect(factory.links.count == 1, "never tried again")
    }

    @Test("an Atelier from before unpair is told to wake this device no more, and the farewell ends")
    func olderAtelier() async throws {
        let world = Self.world()
        let factory = ScriptedLinkFactory()
        let model = world.model(factory)
        model.unpair(Self.computer.id)
        let farewell = try #require(await factory.link(1))
        farewell.comeOnline()
        let rid = try #require(await Self.unpairRid(farewell))
        farewell.host(.error(rid: rid, code: .invalid, message: "This message is not one Atelier understands."))
        #expect(await eventually { farewell.sent.contains { if case .push(_, nil) = $0 { true } else { false } } })
        let pushRid = try #require(farewell.sent.lazy.compactMap { if case .push(let rid, nil) = $0 { rid } else { nil } }.first)
        #expect(world.farewellIDs == [Self.computer.id])
        farewell.host(.ok(rid: pushRid))
        #expect(await eventually { world.farewellIDs.isEmpty })
        #expect(await eventually { farewell.closed })
    }

    @Test("forgetting a computer that removed this device leaves no farewell")
    func forgetRemoved() async throws {
        let world = Self.world()
        let factory = ScriptedLinkFactory()
        let model = world.model(factory)
        model.startSelected()
        let first = try #require(await factory.link(1))
        first.comeOnline()
        first.host(.bye(.revoked))
        first.emit(.closed(.relay(code: 4410)))
        #expect(await eventually { model.selectedConnection?.status == .stopped(.removed) })
        model.unpair(Self.computer.id)
        #expect(world.farewellIDs.isEmpty)
        try await Task.sleep(for: .milliseconds(150))
        #expect(factory.links.count == 1)
    }

    @Test("a farewell no computer heard within 30 days is given up at launch")
    func givesUp() async throws {
        var old = Self.record
        old.unpairedAt = Date().addingTimeInterval(-31 * Self.day)
        var recent = VaultRecord(
            computer: PairedComputer(id: UUID(), name: "Laptop", platform: "darwin", roomId: Self.computer.roomId,
                                     relay: Self.computer.relay, hostKey: Self.computer.hostKey,
                                     pairedAt: Self.computer.pairedAt),
            deviceKey: Data(repeating: 2, count: 32))
        recent.unpairedAt = Date().addingTimeInterval(-29 * Self.day)
        let world = Self.world(paired: [], farewells: [old, recent])
        let factory = ScriptedLinkFactory()
        let model = world.model(factory)
        #expect(world.farewellIDs == [recent.computer.id])
        model.startSelected()
        let link = try #require(await factory.link(1))
        #expect(link.request.channel.deviceStaticKey == recent.deviceKey)
        try await Task.sleep(for: .milliseconds(150))
        #expect(factory.links.count == 1)
    }
}
