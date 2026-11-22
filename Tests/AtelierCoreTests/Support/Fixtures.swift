import Foundation
import Testing

/// The test bundle: fixtures live in its `Fixtures` folder (a folder reference to Tests/Fixtures).
private final class BundleToken {}

enum Fixtures {
    static var bundle: Bundle { Bundle(for: BundleToken.self) }

    static func url(_ name: String) -> URL? {
        bundle.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")
    }

    static func data(_ name: String) throws -> Data {
        let url = try #require(url(name), "missing fixture \(name)")
        return try Data(contentsOf: url)
    }

    static func json(_ name: String) throws -> Any {
        try JSONSerialization.jsonObject(with: data(name))
    }
}

extension Data {
    /// Hex decoding for vectors; traps on malformed input, which only test fixtures provide.
    init(hex: String) {
        let chars = Array(hex.utf8)
        precondition(chars.count % 2 == 0, "odd hex length")
        func nibble(_ c: UInt8) -> UInt8 {
            switch c {
            case 48...57: return c - 48
            case 97...102: return c - 87
            case 65...70: return c - 55
            default: preconditionFailure("bad hex")
            }
        }
        var bytes = [UInt8]()
        bytes.reserveCapacity(chars.count / 2)
        var i = 0
        while i < chars.count {
            bytes.append(nibble(chars[i]) << 4 | nibble(chars[i + 1]))
            i += 2
        }
        self.init(bytes)
    }

    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
