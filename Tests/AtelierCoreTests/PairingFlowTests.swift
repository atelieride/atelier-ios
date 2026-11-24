import CryptoKit
import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("Pairing flow (protocol §2, §5 pairing decision)")
struct PairingFlowTests {
    static let relay = try! RelayEndpoint(validating: "https://relay.example.org", policy: .release)
    static let code = PairingCode("7K4Q-9MXD-2HTR")!
    static let room = String(repeating: "R", count: 43)

    final class Paired {
        var record: VaultRecord?
        var link: (any HostLink)?
        var host: HostInfo?
    }

    static func flow(_ factory: ScriptedLinkFactory, pin: Data? = nil, hostName: String? = nil,
                     approvalTimeout: Duration = .seconds(5)) -> (PairingFlow, Paired) {
        let paired = Paired()
        let flow = PairingFlow(
            request: PairingRequest(code: code, relay: relay, pinnedHostKey: pin, hostName: hostName),
            factory: factory, deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"),
            approvalTimeout: approvalTimeout
        ) { record, link, host in
            paired.record = record
            paired.link = link
            paired.host = host
        }
        return (flow, paired)
    }

    @Test("derives the lookup and psk, opens the pairing channel with a fresh device key")
    func opensPairingChannel() async throws {
        let factory = ScriptedLinkFactory()
        let (flow, _) = Self.flow(factory, pin: Data(repeating: 4, count: 32))
        #expect(flow.phase == .preparing)
        flow.start()
        let link = try #require(await factory.link(1))
        let secrets = Self.code.deriveSecrets()
        #expect(link.request.channel.kind == .pair(lookup: secrets.lookup, psk: secrets.psk))
        #expect(link.request.channel.pinnedHostKey == Data(repeating: 4, count: 32))
        #expect(link.request.channel.deviceStaticKey.count == 32)
        #expect(link.request.pairingCode == Self.code)
        #expect(await eventually { flow.phase == .connecting })
    }

    @Test("waits for the computer, asks for confirmation, and pairs on welcome")
    func pairs() async throws {
        let factory = ScriptedLinkFactory()
        let (flow, paired) = Self.flow(factory)
        flow.start()
        let link = try #require(await factory.link(1))
        link.emit(.hostPresence(online: false))
        #expect(await eventually { flow.phase == .waitingForComputer })
        link.emit(.hostPresence(online: true))
        #expect(await eventually { flow.phase == .connecting })
        let hostKey = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        link.emit(.secured(HostHello(name: "Studio", app: "2.4.0", platform: "darwin"), hostKey: hostKey))
        #expect(await eventually { flow.phase == .confirming(computerName: "Studio") })
        link.host(.welcome(host: HostInfo(name: "Studio", platform: "darwin"), room: Self.room))
        #expect(await eventually { if case .paired = flow.phase { true } else { false } })

        let record = try #require(paired.record)
        #expect(record.computer.roomId == Self.room)
        #expect(record.computer.hostKey == hostKey)
        #expect(record.computer.name == "Studio")
        #expect(record.computer.platform == "darwin")
        #expect(record.computer.relay == Self.relay)
        #expect(record.deviceKey == link.request.channel.deviceStaticKey)
        // The live channel is handed over, not closed.
        #expect(paired.link === link)
        #expect(!link.closed)
    }

    @Test("a host that names nothing in the handshake: the QR code's name, or none, until welcome names it",
          arguments: [String?.none, "Studio (QR)"])
    func namelessHello(qrName: String?) async throws {
        let factory = ScriptedLinkFactory()
        let (flow, paired) = Self.flow(factory, hostName: qrName)
        flow.start()
        let link = try #require(await factory.link(1))
        link.emit(.secured(HostHello(name: ""), hostKey: Data(repeating: 9, count: 32)))
        #expect(await eventually { flow.phase == .confirming(computerName: qrName) })
        #expect(flow.computerName == qrName)
        link.host(.welcome(host: HostInfo(name: "Studio", platform: "darwin"), room: Self.room))
        #expect(await eventually { if case .paired = flow.phase { true } else { false } })
        #expect(paired.record?.computer.name == "Studio")
        #expect(paired.record?.computer.platform == "darwin")
    }

    @Test("a refusal or a failure says why", arguments: [
        (PairingFlowTests.Outcome.denied(.declined), PairingFlow.Failure.declined),
        (.denied(.expired), .expired),
        (.denied(.disabled), .remoteAccessOff),
        (.closed(.http(status: 404)), .codeNotFound),
        (.closed(.relay(code: 4404)), .codeNotFound),
        (.closed(.http(status: 429)), .tooManyAttempts),
        (.closed(.relay(code: 4429)), .tooManyAttempts),
        (.closed(.network("offline")), .unreachable),
        (.closed(.hostKeyMismatch), .identityMismatch),
        (.closed(.relay(code: 4408)), .timedOut),
        (.closed(.timedOut), .timedOut),
    ])
    func failures(outcome: Outcome, expected: PairingFlow.Failure) async throws {
        let factory = ScriptedLinkFactory()
        let (flow, paired) = Self.flow(factory)
        flow.start()
        let link = try #require(await factory.link(1))
        switch outcome {
        case .denied(let reason):
            link.emit(.secured(HostHello(name: "Studio", app: nil, platform: nil), hostKey: Data(count: 32)))
            link.host(.denied(reason))
        case .closed(let closure):
            link.emit(.closed(closure))
        }
        #expect(await eventually { flow.phase == .failed(expected) })
        #expect(paired.record == nil)
    }

    enum Outcome: Sendable {
        case denied(HostMessage.DenialReason)
        case closed(LinkClosure)
    }

    @Test("the computer going away mid-question is an interruption")
    func interrupted() async throws {
        let factory = ScriptedLinkFactory()
        let (flow, _) = Self.flow(factory)
        flow.start()
        let link = try #require(await factory.link(1))
        link.emit(.secured(HostHello(name: "Studio", app: nil, platform: nil), hostKey: Data(count: 32)))
        link.emit(.closed(.hostWentAway))
        #expect(await eventually { flow.phase == .failed(.interrupted) })
    }

    @Test("no answer in time fails the pairing")
    func approvalTimeout() async throws {
        let factory = ScriptedLinkFactory()
        let (flow, _) = Self.flow(factory, approvalTimeout: .milliseconds(60))
        flow.start()
        let link = try #require(await factory.link(1))
        link.emit(.secured(HostHello(name: "Studio", app: nil, platform: nil), hostKey: Data(count: 32)))
        #expect(await eventually { flow.phase == .failed(.timedOut) })
        #expect(await eventually { link.closed })
    }

    @Test("a welcome without a room isn't a pairing")
    func noRoom() async throws {
        let factory = ScriptedLinkFactory()
        let (flow, _) = Self.flow(factory)
        flow.start()
        let link = try #require(await factory.link(1))
        link.emit(.secured(HostHello(name: "Studio", app: nil, platform: nil), hostKey: Data(count: 32)))
        link.host(.welcome(host: HostInfo(name: "Studio", platform: nil), room: nil))
        #expect(await eventually { flow.phase == .failed(.incompatible) })
    }

    @Test("cancel closes the channel")
    func cancel() async throws {
        let factory = ScriptedLinkFactory()
        let (flow, _) = Self.flow(factory)
        flow.start()
        let link = try #require(await factory.link(1))
        flow.cancel()
        #expect(await eventually { link.closed })
        #expect(flow.phase == .cancelled)
    }
}

@MainActor
@Suite("Paired computers in the vault")
struct VaultTests {
    static func record(_ name: String, at seconds: TimeInterval) -> VaultRecord {
        VaultRecord(
            computer: PairedComputer(
                id: UUID(), name: name, platform: "darwin", roomId: String(repeating: "R", count: 43),
                relay: try! RelayEndpoint(validating: "https://relay.example.org", policy: .release),
                hostKey: Data(repeating: 9, count: 32), pairedAt: Date(timeIntervalSince1970: seconds)),
            deviceKey: Data(repeating: 1, count: 32))
    }

    @Test("the Keychain keeps, updates and forgets paired computers, oldest first", arguments: [true, false])
    func roundTrip(keychain: Bool) throws {
        // A service of its own so the app's real pairings are never touched.
        let vault: any ComputerVault = keychain ? KeychainVault(service: "dev.useatelier.ios.tests.\(UUID().uuidString)")
                                                : InMemoryVault()
        defer { if let keychain = vault as? KeychainVault { try? keychain.deleteAll() } }
        #expect(try vault.load().isEmpty)
        var a = Self.record("A", at: 2), b = Self.record("B", at: 1)
        try vault.save(a)
        try vault.save(b)
        #expect(try vault.load().map(\.computer.name) == ["B", "A"])
        a.computer.name = "A2"
        try vault.save(a)
        #expect(try vault.load().map(\.computer.name) == ["B", "A2"])
        #expect(try vault.load().last?.deviceKey == a.deviceKey)
        try vault.delete(b.computer.id)
        #expect(try vault.load().map(\.computer.id) == [a.computer.id])
        b.computer.name = "unused"
        _ = b
    }

    @Test("Keychain items are this-device-only and never synced")
    func accessibility() throws {
        let vault = KeychainVault(service: "dev.useatelier.ios.tests.\(UUID().uuidString)")
        defer { try? vault.deleteAll() }
        try vault.save(Self.record("A", at: 1))
        let attributes = try #require(vault.attributes().first)
        #expect(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        #expect((attributes[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue != true)
    }
}
