import Foundation
import Testing
@testable import AtelierCore

@Suite("Pairing code (protocol §2)")
struct PairingCodeTests {
    @Test("normalises case, separators and the look-alike letters", arguments: [
        ("7K4Q-9MXD-2HTR", "7K4Q9MXD2HTR"),
        ("7k4q-9mxd-2htr", "7K4Q9MXD2HTR"),
        ("7K4Q 9MXD 2HTR", "7K4Q9MXD2HTR"),
        (" 7K4Q9MXD2HTR ", "7K4Q9MXD2HTR"),
        ("7K4Q--9MXD--2HTR", "7K4Q9MXD2HTR"),
        ("OOOO-IIII-LLLL", "000011111111"),
        ("oooo-iiii-llll", "000011111111"),
        ("abcd-efgh-jkmn", "ABCDEFGHJKMN"),
        ("pqrs-tvwx-yz01", "PQRSTVWXYZ01"),
        // Pasted from a message: a line break or tab between the groups.
        ("7K4Q\n9MXD\t2HTR", "7K4Q9MXD2HTR"),
    ])
    func normalises(input: String, expected: String) throws {
        let code = try #require(PairingCode(input))
        #expect(code.symbols == expected)
    }

    @Test("rejects anything outside the alphabet or of the wrong length", arguments: [
        "",
        "7K4Q-9MXD-2HT",        // 11 symbols
        "7K4Q-9MXD-2HTRX",      // 13 symbols
        "7K4Q-9MXD-2HTU",       // U is not Crockford base32
        "7K4Q_9MXD_2HTR",       // underscore is not a separator
        "7K4Q.9MXD.2HTR",
        "7K4Q–9MXD–2HTR",       // en dash
        "ÄK4Q-9MXD-2HTR",
        "ß7K4Q9MXD2HT",         // "ß".uppercased() is "SS": must not sneak in two symbols
        "７K4Q9MXD2HTR",         // full-width digit
    ])
    func rejects(input: String) {
        #expect(PairingCode(input) == nil)
    }

    @Test("formats as three groups of four")
    func formats() throws {
        let code = try #require(PairingCode("7k4q9mxd2htr"))
        #expect(code.formatted == "7K4Q-9MXD-2HTR")
    }

    @Test("never prints its symbols in logs")
    func redactedDescription() throws {
        let code = try #require(PairingCode("7K4Q9MXD2HTR"))
        #expect(!String(describing: code).contains("7K4Q"))
        #expect(!String(reflecting: code).contains("7K4Q"))
    }

    @Test("derives lookup and psk exactly as the fixture (PBKDF2-HMAC-SHA256, 100000 rounds)")
    func derivation() throws {
        let doc = try #require(try Fixtures.json("pairing-code-vectors.json") as? [String: Any])
        let vectors = try #require(doc["codes"] as? [[String: String]])
        #expect(vectors.count >= 5)
        for vector in vectors {
            let raw = try #require(vector["code"])
            let code = try #require(PairingCode(raw))
            let secrets = code.deriveSecrets()
            #expect(secrets.lookup == vector["lookup"], "lookup for \(vector["code"]!)")
            #expect(secrets.psk.hex == vector["psk"], "psk for \(vector["code"]!)")
            #expect(secrets.lookup.count == 43)
            #expect(secrets.psk.count == 32)
        }
    }

    @Suite("Typing a code")
    struct Entry {
        @Test("keeps the normalised symbols typed so far, at most twelve")
        func keepsSymbols() {
            #expect(PairingCode.entry("7k4q-9").symbols == "7K4Q9")
            #expect(PairingCode.entry("o1l").symbols == "011")
            #expect(PairingCode.entry("7K4Q-9MXD-2HTR-EXTRA").symbols == "7K4Q9MXD2HTR")
            #expect(PairingCode.entry("").symbols == "")
        }

        @Test("reports the first character that can't be part of a code")
        func reportsInvalid() {
            let entry = PairingCode.entry("7K4U")
            #expect(entry.symbols == "7K4")
            #expect(entry.rejected == "U")
            #expect(PairingCode.entry("7K4Q").rejected == nil)
        }

        @Test("a complete entry is a code")
        func complete() {
            #expect(PairingCode.entry("7K4Q9MXD2HTR").code?.formatted == "7K4Q-9MXD-2HTR")
            #expect(PairingCode.entry("7K4Q9MXD2HT").code == nil)
        }
    }
}

@Suite("Base64url without padding")
struct Base64URLTests {
    @Test("round-trips every length and uses the URL alphabet")
    func roundTrip() throws {
        for length in 0..<40 {
            let data = Data((0..<length).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 251) })
            let encoded = Base64URL.encode(data)
            #expect(!encoded.contains("="))
            #expect(!encoded.contains("+"))
            #expect(!encoded.contains("/"))
            #expect(Base64URL.decode(encoded) == data)
        }
        #expect(Base64URL.encode(Data([0xfb, 0xff])) == "-_8")
    }

    @Test("rejects padding, the standard alphabet and impossible lengths", arguments: [
        "-_8=", "+/8", "abc d", "a", "abcde",
    ])
    func rejects(input: String) {
        #expect(Base64URL.decode(input) == nil)
    }
}
