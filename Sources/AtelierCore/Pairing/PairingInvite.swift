import Foundation

/// What a pairing QR code holds (protocol §3):
/// `atelier://pair?v=1&c=<code>&r=<relay>&k=<b64url host static key>&n=<host name>`.
public struct PairingInvite: Sendable, Equatable {
    public enum ParseError: Error, Equatable, Sendable {
        case notAPairingLink
        case unsupportedVersion
        case ambiguous
        case invalidCode
        case invalidRelay(RelayEndpoint.Rejection)
        case invalidHostKey
    }

    public let code: PairingCode
    public let relay: RelayEndpoint
    /// The host's static public key: the handshake aborts unless the host presents exactly this key.
    public let hostKey: Data
    public let hostName: String?

    public init(code: PairingCode, relay: RelayEndpoint, hostKey: Data, hostName: String?) {
        self.code = code
        self.relay = relay
        self.hostKey = hostKey
        self.hostName = hostName
    }

    public static func parse(_ url: URL, policy: RelayPolicy) throws(ParseError) -> PairingInvite {
        try parse(url.absoluteString, policy: policy)
    }

    public static func parse(_ string: String, policy: RelayPolicy) throws(ParseError) -> PairingInvite {
        guard let components = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "atelier",
              components.host?.lowercased() == "pair",
              components.path.isEmpty || components.path == "/"
        else { throw .notAPairingLink }

        var fields: [String: String] = [:]
        for item in components.queryItems ?? [] {
            // A field given twice could make two readers see two different links.
            guard fields[item.name] == nil else { throw .ambiguous }
            fields[item.name] = item.value ?? ""
        }

        guard fields["v"] == "1" else { throw .unsupportedVersion }
        guard let code = fields["c"].flatMap(PairingCode.init) else { throw .invalidCode }
        let relay: RelayEndpoint
        do {
            relay = try RelayEndpoint(validating: fields["r"] ?? "", policy: policy)
        } catch {
            throw .invalidRelay(error)
        }
        guard let key = fields["k"].flatMap(Base64URL.decode), key.count == 32 else { throw .invalidHostKey }
        let name = fields["n"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return PairingInvite(code: code, relay: relay, hostKey: key,
                             hostName: name.flatMap { $0.isEmpty ? nil : String($0.prefix(120)) })
    }
}
