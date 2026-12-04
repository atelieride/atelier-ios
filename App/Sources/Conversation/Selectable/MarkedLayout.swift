import SwiftUI
import UIKit

extension NSAttributedString.Key {
    /// Inline code (`true`): drawn on a rounded `bg3` box, one box for each line it spans.
    static let atelierInlineCode = NSAttributedString.Key("atelierInlineCode")
    /// A line's wash (a `UIColor`): fills the whole width of every line of its paragraph, behind the text.
    static let atelierLineWash = NSAttributedString.Key("atelierLineWash")
    /// A rule (`true`): its paragraph is a hairline across the width, 4 pt from the paragraph's top.
    static let atelierRule = NSAttributedString.Key("atelierRule")
    /// A paragraph that stands for one SwiftUI `Text` in a stack (`true`): its height is rounded up to the pixel, as a
    /// text's frame is, so the paragraphs after it stand where the stacked texts stood (`TextMeasure`), and it is drawn
    /// with its first baseline on the nearest pixel, as a text is (`MarkedLayoutFragment`).
    static let atelierPixelBlock = NSAttributedString.Key("atelierPixelBlock")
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

/// A paragraph that draws its marks under its text (inline code's boxes, a line's wash, a rule's hairline) and, as a
/// pixel block, moves as SwiftUI moves a text: its first baseline onto the nearest pixel, the lines after it (and the
/// code boxes) along with it.
final class MarkedLayoutFragment: NSTextLayoutFragment {
    /// The rule's hairline: 1 pt, `ruleInset` from the top of a paragraph `ruleHeight` tall.
    static let ruleInset: CGFloat = 4
    static let ruleHeight: CGFloat = ruleInset * 2 + 1

    private struct Mark {
        let rect: CGRect
        let color: UIColor
        let radius: CGFloat
    }

    static func isMarked(_ text: NSAttributedString) -> Bool {
        var marked = false
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, stop in
            if attributes[.atelierInlineCode] != nil || attributes[.atelierLineWash] != nil
                || attributes[.atelierRule] != nil || attributes[.atelierPixelBlock] != nil {
                marked = true
                stop.pointee = true
            }
        }
        return marked
    }

    override var renderingSurfaceBounds: CGRect {
        // The text moves at most half a pixel onto the grid, and its boxes with it.
        marks(shift: 0).reduce(super.renderingSurfaceBounds.insetBy(dx: 0, dy: -1)) {
            $0.union($1.rect.insetBy(dx: 0, dy: -1))
        }
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        let shift = baselineShift(at: point, in: context)
        for mark in marks(shift: shift) {
            let rect = mark.rect.offsetBy(dx: point.x, dy: point.y)
            context.setFillColor(mark.color.cgColor)
            if mark.radius > 0 {
                // The same continuous corners as the SwiftUI shapes around the app.
                context.addPath(Path(roundedRect: rect, cornerRadius: mark.radius, style: .continuous).cgPath)
                context.fillPath()
            } else {
                context.fill(rect)
            }
        }
        super.draw(at: CGPoint(x: point.x, y: point.y + shift), in: context)
    }

    /// How far a pixel block's text moves for its first baseline to stand on the nearest pixel of `context`, in its
    /// points: none for other paragraphs and for a rule, which has no text to show.
    private func baselineShift(at point: CGPoint, in context: CGContext) -> CGFloat {
        guard let paragraph = (textElement as? NSTextParagraph)?.attributedString, paragraph.length > 0,
              paragraph.attribute(.atelierPixelBlock, at: 0, effectiveRange: nil) != nil,
              paragraph.attribute(.atelierRule, at: 0, effectiveRange: nil) == nil,
              let line = textLineFragments.first else { return 0 }
        let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y
        let device = context.convertToDeviceSpace(CGPoint(x: 0, y: baseline)).y
        return context.convertToUserSpace(CGPoint(x: 0, y: device.rounded())).y - baseline
    }

    /// The width a wash or a rule spans: the text container's, from its leading edge.
    private var fullWidth: CGFloat {
        let container = textLayoutManager?.textContainer?.size.width ?? 0
        return container > 0 && container < .greatestFiniteMagnitude / 2 ? container : layoutFragmentFrame.width
    }

    /// The marks in the fragment's own coordinates (its frame's origin at zero), in drawing order; the code boxes
    /// moved by `shift` with the text.
    private func marks(shift: CGFloat) -> [Mark] {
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
            marks.append(Mark(rect: CGRect(x: left, y: top, width: fullWidth, height: height), color: wash, radius: 0))
        }
        if paragraph.attribute(.atelierRule, at: 0, effectiveRange: nil) != nil, let line = lines.first {
            marks.append(Mark(rect: CGRect(x: left, y: line.typographicBounds.minY + Self.ruleInset, width: fullWidth,
                                           height: 1),
                              color: UIColor(Aurora.lineSoft), radius: 0))
        }
        let box = UIColor(Aurora.bg3)
        for line in lines {
            for rect in codeBoxes(in: line) {
                marks.append(Mark(rect: rect.offsetBy(dx: 0, dy: shift), color: box, radius: Aurora.radiusCode))
            }
        }
        return marks
    }

    /// One box for each stretch of inline code on `line`: across its characters, from the highest ascent to the
    /// lowest descent of their fonts, a point more above and below, as the SwiftUI text drew it.
    private func codeBoxes(in line: NSTextLineFragment) -> [CGRect] {
        let text = line.attributedString
        let range = line.characterRange
        guard range.length > 0, range.upperBound <= text.length else { return [] }
        let bounds = line.typographicBounds
        let baseline = bounds.minY + line.glyphOrigin.y
        var boxes: [CGRect] = []
        text.enumerateAttribute(.atelierInlineCode, in: range) { value, span, _ in
            guard value != nil else { return }
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            text.enumerateAttribute(.font, in: span) { font, _, _ in
                guard let font = font as? UIFont else { return }
                ascent = max(ascent, font.ascender)
                descent = max(descent, -font.descender)
            }
            let start = bounds.minX + line.locationForCharacter(at: span.location).x
            let end = bounds.minX + line.locationForCharacter(at: span.upperBound).x
            guard end > start else { return }
            boxes.append(CGRect(x: start, y: baseline - ascent, width: end - start, height: ascent + descent)
                .insetBy(dx: 0, dy: -1))
        }
        return boxes
    }
}
