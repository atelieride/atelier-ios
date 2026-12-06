import CoreText
import SwiftUI
import UIKit

extension NSAttributedString.Key {
    /// Inline code (its box's colour, a `UIColor`): drawn on a rounded box of that colour, one box for each line it
    /// spans. The colour is the text's, so a theme with another one makes another text, which a view draws anew.
    static let atelierInlineCode = NSAttributedString.Key("atelierInlineCode")
    /// A line's wash (a `UIColor`): fills the whole width of every line of its paragraph, behind the text.
    static let atelierLineWash = NSAttributedString.Key("atelierLineWash")
    /// A wash with round ends (`true`): a capsule as tall as its paragraph's lines rather than a band.
    static let atelierLineWashRound = NSAttributedString.Key("atelierLineWashRound")
    /// A rule (its hairline's colour, a `UIColor`): its paragraph is a hairline across the width, 4 pt from the
    /// paragraph's top.
    static let atelierRule = NSAttributedString.Key("atelierRule")
    /// A paragraph that stands for one SwiftUI `Text` in a stack (`true`): its height is rounded up to the pixel, as a
    /// text's frame is, so the paragraphs after it stand where the stacked texts stood (`TextMeasure`), and it is drawn
    /// with its first baseline on the nearest pixel, as a text is (`MarkedLayoutFragment`).
    static let atelierPixelBlock = NSAttributedString.Key("atelierPixelBlock")
    /// How much higher a paragraph's text is drawn (a `CGFloat`, in points) than TextKit puts it: a line made taller
    /// than its text (`minimumLineHeight`) has the room above its text, and this centres it. Never more than that
    /// room, so the text stays inside its line; the line stays where it is (washes, selection).
    static let atelierTextRaise = NSAttributedString.Key("atelierTextRaise")
}

/// Hands out a `MarkedLayoutFragment` for the paragraphs that carry a mark or are pixel blocks, and TextKit's own
/// fragment for the rest.
final class MarkedLayout: NSObject, NSTextLayoutManagerDelegate {
    func textLayoutManager(_ textLayoutManager: NSTextLayoutManager,
                           textLayoutFragmentFor location: any NSTextLocation,
                           in textElement: NSTextElement) -> NSTextLayoutFragment {
        let range = textElement.elementRange
        if let paragraph = textElement as? NSTextParagraph, MarkedLayoutFragment.isMarked(paragraph.attributedString) {
            return MarkedLayoutFragment(textElement: textElement, range: range)
        }
        return NSTextLayoutFragment(textElement: textElement, range: range)
    }
}

/// A paragraph that draws its marks under its text (a line's wash, a rule's hairline) and, as a pixel block, moves as
/// SwiftUI moves a text: its first baseline onto the nearest pixel, the lines after it along with it. Its inline code's
/// boxes are drawn further down, beneath the selection's highlight (`MarkedUnderlay`), moved the same way.
final class MarkedLayoutFragment: NSTextLayoutFragment {
    /// The rule's hairline: 1 pt, `ruleInset` from the top of a paragraph `ruleHeight` tall.
    static let ruleInset: CGFloat = 4
    static let ruleHeight: CGFloat = ruleInset * 2 + 1

    private struct Mark {
        let rect: CGRect
        let color: UIColor
        let radius: CGFloat
        /// A capsule across `rect`, its ends round whatever its height.
        var capsule = false
    }

    static func isMarked(_ text: NSAttributedString) -> Bool {
        var marked = false
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, stop in
            if attributes[.atelierInlineCode] != nil || attributes[.atelierLineWash] != nil
                || attributes[.atelierRule] != nil || attributes[.atelierPixelBlock] != nil
                || attributes[.atelierTextRaise] != nil {
                marked = true
                stop.pointee = true
            }
        }
        return marked
    }

    override var renderingSurfaceBounds: CGRect {
        // The text moves at most half a pixel onto the grid, and up by its raise: whole points more above, so the
        // surface keeps its place on the pixel grid (`drawnOrigin`).
        let raised = raise.rounded(.up)
        let text = super.renderingSurfaceBounds.insetBy(dx: 0, dy: -1)
        return marks().reduce(CGRect(x: text.minX, y: text.minY - raised, width: text.width,
                                     height: text.height + raised)) {
            $0.union($1.rect.insetBy(dx: 0, dy: -1))
        }
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        let text = CGPoint(x: point.x, y: point.y - raise)
        let shift = baselineShift(at: text, in: context)
        for mark in marks() {
            let rect = mark.rect.offsetBy(dx: point.x, dy: point.y)
            context.setFillColor(mark.color.cgColor)
            if mark.capsule {
                // The continuous round ends SwiftUI draws a row's background with on the dialog card's surface.
                context.addPath(Capsule(style: .continuous).path(in: rect).cgPath)
                context.fillPath()
            } else if mark.radius > 0 {
                // The same continuous corners as the SwiftUI shapes around the app.
                context.addPath(Path(roundedRect: rect, cornerRadius: mark.radius, style: .continuous).cgPath)
                context.fillPath()
            } else {
                context.fill(rect)
            }
        }
        super.draw(at: CGPoint(x: text.x, y: text.y + shift), in: context)
    }

    /// How much higher its text is drawn than TextKit puts it (`atelierTextRaise`).
    private var raise: CGFloat {
        guard let paragraph = (textElement as? NSTextParagraph)?.attributedString, paragraph.length > 0 else {
            return 0
        }
        return paragraph.attribute(.atelierTextRaise, at: 0, effectiveRange: nil) as? CGFloat ?? 0
    }

    /// How far a pixel block's text moves for its first baseline to stand on the nearest pixel of `context`, in its
    /// points: none for other paragraphs and for a rule, which has no text to show.
    private func baselineShift(at point: CGPoint, in context: CGContext) -> CGFloat {
        guard let first = firstBaselineToSnap else { return 0 }
        let baseline = point.y + first
        let device = context.convertToDeviceSpace(CGPoint(x: 0, y: baseline)).y
        return context.convertToUserSpace(CGPoint(x: 0, y: device.rounded())).y - baseline
    }

    /// From the fragment's top to its first baseline, for a pixel block with text to show; nil otherwise.
    private var firstBaselineToSnap: CGFloat? {
        guard let paragraph = (textElement as? NSTextParagraph)?.attributedString, paragraph.length > 0,
              paragraph.attribute(.atelierPixelBlock, at: 0, effectiveRange: nil) != nil,
              paragraph.attribute(.atelierRule, at: 0, effectiveRange: nil) == nil,
              let line = textLineFragments.first else { return nil }
        return line.typographicBounds.minY + line.glyphOrigin.y
    }

    /// The width a wash or a rule spans: the text container's, from its leading edge.
    private var fullWidth: CGFloat {
        let container = textLayoutManager?.textContainer?.size.width ?? 0
        return container > 0 && container < .greatestFiniteMagnitude / 2 ? container : layoutFragmentFrame.width
    }

    /// Its inline code's boxes in the text container's coordinates, at `scale` pixels to the point, each with its
    /// colour: where the text is drawn (`drawnOrigin`), moved with it as `draw(at:in:)` moves it, its first baseline
    /// onto the nearest pixel (the fragment's view stands on the container's pixel grid).
    func codeBoxes(scale: CGFloat) -> [(rect: CGRect, color: UIColor)] {
        let origin = drawnOrigin(scale: scale)
        let top = origin.y - raise
        let shift = firstBaselineToSnap.map { first in
            let baseline = top + first
            return (baseline * scale).rounded() / scale - baseline
        } ?? 0
        return textLineFragments.flatMap { codeBoxes(on: $0) }
            .map { ($0.rect.offsetBy(dx: origin.x, dy: top + shift), $0.color) }
    }

    /// Where UIKit draws the fragment, in the text container's coordinates: it puts the fragment's view on the pixel
    /// at or before where its rendering surface falls, and draws the fragment there without the remainder, so the
    /// text can stand up to a pixel before `layoutFragmentFrame`'s origin.
    private func drawnOrigin(scale: CGFloat) -> CGPoint {
        Self.drawnOrigin(of: self, scale: scale)
    }

    /// Where UIKit's text view draws `fragment` (any fragment, marked or not), in the text container's coordinates:
    /// see `drawnOrigin(scale:)`. `TextDrawing` draws a text's fragments there too.
    static func drawnOrigin(of fragment: NSTextLayoutFragment, scale: CGFloat) -> CGPoint {
        let surface = fragment.renderingSurfaceBounds.origin
        let frame = fragment.layoutFragmentFrame.origin
        // A thousandth of a pixel of slack: a pixel's position can come out a hair under it in floating point.
        func floored(_ value: CGFloat) -> CGFloat { (value * scale + 0.001).rounded(.down) / scale }
        return CGPoint(x: floored(frame.x + surface.x) - surface.x, y: floored(frame.y + surface.y) - surface.y)
    }

    /// The marks drawn with the text, in the fragment's own coordinates (its frame's origin at zero), in drawing
    /// order.
    private func marks() -> [Mark] {
        guard let paragraph = (textElement as? NSTextParagraph)?.attributedString, paragraph.length > 0 else {
            return []
        }
        var marks: [Mark] = []
        let lines = textLineFragments
        let left = -layoutFragmentFrame.minX
        if let wash = paragraph.attribute(.atelierLineWash, at: 0, effectiveRange: nil) as? UIColor,
           let first = lines.first, let last = lines.last {
            let top = first.typographicBounds.minY
            let height = last.typographicBounds.maxY - top
            marks.append(Mark(rect: CGRect(x: left, y: top, width: fullWidth, height: height), color: wash, radius: 0,
                              capsule: paragraph.attribute(.atelierLineWashRound, at: 0, effectiveRange: nil) != nil))
        }
        if let rule = paragraph.attribute(.atelierRule, at: 0, effectiveRange: nil) as? UIColor,
           let line = lines.first {
            marks.append(Mark(rect: CGRect(x: left, y: line.typographicBounds.minY + Self.ruleInset, width: fullWidth,
                                           height: 1),
                              color: rule, radius: 0))
        }
        return marks
    }

    /// One box for each stretch of inline code on `line`: across its characters where TextKit draws them, from the
    /// highest ascent to the lowest descent of the fonts that draw them, a point more above and below, as the SwiftUI
    /// text drew it.
    private func codeBoxes(on line: NSTextLineFragment) -> [(rect: CGRect, color: UIColor)] {
        let text = line.attributedString
        let range = line.characterRange
        guard range.length > 0, range.upperBound <= text.length else { return [] }
        let baseline = line.typographicBounds.minY + line.glyphOrigin.y
        var boxes: [(rect: CGRect, color: UIColor)] = []
        text.enumerateAttribute(.atelierInlineCode, in: range) { value, span, _ in
            guard let color = value as? UIColor else { return }
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            text.enumerateAttribute(.font, in: span) { font, run, _ in
                guard let font = font as? UIFont else { return }
                for drawing in Self.fonts(drawing: (text.string as NSString).substring(with: run), in: font) {
                    ascent = max(ascent, drawing.ascender)
                    descent = max(descent, -drawing.descender)
                }
            }
            for piece in drawn(span) {
                let box = CGRect(x: piece.lowerBound, y: baseline - ascent, width: piece.upperBound - piece.lowerBound,
                                 height: ascent + descent)
                boxes.append((box.insetBy(dx: 0, dy: -1), color))
            }
        }
        return boxes
    }

    /// Where TextKit draws the characters of `span` (of its paragraph, on one line) across the line, in the fragment's
    /// own coordinates: one stretch for each run of them that stands together. Words written the other way than their
    /// line (a command in a Hebrew sentence) stand in an order of their own, which these segments follow, as the
    /// selection's highlight does.
    private func drawn(_ span: NSRange) -> [ClosedRange<CGFloat>] {
        guard let manager = textLayoutManager, let paragraph = textElement?.elementRange?.location,
              let start = manager.location(paragraph, offsetBy: span.location),
              let end = manager.location(paragraph, offsetBy: span.upperBound),
              let range = NSTextRange(location: start, end: end) else { return [] }
        var pieces: [ClosedRange<CGFloat>] = []
        manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
            if frame.width > 0 {
                pieces.append((frame.minX - layoutFragmentFrame.minX)...(frame.maxX - layoutFragmentFrame.minX))
            }
            return true
        }
        // Pieces that touch make one stretch, as the SwiftUI text drew one box for each run of code in a line.
        var stretches: [ClosedRange<CGFloat>] = []
        for piece in pieces.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = stretches.last, piece.lowerBound <= last.upperBound + 0.01 {
                stretches[stretches.count - 1] = last.lowerBound...max(last.upperBound, piece.upperBound)
            } else {
                stretches.append(piece)
            }
        }
        return stretches
    }

    /// The fonts that draw `string` set in `font`: `font` for the characters it has, the system's fallback for those
    /// it hasn't. JetBrains Mono has no thin space, which pads inline code: another font draws it, a little shorter,
    /// so a line that holds only that padding gets a shorter box.
    static func fonts(drawing string: String, in font: UIFont) -> [UIFont] {
        let characters = Array(string.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        if characters.isEmpty || CTFontGetGlyphsForCharacters(font as CTFont, characters, &glyphs, characters.count) {
            return [font]
        }
        // A glyph of 0: a character the font hasn't (or the second half of a pair it has, which needs nothing more).
        var fonts: [UIFont] = glyphs.contains { $0 != 0 } ? [font] : []
        for index in characters.indices where glyphs[index] == 0 && !UTF16.isTrailSurrogate(characters[index]) {
            let length = UTF16.isLeadSurrogate(characters[index]) ? 2 : 1
            let range = CFRange(location: index, length: length)
            fonts.append(CTFontCreateForString(font as CTFont, string as CFString, range) as UIFont)
        }
        return fonts
    }
}

/// The inline-code boxes of a selectable text, at the back of its text view: beneath the text and beneath the
/// selection's highlight, which UIKit draws between the two, so a selected piece of code shows selected as the words
/// around it do. In the text container's coordinates, each box a small view of its own on whole pixels around it: drawn
/// on the text's pixel grid as the text's own boxes were, and no bitmap as big as the text.
final class MarkedUnderlay: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The boxes of the text `manager` lays out, at `scale` pixels to the point, each in its text's colour.
    func update(from manager: NSTextLayoutManager, scale: CGFloat) {
        // The fragments first, their boxes after: a box asks the manager where its characters are drawn, which it
        // isn't asked in the middle of going through its fragments.
        var fragments: [MarkedLayoutFragment] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) {
            if let fragment = $0 as? MarkedLayoutFragment { fragments.append(fragment) }
            return true
        }
        let boxes = fragments.flatMap { $0.codeBoxes(scale: scale) }
        subviews.forEach { $0.removeFromSuperview() }
        for box in boxes { addSubview(CodeBoxView(box: box.rect, color: box.color, scale: scale)) }
    }
}

/// One inline-code box, drawn in a view on whole pixels around it.
private final class CodeBoxView: UIView {
    /// The box in its superview's coordinates.
    private let box: CGRect
    private let color: UIColor

    init(box: CGRect, color: UIColor, scale: CGFloat) {
        self.box = box
        self.color = color
        // A pixel past the box's edges, each on a whole pixel.
        let before = { (value: CGFloat) in ((value * scale).rounded(.down) - 1) / scale }
        let after = { (value: CGFloat) in ((value * scale).rounded(.up) + 1) / scale }
        let minX = before(box.minX), minY = before(box.minY)
        super.init(frame: CGRect(x: minX, y: minY, width: after(box.maxX) - minX, height: after(box.maxY) - minY))
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.setFillColor(color.cgColor)
        // The same continuous corners as the SwiftUI shapes around the app.
        let shape = box.offsetBy(dx: -frame.minX, dy: -frame.minY)
        context.addPath(Path(roundedRect: shape, cornerRadius: Aurora.radiusCode, style: .continuous).cgPath)
        context.fillPath()
    }
}
