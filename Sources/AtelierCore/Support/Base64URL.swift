import Foundation

/// Base64url without padding (RFC 4648 §5): how the protocol writes every binary value in JSON and URLs.
public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        var string = data.base64EncodedString()
        string = string.replacingOccurrences(of: "+", with: "-")
        string = string.replacingOccurrences(of: "/", with: "_")
        while string.hasSuffix("=") { string.removeLast() }
        return string
    }

    /// Strict decoding: the URL alphabet only, no padding, no whitespace.
    public static func decode(_ string: String) -> Data? {
        let valid = string.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
                return true
            default:
                return false
            }
        }
        // A length of 4n + 1 can't come from any byte string.
        guard valid, string.utf8.count % 4 != 1 else { return nil }
        var standard = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        standard += String(repeating: "=", count: (4 - standard.utf8.count % 4) % 4)
        return Data(base64Encoded: standard)
    }
}
