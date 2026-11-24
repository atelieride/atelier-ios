import Foundation

/// The payload of handshake message 2 (protocol §5). It goes before the host knows this device, so Atelier says nothing
/// of itself there (`{"v":1,"name":""}`, or no payload at all): who the computer is comes in `welcome`. Hosts before
/// that put their name, version and platform here.
public struct HostHello: Codable, Sendable, Equatable {
    public var v: Int?
    public var name: String?
    public var app: String?
    /// `darwin` or `win32` today; kept as a string so a new platform doesn't break the channel.
    public var platform: String?

    public init(v: Int? = 1, name: String? = nil, app: String? = nil, platform: String? = nil) {
        self.v = v
        self.name = name
        self.app = app
        self.platform = platform
    }

    /// The name an older host gave in the handshake, if it gave one.
    public var givenName: String? { name.flatMap { $0.isEmpty ? nil : $0 } }
}

/// The payload of handshake message 3 (protocol §5): who this device is.
public struct DeviceHello: Codable, Sendable, Equatable {
    public var v: Int = 1
    public var name: String
    /// The hardware model identifier, e.g. `iPhone17,1`.
    public var model: String
    public var app: String

    /// Keeps every field within what the host accepts (it closes the channel otherwise): name 1–64 characters
    /// without control characters, model `[A-Za-z0-9,._ -]{1,64}`, app `[A-Za-z0-9.+_-]{1,32}`.
    public init(name: String, model: String, app: String) {
        self.name = Self.clean(name)
        self.model = Self.keep(model, allowed: ",._ -", limit: 64, fallback: "iPhone")
        self.app = Self.keep(app, allowed: ".+_-", limit: 32, fallback: "0")
    }

    /// The payload of handshake message 3: the keys in protocol.md's order (`v`, `name`, `model`, `app`), so the
    /// bytes, and the handshake that hashes them, are reproducible. JSON's own key order is unspecified.
    public func payload() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        func json(_ string: String) -> String {
            String(decoding: (try? encoder.encode(string)) ?? Data(#""""#.utf8), as: UTF8.self)
        }
        return Data(#"{"v":\#(v),"name":\#(json(name)),"model":\#(json(model)),"app":\#(json(app))}"#.utf8)
    }

    private static func clean(_ name: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in name.unicodeScalars where !scalar.properties.generalCategory.isControlOrFormatBreak {
            scalars.append(scalar)
        }
        let trimmed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        // 64 UTF-16 units at most (how a JavaScript host counts), never cutting inside a character.
        var result = ""
        for character in trimmed {
            guard result.utf16.count + character.utf16.count <= 64 else { break }
            result.append(character)
        }
        return result.isEmpty ? "iPhone" : result
    }

    private static func keep(_ value: String, allowed extra: String, limit: Int, fallback: String) -> String {
        let kept = value.unicodeScalars.filter { scalar in
            scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || extra.unicodeScalars.contains(scalar))
        }
        let result = String(String.UnicodeScalarView(kept).prefix(limit))
        return result.isEmpty ? fallback : result
    }
}

private extension Unicode.GeneralCategory {
    /// Control characters (Cc), plus line and paragraph separators.
    var isControlOrFormatBreak: Bool {
        switch self {
        case .control, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }
}
