import AtelierCore
import CoreText
import SwiftUI
import UIKit

extension NSAttributedString.Key {
    /// A task's box (`true` when the task is done): an image in the text, which Copy writes as Markdown does.
    static let atelierTaskBox = NSAttributedString.Key("atelierTaskBox")
    /// Spaces before a line that only place it (`true`): drawn, never copied. A paragraph's indent would move its
    /// glyphs onto the pixel grid, where these spaces leave them as the text they replace drew them.
    static let atelierMargin = NSAttributedString.Key("atelierMargin")
}

extension AuroraFont {
    /// Instrument Sans for UIKit, scaled for the text size in `traits` as `ui(_:_:relativeTo:)` is in SwiftUI.
    static func uiFont(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: UIFont.TextStyle = .body,
                       traits: UITraitCollection) -> UIFont {
        scaled(uiName(weight), size: size, relativeTo: style, traits: traits)
    }

    /// JetBrains Mono for UIKit, scaled for the text size in `traits` as `mono(_:_:relativeTo:)` is in SwiftUI.
    static func monoFont(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: UIFont.TextStyle = .body,
                         traits: UITraitCollection) -> UIFont {
        scaled(monoName(weight), size: size, relativeTo: style, traits: traits)
    }

    private static func scaled(_ name: String, size: CGFloat, relativeTo style: UIFont.TextStyle,
                               traits: UITraitCollection) -> UIFont {
        let font = UIFont(name: name, size: size) ?? .systemFont(ofSize: size)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font, compatibleWith: traits)
    }

    /// `font`'s italic face when its family has one. Without one it stays upright, as SwiftUI's `italic()` leaves
    /// Instrument Sans.
    static func italic(_ font: UIFont) -> UIFont {
        let traits = font.fontDescriptor.symbolicTraits.union(.traitItalic)
        guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
        let italic = UIFont(descriptor: descriptor, size: font.pointSize)
        let found = italic.familyName == font.familyName && italic.fontDescriptor.symbolicTraits.contains(.traitItalic)
        return found ? italic : font
    }

    /// How heavy `font` is: its weight trait, 0 for a regular face and more for heavier ones.
    static func weight(of font: UIFont) -> CGFloat {
        let traits = CTFontCopyTraits(font as CTFont) as NSDictionary
        return (traits[kCTFontWeightTrait] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
    }

    /// `font` with digits all one width (`monospacedDigit()`).
    static func monospacedDigits(_ font: UIFont) -> UIFont {
        let feature: [UIFontDescriptor.FeatureKey: Int] = [
            .type: kNumberSpacingType, .selector: kMonospacedNumbersSelector,
        ]
        return UIFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [feature]]),
                      size: font.pointSize)
    }
}

/// The UIKit side of the look's fonts, the same faces and sizes as its SwiftUI ones.
extension MarkdownLook {
    /// `body`.
    func bodyFont(_ traits: UITraitCollection) -> UIFont {
        switch self {
        case .conversation: AuroraFont.uiFont(15.5, traits: traits)
        case .terminal: AuroraFont.monoFont(12.5, traits: traits)
        }
    }

    /// `strong`.
    func strongFont(_ traits: UITraitCollection) -> UIFont {
        switch self {
        case .conversation: AuroraFont.uiFont(15.5, .semibold, traits: traits)
        case .terminal: AuroraFont.monoFont(12.5, .bold, traits: traits)
        }
    }

    /// `inlineCode`.
    func inlineCodeFont(_ traits: UITraitCollection) -> UIFont {
        switch self {
        case .conversation: AuroraFont.monoFont(13.5, traits: traits)
        case .terminal: AuroraFont.monoFont(12.5, .bold, traits: traits)
        }
    }

    /// `codeBlock`.
    func codeBlockFont(_ traits: UITraitCollection) -> UIFont {
        switch self {
        case .conversation: AuroraFont.monoFont(13, traits: traits)
        case .terminal: AuroraFont.monoFont(12.5, traits: traits)
        }
    }

    /// `heading(_:)`.
    func headingFont(_ level: Int, traits: UITraitCollection) -> UIFont {
        switch self {
        case .conversation:
            let size: CGFloat = level == 1 ? 19 : level == 2 ? 17.5 : 16
            return AuroraFont.uiFont(size, .semibold, relativeTo: .headline, traits: traits)
        case .terminal:
            return AuroraFont.monoFont(12.5, .bold, traits: traits)
        }
    }

    /// Above a heading, on top of the space between blocks.
    var headingTop: CGFloat { self == .conversation ? 4 : 0 }

    /// Between a heading's lines: none in the Conversation style; the Terminal style's rows (and its dialog card)
    /// space every line of their text as its body.
    var headingLineSpacing: CGFloat { self == .conversation ? 0 : lineSpacing }
}

/// Replies' prose and other text as attributed strings for `SelectableText`, styled as the SwiftUI text they replace:
/// the same fonts, colours, spacing, list markers and inline code. Kept by their text, look and text size, so a row
/// scrolled back into view isn't styled again; styled again when the theme worn changes.
@MainActor
enum StyledText {
    /// The most prose runs kept.
    static let limit = 500
    /// The most inline texts, plain texts and stacked lines kept: a reply has several (its table's cells, its code
    /// blocks).
    static let inlineLimit = 2000

    /// A thin space each side of inline code in the Conversation look: its box's padding.
    static let codePadding = "\u{2009}"
    /// Between the items of a list.
    static let itemSpacing: CGFloat = 4
    /// Between a list item's marker column and its words.
    static let markerGap: CGFloat = 7
    /// A list's marker column: an ordered list's numbers, or a bullet list's bullets (wider markers widen it).
    static func markerColumn(ordered: Bool) -> CGFloat { ordered ? 18 : 10 }
    /// Each level of a nested list, and the room before the first.
    static let depthIndent: CGFloat = 18
    static let listIndent: CGFloat = 2

    private final class Styled {
        let text: NSAttributedString
        let palette: ThemePalette
        init(_ text: NSAttributedString, palette: ThemePalette) {
            self.text = text
            self.palette = palette
        }
    }

    /// What a prose run is kept by.
    private final class ProseKey: NSObject {
        let blocks: [MarkdownBlock]
        let look: MarkdownLook
        let quoted: Bool
        let size: UIContentSizeCategory
        /// The display's scale, which the checkboxes are drawn at.
        let scale: CGFloat
        /// The layout's direction, which its leading edge follows.
        let direction: UITraitEnvironmentLayoutDirection

        init(_ blocks: [MarkdownBlock], _ look: MarkdownLook, _ quoted: Bool, _ traits: UITraitCollection) {
            self.blocks = blocks
            self.look = look
            self.quoted = quoted
            size = traits.preferredContentSizeCategory
            scale = traits.displayScale
            direction = traits.layoutDirection
        }

        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(blocks)
            hasher.combine(look)
            hasher.combine(quoted)
            hasher.combine(size.rawValue)
            hasher.combine(scale)
            hasher.combine(direction.rawValue)
            return hasher.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? ProseKey else { return false }
            return blocks == other.blocks && look == other.look && quoted == other.quoted && size == other.size
                && scale == other.scale && direction == other.direction
        }
    }

    private static let proseCache: NSCache<ProseKey, Styled> = {
        let cache = NSCache<ProseKey, Styled>()
        cache.countLimit = limit
        return cache
    }()

    /// Inline Markdown, plain text and stacked lines, by what they were made from.
    private static let textCache: NSCache<NSString, Styled> = {
        let cache = NSCache<NSString, Styled>()
        cache.countLimit = inlineLimit
        return cache
    }()

    /// The text kept under `key`, unless it was styled in a theme no longer worn: otherwise made by `make`, and kept.
    private static func kept(_ key: String, make: () -> NSAttributedString) -> NSAttributedString {
        let palette = LiveLook.shared.look.palette
        if let hit = textCache.object(forKey: key as NSString), hit.palette == palette { return hit.text }
        let text = make()
        textCache.setObject(Styled(text, palette: palette), forKey: key as NSString)
        return text
    }

    /// Paragraphs, headings, lists and rules as one text, one paragraph each (a list item each), joined by line
    /// breaks; a line break inside a block is a line separator. Its fonts are scaled for `traits`' text size, its
    /// checkboxes drawn at its display scale.
    static func prose(_ blocks: [MarkdownBlock], look: MarkdownLook, quoted: Bool,
                      traits: UITraitCollection) -> NSAttributedString {
        let key = ProseKey(blocks, look, quoted, traits)
        let palette = LiveLook.shared.look.palette
        if let hit = proseCache.object(forKey: key), hit.palette == palette { return hit.text }
        let text = ProseStyle(look: look, quoted: quoted, traits: traits).text(blocks)
        proseCache.setObject(Styled(text, palette: palette), forKey: key)
        return text
    }

    /// Inline Markdown (emphasis, code spans, links) as the one SwiftUI text in `font` and `color` it stands for, no
    /// space between its lines, aligned by `alignment` (`oneText`; nil: the leading edge of `traits`' layout). Its
    /// strong and emphasised words are made from `font`, so a header's semibold stays semibold; its code is as in
    /// prose, scaled for `traits`' text size.
    static func inline(_ markdown: String, look: MarkdownLook, font: UIFont, color: UIColor, traits: UITraitCollection,
                       alignment: NSTextAlignment? = nil) -> NSAttributedString {
        let alignment = alignment ?? leading(traits)
        let size = traits.preferredContentSizeCategory.rawValue
        let key = "inline\u{0}\(look)\u{0}\(fontKey(font))\u{0}\(size)\u{0}\(rgba(color))\u{0}\(alignment.rawValue)"
            + "\u{0}\(markdown)"
        return kept(key) {
            let style = ProseStyle(look: look, base: font, color: color, traits: traits)
            return oneText(style.inline(markdown, font: font, color: color), lineSpacing: 0, alignment: alignment)
        }
    }

    /// Text as it is (a code block's), in one font and colour, as the one SwiftUI text it stands for, `lineSpacing`
    /// between its lines, aligned by `alignment` (`oneText`). With a `margin`, every line starts with that many spaces
    /// that are drawn and never copied (`atelierMargin`: the Terminal look's two columns before code).
    static func plain(_ text: String, font: UIFont, color: UIColor, lineSpacing: CGFloat, margin: Int = 0,
                      alignment: NSTextAlignment = .left) -> NSAttributedString {
        let key = "plain\u{0}\(fontKey(font))\u{0}\(rgba(color))\u{0}\(lineSpacing)\u{0}\(margin)\u{0}"
            + "\(alignment.rawValue)\u{0}\(text)"
        return kept(key) {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            guard margin > 0 else {
                return oneText(NSMutableAttributedString(string: lineSeparated(text), attributes: attributes),
                               lineSpacing: lineSpacing, alignment: alignment)
            }
            let room = NSAttributedString(string: String(repeating: " ", count: margin),
                                          attributes: attributes.merging([.atelierMargin: true]) { $1 })
            let words = NSMutableAttributedString()
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if index > 0 { words.append(NSAttributedString(string: "\u{2028}", attributes: attributes)) }
                words.append(room)
                words.append(NSAttributedString(string: lineSeparated(String(line)), attributes: attributes))
            }
            return oneText(words, lineSpacing: lineSpacing, alignment: alignment)
        }
    }

    /// Lines one under another, each in its own font and colour, as SwiftUI texts stacked with no space between them
    /// (a table printed as a terminal prints it), aligned by `alignment`: each line a paragraph and a pixel block of
    /// its own.
    static func lines(_ lines: [(text: String, font: UIFont, color: UIColor)],
                      alignment: NSTextAlignment = .left) -> NSAttributedString {
        let key = "lines\u{0}\(alignment.rawValue)"
            + lines.map { "\u{0}\(fontKey($0.font))\u{0}\(rgba($0.color))\u{0}\($0.text)" }.joined()
        return kept(key) {
            let result = NSMutableAttributedString()
            for (index, line) in lines.enumerated() {
                let end = index < lines.count - 1 ? "\n" : ""
                let words = NSMutableAttributedString(string: lineSeparated(line.text) + end,
                                                      attributes: [.font: line.font, .foregroundColor: line.color])
                result.append(oneText(words, lineSpacing: 0, alignment: alignment))
            }
            return result
        }
    }

    /// A diff's lines as one text (`DiffText`), each a paragraph of its own drawn as a SwiftUI text in a row: its sign
    /// and ink (`DiffView.sign`, `DiffView.ink`), its wash (`atelierLineWash`, `DiffView.wash`) across the whole
    /// width, a capsule with `roundEnds`; `indent` in, never wrapped, aligned by `alignment`. Each row as tall as its
    /// text, or `lineHeight` when that is more, the text centred in it as SwiftUI centres a text in a taller frame; on
    /// whole pixels at `scale` (pixel blocks).
    static func diff(_ lines: [DiffLine], font: UIFont, indent: CGFloat, lineHeight: CGFloat, roundEnds: Bool,
                     scale: CGFloat, alignment: NSTextAlignment = .left) -> NSAttributedString {
        let key = "diff\u{0}\(fontKey(font))\u{0}\(indent)\u{0}\(lineHeight)\u{0}\(roundEnds)\u{0}\(scale)\u{0}"
            + "\(alignment.rawValue)" + lines.map { "\u{0}\(DiffView.sign($0.kind))\($0.text)" }.joined()
        return kept(key) {
            let scale = max(scale, 1)
            // The row, whose wash fills it all, and where the text stands in it as SwiftUI centres it: half the room
            // above, on the nearest pixel. TextKit puts a taller line's room above its text: the text goes up by
            // what belongs below (`atelierTextRaise`).
            let row = diffRow(font: font, lineHeight: lineHeight, scale: scale)
            let text = diffRow(font: font, lineHeight: 0, scale: scale)
            let above = TextMeasure.onPixels(((row - text) / 2 * scale).rounded(), scale: scale)
            // Tab stops count from the line's start, as the text's own did, not from the container's edge.
            let tabs = NSParagraphStyle.default.tabStops.map {
                NSTextTab(textAlignment: $0.alignment, location: $0.location + indent, options: $0.options)
            }
            let result = NSMutableAttributedString()
            for (index, line) in lines.enumerated() {
                let style = NSMutableParagraphStyle()
                style.alignment = alignment
                style.firstLineHeadIndent = indent
                style.headIndent = indent
                style.tabStops = tabs
                style.lineBreakMode = .byClipping
                style.minimumLineHeight = row
                style.maximumLineHeight = row
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: font, .foregroundColor: UIColor(DiffView.ink(line.kind)), .paragraphStyle: style,
                    .atelierPixelBlock: true, .atelierTextRaise: row - font.lineHeight - above,
                ]
                if line.kind == .added || line.kind == .removed {
                    attributes[.atelierLineWash] = UIColor(DiffView.wash(line.kind))
                    if roundEnds { attributes[.atelierLineWashRound] = true }
                }
                // One row a line, as the text it was drawn with showed one line: a line break inside it (a carriage
                // return before its new line, a line or paragraph separator) would start another paragraph.
                let words = DiffView.sign(line.kind) + line.text.filter { !$0.isNewline }
                result.append(NSAttributedString(string: words + (index < lines.count - 1 ? "\n" : ""),
                                                 attributes: attributes))
            }
            return result
        }
    }

    /// A diff's row (`diff`): the SwiftUI text's height (its line, up to the pixel), or `lineHeight` when that is more.
    static func diffRow(font: UIFont, lineHeight: CGFloat, scale: CGFloat) -> CGFloat {
        let scale = max(scale, 1)
        // A thousandth of a pixel of slack: a line a whole number of pixels tall can come out a hair over it.
        return max(lineHeight, TextMeasure.onPixels((font.lineHeight * scale - 0.001).rounded(.up), scale: scale))
    }

    /// `text` as the one SwiftUI text it stands for: one paragraph, whose lines break as SwiftUI breaks them (a last
    /// line of one word takes the word before it along), `lineSpacing` apart and aligned by `alignment`; and one
    /// pixel block, drawn with its first baseline on the nearest pixel.
    private static func oneText(_ text: NSMutableAttributedString, lineSpacing: CGFloat,
                                alignment: NSTextAlignment) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakStrategy = .standard
        paragraph.alignment = alignment
        text.addAttributes([.paragraphStyle: paragraph, .atelierPixelBlock: true],
                           range: NSRange(location: 0, length: text.length))
        return text
    }

    /// Line breaks as line separators: they break the line, not the paragraph.
    private static func lineSeparated(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\u{2028}").replacingOccurrences(of: "\n", with: "\u{2028}")
    }

    /// What a font is kept by: its face and size.
    private static func fontKey(_ font: UIFont) -> String { "\(font.fontName)\u{0}\(font.pointSize)" }

    /// What a person typed (a prompt, an answer) as it is, in one font and colour, `lineSpacing` between its lines,
    /// aligned by `alignment`. With `markerColor`, Claude Code's image markers (`[Image #N]`) show as a photo symbol
    /// and "Image N" in that colour, the symbol drawn at the display's `scale`. One paragraph and one pixel block, as
    /// the one SwiftUI text it replaces: its line breaks are line separators, and its first baseline is drawn on the
    /// nearest pixel.
    static func typed(_ text: String, font: UIFont, color: UIColor, lineSpacing: CGFloat, markerColor: UIColor?,
                      scale: CGFloat, alignment: NSTextAlignment = .left) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let parts = markerColor == nil ? [PromptText.Part.text(text)] : PromptText.parts(text)
        for part in parts {
            switch part {
            case .text(let piece):
                result.append(NSAttributedString(string: lineSeparated(piece),
                                                 attributes: [.font: font, .foregroundColor: color]))
            case .image(let n):
                let markerColor = markerColor ?? color
                if let photo = symbol("photo", font: font, color: markerColor, scale: scale) {
                    result.append(photo.text)
                }
                result.append(NSAttributedString(string: " Image \(n)",
                                                 attributes: [.font: font, .foregroundColor: markerColor]))
            }
        }
        return oneText(result, lineSpacing: lineSpacing, alignment: alignment)
    }

    /// An SF Symbol in text of `font`, as SwiftUI draws one there: at the font's size, its baseline on the text's and
    /// then moved to the nearest pixel; drawn once as plain pixels at `scale` (TextKit would otherwise place a symbol
    /// image by its alignment rectangle). Its width too; nil when the system has no such symbol.
    static func symbol(_ name: String, font: UIFont, color: UIColor,
                       scale: CGFloat) -> (text: NSMutableAttributedString, width: CGFloat)? {
        let configuration = UIImage.SymbolConfiguration(pointSize: font.pointSize, weight: .regular, scale: .medium)
        guard let symbol = UIImage(systemName: name, withConfiguration: configuration) else { return nil }
        let size = symbol.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            symbol.withTintColor(color, renderingMode: .alwaysOriginal).draw(at: .zero)
        }
        // How far the image's top stands below the line's top, on the pixel grid.
        let below = font.ascender - (size.height - (symbol.baselineOffsetFromBottom ?? 0))
        let top = (below * scale).rounded() / scale
        let attachment = NSTextAttachment(image: image)
        attachment.bounds = CGRect(x: 0, y: font.ascender - top - size.height, width: size.width, height: size.height)
        let text = NSMutableAttributedString(attachment: attachment)
        text.addAttributes([.font: font, .foregroundColor: color], range: NSRange(location: 0, length: text.length))
        return (text, size.width)
    }

    /// The traits a SwiftUI view's text is styled for: its text size, the screen's scale, the theme's appearance and
    /// the layout's direction.
    static func traits(_ size: DynamicTypeSize, scale: CGFloat,
                       direction: LayoutDirection = .leftToRight) -> UITraitCollection {
        UITraitCollection { traits in
            traits.preferredContentSizeCategory = UIContentSizeCategory(size)
            traits.displayScale = scale
            traits.userInterfaceStyle = Aurora.isLight ? .light : .dark
            traits.layoutDirection = direction == .rightToLeft ? .rightToLeft : .leftToRight
        }
    }

    /// Where SwiftUI's `.leading` puts a text's lines in the layout of `traits`: against its left edge, or its right
    /// one in a right-to-left layout, whichever way the words are written. (TextKit's `.natural` would follow the
    /// words instead: a Hebrew line would stand against the right edge of a left-to-right layout.)
    static func leading(_ traits: UITraitCollection) -> NSTextAlignment {
        traits.layoutDirection == .rightToLeft ? .right : .left
    }

    /// Where SwiftUI's `.trailing` puts them: the other edge.
    static func trailing(_ traits: UITraitCollection) -> NSTextAlignment {
        traits.layoutDirection == .rightToLeft ? .left : .right
    }

    /// The direction the layout of `traits` runs in.
    static func direction(_ traits: UITraitCollection) -> NSWritingDirection {
        traits.layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
    }

    /// The direction `text` is written in, as its first letter says (the bidirectional algorithm's first strong
    /// character): right to left for a letter of Hebrew, Arabic or another right-to-left script, left to right for any
    /// other letter; nil without letters (digits, punctuation and spaces take the direction around them).
    static func writingDirection(of text: String) -> NSWritingDirection? {
        for scalar in text.unicodeScalars {
            if scalar == "\u{200F}" || rightToLeftScripts.contains(where: { $0.contains(scalar.value) }) {
                // Arabic-Indic digits are numbers, not letters: they decide nothing.
                if (0x0660...0x0669).contains(scalar.value) || (0x06F0...0x06F9).contains(scalar.value) { continue }
                return .rightToLeft
            }
            if scalar == "\u{200E}" || scalar.properties.isAlphabetic { return .leftToRight }
        }
        return nil
    }

    /// The blocks of the right-to-left scripts: Hebrew to Arabic Extended-A, their presentation forms, and the
    /// historic and Adlam ranges past the basic plane.
    private static let rightToLeftScripts: [ClosedRange<UInt32>] = [
        0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF,
    ]

    /// What accessibility reads of a styled text: its words, markers and padding as they are drawn, without the
    /// images (checkboxes) and the rules' stand-in text.
    static func label(of text: NSAttributedString) -> String {
        var words = ""
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            if attributes[.attachment] != nil || attributes[.atelierRule] != nil { return }
            words += (text.string as NSString).substring(with: range)
        }
        // A marker's tab reads as a space; a checkbox's tab, with nothing before it, as nothing.
        return words
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: Self.spaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// Whether a styled text has links.
    static func hasLinks(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    /// Plain spaces only: a thin space is inline code's padding, read as it is.
    private static let spaces = CharacterSet(charactersIn: " ")

    private static func rgba(_ color: UIColor) -> String {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return "\(r),\(g),\(b),\(a)"
    }
}

/// The fonts and colours of one look, and how its blocks become paragraphs.
@MainActor
private struct ProseStyle {
    let look: MarkdownLook
    let body: UIFont
    let strong: UIFont
    let code: UIFont
    let emphasis: UIFont
    /// The text's colour: `text2`, or `text3` inside a quote.
    let tone: UIColor
    let traits: UITraitCollection

    init(look: MarkdownLook, quoted: Bool, traits: UITraitCollection) {
        self.look = look
        self.traits = traits
        body = look.bodyFont(traits)
        strong = look.strongFont(traits)
        code = look.inlineCodeFont(traits)
        emphasis = AuroraFont.italic(body)
        tone = UIColor(quoted ? Aurora.text3 : Aurora.text2)
    }

    /// For inline text alone, in `base`: strong words in the look's strong face at `base`'s size, or in `base` when it
    /// is that heavy already (a table's header); emphasis in `base`'s italic; code in the look's code font for the
    /// text size in `traits`.
    init(look: MarkdownLook, base: UIFont, color: UIColor, traits: UITraitCollection) {
        self.look = look
        self.traits = traits
        body = base
        let strong = look.strongFont(traits)
        self.strong = AuroraFont.weight(of: base) >= AuroraFont.weight(of: strong)
            ? base : strong.withSize(base.pointSize)
        code = look.inlineCodeFont(traits)
        emphasis = AuroraFont.italic(base)
        tone = color
    }

    /// A paragraph's text, its spacing and its indents.
    private struct Paragraph {
        let text: NSMutableAttributedString
        /// The font of its line break.
        let font: UIFont
        let lineSpacing: CGFloat
        /// From the block (or item) before it to its first line.
        let above: CGFloat
        /// Indents and tab stops (a list item's); spacing is set when the paragraphs are joined.
        var style = NSMutableParagraphStyle()
        /// A fixed line height (a rule's).
        var lineHeight: CGFloat?
    }

    func text(_ blocks: [MarkdownBlock]) -> NSAttributedString {
        var paragraphs: [Paragraph] = []
        for block in blocks {
            switch block {
            case .paragraph(let markdown):
                paragraphs.append(Paragraph(text: inline(markdown, font: body, color: tone), font: body,
                                            lineSpacing: look.lineSpacing, above: look.blockSpacing))
            case .heading(let level, let markdown):
                let font = look.headingFont(level, traits: traits)
                paragraphs.append(Paragraph(text: inline(markdown, font: font, color: UIColor(Aurora.text)), font: font,
                                            lineSpacing: look.headingLineSpacing,
                                            above: look.blockSpacing + look.headingTop))
            case .list(let ordered, let items):
                for (index, item) in items.enumerated() {
                    let above = index == 0 ? look.blockSpacing : StyledText.itemSpacing
                    paragraphs.append(listItem(item, ordered: ordered, above: above))
                }
            case .rule:
                paragraphs.append(rule())
            case .code, .quote, .table:
                // Blocks with views of their own: never part of a prose run.
                continue
            }
        }
        return joined(paragraphs)
    }

    /// Paragraphs one after another, each ended by a line break in its own font. TextKit puts a paragraph's own line
    /// spacing above its first line too, so the space asked above it is what is left of `above`; above the first
    /// paragraph it draws none.
    private func joined(_ paragraphs: [Paragraph]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, paragraph) in paragraphs.enumerated() {
            let style = paragraph.style
            // Against the layout's leading edge, as the SwiftUI texts stood, whichever way their words are written.
            style.alignment = StyledText.leading(traits)
            style.lineSpacing = paragraph.lineSpacing
            // As SwiftUI text breaks lines: a last line of one word takes the word before it along.
            style.lineBreakStrategy = .standard
            style.paragraphSpacingBefore = index == 0 ? 0 : max(0, paragraph.above - paragraph.lineSpacing)
            if let height = paragraph.lineHeight {
                style.minimumLineHeight = height
                style.maximumLineHeight = height
            }
            let text = paragraph.text
            if index < paragraphs.count - 1 {
                text.append(NSAttributedString(string: "\n", attributes: [.font: paragraph.font,
                                                                          .foregroundColor: tone]))
            }
            text.addAttributes([.paragraphStyle: style, .atelierPixelBlock: true],
                               range: NSRange(location: 0, length: text.length))
            result.append(text)
        }
        return result
    }

    /// A list item: its marker (the number, "•", or a checkbox) trailing-aligned in a column 18 pt wide (ordered) or
    /// 10 pt, a 7 pt gap, then its words; wrapped lines under the words; 18 pt in for each level. The marker stands on
    /// the layout's leading side and the words keep their own direction, as the two SwiftUI texts side by side did.
    private func listItem(_ item: ListItem, ordered: Bool, above: CGFloat) -> Paragraph {
        let indent = CGFloat(item.depth) * StyledText.depthIndent + StyledText.listIndent
        let column = StyledText.markerColumn(ordered: ordered)
        let marker: NSAttributedString
        let markerWidth: CGFloat
        if let checked = item.checked {
            let (box, width) = checkbox(checked)
            marker = box
            markerWidth = width
        } else {
            let font = AuroraFont.monospacedDigits(body)
            marker = NSAttributedString(string: ordered ? item.marker : "•",
                                        attributes: [.font: font, .foregroundColor: UIColor(Aurora.text3)])
            markerWidth = marker.size().width
        }
        let markerColumn = max(column, markerWidth)
        let start = indent + markerColumn + StyledText.markerGap
        let words = inline(item.text, font: body, color: tone)
        let text = NSMutableAttributedString(attributedString: marker)
        text.append(NSAttributedString(string: "\t", attributes: [.font: body, .foregroundColor: tone]))
        let paragraph = Paragraph(text: text, font: body, lineSpacing: look.lineSpacing, above: above)
        // One paragraph runs the way its first letter is written: words written the other way than the layout (Hebrew
        // in a left-to-right one), or with no letter, would take the marker to the other side. The paragraph runs the
        // layout's way, and the words, embedded in their own direction, read as they did in a text of their own.
        let layout = StyledText.direction(traits)
        let own = StyledText.writingDirection(of: words.string)
        if own != layout {
            paragraph.style.baseWritingDirection = layout
            if let own {
                let embedded = own.rawValue | NSWritingDirectionFormatType.embedding.rawValue
                words.addAttribute(.writingDirection, value: [NSNumber(value: embedded)],
                                   range: NSRange(location: 0, length: words.length))
            }
        }
        text.append(words)
        paragraph.style.firstLineHeadIndent = indent + markerColumn - markerWidth
        paragraph.style.headIndent = start
        paragraph.style.tabStops = [NSTextTab(textAlignment: .natural, location: start)]
        return paragraph
    }

    /// A task item's box: the SF Symbol drawn into an image in the text, as SwiftUI draws it beside text aligned on
    /// the first baseline (`StyledText.symbol`), marked with whether the task is done for Copy.
    private func checkbox(_ checked: Bool) -> (NSAttributedString, CGFloat) {
        let color = UIColor(checked ? Aurora.violetSoft : Aurora.text4)
        let scale = traits.displayScale > 0 ? traits.displayScale : UITraitCollection.current.displayScale
        guard let box = StyledText.symbol(checked ? "checkmark.square.fill" : "square", font: body, color: color,
                                          scale: scale) else {
            return (NSAttributedString(string: checked ? "☑" : "☐", attributes: [.font: body]), 0)
        }
        box.text.addAttribute(.atelierTaskBox, value: checked, range: NSRange(location: 0, length: box.text.length))
        return (box.text, box.width)
    }

    /// A rule: a paragraph as tall as the hairline and the room around it, in `lineSoft`, whose words ("---", as it is
    /// written) never show.
    private func rule() -> Paragraph {
        let font = body.withSize(1)
        let text = NSMutableAttributedString(string: "---", attributes: [.font: font, .foregroundColor: UIColor.clear,
                                                                         .atelierRule: UIColor(Aurora.lineSoft)])
        return Paragraph(text: text, font: font, lineSpacing: 0, above: look.blockSpacing,
                         lineHeight: MarkedLayoutFragment.ruleHeight)
    }

    /// Inline Markdown in `font` and `color`: strong runs in `strong` and `text`, emphasis in `emphasis`, links in
    /// `link` keeping their target, struck runs struck; code in the look's code font and colour, marked for its box
    /// (in `bg3`) and padded with thin spaces in the Conversation look.
    func inline(_ markdown: String, font: UIFont, color: UIColor) -> NSMutableAttributedString {
        let parsed = MarkdownCache.inlineParse(markdown)
        let result = NSMutableAttributedString()
        let strongColor = UIColor(Aurora.text)
        let linkColor = UIColor(Aurora.link)
        for run in parsed.runs {
            let piece = String(parsed[run.range].characters).replacingOccurrences(of: "\n", with: "\u{2028}")
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                let boxed = look == .conversation
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: code, .foregroundColor: UIColor(look.inlineCodeColor),
                ]
                if boxed { attributes[.atelierInlineCode] = UIColor(Aurora.bg3) }
                let padding = boxed ? StyledText.codePadding : ""
                result.append(NSAttributedString(string: padding + piece + padding, attributes: attributes))
                continue
            }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            if intent.contains(.stronglyEmphasized) {
                attributes[.font] = strong
                attributes[.foregroundColor] = strongColor
            } else if intent.contains(.emphasized) {
                attributes[.font] = emphasis
            }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = linkColor
            }
            result.append(NSAttributedString(string: piece, attributes: attributes))
        }
        return result
    }
}
