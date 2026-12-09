import AtelierCore
import SwiftUI
import Testing
import UIKit
@testable import Atelier

/// A selectable text drawn until a hold begins on it (a table's cells): it looks as its text view would, a hold hands
/// its text to a text view with the word under the finger selected, and a tap opens its links. One test at a time:
/// they share the app's selection and show windows.
@MainActor
@Suite("Text drawn until held", .serialized)
struct TextDrawingTests {
    private let traits = StyledText.traits(.large, scale: 3)
    /// A right-to-left layout's, as a table in an app shown right to left styles its cells.
    private let rightToLeft = StyledText.traits(.large, scale: 3, direction: .rightToLeft)
    private let look = MarkdownLook.conversation

    /// A cell's text, as a table styles it in the layout of `traits` (left to right by default), aligned as
    /// `alignment` says or against the layout's leading edge.
    private func cell(_ markdown: String, header: Bool = false, alignment: NSTextAlignment? = nil,
                      traits: UITraitCollection? = nil, color: UIColor? = nil) -> NSAttributedString {
        let traits = traits ?? self.traits
        return StyledText.inline(markdown, look: look,
                                 font: header ? look.strongFont(traits) : look.bodyFont(traits),
                                 color: color ?? UIColor(header ? Aurora.text : Aurora.text2), traits: traits,
                                 alignment: alignment ?? StyledText.leading(traits))
    }

    /// A shown window on black, `height` tall, standing clear of the status bar.
    private func window(height: CGFloat = 200) throws -> (UIWindow, UIView) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 100, width: 390, height: height)
        let root = UIViewController()
        root.view.backgroundColor = .black
        window.rootViewController = root
        window.isHidden = false
        window.layoutIfNeeded()
        return (window, root.view)
    }

    /// The window as drawn on screen at 3x.
    private func render(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    private func pixels(_ image: UIImage) -> [UInt8] {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data as Data? else { return [] }
        return [UInt8](data)
    }

    /// The first row of pixels (from the top) with any ink on the black window, nil without any. A pixel is inked when
    /// a colour of it shows: two of its four bytes lit, whatever their order (a black pixel lights only its alpha).
    private func firstInkedRow(_ image: UIImage) -> Int? {
        guard let cg = image.cgImage else { return nil }
        let bytes = pixels(image)
        let row = cg.bytesPerRow
        return (0..<cg.height).first { y in
            (0..<cg.width).contains { x in
                let at = y * row + x * 4
                return bytes[at..<(at + 4)].filter { $0 > 40 }.count >= 2
            }
        }
    }

    /// A letter under many stacked combining marks, in the system font, which stacks them: its ink reaches past its
    /// line above and below, as text with many diacritics does.
    private static let stacked = StyledText.plain(
        "Z\u{0303}\u{030A}\u{0300}\u{030D}\u{033F}\u{0305}\u{0344}\u{034A}\u{0352}\u{0309}\u{030F}\u{033F}"
            + "\u{0343}\u{0312}\u{0360}\u{0303}\u{030A}\u{0300}\u{030D}\u{033F}ok"
            + "\u{0327}\u{0319}\u{0339}\u{032D}\u{032B}\u{031C}\u{0332}\u{0339}\u{0318}\u{034E}\u{034E}",
        font: .systemFont(ofSize: 17), color: .white, lineSpacing: 0)

    /// A box for `text` at a cell's place: on a fraction of a point, as wide as the text's widest line up to 240 pt;
    /// in a right-to-left layout's traits when `rightToLeft`, as SwiftUI hands them to a view there.
    private func box(_ text: NSAttributedString, drawn: Bool, rightToLeft: Bool = false,
                     top: CGFloat = 20 + 2.0 / 3) -> SelectableTextBox {
        let width = min(TextMeasure.measure(text, width: 240, scale: 3).lineWidth, 240)
        let height = TextMeasure.measure(text, width: width, scale: 3).size.height
        let box = SelectableTextBox(delegate: nil, drawnUntilHeld: drawn)
        if rightToLeft { box.traitOverrides.layoutDirection = .rightToLeft }
        box.frame = CGRect(x: 10 + 1.0 / 3, y: top, width: width, height: height)
        box.show(text, wraps: true, tint: .systemPink)
        return box
    }

    @Test("a drawn text looks as its text view does, to the pixel: plain and strong, code, links, wrapped, centred, right-to-left words, and in a right-to-left layout")
    func drawnLooksAsTheTextView() async throws {
        LiveLook.shared.wear(.aurora)
        let texts: [(NSAttributedString, rightToLeft: Bool)] = [
            (cell("`Sidebar1.tsx` with **bold**, *italic*, ~~struck~~ and a [link](https://example.org) past the cap"),
             false),
            (cell("Part", header: true), false),
            (cell("a centred cell that is long enough to wrap onto a second line", alignment: .center), false),
            (cell("שלום עולם", alignment: .right), false),
            (cell("שלום `npm test` עולם, long enough to wrap onto a second line", traits: rightToLeft), true),
            (cell("Run `npm test` and read the [log](https://example.org)", traits: rightToLeft), true),
            (Self.stacked, false),
        ]
        let (window, root) = try window(height: 260)
        defer { window.isHidden = true }
        for (index, (text, rightToLeft)) in texts.enumerated() {
            var images: [UIImage] = []
            // Low in the window when its marks reach far above it, so they show.
            let top: CGFloat = text === Self.stacked ? 120 + 2.0 / 3 : 20 + 2.0 / 3
            for isDrawn in [false, true] {
                let box = box(text, drawn: isDrawn, rightToLeft: rightToLeft, top: top)
                root.addSubview(box)
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(300))
                images.append(render(window))
                box.removeFromSuperview()
            }
            let drawn = images.map(pixels)
            if text === Self.stacked {
                // The marks' ink reaches past the text's box, or the case shows nothing: there the text view cuts it
                // at each fragment's rendering surface, and so must the drawing (a margin around the text drew more).
                let inkTop = try #require(firstInkedRow(images[0]), "the stacked marks drew nothing")
                #expect(CGFloat(inkTop) < (top - 2) * 3, "the stacked marks reach only to row \(inkTop)")
            }
            let differing = zip(drawn[0], drawn[1]).filter { $0 != $1 }.count
            #expect(!drawn[0].isEmpty && drawn[0].contains { $0 > 40 }, "nothing drawn for \(text.string)")
            #expect(differing == 0, "\(differing) bytes differ for \(text.string)")
            if differing > 0 {
                for (image, name) in zip(images, ["text-view", "drawn"]) {
                    if let png = image.pngData() { Attachment.record(png, named: "\(index)-\(name).png") }
                }
            }
        }
    }

    @Test("a hold on a drawn text hands it to a text view: the same text, the word under the finger selected, the focus taken, the drawing gone")
    func aHoldHandsTheTextToATextView() throws {
        let selection = TextSelection.shared
        selection.clear()
        let (window, root) = try window()
        defer { window.isHidden = true }
        let text = cell("`Sidebar1.tsx` and the words after it")
        let box = box(text, drawn: true)
        root.addSubview(box)
        window.layoutIfNeeded()
        #expect(box.textView == nil)
        #expect(box.drawing?.shown?.string == text.string)

        let textView = box.takeOver()
        defer {
            _ = textView.resignFirstResponder()
            selection.clear()
        }
        #expect(box.drawing == nil)
        #expect(box.gestureRecognizers?.isEmpty ?? true)
        #expect(textView.attributedText.string == text.string)
        // Over "Sidebar1", the code's first word, halfway down its line.
        textView.selectWord(at: CGPoint(x: 20, y: TextMeasure.firstBaseline(of: text, width: box.bounds.width) - 5))
        #expect(textView.isFirstResponder)
        let selected = (textView.attributedText.string as NSString).substring(with: textView.selectedRange)
        #expect(selected.contains("Sidebar1"), "selected \"\(selected)\"")
        #expect(selection.active === textView)
        // A box that took over hands over nothing more: the same text view.
        #expect(box.takeOver() === textView)
    }

    @Test("a hold on a symbol or a dash (no word there) selects that character, as a text view's own hold does; a hold over nothing to select takes no focus and holds nothing")
    func aHoldOnASymbolSelectsIt() throws {
        let selection = TextSelection.shared
        selection.clear()
        let (window, root) = try window()
        defer { window.isHidden = true }
        for symbol in ["—", "✓", "→", "👍🏽"] {
            let box = box(cell(symbol), drawn: true)
            root.addSubview(box)
            window.layoutIfNeeded()
            let textView = box.takeOver()
            textView.selectWord(at: CGPoint(x: box.bounds.width / 2, y: box.bounds.height / 2))
            let selected = (textView.attributedText.string as NSString).substring(with: textView.selectedRange)
            #expect(selected == symbol, "holding \(symbol) selected \"\(selected)\"")
            #expect(textView.isFirstResponder && selection.active === textView, "holding \(symbol) holds nothing")
            _ = textView.resignFirstResponder()
            selection.clear()
            box.removeFromSuperview()
        }

        // Only spaces: nothing under the finger to select.
        let box = SelectableTextBox(delegate: nil, drawnUntilHeld: true)
        box.frame = CGRect(x: 10, y: 20, width: 60, height: 20)
        box.show(StyledText.plain("   ", font: look.bodyFont(traits), color: .white, lineSpacing: 0), wraps: true,
                 tint: .systemPink)
        root.addSubview(box)
        window.layoutIfNeeded()
        let textView = box.takeOver()
        textView.selectWord(at: CGPoint(x: 8, y: 10))
        #expect(!textView.isFirstResponder, "a hold over spaces took the focus (the keyboard would go)")
        #expect(selection.active == nil, "a hold over spaces holds the list with nothing selected")
        _ = textView.resignFirstResponder()
        selection.clear()
    }

    @Test("a hold on a drawn cell begins its selection before the field that has the keyboard lets it go: the list already holds still as the keyboard goes and it grows")
    func aHoldBeginsTheSelectionBeforeTheKeyboardGoes() throws {
        let selection = TextSelection.shared
        selection.clear()
        let (window, root) = try window()
        defer { window.isHidden = true }
        let field = ResignWatch(frame: CGRect(x: 10, y: 150, width: 200, height: 30))
        root.addSubview(field)
        #expect(field.becomeFirstResponder())
        let box = box(cell("SidebarList.tsx"), drawn: true)
        root.addSubview(box)
        window.layoutIfNeeded()
        let textView = box.takeOver(keepingGestures: true)
        textView.selectWord(at: CGPoint(x: 10, y: box.bounds.height / 2))
        defer {
            _ = textView.resignFirstResponder()
            selection.clear()
        }
        #expect(textView.isFirstResponder && !field.isFirstResponder)
        #expect(field.selectionWhenLettingGo === textView, "the field let the keyboard go before the selection began")
    }

    @Test("a tap on a drawn text's link finds the link; anywhere else, nothing")
    func aTapFindsTheLink() throws {
        let (window, root) = try window()
        defer { window.isHidden = true }
        let text = cell("see [docs](https://example.org/docs) here")
        let box = box(text, drawn: true)
        root.addSubview(box)
        window.layoutIfNeeded()
        let drawing = try #require(box.drawing)
        let font = look.bodyFont(traits)
        let before = NSAttributedString(string: "see ", attributes: [.font: font]).size().width
        let middle = TextMeasure.firstBaseline(of: text, width: box.bounds.width) - 5
        #expect(drawing.link(at: CGPoint(x: before + 8, y: middle)) == URL(string: "https://example.org/docs"))
        #expect(drawing.link(at: CGPoint(x: 4, y: middle)) == nil)
        #expect(drawing.link(at: CGPoint(x: box.bounds.width + 20, y: middle)) == nil)
        #expect(drawing.link(at: CGPoint(x: before + 8, y: box.bounds.height + 20)) == nil)
    }

    @Test("a drawn text shown another text lays out and draws the new one, never the old: other words, or the same words in another colour (a theme changed), drawn as a fresh drawing of them is")
    func aNewTextReplacesTheOld() async throws {
        LiveLook.shared.wear(.aurora)
        let (window, root) = try window()
        defer { window.isHidden = true }
        let first = cell("The first cell's words")
        let second = cell("Another cell, other words")
        let box = box(first, drawn: true)
        root.addSubview(box)
        window.layoutIfNeeded()
        let drawing = try #require(box.drawing)
        #expect(drawing.shown?.string == first.string)
        box.show(second, wraps: true, tint: .systemPink)
        window.layoutIfNeeded()
        #expect(drawing.shown?.string == second.string)
        // And a text view that takes over shows the new text too.
        #expect(box.takeOver().attributedText.string == second.string)
        box.removeFromSuperview()

        // The same words in another colour: laid out the same, in a box of the same size, so only a new drawing
        // shows the new colour.
        let words = "Words whose colour changes"
        let before = cell(words, color: .white)
        let after = cell(words, color: .systemPink)
        let reused = self.box(before, drawn: true)
        root.addSubview(reused)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let old = pixels(render(window))
        reused.show(after, wraps: true, tint: .systemPink)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let shown = pixels(render(window))
        reused.removeFromSuperview()
        let fresh = self.box(after, drawn: true)
        root.addSubview(fresh)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let expected = pixels(render(window))
        fresh.removeFromSuperview()
        #expect(zip(old, expected).contains { $0 != $1 }, "the two colours draw the same")
        let stale = zip(shown, expected).filter { $0 != $1 }.count
        #expect(stale == 0, "\(stale) bytes still show the old colour")
    }
}

/// A field that notes, as it lets the focus go, which text was selected then.
private final class ResignWatch: UITextField {
    private(set) weak var selectionWhenLettingGo: SelectableTextView?

    override func resignFirstResponder() -> Bool {
        selectionWhenLettingGo = TextSelection.shared.active
        return super.resignFirstResponder()
    }
}
