import CryptoKit
import Foundation
import Testing
@testable import AtelierCore

/// Vectors the Mac side generates (Tests/Fixtures/remote-interop-vectors.json): pairing-code derivations and whole
/// XX / XXpsk3 handshakes with fixed keys and our prologue. Skipped while the file isn't there.
@Suite("Interop vectors from the Mac side", .enabled(if: Fixtures.url("remote-interop-vectors.json") != nil,
                                                    "remote-interop-vectors.json not provided yet"))
struct InteropVectorTests {
    /// Reads a key in any of the spellings a generator might use: camelCase, snake_case, or nested by role.
    static func field(_ object: [String: Any], _ names: String...) -> Any? {
        for name in names {
            if let value = object[name] { return value }
            let snake = name.reduce(into: "") { out, c in
                if c.isUppercase { out += "_" + c.lowercased() } else { out.append(c) }
            }
            if let value = object[snake] { return value }
        }
        return nil
    }

    static func hex(_ object: [String: Any], _ names: String...) -> Data? {
        for name in names {
            if let string = field(object, name) as? String { return Data(hex: string) }
        }
        return nil
    }

    /// `initiatorStatic` / `initiator_static` / `initiator: {static}` and the same for the other keys.
    static func key(_ object: [String: Any], role: String, kind: String) -> Data? {
        if let direct = hex(object, role + kind.capitalized, role + kind.capitalized + "Key",
                            role + kind.capitalized + "Private", (role == "initiator" ? "init" : "resp") + kind.capitalized) {
            return direct
        }
        if let nested = field(object, role) as? [String: Any] {
            return hex(nested, kind, kind + "Private", kind + "Key", kind + "PrivateKey")
        }
        return nil
    }

    static func document() throws -> [String: Any] {
        try #require(try Fixtures.json("remote-interop-vectors.json") as? [String: Any])
    }

    @Test("pairing codes derive the same lookup and psk")
    func codes() throws {
        let codes = try #require(Self.field(try Self.document(), "codes") as? [[String: Any]])
        #expect(!codes.isEmpty)
        for entry in codes {
            let raw = try #require(Self.field(entry, "code") as? String)
            let code = try #require(PairingCode(raw), "code \(raw) doesn't normalise")
            let secrets = code.deriveSecrets()
            #expect(secrets.lookup == Self.field(entry, "lookup") as? String, "lookup of \(raw)")
            let psk = try #require(Self.field(entry, "psk") as? String)
            // The psk may be hex or base64url.
            let expected = psk.count == 64 ? Data(hex: psk) : Base64URL.decode(psk)
            #expect(secrets.psk == expected, "psk of \(raw)")
        }
    }

    @Test("handshakes produce the same messages and hash, on both roles")
    func handshakes() throws {
        let list = try #require(Self.field(try Self.document(), "handshakes") as? [[String: Any]])
        #expect(!list.isEmpty)
        for vector in list {
            let name = try #require(Self.field(vector, "protocol", "protocolName") as? String)
            let pattern = try #require(NoisePattern(protocolName: name), "unknown protocol \(name)")
            let prologue = try #require(Self.hex(vector, "prologue"))
            let psk = Self.hex(vector, "psk")
            let initiator = try NoiseHandshakeState(
                pattern: pattern, role: .initiator, prologue: prologue,
                staticKey: .init(rawRepresentation: try #require(Self.key(vector, role: "initiator", kind: "static"))),
                psk: psk,
                ephemeralKey: .init(rawRepresentation: try #require(Self.key(vector, role: "initiator", kind: "ephemeral"))))
            let responder = try NoiseHandshakeState(
                pattern: pattern, role: .responder, prologue: prologue,
                staticKey: .init(rawRepresentation: try #require(Self.key(vector, role: "responder", kind: "static"))),
                psk: psk,
                ephemeralKey: .init(rawRepresentation: try #require(Self.key(vector, role: "responder", kind: "ephemeral"))))
            let messages = try #require(Self.field(vector, "messages") as? [[String: Any]])
            var initTransport: NoiseTransport?
            var respTransport: NoiseTransport?
            for (index, message) in messages.enumerated() {
                let payload = try #require(Self.hex(message, "payload"))
                let ciphertext = try #require(Self.hex(message, "ciphertext"))
                let initiatorSends = index % 2 == 0
                if index < 3 {
                    let (sender, receiver) = initiatorSends ? (initiator, responder) : (responder, initiator)
                    #expect(try sender.writeMessage(payload: payload).hex == ciphertext.hex, "\(name) message \(index)")
                    #expect(try receiver.readMessage(ciphertext) == payload)
                    if index == 2 {
                        initTransport = try initiator.split()
                        respTransport = try responder.split()
                    }
                } else if initiatorSends {
                    #expect(try initTransport!.encrypt(payload).hex == ciphertext.hex, "\(name) message \(index)")
                    #expect(try respTransport!.decrypt(ciphertext) == payload)
                } else {
                    #expect(try respTransport!.encrypt(payload).hex == ciphertext.hex, "\(name) message \(index)")
                    #expect(try initTransport!.decrypt(ciphertext) == payload)
                }
            }
            let hash = try #require(Self.hex(vector, "handshakeHash"))
            #expect(initiator.handshakeHash.hex == hash.hex, "\(name) handshake hash")
            #expect(responder.handshakeHash.hex == hash.hex)
        }
    }
}
