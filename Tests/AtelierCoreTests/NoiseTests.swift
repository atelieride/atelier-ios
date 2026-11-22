import CryptoKit
import Foundation
import Testing
@testable import AtelierCore

@Suite("Noise against the cacophony vectors")
struct NoiseVectorTests {
    struct Vector {
        let pattern: NoisePattern
        let prologue: Data
        let initStatic, initEphemeral, respStatic, respEphemeral: Data
        let psk: Data?
        let handshakeHash: Data
        let messages: [(payload: Data, ciphertext: Data)]
    }

    static func vectors() throws -> [Vector] {
        let doc = try #require(try Fixtures.json("noise-vectors.json") as? [String: Any])
        let list = try #require(doc["vectors"] as? [[String: Any]])
        return try list.map { v in
            let name = try #require(v["protocol_name"] as? String)
            let pattern = try #require(NoisePattern(protocolName: name), "unknown protocol \(name)")
            let messages = try #require(v["messages"] as? [[String: String]]).map {
                (payload: Data(hex: $0["payload"]!), ciphertext: Data(hex: $0["ciphertext"]!))
            }
            return Vector(
                pattern: pattern,
                prologue: Data(hex: try #require(v["init_prologue"] as? String)),
                initStatic: Data(hex: try #require(v["init_static"] as? String)),
                initEphemeral: Data(hex: try #require(v["init_ephemeral"] as? String)),
                respStatic: Data(hex: try #require(v["resp_static"] as? String)),
                respEphemeral: Data(hex: try #require(v["resp_ephemeral"] as? String)),
                psk: (v["init_psks"] as? [String])?.first.map { Data(hex: $0) },
                handshakeHash: Data(hex: try #require(v["handshake_hash"] as? String)),
                messages: messages)
        }
    }

    @Test("the protocol names are §5's: 25519, AES-256-GCM, SHA-256")
    func names() {
        #expect(NoisePattern.xx.protocolName == "Noise_XX_25519_AESGCM_SHA256")
        #expect(NoisePattern.xxpsk3.protocolName == "Noise_XXpsk3_25519_AESGCM_SHA256")
        #expect(NoisePattern(protocolName: "Noise_XX_25519_ChaChaPoly_SHA256") == nil)
    }

    @Test("both protocol names are covered")
    func coverage() throws {
        let patterns = try Self.vectors().map(\.pattern)
        #expect(patterns.contains(.xx))
        #expect(patterns.contains(.xxpsk3))
    }

    @Test("handshake messages, handshake hash and transport messages match", arguments: [NoisePattern.xx, .xxpsk3])
    func matches(pattern: NoisePattern) throws {
        let v = try #require(try Self.vectors().first { $0.pattern == pattern })
        let initiator = try NoiseHandshakeState(
            pattern: v.pattern, role: .initiator, prologue: v.prologue,
            staticKey: .init(rawRepresentation: v.initStatic), psk: v.psk,
            ephemeralKey: .init(rawRepresentation: v.initEphemeral))
        let responder = try NoiseHandshakeState(
            pattern: v.pattern, role: .responder, prologue: v.prologue,
            staticKey: .init(rawRepresentation: v.respStatic), psk: v.psk,
            ephemeralKey: .init(rawRepresentation: v.respEphemeral))

        // Messages alternate initiator → responder → initiator, through the handshake and after it.
        var initTransport: NoiseTransport?
        var respTransport: NoiseTransport?
        for (index, message) in v.messages.enumerated() {
            let initiatorSends = index % 2 == 0
            if index < 3 {
                let (sender, receiver) = initiatorSends ? (initiator, responder) : (responder, initiator)
                let ciphertext = try sender.writeMessage(payload: message.payload)
                #expect(ciphertext.hex == message.ciphertext.hex, "handshake message \(index)")
                #expect(try receiver.readMessage(ciphertext) == message.payload)
                if index == 2 {
                    #expect(initiator.isComplete && responder.isComplete)
                    #expect(initiator.handshakeHash.hex == v.handshakeHash.hex)
                    #expect(responder.handshakeHash.hex == v.handshakeHash.hex)
                    let respPublic = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: v.respStatic).publicKey.rawRepresentation
                    let initPublic = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: v.initStatic).publicKey.rawRepresentation
                    #expect(initiator.remoteStaticKey == respPublic)
                    #expect(responder.remoteStaticKey == initPublic)
                    initTransport = try initiator.split()
                    respTransport = try responder.split()
                }
            } else {
                if initiatorSends {
                    let ciphertext = try initTransport!.encrypt(message.payload)
                    #expect(ciphertext.hex == message.ciphertext.hex, "transport message \(index)")
                    #expect(try respTransport!.decrypt(ciphertext) == message.payload)
                } else {
                    let ciphertext = try respTransport!.encrypt(message.payload)
                    #expect(ciphertext.hex == message.ciphertext.hex, "transport message \(index)")
                    #expect(try initTransport!.decrypt(ciphertext) == message.payload)
                }
            }
        }
        #expect(v.messages.count > 3)
    }
}

@Suite("Noise handshakes, initiator against responder")
struct NoiseHandshakeTests {
    static func handshake(pattern: NoisePattern, initPSK: Data? = nil, respPSK: Data? = nil,
                          initPrologue: Data = Data("p".utf8), respPrologue: Data = Data("p".utf8)) throws
        -> (NoiseHandshakeState, NoiseHandshakeState) {
        let initiator = try NoiseHandshakeState(pattern: pattern, role: .initiator, prologue: initPrologue,
                                                staticKey: .init(), psk: initPSK)
        let responder = try NoiseHandshakeState(pattern: pattern, role: .responder, prologue: respPrologue,
                                                staticKey: .init(), psk: respPSK)
        return (initiator, responder)
    }

    @Test("XX completes and both sides learn each other's static key")
    func xx() throws {
        let (i, r) = try Self.handshake(pattern: .xx)
        _ = try r.readMessage(try i.writeMessage(payload: Data()))
        #expect(try i.readMessage(try r.writeMessage(payload: Data("host".utf8))) == Data("host".utf8))
        #expect(try r.readMessage(try i.writeMessage(payload: Data("device".utf8))) == Data("device".utf8))
        #expect(i.isComplete && r.isComplete)
        #expect(i.handshakeHash == r.handshakeHash)
        var a = try i.split(), b = try r.split()
        #expect(try b.decrypt(try a.encrypt(Data("ping".utf8))) == Data("ping".utf8))
        #expect(try a.decrypt(try b.encrypt(Data("pong".utf8))) == Data("pong".utf8))
    }

    @Test("XXpsk3 fails at the third message when the codes differ")
    func pskMismatch() throws {
        let (i, r) = try Self.handshake(pattern: .xxpsk3, initPSK: Data(repeating: 1, count: 32),
                                        respPSK: Data(repeating: 2, count: 32))
        _ = try r.readMessage(try i.writeMessage(payload: Data()))
        _ = try i.readMessage(try r.writeMessage(payload: Data()))
        #expect(throws: NoiseError.decryptionFailed) { try r.readMessage(try i.writeMessage(payload: Data())) }
    }

    @Test("a different prologue fails the handshake")
    func prologueMismatch() throws {
        let (i, r) = try Self.handshake(pattern: .xx, initPrologue: Data("a".utf8), respPrologue: Data("b".utf8))
        _ = try r.readMessage(try i.writeMessage(payload: Data()))
        #expect(throws: NoiseError.decryptionFailed) { try i.readMessage(try r.writeMessage(payload: Data())) }
    }

    @Test("XXpsk3 needs a 32-byte psk")
    func pskRequired() {
        #expect(throws: NoiseError.invalidKey) { try Self.handshake(pattern: .xxpsk3) }
        #expect(throws: NoiseError.invalidKey) {
            try Self.handshake(pattern: .xxpsk3, initPSK: Data(count: 16), respPSK: Data(count: 16))
        }
    }

    @Test("messages out of turn are refused")
    func turns() throws {
        let (i, r) = try Self.handshake(pattern: .xx)
        #expect(throws: NoiseError.outOfTurn) { try r.writeMessage(payload: Data()) }
        #expect(throws: NoiseError.outOfTurn) { try i.readMessage(Data(count: 32)) }
        #expect(throws: NoiseError.notComplete) { try i.split() }
    }

    @Test("a tampered or truncated message is refused")
    func tamper() throws {
        let (i, r) = try Self.handshake(pattern: .xx)
        _ = try r.readMessage(try i.writeMessage(payload: Data()))
        var message2 = try r.writeMessage(payload: Data("hello".utf8))
        message2[message2.startIndex + 40] ^= 1
        #expect(throws: NoiseError.decryptionFailed) { try i.readMessage(message2) }
        let (i2, r2) = try Self.handshake(pattern: .xx)
        #expect(throws: NoiseError.messageTooShort) { try r2.readMessage(Data(count: 31)) }
        _ = i2
    }

    // A Data slice keeps its parent's indices: `frame[0]` on one traps. Every buffer Noise hands out starts at 0,
    // checked here without indexing so a regression fails instead of crashing the test host.
    @Test("handshake and transport buffers are zero-based")
    func zeroBased() throws {
        let (i, r) = try Self.handshake(pattern: .xxpsk3, initPSK: Data(repeating: 3, count: 32),
                                        respPSK: Data(repeating: 3, count: 32))
        let m1 = try i.writeMessage(payload: Data())
        #expect(m1.startIndex == 0)
        #expect(try r.readMessage(m1).startIndex == 0)
        let m2 = try r.writeMessage(payload: Data("host".utf8))
        #expect(m2.startIndex == 0)
        #expect(try i.readMessage(m2).startIndex == 0)
        let m3 = try i.writeMessage(payload: Data("device".utf8))
        #expect(m3.startIndex == 0)
        #expect(try r.readMessage(m3).startIndex == 0)
        var a = try i.split(), b = try r.split()
        let sealed = try a.encrypt(Data("ping".utf8))
        #expect(sealed.startIndex == 0)
        #expect(try b.decrypt(sealed).startIndex == 0)
        let fragments = try TransportFraming.fragments(of: Data(count: 70_000))
        #expect(fragments.allSatisfy { $0.startIndex == 0 })
    }

    @Test("transport refuses replays and messages over 65535 bytes")
    func transportLimits() throws {
        let (i, r) = try Self.handshake(pattern: .xx)
        _ = try r.readMessage(try i.writeMessage(payload: Data()))
        _ = try i.readMessage(try r.writeMessage(payload: Data()))
        _ = try r.readMessage(try i.writeMessage(payload: Data()))
        var a = try i.split(), b = try r.split()
        let first = try a.encrypt(Data("one".utf8))
        _ = try b.decrypt(first)
        #expect(throws: NoiseError.decryptionFailed) { try b.decrypt(first) }
        #expect(throws: NoiseError.messageTooLong) { try a.encrypt(Data(count: 65535 - 15)) }
        _ = try a.encrypt(Data(count: 65535 - 16))
        #expect(a.sentCount == 2)
        #expect(b.receivedCount == 1)
    }
}
