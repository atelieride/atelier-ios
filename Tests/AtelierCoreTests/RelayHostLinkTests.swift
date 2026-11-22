import CryptoKit
import Foundation
import Testing
@testable import AtelierCore

@Suite("Relay link: socket, relay frames and the secure channel (protocol §4.2, §5)")
struct RelayHostLinkTests {
    static let room = String(repeating: "R", count: 43)
    static let relay = try! RelayEndpoint(validating: "https://relay.example.org", policy: .release)
    static let hello = DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0")

    static func link(kind: SecureChannelKind = .device(roomId: room), pin: Data? = nil,
                     timing: RelayHostLink.Timing = .init(pingInterval: .seconds(60), pongTimeout: .seconds(60),
                                                          handshakeTimeout: .seconds(60)))
        -> (RelayHostLink, InMemoryConnector) {
        let connector = InMemoryConnector()
        let request = HostLinkRequest(
            relay: relay,
            channel: SecureChannelConfiguration(kind: kind, deviceStaticKey: Curve25519.KeyAgreement.PrivateKey().rawRepresentation,
                                                pinnedHostKey: pin, deviceHello: hello))
        return (RelayHostLink(request: request, connector: connector, timing: timing), connector)
    }

    /// The relay says the host is online, the host answers the handshake: returns the host's channel.
    static func bringOnline(_ server: InMemoryWebSocketPair.End, kind: SecureChannelKind = .device(roomId: room),
                            hostStatic: Curve25519.KeyAgreement.PrivateKey = .init()) async throws -> TestHostChannel {
        try await server.status(true)
        let host = try TestHostChannel(kind: kind, hostStatic: hostStatic)
        try await server.send(.binary(try host.answer(try await server.nextBinary())))
        try host.finish(try await server.nextBinary())
        return host
    }

    @Test("opens the device URL and waits for the host before saying anything")
    func waitsForHost() async throws {
        let (link, connector) = Self.link()
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        #expect(connector.urls.map(\.absoluteString) == ["wss://relay.example.org/v1/device/\(Self.room)"])
        try await pair.server.status(false)
        #expect(await log.waitFor { $0 == .hostPresence(online: false) } != nil)
        // No handshake while the host is offline.
        try await Task.sleep(for: .milliseconds(30))
        #expect(pair.sentByClient.isEmpty)
        try await pair.server.status(true)
        #expect(await log.waitFor { $0 == .hostPresence(online: true) } != nil)
        let message1 = try await pair.server.nextBinary()
        #expect(message1.count == 32)
        await link.close()
    }

    @Test("completes the handshake, decodes host messages and seals device messages")
    func roundTrip() async throws {
        let (link, connector) = Self.link()
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        let host = try await Self.bringOnline(pair.server)
        let secured = await log.waitFor { if case .secured = $0 { return true }; return false }
        #expect(secured == .secured(host.hello, hostKey: host.hostStatic.publicKey.rawRepresentation))
        #expect(host.deviceHello == Self.hello)

        for frame in try host.seal(json: #"{"t":"welcome","host":{"name":"Studio","platform":"darwin"}}"#) {
            try await pair.server.send(.binary(frame))
        }
        #expect(await log.waitFor { $0 == .message(.welcome(host: HostInfo(name: "Studio", platform: "darwin"), room: nil)) } != nil)

        await link.send(.attach(rid: 1, id: "t1", cols: 80, rows: 24))
        let opened = try #require(try host.open(try await pair.server.nextBinary()))
        #expect(try JSONSerialization.jsonObject(with: opened) as? NSDictionary
                == ["t": "attach", "rid": 1, "id": "t1", "cols": 80, "rows": 24] as NSDictionary)
        await link.close()
        #expect(await log.waitFor { $0 == .closed(.cancelled) } != nil)
        #expect(pair.client.wasClosedByClient)
    }

    @Test("messages sent at once arrive whole and in order")
    func ordering() async throws {
        let (link, connector) = Self.link()
        await link.start()
        let pair = await connector.nextConnection()
        let host = try await Self.bringOnline(pair.server)
        try await Task.sleep(for: .milliseconds(20))
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                group.addTask { await link.send(.input(id: "t1", data: String(repeating: "\(index % 10)", count: 30_000 + index))) }
            }
        }
        var received = 0
        while received < 40 {
            if try host.open(try await pair.server.nextBinary()) != nil { received += 1 }
        }
        #expect(received == 40)
        await link.close()
    }

    @Test("a host that isn't the pinned one is dropped before message 3")
    func pinning() async throws {
        let (link, connector) = Self.link(pin: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        try await pair.server.status(true)
        let host = try TestHostChannel(kind: .device(roomId: Self.room))
        try await pair.server.send(.binary(try host.answer(try await pair.server.nextBinary())))
        #expect(await log.waitFor { if case .closed = $0 { return true }; return false } == .closed(.hostKeyMismatch))
        // The socket ended without a third message.
        await #expect(throws: (any Error).self) { try await pair.server.nextBinary() }
    }

    @Test("relay close codes and refused upgrades come back as they are", arguments: [
        (WebSocketClosure(closeCode: 4401), LinkClosure.relay(code: 4401)),
        (WebSocketClosure(closeCode: 4408), LinkClosure.relay(code: 4408)),
        (WebSocketClosure(httpStatus: 404), LinkClosure.http(status: 404)),
        (WebSocketClosure(httpStatus: 429), LinkClosure.http(status: 429)),
        (WebSocketClosure(failure: "offline"), LinkClosure.network("offline")),
    ])
    func closures(closure: WebSocketClosure, expected: LinkClosure) async throws {
        let (link, connector) = Self.link()
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        pair.server.end(closure)
        #expect(await log.waitFor { if case .closed = $0 { return true }; return false } == .closed(expected))
    }

    @Test("an unreadable frame or message closes the link")
    func garbage() async throws {
        let (link, connector) = Self.link()
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        let host = try await Self.bringOnline(pair.server)
        for frame in try host.seal(json: "this is not json") { try await pair.server.send(.binary(frame)) }
        let closed = await log.waitFor { if case .closed = $0 { return true }; return false }
        guard case .closed(.protocolError)? = closed else {
            Issue.record("expected a protocol error, got \(String(describing: closed))")
            return
        }
        #expect(pair.client.wasClosedByClient)
    }

    @Test("a binary frame before the handshake closes the link")
    func earlyFrame() async throws {
        let (link, connector) = Self.link()
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        try await pair.server.send(.binary(Data(count: 48)))
        let closed = await log.waitFor { if case .closed = $0 { return true }; return false }
        guard case .closed(.protocolError)? = closed else {
            Issue.record("expected a protocol error, got \(String(describing: closed))")
            return
        }
    }

    @Test("when the host goes away and comes back, a fresh handshake runs on the same socket")
    func hostReturns() async throws {
        let (link, connector) = Self.link()
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        _ = try await Self.bringOnline(pair.server)
        #expect(await log.waitFor { if case .secured = $0 { return true }; return false } != nil)
        try await pair.server.status(false)
        #expect(await log.waitFor { $0 == .hostPresence(online: false) } != nil)
        let second = try await Self.bringOnline(pair.server)
        #expect(second.isEstablished)
        #expect(await eventuallyCount(log, of: { if case .secured = $0 { return true }; return false }, equals: 2))
        await link.close()
    }

    @Test("a pairing channel doesn't survive its host going away")
    func pairingHostGone() async throws {
        let kind = SecureChannelKind.pair(lookup: String(repeating: "L", count: 43), psk: Data(repeating: 1, count: 32))
        let (link, connector) = Self.link(kind: kind)
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        #expect(connector.urls.first?.absoluteString == "wss://relay.example.org/v1/pair/\(String(repeating: "L", count: 43))")
        _ = try await Self.bringOnline(pair.server, kind: kind)
        try await pair.server.status(false)
        #expect(await log.waitFor { if case .closed = $0 { return true }; return false } == .closed(.hostWentAway))
    }

    @Test("pings the relay, and gives up when nothing answers")
    func keepAlive() async throws {
        let (link, connector) = Self.link(timing: .init(pingInterval: .milliseconds(50), pongTimeout: .milliseconds(100),
                                                        handshakeTimeout: .seconds(60)))
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        try await pair.server.status(false)
        #expect(try await pair.server.nextText() == #"{"t":"ping"}"#)
        try await pair.server.sendText(#"{"t":"pong"}"#)
        #expect(try await pair.server.nextText() == #"{"t":"ping"}"#)
        // No pong this time.
        #expect(await log.waitFor { if case .closed = $0 { return true }; return false } == .closed(.timedOut))
    }

    @Test("a host that never answers the handshake times out")
    func handshakeTimeout() async throws {
        let (link, connector) = Self.link(timing: .init(pingInterval: .seconds(60), pongTimeout: .seconds(60),
                                                        handshakeTimeout: .milliseconds(80)))
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        try await pair.server.status(true)
        _ = try await pair.server.nextBinary()
        #expect(await log.waitFor { if case .closed = $0 { return true }; return false } == .closed(.timedOut))
    }

    @Test("unknown relay frames are ignored")
    func unknownText() async throws {
        let (link, connector) = Self.link()
        let log = EventLog(link.events)
        await link.start()
        let pair = await connector.nextConnection()
        try await pair.server.sendText(#"{"t":"weather","sky":"clear"}"#)
        try await pair.server.sendText("not json")
        try await pair.server.status(true)
        #expect(await log.waitFor { $0 == .hostPresence(online: true) } != nil)
        #expect(await log.closure == nil)
        await link.close()
    }
}

private func eventuallyCount(_ log: EventLog, of match: @escaping @Sendable (LinkEvent) -> Bool, equals count: Int) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(3)
    while ContinuousClock.now < deadline {
        if await log.events.filter(match).count == count { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return false
}

@Suite("Reconnect backoff")
struct BackoffTests {
    @Test("grows, is capped, and jitters within the upper half")
    func growth() {
        let backoff = Backoff(base: 0.5, cap: 30)
        #expect(backoff.delay(attempt: 0, random: 1) == 0.5)
        #expect(backoff.delay(attempt: 0, random: 0) == 0.25)
        #expect(backoff.delay(attempt: 3, random: 1) == 4)
        #expect(backoff.delay(attempt: 3, random: 0) == 2)
        #expect(backoff.delay(attempt: 20, random: 1) == 30)
        #expect(backoff.delay(attempt: 1000, random: 0.5) == 22.5)
        let random = backoff.delay(attempt: 2)
        #expect(random >= 1 && random <= 2)
    }
}
