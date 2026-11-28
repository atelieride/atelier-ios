import Foundation
import Testing
@testable import AtelierCore

/// The look Atelier sends (Tests/Fixtures/remote-look-vectors.json, from Atelier's `src/main/remote/look-vectors.test.ts`):
/// every theme with its colors finished. A mismatch means one side deviates from protocol.md §6.1 `look`.
@Suite("The look Atelier sends", .enabled(if: Fixtures.url("remote-look-vectors.json") != nil,
                                          "remote-look-vectors.json not provided"))
struct LookVectorTests {
    static func look() throws -> ComputerLook {
        guard case .look(let look) = try HostMessage.decode(try Fixtures.data("remote-look-vectors.json")) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return look
    }

    @Test("every theme comes with every token the phone reads, as colors it can read")
    func everyToken() throws {
        let look = try Self.look()
        #expect(look.themes.map(\.id) == ["aurora", "ember", "tide", "daylight", "ink", "paper", "docsy", "docsy-night"])
        let raw = try JSONSerialization.jsonObject(with: try Fixtures.data("remote-look-vectors.json")) as? [String: Any]
        let themes = try #require(raw?["themes"] as? [[String: Any]])
        let tokens = ThemePalette.tokens.map(\.0) + TerminalPalette.tokens.map(\.0)
            + (1...12).map { "ws-\($0)" } + (1...8).map { "person-\($0)" } + (0..<16).map { "ansi-\($0)" }
        for (theme, sent) in zip(look.themes, themes) {
            let colors = try #require(sent["colors"] as? [String: String])
            #expect(theme.colors.count == colors.count, "\(theme.id): a color the phone couldn't read")
            for token in tokens {
                #expect(theme.colors[token] != nil, "\(theme.id) lacks \(token)")
            }
            if theme.appearance == .dark { #expect(theme.dark == theme.id) }
            else { #expect(look.theme(theme.dark)?.appearance == .dark) }
        }
    }

    @Test("the Aurora built into the phone is Atelier's Aurora")
    func auroraBuiltIn() throws {
        let aurora = try #require(try Self.look().theme("aurora"))
        #expect(ThemePalette(theme: aurora) == .aurora)
        #expect(TerminalPalette(theme: aurora) == .aurora)
    }

    @Test("text reads on every theme's backgrounds")
    func contrast() throws {
        func luminance(_ c: RGBA) -> Double {
            func channel(_ v: UInt8) -> Double {
                let x = Double(v) / 255
                return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(c.red) + 0.7152 * channel(c.green) + 0.0722 * channel(c.blue)
        }
        func ratio(_ a: RGBA, _ b: RGBA) -> Double {
            let (x, y) = (luminance(a), luminance(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        for theme in try Self.look().themes {
            let p = ThemePalette(theme: theme)
            for bg in [p.bg0, p.bg1, p.bg2] {
                #expect(ratio(p.text, bg) >= 4.5, "\(theme.id): text on \(bg.hex)")
                #expect(ratio(p.text3, bg) >= 3, "\(theme.id): secondary text on \(bg.hex)")
            }
        }
    }

    #if DEBUG
    @Test("the fake host sends this very look")
    func fakeHost() throws {
        let fixture = try JSONSerialization.jsonObject(with: try Fixtures.data("remote-look-vectors.json")) as? NSDictionary
        let embedded = try JSONSerialization.jsonObject(with: Data(FakeLook.json.utf8)) as? NSDictionary
        #expect(fixture == embedded, "run scripts/fake-look.sh")
    }
    #endif
}
