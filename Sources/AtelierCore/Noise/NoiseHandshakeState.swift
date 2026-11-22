import CryptoKit
import Foundation

/// The two handshakes of protocol §5, both with 25519, ChaChaPoly and SHA-256.
public enum NoisePattern: Sendable, Hashable, CaseIterable {
    /// Device channels: `Noise_XX_25519_ChaChaPoly_SHA256`.
    case xx
    /// Pairing channels: `Noise_XXpsk3_25519_ChaChaPoly_SHA256`, the psk from the pairing code.
    case xxpsk3

    public var protocolName: String {
        switch self {
        case .xx: "Noise_XX_25519_ChaChaPoly_SHA256"
        case .xxpsk3: "Noise_XXpsk3_25519_ChaChaPoly_SHA256"
        }
    }

    public init?(protocolName: String) {
        guard let match = Self.allCases.first(where: { $0.protocolName == protocolName }) else { return nil }
        self = match
    }

    enum Token { case e, s, ee, es, se, psk }

    /// -> e; <- e, ee, s, es; -> s, se (+ psk for XXpsk3).
    var messages: [[Token]] {
        switch self {
        case .xx: [[.e], [.e, .ee, .s, .es], [.s, .se]]
        case .xxpsk3: [[.e], [.e, .ee, .s, .es], [.s, .se, .psk]]
        }
    }

    var usesPSK: Bool { self == .xxpsk3 }
}

public enum NoiseRole: Sendable, Hashable {
    case initiator, responder
}

/// HandshakeState (Noise spec §5.3) for XX and XXpsk3, either role. The ephemeral key can be injected so test
/// vectors replay byte for byte; otherwise each handshake makes a fresh one.
public final class NoiseHandshakeState {
    public typealias PrivateKey = Curve25519.KeyAgreement.PrivateKey

    public let pattern: NoisePattern
    public let role: NoiseRole
    private var symmetric: NoiseSymmetricState
    private let staticKey: PrivateKey
    private var ephemeralKey: PrivateKey?
    private let injectedEphemeral: PrivateKey?
    private let psk: Data?
    private var remoteEphemeral: Curve25519.KeyAgreement.PublicKey?
    private var remoteStatic: Curve25519.KeyAgreement.PublicKey?
    private var messageIndex = 0

    public init(pattern: NoisePattern, role: NoiseRole, prologue: Data, staticKey: PrivateKey, psk: Data? = nil,
                ephemeralKey: PrivateKey? = nil) throws {
        if pattern.usesPSK {
            guard let psk, psk.count == 32 else { throw NoiseError.invalidKey }
        }
        self.pattern = pattern
        self.role = role
        self.staticKey = staticKey
        self.psk = pattern.usesPSK ? psk : nil
        injectedEphemeral = ephemeralKey
        symmetric = NoiseSymmetricState(protocolName: pattern.protocolName)
        symmetric.mixHash(prologue)
    }

    public var isComplete: Bool { messageIndex >= pattern.messages.count }

    /// `h` after the handshake: a value both sides share and only they know.
    public var handshakeHash: Data { symmetric.hash }

    /// The other side's static public key, once its `s` token has been read.
    public var remoteStaticKey: Data? { remoteStatic?.rawRepresentation }

    private var isMyTurn: Bool {
        // The initiator writes the even messages.
        (messageIndex % 2 == 0) == (role == .initiator)
    }

    public func writeMessage(payload: Data) throws -> Data {
        guard !isComplete, isMyTurn else { throw NoiseError.outOfTurn }
        var out = Data()
        for token in pattern.messages[messageIndex] {
            switch token {
            case .e:
                let key = injectedEphemeral ?? PrivateKey()
                ephemeralKey = key
                let pub = key.publicKey.rawRepresentation
                out += pub
                symmetric.mixHash(pub)
                if psk != nil { symmetric.mixKey(pub) }
            case .s:
                out += try symmetric.encryptAndHash(staticKey.publicKey.rawRepresentation)
            case .ee, .es, .se:
                symmetric.mixKey(try dh(token))
            case .psk:
                symmetric.mixKeyAndHash(psk!)
            }
        }
        out += try symmetric.encryptAndHash(payload)
        guard out.count <= noiseMaxMessageLength else { throw NoiseError.messageTooLong }
        messageIndex += 1
        return out
    }

    public func readMessage(_ message: Data) throws -> Data {
        guard !isComplete, !isMyTurn else { throw NoiseError.outOfTurn }
        guard message.count <= noiseMaxMessageLength else { throw NoiseError.messageTooLong }
        var rest = message[...]
        func take(_ count: Int) throws -> Data {
            guard rest.count >= count else { throw NoiseError.messageTooShort }
            let chunk = Data(rest.prefix(count))
            rest = rest.dropFirst(count)
            return chunk
        }
        for token in pattern.messages[messageIndex] {
            switch token {
            case .e:
                let pub = try take(32)
                remoteEphemeral = try publicKey(pub)
                symmetric.mixHash(pub)
                if psk != nil { symmetric.mixKey(pub) }
            case .s:
                let length = symmetric.cipher.hasKey ? 32 + noiseTagLength : 32
                remoteStatic = try publicKey(try symmetric.decryptAndHash(try take(length)))
            case .ee, .es, .se:
                symmetric.mixKey(try dh(token))
            case .psk:
                symmetric.mixKeyAndHash(psk!)
            }
        }
        let payload = try symmetric.decryptAndHash(Data(rest))
        messageIndex += 1
        return payload
    }

    /// The transport keys, once the handshake is complete.
    public func split() throws -> NoiseTransport {
        guard isComplete else { throw NoiseError.notComplete }
        let (c1, c2) = symmetric.split()
        return role == .initiator
            ? NoiseTransport(sender: c1, receiver: c2, handshakeHash: handshakeHash)
            : NoiseTransport(sender: c2, receiver: c1, handshakeHash: handshakeHash)
    }

    private func publicKey(_ raw: Data) throws -> Curve25519.KeyAgreement.PublicKey {
        do { return try .init(rawRepresentation: raw) } catch { throw NoiseError.invalidKey }
    }

    private func dh(_ token: NoisePattern.Token) throws -> Data {
        // ee: both ephemerals; es: initiator's ephemeral with responder's static; se: the reverse.
        let local: PrivateKey?
        let remote: Curve25519.KeyAgreement.PublicKey?
        switch (token, role) {
        case (.ee, _): (local, remote) = (ephemeralKey, remoteEphemeral)
        case (.es, .initiator): (local, remote) = (ephemeralKey, remoteStatic)
        case (.es, .responder): (local, remote) = (staticKey, remoteEphemeral)
        case (.se, .initiator): (local, remote) = (staticKey, remoteEphemeral)
        case (.se, .responder): (local, remote) = (ephemeralKey, remoteStatic)
        default: (local, remote) = (nil, nil)
        }
        guard let local, let remote else { throw NoiseError.invalidKey }
        do {
            let secret = try local.sharedSecretFromKeyAgreement(with: remote)
            return secret.withUnsafeBytes { Data($0) }
        } catch {
            throw NoiseError.invalidKey
        }
    }
}

/// The two CipherStates after `Split()`: one to send, one to receive.
public struct NoiseTransport {
    private var sender: NoiseCipherState
    private var receiver: NoiseCipherState
    public let handshakeHash: Data

    init(sender: NoiseCipherState, receiver: NoiseCipherState, handshakeHash: Data) {
        self.sender = sender
        self.receiver = receiver
        self.handshakeHash = handshakeHash
    }

    public var sentCount: UInt64 { sender.nonce }
    public var receivedCount: UInt64 { receiver.nonce }

    public mutating func encrypt(_ plaintext: Data) throws -> Data {
        guard plaintext.count + noiseTagLength <= noiseMaxMessageLength else { throw NoiseError.messageTooLong }
        return try sender.encryptWithAd(Data(), plaintext: plaintext)
    }

    public mutating func decrypt(_ ciphertext: Data) throws -> Data {
        guard ciphertext.count <= noiseMaxMessageLength else { throw NoiseError.messageTooLong }
        return try receiver.decryptWithAd(Data(), ciphertext: ciphertext)
    }
}
