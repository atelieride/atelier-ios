import UIKit

/// The text of a selectable text that is drawn until a hold begins on it (`SelectableText(drawnUntilHeld:)`): laid out
/// on a TextKit 2 stack of its own as `SelectableTextView` lays it out (`TextMeasure`, `MarkedLayout`), its fragments
/// drawn where that view's are drawn and its inline code's boxes beneath them (`MarkedUnderlay`), so the two look the
/// same to the pixel. None of a text view's machinery: no interactions, no gestures, no share of the work every text
/// view does when any of them lays out. For texts that come many at once, a table's cells. Its lines always wrap at
/// its width.
final class TextDrawing: UIView {
    private let storage = NSTextContentStorage()
    private let layout = PlainLinksLayout()
    private let marks = MarkedLayout()
    private let underlay = MarkedUnderlay()
    private let canvas = TextCanvas()
    /// The text to show, and what it was laid out as: that text as measured for the width (`TextMeasure`), the width
    /// and the display's scale.
    private var source: NSAttributedString?
    private var laidOut: (text: NSAttributedString, width: CGFloat, scale: CGFloat)?

    /// The text laid out now, as `SelectableTextView` would show it.
    var shown: NSAttributedString? { laidOut?.text }

    override init(frame: CGRect) {
        let container = NSTextContainer(size: .zero)
        container.lineFragmentPadding = 0
        layout.textContainer = container
        layout.delegate = marks
        storage.addTextLayoutManager(layout)
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        // Inline code's box reaches a point past the last line, and a glyph can reach past the text's edges.
        clipsToBounds = false
        canvas.layout = layout
        addSubview(underlay)
        addSubview(canvas)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows `text`, unless it is the text shown already.
    func show(_ text: NSAttributedString) {
        if let source, source === text || source.isEqual(to: text) { return }
        source = text
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let source, bounds.width > 0 else { return }
        let scale = max(traitCollection.displayScale, 1)
        let width = bounds.width
        let text = TextMeasure.measure(source, width: width, scale: scale).text
        underlay.frame = CGRect(origin: .zero, size: bounds.size)
        if let laidOut, laidOut.text === text || laidOut.text.isEqual(to: text), laidOut.width == width,
           laidOut.scale == scale { return }
        laidOut = (text, width, scale)
        layout.textContainer?.size = CGSize(width: width, height: 0)
        storage.attributedString = text
        layout.ensureLayout(for: layout.documentRange)
        underlay.update(from: layout, scale: scale)
        canvas.frame = surface(scale: scale)
        canvas.setNeedsDisplay()
    }

    /// Where the fragments draw, as the text view's fragment views stand: each fragment's rendering surface at its
    /// drawn origin (`MarkedLayoutFragment.drawnOrigin`), on whole pixels around them all. What reaches past a
    /// fragment's surface (marks stacked very high) is cut there, as the text view cuts it.
    private func surface(scale: CGFloat) -> CGRect {
        var union = CGRect.null
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            let origin = MarkedLayoutFragment.drawnOrigin(of: fragment, scale: scale)
            union = union.union(fragment.renderingSurfaceBounds.offsetBy(dx: origin.x, dy: origin.y))
            return true
        }
        guard !union.isNull, !union.isEmpty else { return .zero }
        let down = { (value: CGFloat) in (value * scale).rounded(.down) / scale }
        let up = { (value: CGFloat) in (value * scale).rounded(.up) / scale }
        return CGRect(x: down(union.minX), y: down(union.minY), width: up(union.maxX) - down(union.minX),
                      height: up(union.maxY) - down(union.minY))
    }

    /// The link under `point` (in this view's coordinates), if any.
    func link(at point: CGPoint) -> URL? {
        guard let text = laidOut?.text, let fragment = layout.textLayoutFragment(for: point) else { return nil }
        let frame = fragment.layoutFragmentFrame
        let inFragment = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        guard let line = fragment.textLineFragments.first(where: {
            inFragment.y >= $0.typographicBounds.minY && inFragment.y < $0.typographicBounds.maxY
        }) else { return nil }
        // Past the end of the line's words is no link, even when the line ends with one.
        let bounds = line.typographicBounds
        guard inFragment.x >= bounds.minX, inFragment.x <= bounds.maxX else { return nil }
        let index = line.characterIndex(for: CGPoint(x: inFragment.x - bounds.minX, y: inFragment.y - bounds.minY))
        guard let paragraph = fragment.textElement?.elementRange?.location else { return nil }
        let start = storage.offset(from: layout.documentRange.location, to: paragraph)
        let offset = start + index
        guard offset >= 0, offset < text.length else { return nil }
        switch text.attribute(.link, at: offset, effectiveRange: nil) {
        case let url as URL: return url
        case let string as String: return URL(string: string)
        default: return nil
        }
    }
}

/// A layout manager that draws links in the colour the text gives them, as the text view does (its
/// `linkTextAttributes` empty), never in the platform's blue with an underline.
private final class PlainLinksLayout: NSTextLayoutManager {
    override func renderingAttributes(forLink link: Any,
                                      at location: any NSTextLocation) -> [NSAttributedString.Key: Any] {
        [:]
    }
}

/// Where a text's fragments are drawn: each where UIKit's text view draws it (`MarkedLayoutFragment.drawnOrigin`), on a
/// surface that holds their rendering surfaces (`TextDrawing.surface`), in the drawing's coordinates.
private final class TextCanvas: UIView {
    weak var layout: NSTextLayoutManager?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), let layout else { return }
        let scale = max(traitCollection.displayScale, 1)
        let start = layout.documentRange.location
        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let origin = MarkedLayoutFragment.drawnOrigin(of: fragment, scale: scale)
            fragment.draw(at: CGPoint(x: origin.x - self.frame.minX, y: origin.y - self.frame.minY), in: context)
            return true
        }
    }
}
