import Foundation
import Testing
@testable import AtelierCore

@Suite("The look: the computer's appearance and the phone's own")
struct LookTests {
    /// Two themes as a computer sends them: a light one in use, its dark companion, and colors only partly given.
    static let lookJSON = #"""
    {"t":"look","theme":"daylight","terminalColors":"theme",
     "terminal":{"font":"Menlo","size":15,"lineHeight":1.2,"cursor":"underline","blink":true},
     "themes":[
       {"id":"aurora","name":"Aurora","appearance":"dark","dark":"aurora",
        "colors":{"bg-0":"#08080F","text":"#EEEDFF","term-bg":"#10101C","ansi-1":"#FB7185"}},
       {"id":"daylight","name":"Daylight","appearance":"light","dark":"aurora",
        "colors":{"bg-0":"#F4F3FA","bg-float":"#FFFFFFE6","text":"#1A1830","violet":"#7C3AED","ansi-12":"#2563EB",
                  "term-bg":"#FFFFFF","ansi-1":"#BE123C","sparkle":"#123456","bad":"blue"}},
       {"id":"broken"}
     ]}
    """#

    static func look() throws -> ComputerLook {
        guard case .look(let look) = try HostMessage.decode(Data(lookJSON.utf8)) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return look
    }

    @Test("look decodes, keeping the themes and colors it can read")
    func decodes() throws {
        let look = try Self.look()
        #expect(look.theme == "daylight")
        #expect(look.terminalColors == .theme)
        #expect(look.terminal == TerminalLook(font: "Menlo", size: 15, lineHeight: 1.2, cursor: .underline, blink: true))
        #expect(look.themes.map(\.id) == ["aurora", "daylight"])
        let daylight = try #require(look.current)
        #expect(daylight.appearance == .light)
        #expect(daylight.colors["bg-float"] == RGBA(0xFFFFFF, alpha: 0xE6))
        #expect(daylight.colors["bad"] == nil)
        #expect(daylight.colors["sparkle"] == RGBA(0x123456))
    }

    @Test("terminal values out of range or unknown fall back on the phone's own")
    func terminalFallbacks() throws {
        let json = #"{"font":"","size":99,"lineHeight":0.2,"cursor":"beam","blink":"yes"}"#
        let terminal = try JSONDecoder().decode(TerminalLook.self, from: Data(json.utf8))
        #expect(terminal.font == TerminalLook.phone.font)
        #expect(terminal.size == 24)
        #expect(terminal.lineHeight == 1)
        #expect(terminal.cursor == TerminalLook.phone.cursor)
        #expect(terminal.blink == TerminalLook.phone.blink)
    }

    @Test("a theme's palette takes its tokens and Aurora's for those it lacks")
    func palette() throws {
        let daylight = try #require(try Self.look().current)
        let palette = ThemePalette(theme: daylight)
        #expect(palette.appearance == .light)
        #expect(palette.bg0 == RGBA(0xF4F3FA))
        #expect(palette.violet == RGBA(0x7C3AED))
        #expect(palette.bg1 == ThemePalette.aurora.bg1)
        // A chip's text on its soft fill: the theme's bright blue.
        #expect(palette.workingSoft == RGBA(0x2563EB))
        let terminal = TerminalPalette(theme: daylight)
        #expect(terminal.background == RGBA(0xFFFFFF))
        #expect(terminal.ansi.count == 16)
        #expect(terminal.ansi[1] == RGBA(0xBE123C))
        #expect(terminal.ansi[2] == TerminalPalette.aurora.ansi[2])
    }

    @Test("twelve window colors; a computer that sends fewer gets the phone's own for the rest")
    func twelveWindowColors() throws {
        #expect(ThemePalette.aurora.workspace.count == 12)
        #expect(ThemePalette.aurora.person.count == 8)
        var colors = LookTheme.aurora.colors
        for n in 9...12 { colors["ws-\(n)"] = nil }
        colors["ws-1"] = RGBA(0x123456)
        let older = ThemePalette(theme: LookTheme(id: "aurora", name: "Aurora", appearance: .dark, dark: "aurora", colors: colors))
        #expect(older.workspace.count == 12)
        #expect(older.workspace[0] == RGBA(0x123456))
        #expect(Array(older.workspace[8...]) == Array(ThemePalette.aurora.workspace[8...]))
    }

    @Test("a theme's brand fill and selection are the computer's own, not made from its violet and pink")
    func brandAndSelection() {
        // Ember's brand is its orange alone, and Ink selects with a neutral step: neither comes from the pair.
        let ember = LookTheme(id: "ember", name: "Ember", appearance: .dark, dark: "ember",
                              colors: ["violet": RGBA(0xDC6228), "pink": RGBA(0xE8457E), "brand": RGBA(0xDC6228),
                                       "bg-sel": RGBA(0xDC6228, alpha: 0x1F)])
        #expect(ThemePalette(theme: ember).brand == RGBA(0xDC6228))
        #expect(ThemePalette(theme: ember).bgSel == RGBA(0xDC6228, alpha: 0x1F))
        let ink = LookTheme(id: "ink", name: "Ink", appearance: .dark, dark: "ink",
                            colors: ["violet": RGBA(0xEDEDEE), "pink": RGBA(0xEDEDEE), "brand": RGBA(0xEDEDEE),
                                     "bg-sel": RGBA(0x1E1E20)])
        #expect(ThemePalette(theme: ink).bgSel == RGBA(0x1E1E20))
    }

    @Test("without a brand or a selection from the computer: the middle of the theme's pair and a violet tint")
    func brandFallback() {
        // Atelier's own default rule: color-mix(violet 50%, pink), and violet at 12% for a selected row.
        let tide = LookTheme(id: "tide", name: "Tide", appearance: .dark, dark: "tide",
                             colors: ["violet": RGBA(0x0D9488), "pink": RGBA(0x6366F1)])
        #expect(ThemePalette(theme: tide).brand == RGBA(0x387DBD))
        #expect(ThemePalette(theme: tide).bgSel == RGBA(0x0D9488, alpha: 0x1F))
    }

    @Test("Aurora built in reads back as the theme it is")
    func auroraRoundTrip() {
        let aurora = LookTheme.aurora
        #expect(aurora.id == "aurora")
        #expect(ThemePalette(theme: aurora) == .aurora)
        #expect(TerminalPalette(theme: aurora) == .aurora)
    }

    @Test("with nothing from a computer, the phone wears Aurora and its own terminal")
    func nothing() {
        let look = EffectiveLook.resolve(computer: nil, phone: PhoneLook())
        #expect(look.themeID == "aurora")
        #expect(look.palette == .aurora)
        #expect(look.terminalPalette == .aurora)
        #expect(look.terminal == .phone)
    }

    @Test("by default the phone dresses like the computer")
    func inherits() throws {
        let computer = try Self.look()
        let look = EffectiveLook.resolve(computer: computer, phone: PhoneLook())
        #expect(look.themeID == "daylight")
        #expect(look.palette.bg0 == RGBA(0xF4F3FA))
        #expect(look.terminalPalette.background == RGBA(0xFFFFFF))
        #expect(look.terminal.font == "Menlo")
    }

    @Test("Always dark gives a light theme's terminals its dark companion's colors")
    func alwaysDark() throws {
        var computer = try Self.look()
        computer.terminalColors = .dark
        let look = EffectiveLook.resolve(computer: computer, phone: PhoneLook())
        #expect(look.palette.bg0 == RGBA(0xF4F3FA))
        #expect(look.terminalPalette.background == RGBA(0x10101C))
        #expect(look.terminalPalette.appearance == .dark)
    }

    @Test("a theme in use that the computer doesn't list is Aurora")
    func unknownTheme() throws {
        var computer = try Self.look()
        computer.theme = "solstice"
        #expect(EffectiveLook.resolve(computer: computer, phone: PhoneLook()).themeID == "aurora")
    }

    @Test("customizing starts from the look in use, and the phone's choices win")
    func customizes() throws {
        let computer = try Self.look()
        var phone = PhoneLook()
        phone.setCustomized(true, computer: computer)
        #expect(phone.theme?.id == "daylight")
        #expect(phone.terminal == computer.terminal)
        #expect(EffectiveLook.resolve(computer: computer, phone: phone) == EffectiveLook.resolve(computer: computer, phone: PhoneLook()))

        let aurora = try #require(computer.themes.first { $0.id == "aurora" })
        phone.choose(theme: aurora, among: computer.themes, computer: computer)
        phone.terminal.size = 12
        let look = EffectiveLook.resolve(computer: computer, phone: phone)
        #expect(look.themeID == "aurora")
        #expect(look.terminal.size == 12)

        // Off follows the computer again; on again finds the phone's choices where they were.
        phone.setCustomized(false, computer: computer)
        #expect(EffectiveLook.resolve(computer: computer, phone: phone).themeID == "daylight")
        phone.setCustomized(true, computer: computer)
        #expect(EffectiveLook.resolve(computer: computer, phone: phone).themeID == "aurora")
        #expect(phone.terminal.size == 12)
    }

    @Test("a light theme on the phone keeps terminals dark while the computer's are dark")
    func autoDark() throws {
        var computer = try Self.look()
        computer.theme = "aurora"
        var phone = PhoneLook()
        phone.setCustomized(true, computer: computer)
        let daylight = try #require(computer.themes.first { $0.id == "daylight" })
        phone.choose(theme: daylight, among: computer.themes, computer: computer)
        #expect(phone.terminalColors == .dark)
        #expect(phone.terminalsKeptDark)
        let look = EffectiveLook.resolve(computer: computer, phone: phone)
        #expect(look.palette.appearance == .light)
        #expect(look.terminalPalette.appearance == .dark)

        // Picking the terminal colors by hand ends the phone's own choice.
        phone.setTerminalColors(.theme)
        #expect(!phone.terminalsKeptDark)
        #expect(EffectiveLook.resolve(computer: computer, phone: phone).terminalPalette.appearance == .light)
    }

    @Test("a light theme on the phone follows its theme where the computer's terminals are light too")
    func lightEverywhere() throws {
        let computer = try Self.look()
        var phone = PhoneLook()
        phone.setCustomized(true, computer: computer)
        let daylight = try #require(computer.themes.first { $0.id == "daylight" })
        phone.choose(theme: daylight, among: computer.themes, computer: computer)
        #expect(phone.terminalColors == .theme)
        #expect(!phone.terminalsKeptDark)
    }

    @Test("the phone's choices survive a round trip through storage")
    func stored() throws {
        let computer = try Self.look()
        var phone = PhoneLook()
        phone.setCustomized(true, computer: computer)
        phone.terminal.cursor = .bar
        let decoded = try JSONDecoder().decode(PhoneLook.self, from: JSONEncoder().encode(phone))
        #expect(decoded == phone)
        let look = try JSONDecoder().decode(ComputerLook.self, from: JSONEncoder().encode(computer))
        #expect(look == computer)
    }

    @Test("the themes to pick from: the computer's, and the phone's own when the computer no longer has it")
    func choices() throws {
        let computer = try Self.look()
        var phone = PhoneLook()
        #expect(phone.themes(computer: nil).map(\.id) == ["aurora"])
        #expect(phone.themes(computer: computer).map(\.id) == ["aurora", "daylight"])
        phone.theme = LookTheme(id: "solstice", name: "Solstice", appearance: .dark, dark: "solstice", colors: [:])
        #expect(phone.themes(computer: computer).map(\.id) == ["aurora", "daylight", "solstice"])
    }

    @Test("fonts the phone hasn't got fall back on JetBrains Mono")
    func fonts() {
        #expect(TerminalFonts.family("Menlo", installed: { _ in false }) == "Menlo")
        #expect(TerminalFonts.family("SF Mono", installed: { _ in false }) == "SF Mono")
        #expect(TerminalFonts.family("Fira Code", installed: { _ in false }) == "JetBrains Mono")
        #expect(TerminalFonts.family("Fira Code", installed: { $0 == "Fira Code" }) == "Fira Code")
    }

    @Test("a computer's look is kept per computer, and forgotten with it")
    func cache() throws {
        let defaults = try #require(UserDefaults(suiteName: "LookTests.cache"))
        defaults.removePersistentDomain(forName: "LookTests.cache")
        let cache = LookCache(defaults: defaults)
        let id = UUID()
        #expect(cache.look(for: id) == nil)
        let look = try Self.look()
        cache.save(look, for: id)
        #expect(LookCache(defaults: defaults).look(for: id) == look)
        cache.forget(id)
        #expect(cache.look(for: id) == nil)
        #expect(cache.phone == PhoneLook())
        var phone = PhoneLook()
        phone.setCustomized(true, computer: look)
        cache.phone = phone
        #expect(LookCache(defaults: defaults).phone == phone)
    }
}
