import CryptoKit
import Foundation
import Testing
@testable import AtelierCore

/// Vectors the Mac side generates (Tests/Fixtures/remote-interop-vectors.json): pairing codes and their PBKDF2
/// derivation, the room id, and one transcript per channel kind (handshake, then transport messages whose
/// plaintexts start with the fragment byte). A mismatch means one side deviates from protocol.md.
@Suite("Interop with the Mac side", .enabled(if: Fixtures.url("remote-interop-vectors.json") != nil,
                                             "remote-interop-vectors.json not provided"))
struct InteropVectorTests {
    struct Document: Decodable {
        struct Room: Decodable { let secret: String; let id: String }
        struct Code: Decodable { let code: String; let formatted: String; let lookup: String; let psk: String }
        struct Normalize: Decodable { let input: String; let code: String? }
        struct Message: Decodable { let from: String; let payload: String; let ciphertext: String }
        struct Handshake: Decodable {
            let kind: String
            let `protocol`: String
            let prologue: String
            let initiatorStatic, initiatorStaticPublic, initiatorEphemeral: String
            let responderStatic, responderStaticPublic, responderEphemeral: String
            let psk: String?
            let messages: [Message]
            let handshakeHash: String
        }

        let room: Room
        let codes: [Code]
        let normalize: [Normalize]
        let handshakes: [Handshake]
    }

    static func document() throws -> Document {
        try JSONDecoder().decode(Document.self, from: Fixtures.data("remote-interop-vectors.json"))
    }

    static func kind(of handshake: Document.Handshake, in document: Document) throws -> SecureChannelKind {
        switch handshake.kind {
        case "device":
            return .device(roomId: document.room.id)
        case "pair":
            let psk = try #require(handshake.psk)
            let code = try #require(document.codes.first { $0.psk == psk }, "no code has the transcript's psk")
            return .pair(lookup: code.lookup, psk: Data(hex: psk))
        default:
            Issue.record("unknown kind \(handshake.kind)")
            throw CancellationError()
        }
    }

    @Test("pairing codes: normalisation, formatting, lookup and psk")
    func codes() throws {
        let document = try Self.document()
        #expect(!document.codes.isEmpty)
        for vector in document.codes {
            let code = try #require(PairingCode(vector.code))
            #expect(code.formatted == vector.formatted)
            let secrets = code.deriveSecrets()
            #expect(secrets.lookup == vector.lookup, "lookup of \(vector.code)")
            #expect(secrets.psk.hex == vector.psk, "psk of \(vector.code)")
        }
        for case_ in document.normalize {
            #expect(PairingCode(case_.input)?.symbols == case_.code, "normalising \(case_.input.debugDescription)")
        }
    }

    @Test("the room id is b64url(SHA-256(\"atelier-room-v1\" ‖ secret))")
    func room() throws {
        let room = try Self.document().room
        let digest = SHA256.hash(data: Data("atelier-room-v1".utf8) + Data(hex: room.secret))
        #expect(Base64URL.encode(Data(digest)) == room.id)
    }

    @Test("Noise replays both transcripts byte for byte, on both roles")
    func noise() throws {
        let document = try Self.document()
        #expect(Set(document.handshakes.map(\.kind)) == ["device", "pair"])
        for vector in document.handshakes {
            let pattern = try #require(NoisePattern(protocolName: vector.protocol))
            let kind = try Self.kind(of: vector, in: document)
            #expect(pattern == kind.pattern, "\(vector.kind) uses \(vector.protocol)")
            #expect(kind.prologue.hex == vector.prologue, "\(vector.kind) prologue")
            let initiatorStatic = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(hex: vector.initiatorStatic))
            let responderStatic = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(hex: vector.responderStatic))
            #expect(initiatorStatic.publicKey.rawRepresentation.hex == vector.initiatorStaticPublic)
            #expect(responderStatic.publicKey.rawRepresentation.hex == vector.responderStaticPublic)

            let initiator = try NoiseHandshakeState(
                pattern: pattern, role: .initiator, prologue: Data(hex: vector.prologue), staticKey: initiatorStatic,
                psk: vector.psk.map { Data(hex: $0) },
                ephemeralKey: .init(rawRepresentation: Data(hex: vector.initiatorEphemeral)))
            let responder = try NoiseHandshakeState(
                pattern: pattern, role: .responder, prologue: Data(hex: vector.prologue), staticKey: responderStatic,
                psk: vector.psk.map { Data(hex: $0) },
                ephemeralKey: .init(rawRepresentation: Data(hex: vector.responderEphemeral)))
            var initiatorTransport: NoiseTransport?
            var responderTransport: NoiseTransport?
            for (index, message) in vector.messages.enumerated() {
                let payload = Data(hex: message.payload)
                let fromInitiator = message.from == "initiator"
                if index < 3 {
                    #expect(fromInitiator == (index % 2 == 0), "\(vector.kind) message \(index) sender")
                    let (sender, receiver) = fromInitiator ? (initiator, responder) : (responder, initiator)
                    #expect(try sender.writeMessage(payload: payload).hex == message.ciphertext,
                            "\(vector.kind) handshake message \(index)")
                    #expect(try receiver.readMessage(Data(hex: message.ciphertext)) == payload)
                    if index == 2 {
                        initiatorTransport = try initiator.split()
                        responderTransport = try responder.split()
                    }
                } else if fromInitiator {
                    #expect(try initiatorTransport!.encrypt(payload).hex == message.ciphertext,
                            "\(vector.kind) transport message \(index)")
                    #expect(try responderTransport!.decrypt(Data(hex: message.ciphertext)) == payload)
                } else {
                    #expect(try responderTransport!.encrypt(payload).hex == message.ciphertext,
                            "\(vector.kind) transport message \(index)")
                    #expect(try initiatorTransport!.decrypt(Data(hex: message.ciphertext)) == payload)
                }
            }
            #expect(initiator.handshakeHash.hex == vector.handshakeHash, "\(vector.kind) handshake hash")
            #expect(responder.handshakeHash.hex == vector.handshakeHash)
        }
    }

    /// The app's own channel, not just the Noise core: its hello must come out byte-identical, the host's fragments
    /// must reassemble, and every message must decode (or encode) as the Mac wrote it.
    @Test("the device's secure channel speaks both transcripts")
    func deviceChannel() throws {
        let document = try Self.document()
        for vector in document.handshakes {
            let kind = try Self.kind(of: vector, in: document)
            let messages = vector.messages
            #expect(messages.count > 3)
            let hello = try JSONDecoder().decode(DeviceHello.self, from: Data(hex: messages[2].payload))
            let channel = try SecureChannel(configuration: SecureChannelConfiguration(
                kind: kind, deviceStaticKey: Data(hex: vector.initiatorStatic),
                pinnedHostKey: Data(hex: vector.responderStaticPublic), deviceHello: hello,
                ephemeralKey: Data(hex: vector.initiatorEphemeral)))

            #expect(try channel.start().hex == messages[0].ciphertext, "\(vector.kind) message 1")
            let outputs = try channel.receive(Data(hex: messages[1].ciphertext))
            guard outputs.count == 2, case .send(let message3) = outputs[0],
                  case .established(let hostHello, let hostKey) = outputs[1] else {
                Issue.record("\(vector.kind): unexpected outputs \(outputs)")
                continue
            }
            #expect(message3.hex == messages[2].ciphertext, "\(vector.kind) device hello, byte for byte")
            #expect(hostHello == HostHello(name: ""), "\(vector.kind): message 2 names nothing")
            #expect(hostKey.hex == vector.responderStaticPublic)

            var received: [HostMessage] = []
            for (index, message) in messages.enumerated().dropFirst(3) {
                let payload = Data(hex: message.payload)
                if message.from == "responder" {
                    for case .message(let json) in try channel.receive(Data(hex: message.ciphertext)) {
                        received.append(try HostMessage.decode(json))
                    }
                } else {
                    // The device sealing the same message yields the same frame.
                    let frames = try channel.seal(payload.dropFirst())
                    #expect(frames.map(\.hex) == [message.ciphertext], "\(vector.kind) transport message \(index)")
                }
            }
            #expect(received.first.map { if case .welcome = $0 { true } else { false } } == true,
                    "\(vector.kind): welcome first")
            if vector.kind == "pair" {
                #expect(received.first == .welcome(host: HostInfo(name: "Studio Mac", platform: "darwin", app: "0.3.0"),
                                                   room: document.room.id))
                #expect(received.contains(.snapshot(id: "t1", cols: 80, rows: 24, data: "\u{1b}[1mhello\u{1b}[0m\r\n$ ")),
                        "the fragmented snapshot reassembles")
            } else {
                #expect(received.contains(.output(id: "t1", data: "ls\r\n")))
            }
        }
    }

    @Test("device messages encode as the Mac expects them")
    func deviceMessages() throws {
        let document = try Self.document()
        let device = try #require(document.handshakes.first { $0.kind == "device" })
        let sent = device.messages.dropFirst(3).filter { $0.from == "initiator" }.map {
            try? JSONSerialization.jsonObject(with: Data(hex: $0.payload).dropFirst()) as? NSDictionary
        }
        #expect(sent.contains(try JSONSerialization.jsonObject(
            with: DeviceMessage.attach(rid: 1, id: "t1", cols: 80, rows: 24).encoded()) as? NSDictionary))
        #expect(sent.contains(try JSONSerialization.jsonObject(
            with: DeviceMessage.input(id: "t1", data: "echo hi\r").encoded()) as? NSDictionary))
    }
}
