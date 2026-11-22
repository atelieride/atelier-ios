import CryptoKit
import Foundation

public enum NoiseError: Error, Equatable, Sendable {
    case invalidKey
    case decryptionFailed
    case messageTooShort
    case messageTooLong
    case outOfTurn
    case notComplete
    case nonceExhausted
}

/// Noise's limit on any message, handshake or transport (spec §3).
let noiseMaxMessageLength = 65535
let noiseTagLength = 16

/// CipherState (Noise spec §5.1) with AESGCM (AES-256-GCM): a key and a 64-bit nonce counter.
struct NoiseCipherState {
    private(set) var key: SymmetricKey?
    private(set) var nonce: UInt64 = 0

    var hasKey: Bool { key != nil }

    mutating func initializeKey(_ key: SymmetricKey?) {
        self.key = key
        nonce = 0
    }

    /// 32 bits of zeros, then the counter as 64-bit big-endian (Noise spec §12.4, AESGCM; ChaChaPoly's is
    /// little-endian).
    private func gcmNonce() throws -> AES.GCM.Nonce {
        var bytes = Data(count: 4)
        withUnsafeBytes(of: nonce.bigEndian) { bytes.append(contentsOf: $0) }
        return try AES.GCM.Nonce(data: bytes)
    }

    mutating func encryptWithAd(_ ad: Data, plaintext: Data) throws -> Data {
        guard let key else { return plaintext }
        // 2^64 − 1 is reserved.
        guard nonce < UInt64.max else { throw NoiseError.nonceExhausted }
        let box = try AES.GCM.seal(plaintext, using: key, nonce: gcmNonce(), authenticating: ad)
        nonce += 1
        // A fresh buffer: `box.ciphertext` is a slice whose indices don't start at 0.
        var out = Data(capacity: plaintext.count + noiseTagLength)
        out.append(box.ciphertext)
        out.append(box.tag)
        return out
    }

    mutating func decryptWithAd(_ ad: Data, ciphertext: Data) throws -> Data {
        guard let key else { return ciphertext }
        guard nonce < UInt64.max else { throw NoiseError.nonceExhausted }
        guard ciphertext.count >= noiseTagLength else { throw NoiseError.messageTooShort }
        let split = ciphertext.index(ciphertext.endIndex, offsetBy: -noiseTagLength)
        do {
            let box = try AES.GCM.SealedBox(nonce: gcmNonce(), ciphertext: ciphertext[..<split],
                                            tag: ciphertext[split...])
            let plaintext = try AES.GCM.open(box, using: key, authenticating: ad)
            // The nonce moves only when the message authenticates.
            nonce += 1
            return plaintext
        } catch {
            throw NoiseError.decryptionFailed
        }
    }
}

/// SymmetricState (Noise spec §5.2) with SHA-256.
struct NoiseSymmetricState {
    private(set) var cipher = NoiseCipherState()
    private(set) var chainingKey: Data
    private(set) var hash: Data

    init(protocolName: String) {
        let name = Data(protocolName.utf8)
        hash = name.count <= 32 ? name + Data(count: 32 - name.count) : Data(SHA256.hash(data: name))
        chainingKey = hash
    }

    mutating func mixKey(_ input: Data) {
        let (ck, tempK) = Self.hkdf2(chainingKey: chainingKey, input: input)
        chainingKey = ck
        cipher.initializeKey(SymmetricKey(data: tempK))
    }

    mutating func mixHash(_ data: Data) {
        hash = Data(SHA256.hash(data: hash + data))
    }

    mutating func mixKeyAndHash(_ input: Data) {
        let (ck, tempH, tempK) = Self.hkdf3(chainingKey: chainingKey, input: input)
        chainingKey = ck
        mixHash(tempH)
        cipher.initializeKey(SymmetricKey(data: tempK))
    }

    mutating func encryptAndHash(_ plaintext: Data) throws -> Data {
        let ciphertext = try cipher.encryptWithAd(hash, plaintext: plaintext)
        mixHash(ciphertext)
        return ciphertext
    }

    mutating func decryptAndHash(_ ciphertext: Data) throws -> Data {
        let plaintext = try cipher.decryptWithAd(hash, ciphertext: ciphertext)
        mixHash(ciphertext)
        return plaintext
    }

    /// Two transport keys: the first for initiator → responder, the second for the other way.
    func split() -> (NoiseCipherState, NoiseCipherState) {
        let (k1, k2) = Self.hkdf2(chainingKey: chainingKey, input: Data())
        var c1 = NoiseCipherState(), c2 = NoiseCipherState()
        c1.initializeKey(SymmetricKey(data: k1))
        c2.initializeKey(SymmetricKey(data: k2))
        return (c1, c2)
    }

    // HKDF as Noise defines it (spec §4.3), on HMAC-SHA256.
    private static func hmac(_ key: Data, _ data: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    private static func hkdf2(chainingKey: Data, input: Data) -> (Data, Data) {
        let tempKey = hmac(chainingKey, input)
        let out1 = hmac(tempKey, Data([0x01]))
        let out2 = hmac(tempKey, out1 + Data([0x02]))
        return (out1, out2)
    }

    private static func hkdf3(chainingKey: Data, input: Data) -> (Data, Data, Data) {
        let tempKey = hmac(chainingKey, input)
        let out1 = hmac(tempKey, Data([0x01]))
        let out2 = hmac(tempKey, out1 + Data([0x02]))
        let out3 = hmac(tempKey, out2 + Data([0x03]))
        return (out1, out2, out3)
    }
}
