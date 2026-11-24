import CryptoKit
import Foundation
import Testing
@testable import AtelierCore

@Suite("Transport framing (protocol §5)")
struct TransportFramingTests {
    @Test("a short message is one final fragment")
    func single() throws {
        let fragments = try TransportFraming.fragments(of: Data("{\"t\":\"x\"}".utf8))
        #expect(fragments == [Data([0x00]) + Data("{\"t\":\"x\"}".utf8)])
    }

    @Test("fragments hold at most 65535 − 16 − 1 bytes, flagged 0x01 until the last")
    func boundaries() throws {
        let max = TransportFraming.maxFragmentPayload
        #expect(max == 65518)
        #expect(try TransportFraming.fragments(of: Data(count: max)).count == 1)
        let two = try TransportFraming.fragments(of: Data(count: max + 1))
        #expect(two.count == 2)
        #expect(two[0].first == 0x01 && two[0].count == max + 1)
        #expect(two[1].first == 0x00 && two[1].count == 2)
        let many = try TransportFraming.fragments(of: Data(count: max * 3))
        #expect(many.count == 3)
        #expect(many.allSatisfy { $0.count <= 65535 - 16 })
        #expect(many.dropLast().allSatisfy { $0.first == 0x01 })
        #expect(many.last?.first == 0x00)
    }

    @Test("reassembles what it fragmented")
    func roundTrip() throws {
        let message = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0) })
        var reassembler = TransportReassembler()
        var result: Data?
        for fragment in try TransportFraming.fragments(of: message) {
            #expect(result == nil)
            result = try reassembler.append(fragment)
        }
        #expect(result == message)
        // Ready for the next message.
        #expect(try reassembler.append(Data([0x00]) + Data("{}".utf8)) == Data("{}".utf8))
    }

    @Test("refuses an empty plaintext or an unknown flag")
    func malformed() {
        var reassembler = TransportReassembler()
        #expect(throws: FramingError.malformedFragment) { try reassembler.append(Data()) }
        var other = TransportReassembler()
        #expect(throws: FramingError.malformedFragment) { try other.append(Data([0x02, 0x41])) }
    }

    @Test("caps a message at 8 MiB on both sides")
    func cap() throws {
        #expect(TransportFraming.maxMessageSize == 8 * 1024 * 1024)
        #expect(throws: FramingError.messageTooLarge) {
            try TransportFraming.fragments(of: Data(count: TransportFraming.maxMessageSize + 1))
        }
        var reassembler = TransportReassembler()
        let chunk = Data([0x01]) + Data(count: TransportFraming.maxFragmentPayload)
        #expect(throws: FramingError.messageTooLarge) {
            for _ in 0...(TransportFraming.maxMessageSize / TransportFraming.maxFragmentPayload) {
                _ = try reassembler.append(chunk)
            }
        }
        // Exactly 8 MiB is fine.
        var exact = TransportReassembler()
        let fragments = try TransportFraming.fragments(of: Data(count: TransportFraming.maxMessageSize))
        var last: Data?
        for fragment in fragments { last = try exact.append(fragment) }
        #expect(last?.count == TransportFraming.maxMessageSize)
    }
}

@Suite("Secure channel, device against host (protocol §5)")
struct SecureChannelTests {
    static let room = String(repeating: "r", count: 43)
    static let lookup = String(repeating: "L", count: 43)
    static let psk = Data(repeating: 7, count: 32)
    static let deviceHello = DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0")

    static func device(_ kind: SecureChannelKind, pin: Data? = nil, limit: UInt64 = SecureChannel.messageLimit,
                       key: Curve25519.KeyAgreement.PrivateKey = .init()) throws -> SecureChannel {
        try SecureChannel(configuration: SecureChannelConfiguration(
            kind: kind, deviceStaticKey: key.rawRepresentation, pinnedHostKey: pin, deviceHello: deviceHello,
            messageLimit: limit))
    }

    /// Runs the three handshake messages; returns the device's outputs for message 2.
    @discardableResult
    static func establish(_ device: SecureChannel, _ host: TestHostChannel) throws -> [SecureChannel.Output] {
        let message2 = try host.answer(try device.start())
        let outputs = try device.receive(message2)
        guard case .send(let message3)? = outputs.first else {
            Issue.record("expected message 3 first, got \(outputs)")
            return outputs
        }
        try host.finish(message3)
        return outputs
    }

    @Test("the prologue is atelier-remote-v1, kind and id separated by zero bytes")
    func prologue() {
        let expected = Data("atelier-remote-v1".utf8) + Data([0]) + Data("pair".utf8) + Data([0]) + Data(Self.lookup.utf8)
        #expect(SecureChannelKind.pair(lookup: Self.lookup, psk: Self.psk).prologue == expected)
        let device = Data("atelier-remote-v1".utf8) + Data([0]) + Data("device".utf8) + Data([0]) + Data(Self.room.utf8)
        #expect(SecureChannelKind.device(roomId: Self.room).prologue == device)
    }

    @Test("pairing (XXpsk3) and device (XX) channels complete and exchange the hellos", arguments: [
        SecureChannelKind.pair(lookup: SecureChannelTests.lookup, psk: SecureChannelTests.psk),
        SecureChannelKind.device(roomId: SecureChannelTests.room),
    ])
    func handshake(kind: SecureChannelKind) throws {
        let deviceKey = Curve25519.KeyAgreement.PrivateKey()
        let device = try Self.device(kind, key: deviceKey)
        let host = try TestHostChannel(kind: kind)
        let message1 = try device.start()
        // `e` and an empty payload, which XXpsk3 already encrypts (its `e` mixes the key).
        #expect(message1.count == 32 + (kind.psk == nil ? 0 : 16))
        let outputs = try device.receive(try host.answer(message1))
        guard case .send(let message3)? = outputs.first else {
            Issue.record("expected message 3 first, got \(outputs)")
            return
        }
        try host.finish(message3)
        #expect(outputs.count == 2)
        guard case .established(let hello, let hostKey) = outputs.last else {
            Issue.record("expected established, got \(outputs)")
            return
        }
        #expect(hello == host.hello)
        #expect(hostKey == host.hostStatic.publicKey.rawRepresentation)
        #expect(device.isEstablished)
        #expect(host.deviceHello == Self.deviceHello)
        #expect(host.deviceKey == deviceKey.publicKey.rawRepresentation)
    }

    @Test("application messages travel both ways, fragmented when large")
    func messages() throws {
        let device = try Self.device(.device(roomId: Self.room))
        let host = try TestHostChannel(kind: .device(roomId: Self.room))
        try Self.establish(device, host)

        let big = Data(("{\"t\":\"out\",\"data\":\"" + String(repeating: "x", count: 300_000) + "\"}").utf8)
        let frames = try host.seal(big)
        #expect(frames.count == 5)
        #expect(frames.allSatisfy { $0.count <= 65535 })
        var received: [Data] = []
        for frame in frames {
            for output in try device.receive(frame) {
                if case .message(let data) = output { received.append(data) }
            }
        }
        #expect(received == [big])

        let request = Data("{\"t\":\"attach\",\"rid\":1}".utf8)
        let sealed = try device.seal(request)
        #expect(sealed.count == 1)
        #expect(try host.open(sealed[0]) == request)
    }

    @Test("a pinned host key that matches is accepted")
    func pinMatches() throws {
        let hostKey = Curve25519.KeyAgreement.PrivateKey()
        let device = try Self.device(.device(roomId: Self.room), pin: hostKey.publicKey.rawRepresentation)
        let host = try TestHostChannel(kind: .device(roomId: Self.room), hostStatic: hostKey)
        try Self.establish(device, host)
        #expect(device.isEstablished)
    }

    @Test("a host whose key differs from the pin is refused before the device reveals itself")
    func pinMismatch() throws {
        let device = try Self.device(.pair(lookup: Self.lookup, psk: Self.psk),
                                     pin: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
        let host = try TestHostChannel(kind: .pair(lookup: Self.lookup, psk: Self.psk))
        let message2 = try host.answer(try device.start())
        #expect(throws: SecureChannelError.hostKeyMismatch) { try device.receive(message2) }
        #expect(!device.isEstablished)
        // Nothing more goes out once the channel failed.
        #expect(throws: SecureChannelError.closed) { try device.seal(Data("{}".utf8)) }
    }

    @Test("a host on another prologue fails the handshake")
    func prologueMismatch() throws {
        let device = try Self.device(.device(roomId: Self.room))
        let host = try TestHostChannel(kind: .device(roomId: Self.room), prologueID: "another-room")
        let message2 = try host.answer(try device.start())
        #expect(throws: SecureChannelError.noise(.decryptionFailed)) { try device.receive(message2) }
    }

    @Test("a host hello that names nothing, or no payload at all, still secures the channel",
          arguments: [#"{"v":1,"name":""}"#, #"{"v":1}"#, ""])
    func namelessHello(payload: String) throws {
        let kind = SecureChannelKind.device(roomId: Self.room)
        let device = try Self.device(kind)
        let responder = try NoiseHandshakeState(pattern: .xx, role: .responder, prologue: kind.prologue, staticKey: .init())
        _ = try responder.readMessage(try device.start())
        let outputs = try device.receive(try responder.writeMessage(payload: Data(payload.utf8)))
        guard outputs.count == 2, case .established(let hello, _) = outputs[1] else {
            Issue.record("not established: \(outputs)")
            return
        }
        #expect(hello.givenName == nil)
    }

    @Test("an unreadable host hello closes the channel")
    func badHello() throws {
        let kind = SecureChannelKind.device(roomId: Self.room)
        let device = try Self.device(kind)
        let responder = try NoiseHandshakeState(pattern: .xx, role: .responder, prologue: kind.prologue, staticKey: .init())
        _ = try responder.readMessage(try device.start())
        let message2 = try responder.writeMessage(payload: Data("not json".utf8))
        #expect(throws: SecureChannelError.invalidHostHello) { try device.receive(message2) }
    }

    @Test("a tampered transport frame closes the channel")
    func tampered() throws {
        let device = try Self.device(.device(roomId: Self.room))
        let host = try TestHostChannel(kind: .device(roomId: Self.room))
        try Self.establish(device, host)
        var frame = try #require(try host.seal(json: "{\"t\":\"ok\",\"rid\":1}").first)
        // Index from startIndex: a test must fail, not trap, if a slice ever slips through.
        frame[frame.startIndex + 3] ^= 0x80
        #expect(throws: SecureChannelError.noise(.decryptionFailed)) { try device.receive(frame) }
        #expect(throws: SecureChannelError.closed) { try device.receive(try host.seal(json: "{}")[0]) }
    }

    @Test("frames before the handshake starts, or a second start, are refused")
    func order() throws {
        let device = try Self.device(.device(roomId: Self.room))
        #expect(throws: SecureChannelError.unexpectedFrame) { try device.receive(Data(count: 48)) }
        let other = try Self.device(.device(roomId: Self.room))
        _ = try other.start()
        #expect(throws: SecureChannelError.unexpectedFrame) { try other.start() }
        #expect(throws: SecureChannelError.notEstablished) { try other.seal(Data("{}".utf8)) }
    }

    @Test("the channel ends after its transport message limit")
    func limit() throws {
        let device = try Self.device(.device(roomId: Self.room), limit: 2)
        let host = try TestHostChannel(kind: .device(roomId: Self.room))
        try Self.establish(device, host)
        _ = try device.seal(Data("{}".utf8))
        _ = try device.seal(Data("{}".utf8))
        #expect(throws: SecureChannelError.messageLimitReached) { try device.seal(Data("{}".utf8)) }
    }
}
