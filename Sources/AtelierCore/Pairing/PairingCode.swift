import CommonCrypto
import Foundation

/// A pairing code (protocol §2): 12 symbols of Crockford base32, shown as `7K4Q-9MXD-2HTR`.
public struct PairingCode: Sendable, Hashable {
    public static let alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
    public static let length = 12

    /// The 12 normalised ASCII symbols: what PBKDF2 takes as its password.
    public let symbols: String

    /// Normalises typed or scanned input: uppercase; spaces, other whitespace and `-` dropped; `O`→`0`, `I`/`L`→`1`.
    /// Anything else outside the alphabet, or a length other than 12, is not a code.
    public init?(_ input: String) {
        let entry = Self.entry(input, limit: Int.max)
        guard entry.rejected == nil, entry.symbols.count == Self.length else { return nil }
        symbols = entry.symbols
    }

    private init(normalised: String) { symbols = normalised }

    /// `XXXX-XXXX-XXXX`.
    public var formatted: String {
        let chars = Array(symbols)
        return [chars[0..<4], chars[4..<8], chars[8..<12]].map { String($0) }.joined(separator: "-")
    }

    /// The code being typed: the normalised symbols so far (at most 12) and the first character that can't be part
    /// of a code, if any.
    public struct Entry: Sendable, Equatable {
        public let symbols: String
        public let rejected: Character?

        public var code: PairingCode? {
            symbols.count == PairingCode.length ? PairingCode(normalised: symbols) : nil
        }
    }

    public static func entry(_ input: String) -> Entry { entry(input, limit: length) }

    private static func entry(_ input: String, limit: Int) -> Entry {
        var symbols = ""
        var rejected: Character?
        // Work on Unicode scalars, not on `uppercased()` strings: "ß".uppercased() is "SS", two valid symbols.
        for scalar in input.unicodeScalars {
            if scalar == "-" || scalar.properties.isWhitespace { continue }
            guard let symbol = normalise(scalar) else {
                rejected = rejected ?? Character(scalar)
                continue
            }
            if symbols.count < limit { symbols.unicodeScalars.append(symbol) }
        }
        return Entry(symbols: symbols, rejected: rejected)
    }

    private static func normalise(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
        guard scalar.isASCII else { return nil }
        var value = scalar.value
        if (0x61...0x7A).contains(value) { value -= 0x20 }  // a-z → A-Z
        switch Unicode.Scalar(value)! {
        case "O": return "0"
        case "I", "L": return "1"
        case let upper where alphabet.unicodeScalars.contains(upper): return upper
        default: return nil
        }
    }
}

extension PairingCode: CustomStringConvertible, CustomDebugStringConvertible {
    // A live code is a secret for its five minutes: keep it out of logs.
    public var description: String { "PairingCode(redacted)" }
    public var debugDescription: String { description }
}

/// What a pairing code derives (protocol §2).
public struct PairingSecrets: Sendable, Equatable {
    /// `b64url(dk[0..32])`: the name under which the relay finds the host.
    public let lookup: String
    /// `dk[32..64]`: the Noise pre-shared key of the pairing handshake.
    public let psk: Data
}

extension PairingCode {
    public static let salt = "atelier-pair-v1"
    public static let iterations: UInt32 = 100_000

    /// `PBKDF2-HMAC-SHA256(code, "atelier-pair-v1", 100000, 64)`. Deliberately slow (tens of milliseconds on a
    /// phone): call it off the main actor.
    public func deriveSecrets() -> PairingSecrets {
        let password = Array(symbols.utf8)
        let salt = Array(Self.salt.utf8)
        var derived = [UInt8](repeating: 0, count: 64)
        let status = password.withUnsafeBufferPointer { passwordBytes in
            passwordBytes.withMemoryRebound(to: CChar.self) { passwordChars in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2), passwordChars.baseAddress, passwordChars.count,
                    salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), Self.iterations,
                    &derived, derived.count)
            }
        }
        precondition(status == kCCSuccess, "PBKDF2 failed with \(status)")
        return PairingSecrets(lookup: Base64URL.encode(Data(derived[0..<32])), psk: Data(derived[32..<64]))
    }
}
