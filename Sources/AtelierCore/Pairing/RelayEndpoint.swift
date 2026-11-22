import Foundation

/// Which relay URLs a build accepts (protocol §3): Release only `https`; Debug also `http` to the local machine and
/// private networks, for a development relay on the Mac.
public struct RelayPolicy: Sendable, Equatable {
    public let allowsLocalHTTP: Bool

    public static let release = RelayPolicy(allowsLocalHTTP: false)
    public static let debug = RelayPolicy(allowsLocalHTTP: true)

    /// The policy of the running build.
    public static var current: RelayPolicy {
        #if DEBUG
        .debug
        #else
        .release
        #endif
    }
}

/// A relay's base URL, validated against a `RelayPolicy` and normalised (lowercase scheme and host, no trailing
/// slash). Builds the WebSocket endpoints of protocol §4.
public struct RelayEndpoint: Sendable, Hashable, Codable {
    public enum Rejection: Error, Equatable, Sendable {
        /// Not a URL, or one with credentials, a query or a fragment.
        case malformed
        /// Neither `https` nor `http`.
        case unsupportedScheme
        /// `http` where this build doesn't allow it.
        case insecure
    }

    public static let productionDefault = "https://relay.useatelier.dev"
    public static let developmentDefault = "http://localhost:8787"

    /// The default relay of the running build.
    public static var buildDefault: String {
        #if DEBUG
        developmentDefault
        #else
        productionDefault
        #endif
    }

    /// The normalised base URL, e.g. `https://relay.useatelier.dev`.
    public let string: String
    private let secure: Bool
    private let authorityAndPath: String

    public init(validating input: String, policy: RelayPolicy) throws(Rejection) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace),
              let components = URLComponents(string: trimmed) else { throw .malformed }
        guard let scheme = components.scheme?.lowercased() else { throw .unsupportedScheme }
        guard scheme == "https" || scheme == "http" else { throw .unsupportedScheme }
        guard components.user == nil, components.password == nil, components.query == nil,
              components.fragment == nil else { throw .malformed }
        guard let rawHost = components.host?.lowercased(), !rawHost.isEmpty else { throw .malformed }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !host.isEmpty else { throw .malformed }
        if scheme == "http" {
            guard policy.allowsLocalHTTP, Self.isLocal(host) else { throw .insecure }
        }

        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        let hostForURL = host.contains(":") ? "[\(host)]" : host
        let port = components.port.map { ":\($0)" } ?? ""
        secure = scheme == "https"
        authorityAndPath = hostForURL + port + path
        string = scheme + "://" + authorityAndPath
        guard URL(string: string) != nil else { throw .malformed }
    }

    /// `ws(s)://…/v1/device/{roomId}`: a paired device's connection.
    public func deviceURL(roomId: String) -> URL { webSocketURL("v1/device/" + roomId) }

    /// `ws(s)://…/v1/pair/{lookup}`: the pairing connection for a code.
    public func pairURL(lookup: String) -> URL { webSocketURL("v1/pair/" + lookup) }

    private func webSocketURL(_ path: String) -> URL {
        URL(string: (secure ? "wss://" : "ws://") + authorityAndPath + "/" + path)!
    }

    /// `localhost`, `127.0.0.1`, `::1`, RFC 1918 and ULA (`fc00::/7`) addresses.
    static func isLocal(_ host: String) -> Bool {
        if host == "localhost" { return true }
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            let a = withUnsafeBytes(of: v4.s_addr) { Array($0) }  // network order
            switch (a[0], a[1]) {
            case (127, _): return a == [127, 0, 0, 1]
            case (10, _): return true
            case (172, 16...31): return true
            case (192, 168): return true
            default: return false
            }
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 {
            let bytes = withUnsafeBytes(of: v6) { Array($0) }
            if bytes == Array(repeating: 0, count: 15) + [1] { return true }  // ::1
            return bytes[0] & 0xFE == 0xFC
        }
        return false
    }

    // Codable as its string, validated again on the way in with the build's policy.
    public init(from decoder: any Decoder) throws {
        let string = try decoder.singleValueContainer().decode(String.self)
        try self.init(validating: string, policy: .current)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(string)
    }
}
