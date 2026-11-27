import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("The app icon the phone wants")
struct AppIconTests {
    /// A build's Info.plist as actool writes it: Aurora's icon as the primary one, the other themes' as alternates.
    static func infoDictionary(primary: String, themes: [String]) -> [String: Any] {
        var alternates: [String: Any] = [:]
        for theme in themes {
            alternates["\(primary)-\(theme)"] = ["CFBundleIconName": "\(primary)-\(theme)"]
        }
        return ["CFBundleIcons": [
            "CFBundlePrimaryIcon": ["CFBundleIconName": primary],
            "CFBundleAlternateIcons": alternates,
        ]]
    }

    @Test("a theme's icon is named after the build's primary icon, Aurora's is the primary icon itself")
    func namesFromInfoPlist() {
        let icons = AppIcons(infoDictionary: Self.infoDictionary(primary: "AppIconDev", themes: ["ember", "tide"]))
        #expect(icons.primary == "AppIconDev")
        #expect(icons.name(forTheme: "ember") == "AppIconDev-ember")
        #expect(icons.name(forTheme: "tide") == "AppIconDev-tide")
        #expect(icons.name(forTheme: "aurora") == nil)
    }

    @Test("a theme the build has no icon for gets the primary icon, and so does every theme of a build without alternates")
    func unknownThemeIsPrimary() {
        let icons = AppIcons(infoDictionary: Self.infoDictionary(primary: "AppIconLocal", themes: ["ember"]))
        #expect(icons.name(forTheme: "mystery") == nil)
        let none = AppIcons(infoDictionary: [:])
        #expect(none.primary == nil)
        #expect(none.alternates.isEmpty)
        #expect(none.name(forTheme: "ember") == nil)
    }

    @Test("the icon is Aurora's until another is picked; Match theme follows the theme worn, the computer's or the phone's")
    func auroraUntilPicked() async throws {
        let defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
        let factory = ScriptedLinkFactory()
        let model = AppModelLookTests.model(factory, defaults: defaults)
        #expect(model.phoneLook.appIcon == .theme("aurora"))
        model.startSelected()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        let look = try LookTests.look()
        link.host(.look(look))
        #expect(await eventually { model.effectiveLook.themeID == "daylight" })
        // Whatever the computer wears, the icon changes only when asked.
        #expect(model.appIconTheme == "aurora")

        model.changePhoneLook { phone, _ in phone.appIcon = .matchTheme }
        #expect(model.appIconTheme == "daylight")
        // Customized, Match theme follows the phone's own theme.
        let aurora = try #require(look.theme("aurora"))
        model.changePhoneLook { phone, computer in
            phone.setCustomized(true, computer: computer)
            phone.choose(theme: aurora, among: look.themes, computer: computer)
        }
        #expect(model.appIconTheme == "aurora")
        model.changePhoneLook { phone, computer in phone.setCustomized(false, computer: computer) }
        #expect(model.appIconTheme == "daylight")

        // A theme's icon picked stays, customized or not.
        model.changePhoneLook { phone, _ in phone.appIcon = .theme("tide") }
        #expect(model.appIconTheme == "tide")
        model.changePhoneLook { phone, computer in phone.setCustomized(true, computer: computer) }
        #expect(model.appIconTheme == "tide")
    }

    @Test("a phone look kept by a build without the icon choice still decodes, with every other choice")
    func decodesAnOlderPhoneLook() throws {
        let ember = LookTheme(id: "ember", name: "Ember", appearance: .dark, dark: "ember", colors: [:])
        var phone = PhoneLook()
        phone.setCustomized(true, computer: nil)
        phone.choose(theme: ember, among: [.aurora, ember], computer: nil)
        phone.terminal = TerminalLook(font: "Menlo", size: 15, lineHeight: 1.2, cursor: .block, blink: false)

        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(phone)) as? [String: Any])
        #expect(json["appIcon"] != nil)
        json["appIcon"] = nil
        let older = try JSONDecoder().decode(PhoneLook.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(older.customized)
        #expect(older.theme?.id == "ember")
        #expect(older.terminal == phone.terminal)
        // Aurora's, the original icon, until one is picked.
        #expect(older.appIcon == .theme("aurora"))

        phone.appIcon = .theme("docsy")
        let again = try JSONDecoder().decode(PhoneLook.self, from: JSONEncoder().encode(phone))
        #expect(again == phone)
    }

    @Test("the icons to pick from are Atelier's themes, in its order")
    func stylesAreTheThemes() {
        #expect(AppIconStyle.all.map(\.id) == ["aurora", "ember", "tide", "daylight", "ink", "paper", "docsy",
                                                "docsy-night"])
        #expect(AppIconStyle.all.map(\.name) == ["Aurora", "Ember", "Tide", "Daylight", "Minimal · Ink",
                                                  "Minimal · Paper", "Docsy", "Docsy Night"])
    }
}
