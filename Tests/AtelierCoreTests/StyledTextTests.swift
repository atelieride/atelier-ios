import AtelierCore
import CoreText
import Testing
import UIKit
@testable import Atelier

/// A reply's prose as the attributed text its selectable view draws: the same words, marks and colours as the
/// SwiftUI text it replaces.
@MainActor
@Suite("Styled text", .serialized)
struct StyledTextTests {
    private let traits = UITraitCollection(preferredContentSizeCategory: .large)

    private func prose(_ markdown: String, look: MarkdownLook = .conversation,
                       traits: UITraitCollection? = nil) -> NSAttributedString {
        StyledText.prose(Markdown.blocks(markdown), look: look, quoted: false, traits: traits ?? self.traits)
    }

    private func rgba(_ color: Any?) -> [Int] {
        guard let color = color as? UIColor else { return [] }
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { Int(($0 * 255).rounded()) }
    }

    @Test("blocks are paragraphs of one text, one line break apart")
    func proseJoinsBlocksWithNewlines() {
        #expect(prose("One\n\nTwo").string == "One\nTwo")
    }

    @Test("a list item's marker is text, a tab before the item's words")
    func listMarkersAreText() {
        #expect(prose("1. a\n2. b").string == "1.\ta\n2.\tb")
        #expect(prose("- a bullet").string == "•\ta bullet")
    }

    @Test("inline code is marked for its box, in bg3, and padded in the Conversation look; plain in the Terminal look")
    func inlineCodeIsMarkedAndPadded() {
        let boxed = prose("`x`")
        #expect(boxed.string == "\u{2009}x\u{2009}")
        var range = NSRange()
        let mark = boxed.attribute(.atelierInlineCode, at: 0, longestEffectiveRange: &range,
                                   in: NSRange(location: 0, length: boxed.length))
        #expect(rgba(mark) == rgba(UIColor(Aurora.bg3)))
        #expect(range == NSRange(location: 0, length: 3))

        let plain = prose("`x`", look: .terminal)
        #expect(plain.string == "x")
        #expect(plain.attribute(.atelierInlineCode, at: 0, effectiveRange: nil) == nil)
    }

    @Test("a link keeps its target, in the link colour")
    func linksKeepTheirTarget() {
        let text = prose("See the [guide](https://example.org/guide).")
        let at = (text.string as NSString).range(of: "guide").location
        #expect(text.attribute(.link, at: at, effectiveRange: nil) as? URL == URL(string: "https://example.org/guide"))
        #expect(rgba(text.attribute(.foregroundColor, at: at, effectiveRange: nil)) == rgba(UIColor(Aurora.link)))
        #expect(text.attribute(.link, at: 0, effectiveRange: nil) == nil)
    }

    @Test("fonts follow the text size: Instrument Sans, larger at an accessibility size")
    func fontsFollowTheContentSize() {
        let small = prose("Words", traits: UITraitCollection(preferredContentSizeCategory: .extraSmall))
            .attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        let large = prose("Words", traits: UITraitCollection(preferredContentSizeCategory: .accessibilityLarge))
            .attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        #expect(small?.fontName == "InstrumentSans-Regular")
        #expect((large?.pointSize ?? 0) > (small?.pointSize ?? .infinity))
    }

    @Test("what a person typed is one paragraph and one pixel block, as the one SwiftUI text it replaces")
    func typedTextIsOneBlock() {
        let text = StyledText.typed("one\ntwo\r\nthree", font: .systemFont(ofSize: 15), color: .white, lineSpacing: 3,
                                    markerColor: nil, scale: 3)
        #expect(text.string == "one\u{2028}two\u{2028}three")
        var range = NSRange()
        let block = text.attribute(.atelierPixelBlock, at: 0, longestEffectiveRange: &range,
                                   in: NSRange(location: 0, length: text.length))
        #expect(block as? Bool == true)
        #expect(range == NSRange(location: 0, length: text.length))
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(style?.lineSpacing == 3)
        #expect(style?.lineBreakStrategy == .standard)
    }

    @Test("a prompt's image markers show as a photo and Image N in the markers' colour; without one they stay as typed")
    func typedImageMarkers() {
        let marked = StyledText.typed("Compare [Image #1] with it", font: .systemFont(ofSize: 15), color: .white,
                                      lineSpacing: 3, markerColor: .red, scale: 3)
        #expect(marked.string == "Compare \u{FFFC} Image 1 with it")
        let at = (marked.string as NSString).range(of: "Image").location
        #expect(rgba(marked.attribute(.foregroundColor, at: at, effectiveRange: nil)) == rgba(UIColor.red))
        #expect(marked.attribute(.attachment, at: at - 2, effectiveRange: nil) != nil)
        let plain = StyledText.typed("[Image #1] x", font: .systemFont(ofSize: 15), color: .white, lineSpacing: 2,
                                     markerColor: nil, scale: 3)
        #expect(plain.string == "[Image #1] x")
    }

    /// How heavy `font` is: its weight trait, 0 for regular, more for heavier faces.
    private func weight(_ font: Any?) -> CGFloat {
        guard let font = font as? UIFont,
              let traits = CTFontCopyTraits(font as CTFont) as? [CFString: Any],
              let weight = traits[kCTFontWeightTrait] as? NSNumber else { return -1 }
        return CGFloat(weight.doubleValue)
    }

    @Test("inline text is styled from the font it is given: emphasis and strong words in a semibold header stay semibold or heavier")
    func inlineHonoursItsFont() {
        let semibold = AuroraFont.uiFont(15.5, .semibold, traits: traits)
        let text = StyledText.inline("*first* and **second**", look: .conversation, font: semibold, color: .white,
                                     traits: traits)
        let string = text.string as NSString
        let emphasis = text.attribute(.font, at: string.range(of: "first").location, effectiveRange: nil)
        let strong = text.attribute(.font, at: string.range(of: "second").location, effectiveRange: nil)
        #expect(weight(semibold) > 0)
        #expect(weight(emphasis) >= weight(semibold), "emphasis lost the header's weight")
        #expect(weight(strong) >= weight(semibold), "strong words lost the header's weight")
        #expect((emphasis as? UIFont)?.pointSize == semibold.pointSize)
    }

    @Test("inline code in a cell is in prose's code font at every text size")
    func inlineCodeIsScaledAsInProse() {
        for size in [UIContentSizeCategory.extraSmall, .large, .accessibilityLarge] {
            let traits = UITraitCollection(preferredContentSizeCategory: size)
            let cell = StyledText.inline("`x`", look: .conversation,
                                         font: MarkdownLook.conversation.bodyFont(traits), color: .white,
                                         traits: traits)
            let code = cell.attribute(.font, at: 1, effectiveRange: nil) as? UIFont
            let inProse = prose("`x`", traits: traits).attribute(.font, at: 1, effectiveRange: nil) as? UIFont
            #expect(code?.fontName == inProse?.fontName)
            #expect(code?.pointSize == inProse?.pointSize, "\(size.rawValue)")
        }
    }

    @Test("prose styled in one look is styled again in the next, and kept while that look lasts")
    func restyledInANewLook() {
        defer { LiveLook.shared.wear(.aurora) }
        let reply = "The row takes `item`, **bold** and a [link](docs/guide.md)."
        LiveLook.shared.wear(.aurora)
        let dark = prose(reply)
        #expect(rgba(dark.attribute(.foregroundColor, at: 0, effectiveRange: nil))
                == rgba(UIColor(EffectiveLook.aurora.palette.text2)))

        let daylight = FakeHost.look(theme: "daylight", terminalColors: .theme)
        #expect(daylight.palette != EffectiveLook.aurora.palette)
        LiveLook.shared.wear(daylight)
        let light = prose(reply)
        #expect(rgba(light.attribute(.foregroundColor, at: 0, effectiveRange: nil))
                == rgba(UIColor(daylight.palette.text2)), "the prose kept Aurora's colours on Daylight")
        #expect(prose(reply) === light, "the prose was styled again in the same look")

        LiveLook.shared.wear(.aurora)
        #expect(rgba(prose(reply).attribute(.foregroundColor, at: 0, effectiveRange: nil))
                == rgba(UIColor(EffectiveLook.aurora.palette.text2)))
    }

    @Test("a theme that changes only the code boxes' or the rules' colour styles the text again into a text that differs, so a view showing it draws it anew")
    func boxesAndRulesFollowTheTheme() {
        defer { LiveLook.shared.wear(.aurora) }
        let reply = "Run `npm test` now.\n\n---\n\nAfter the rule."
        func cell() -> NSAttributedString {
            StyledText.inline("`SidebarList.tsx`", look: .conversation,
                              font: MarkdownLook.conversation.bodyFont(traits), color: .white, traits: traits)
        }
        LiveLook.shared.wear(.aurora)
        let aurora = (prose: prose(reply), cell: cell())
        let tokens: [(String, WritableKeyPath<ThemePalette, RGBA>)] = [("bg3", \.bg3), ("lineSoft", \.lineSoft)]
        for (name, token) in tokens {
            var palette = EffectiveLook.aurora.palette
            // Another of the theme's own colours.
            palette[keyPath: token] = palette.text
            LiveLook.shared.wear(palette: palette)
            #expect(!prose(reply).isEqual(to: aurora.prose), "a new \(name) left the prose as it was")
            if name == "bg3" { #expect(!cell().isEqual(to: aurora.cell), "a new bg3 left a cell's code as it was") }
        }
    }
}
