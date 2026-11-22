import Foundation
import Testing
@testable import AtelierCore

@Suite("Relay URLs (protocol §3, §4)")
struct RelayEndpointTests {
    @Test("Release accepts only https", arguments: [
        "https://relay.useatelier.dev",
        "https://relay.useatelier.dev/",
        "https://relay.example.org:8443",
        "HTTPS://Relay.Example.org",
        "https://relay.example.org/atelier",
    ])
    func releaseAcceptsHTTPS(url: String) throws {
        _ = try RelayEndpoint(validating: url, policy: .release)
    }

    @Test("Release refuses http, even to the local machine", arguments: [
        "http://localhost:8787",
        "http://127.0.0.1:8787",
        "http://192.168.1.20:8787",
        "http://relay.example.org",
    ])
    func releaseRefusesHTTP(url: String) {
        #expect(throws: RelayEndpoint.Rejection.insecure) {
            try RelayEndpoint(validating: url, policy: .release)
        }
    }

    @Test("Debug also accepts http to loopback and private addresses", arguments: [
        "http://localhost:8787",
        "http://LOCALHOST:8787",
        "http://127.0.0.1:8787",
        "http://[::1]:8787",
        "http://10.0.0.5:8787",
        "http://172.16.0.1",
        "http://172.31.255.254:8787",
        "http://192.168.1.20:8787",
        "http://[fd12:3456:789a::1]:8787",
        "http://[fc00::1]",
    ])
    func debugAcceptsLocalHTTP(url: String) throws {
        _ = try RelayEndpoint(validating: url, policy: .debug)
    }

    @Test("Debug refuses http anywhere else", arguments: [
        "http://relay.example.org",
        "http://8.8.8.8",
        "http://172.32.0.1",
        "http://172.15.0.1",
        "http://192.169.0.1",
        "http://11.0.0.1",
        "http://[2001:db8::1]",
        "http://[fe80::1]",
        "http://localhost.example.org",
        "http://127.0.0.2.example.org",
    ])
    func debugRefusesPublicHTTP(url: String) {
        #expect(throws: RelayEndpoint.Rejection.insecure) {
            try RelayEndpoint(validating: url, policy: .debug)
        }
    }

    @Test("refuses other schemes, credentials, queries and fragments", arguments: [
        ("ftp://relay.example.org", RelayEndpoint.Rejection.unsupportedScheme),
        ("wss://relay.example.org", RelayEndpoint.Rejection.unsupportedScheme),
        ("relay.example.org", RelayEndpoint.Rejection.unsupportedScheme),
        ("https://user:pass@relay.example.org", RelayEndpoint.Rejection.malformed),
        ("https://relay.example.org/?a=b", RelayEndpoint.Rejection.malformed),
        ("https://relay.example.org/#x", RelayEndpoint.Rejection.malformed),
        ("https://", RelayEndpoint.Rejection.malformed),
        ("not a url", RelayEndpoint.Rejection.malformed),
    ])
    func refusesOddURLs(url: String, rejection: RelayEndpoint.Rejection) {
        #expect(throws: rejection) {
            try RelayEndpoint(validating: url, policy: .debug)
        }
    }

    @Test("builds the WebSocket endpoints of §4")
    func webSocketURLs() throws {
        let room = String(repeating: "A", count: 43)
        let secure = try RelayEndpoint(validating: "https://relay.useatelier.dev/", policy: .release)
        #expect(secure.deviceURL(roomId: room).absoluteString == "wss://relay.useatelier.dev/v1/device/\(room)")
        #expect(secure.pairURL(lookup: room).absoluteString == "wss://relay.useatelier.dev/v1/pair/\(room)")
        let local = try RelayEndpoint(validating: "http://localhost:8787", policy: .debug)
        #expect(local.deviceURL(roomId: room).absoluteString == "ws://localhost:8787/v1/device/\(room)")
        let prefixed = try RelayEndpoint(validating: "https://relay.example.org/atelier/", policy: .release)
        #expect(prefixed.pairURL(lookup: room).absoluteString == "wss://relay.example.org/atelier/v1/pair/\(room)")
    }

    @Test("normalises the stored form")
    func normalisesString() throws {
        let relay = try RelayEndpoint(validating: "HTTPS://Relay.Example.org/", policy: .release)
        #expect(relay.string == "https://relay.example.org")
    }
}

@Suite("QR pairing links (protocol §3)")
struct PairingInviteTests {
    static let hostKey = Data((1...32).map { UInt8($0) })
    static var k: String { Base64URL.encode(hostKey) }

    static func link(v: String? = "1", c: String? = "7K4Q9MXD2HTR", r: String? = "https%3A%2F%2Frelay.useatelier.dev",
                     k: String? = PairingInviteTests.k, n: String? = "Ada%E2%80%99s%20MacBook%20Pro") -> String {
        var items: [String] = []
        if let v { items.append("v=\(v)") }
        if let c { items.append("c=\(c)") }
        if let r { items.append("r=\(r)") }
        if let k { items.append("k=\(k)") }
        if let n { items.append("n=\(n)") }
        return "atelier://pair?" + items.joined(separator: "&")
    }

    @Test("parses every field")
    func parses() throws {
        let invite = try PairingInvite.parse(Self.link(), policy: .release)
        #expect(invite.code.symbols == "7K4Q9MXD2HTR")
        #expect(invite.relay.string == "https://relay.useatelier.dev")
        #expect(invite.hostKey == Self.hostKey)
        #expect(invite.hostName == "Ada’s MacBook Pro")
    }

    @Test("accepts a formatted code and no host name")
    func lenientFields() throws {
        let invite = try PairingInvite.parse(Self.link(c: "7k4q-9mxd-2htr", n: nil), policy: .release)
        #expect(invite.code.symbols == "7K4Q9MXD2HTR")
        #expect(invite.hostName == nil)
    }

    @Test("an http relay is accepted only by Debug builds")
    func localRelay() throws {
        let link = Self.link(r: "http%3A%2F%2F192.168.1.20%3A8787")
        #expect(throws: PairingInvite.ParseError.invalidRelay(.insecure)) {
            try PairingInvite.parse(link, policy: .release)
        }
        let invite = try PairingInvite.parse(link, policy: .debug)
        #expect(invite.relay.string == "http://192.168.1.20:8787")
    }

    @Test("refuses links that aren't pairing links")
    func notPairing() {
        for link in ["https://useatelier.dev/pair?v=1", "atelier://open?v=1", "atelier:pair", "nonsense"] {
            #expect(throws: PairingInvite.ParseError.notAPairingLink) {
                try PairingInvite.parse(link, policy: .release)
            }
        }
    }

    @Test("refuses other versions")
    func version() {
        #expect(throws: PairingInvite.ParseError.unsupportedVersion) {
            try PairingInvite.parse(Self.link(v: "2"), policy: .release)
        }
        #expect(throws: PairingInvite.ParseError.unsupportedVersion) {
            try PairingInvite.parse(Self.link(v: nil), policy: .release)
        }
    }

    @Test("refuses a bad code, relay or key")
    func badFields() {
        #expect(throws: PairingInvite.ParseError.invalidCode) {
            try PairingInvite.parse(Self.link(c: "7K4Q9MXD2HTU"), policy: .release)
        }
        #expect(throws: PairingInvite.ParseError.invalidCode) {
            try PairingInvite.parse(Self.link(c: nil), policy: .release)
        }
        #expect(throws: PairingInvite.ParseError.invalidRelay(.malformed)) {
            try PairingInvite.parse(Self.link(r: nil), policy: .release)
        }
        #expect(throws: PairingInvite.ParseError.invalidHostKey) {
            try PairingInvite.parse(Self.link(k: Base64URL.encode(Data(count: 31))), policy: .release)
        }
        #expect(throws: PairingInvite.ParseError.invalidHostKey) {
            try PairingInvite.parse(Self.link(k: "not*base64"), policy: .release)
        }
        #expect(throws: PairingInvite.ParseError.invalidHostKey) {
            try PairingInvite.parse(Self.link(k: nil), policy: .release)
        }
    }

    @Test("refuses a field given twice")
    func duplicates() {
        let link = Self.link() + "&c=000000000000"
        #expect(throws: PairingInvite.ParseError.ambiguous) {
            try PairingInvite.parse(link, policy: .release)
        }
    }
}
