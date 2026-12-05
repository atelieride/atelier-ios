import AtelierCore
import SwiftUI
import Testing
import UIKit
@testable import Atelier

/// The text view a selectable text is drawn in.
@MainActor
@Suite("Selectable text view")
struct SelectableTextTests {
    @Test("it never takes the status bar's tap to scroll to the top: the list around it does")
    func neverScrollsToTheTop() {
        #expect(SelectableTextView().scrollsToTop == false)
    }

    @Test("only single taps keep it from taking the focus: a hold, a double tap, an unknown gesture or none take it")
    func onlyASingleTapLeavesTheFocus() {
        let tap = UITapGestureRecognizer()
        let doubleTap = UITapGestureRecognizer()
        doubleTap.numberOfTapsRequired = 2
        let hold = UILongPressGestureRecognizer()
        let other = UIPanGestureRecognizer()
        #expect(SelectableTextView.takesFocus(gesturesUnderWay: [tap]) == false)
        #expect(SelectableTextView.takesFocus(gesturesUnderWay: [tap, UITapGestureRecognizer()]) == false)
        #expect(SelectableTextView.takesFocus(gesturesUnderWay: []))
        #expect(SelectableTextView.takesFocus(gesturesUnderWay: [hold]))
        #expect(SelectableTextView.takesFocus(gesturesUnderWay: [doubleTap]))
        #expect(SelectableTextView.takesFocus(gesturesUnderWay: [other]))
        #expect(SelectableTextView.takesFocus(gesturesUnderWay: [tap, hold]))
        #expect(SelectableTextView.takesFocus(gesturesUnderWay: [UIGestureRecognizer()]))
    }

    /// The titles of `menu`'s items, groups opened.
    private func titles(_ menu: UIMenu) -> [[String]] {
        menu.children.map { element in
            (element as? UIMenu)?.children.map(\.title) ?? [element.title]
        }
    }

    @Test("Copy Message comes right after Copy, in the system's edit group; without that group, last; never without a message")
    func copyMessageFollowsCopy() {
        let copy = UICommand(title: "Copy", action: #selector(UIResponderStandardEditActions.copy(_:)))
        let selectAll = UICommand(title: "Select All", action: #selector(UIResponderStandardEditActions.selectAll(_:)))
        let edit = UIMenu(title: "", identifier: .standardEdit, options: .displayInline, children: [copy, selectAll])
        let lookUp = UIMenu(title: "", identifier: UIMenu.Identifier("look-up"), options: .displayInline,
                            children: [UIAction(title: "Look Up") { _ in }])
        typealias Host = SelectableTextHost.Coordinator
        #expect(titles(Host.editMenu([edit, lookUp], message: "# Reply")) == [
            ["Copy", "Copy Message", "Select All"], ["Look Up"],
        ])
        #expect(titles(Host.editMenu([lookUp], message: "# Reply")) == [["Look Up"], ["Copy Message"]])
        #expect(titles(Host.editMenu([edit, lookUp], message: nil)) == [["Copy", "Select All"], ["Look Up"]])
    }

    /// A text view showing `text`, laid out.
    private func view(_ text: String) -> SelectableTextView {
        let view = SelectableTextView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 100)
        view.show(StyledText.plain(text, font: .systemFont(ofSize: 15), color: .white, lineSpacing: 0))
        return view
    }

    @Test("the selection is one view's at a time: it begins with words selected, moves to the next view, ends when emptied or resigned, and clears")
    func oneSelectionAtATime() {
        let selection = TextSelection.shared
        var changes: [Bool] = []
        selection.onChange = { changes.append($0) }
        defer { selection.onChange = nil }
        let first = view("first words")
        let second = view("second words")

        first.selectedRange = NSRange(location: 0, length: 5)
        first.selectionDidChange()
        #expect(selection.active === first)
        second.selectedRange = NSRange(location: 0, length: 6)
        second.selectionDidChange()
        #expect(selection.active === second)
        // The first view emptied after the second took over: the second's selection stays up.
        first.selectedRange = NSRange(location: 0, length: 0)
        first.selectionDidChange()
        #expect(selection.active === second)
        #expect(changes == [true])

        _ = second.resignFirstResponder()
        #expect(selection.active == nil)
        #expect(changes == [true, false])

        first.selectedRange = NSRange(location: 0, length: 5)
        first.selectionDidChange()
        selection.clear()
        #expect(first.selectedRange.length == 0)
        #expect(selection.active == nil)
        #expect(changes == [true, false, true, false])
    }

    /// The red, green and blue at `point` of `image`, 0–255.
    private func color(at point: CGPoint, in image: UIImage) -> [Int] {
        let cg = image.cgImage!
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let x = (point.x * image.scale).rounded(.down), y = (point.y * image.scale).rounded(.down)
        // The image drawn so that its pixel (x, y), counted from the top, lands on the one pixel of the context.
        context.draw(cg, in: CGRect(x: -x, y: y - CGFloat(cg.height) + 1, width: CGFloat(cg.width),
                                    height: CGFloat(cg.height)))
        return pixel.prefix(3).map(Int.init)
    }

    @Test("inline code's boxes are drawn at the back of the text view, beneath the view UIKit draws the selection's highlight in, never with the text above it")
    func codeBoxesLieBeneathTheSelection() async throws {
        LiveLook.shared.wear(.aurora)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 340, height: 100)
        let root = UIViewController()
        root.view.backgroundColor = .black
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        let view = SelectableTextView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 60)
        root.view.addSubview(view)
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        let text = StyledText.prose(Markdown.blocks("`npm test` words"), look: .conversation, quoted: false,
                                    traits: traits)
        view.show(text)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        #expect(view.subviews.first is MarkedUnderlay)

        func render() -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
        }
        // In the box's padding, before its first letter, halfway down the line.
        let inBox = CGPoint(x: 1, y: TextMeasure.firstBaseline(of: text, width: 320) - 4)
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        UIColor(Aurora.bg3).getRed(&r, green: &g, blue: &b, alpha: &a)
        let boxColor = [r, g, b].map { Int(($0 * 255).rounded()) }
        let drawn = color(at: inBox, in: render())
        #expect(zip(drawn, boxColor).allSatisfy { abs($0 - $1) <= 3 }, "no box: \(drawn), the box is \(boxColor)")

        view.subviews.first?.isHidden = true
        let withoutTheBack = color(at: inBox, in: render())
        #expect(withoutTheBack.allSatisfy { $0 <= 3 }, "the text draws its own box: \(withoutTheBack)")
    }

    @Test("a text that hugs reports its widest line, rounded up to the pixel, never the width offered")
    func huggingWidthIsTheWidestLine() {
        let text = StyledText.typed("Shorter.", font: .systemFont(ofSize: 15), color: .white, lineSpacing: 3,
                                    markerColor: nil, scale: 3)
        let measured = TextMeasure.measure(text, width: 300, scale: 3)
        let line = (text.size().width * 3).rounded(.up) / 3
        #expect(abs(measured.lineWidth - line) <= 1.0 / 3 + 0.001)
        #expect(measured.lineWidth < 300)
        #expect(measured.lineWidth == (measured.lineWidth * 3).rounded() / 3)
    }

    @Test("a line that holds only inline code's padding gets a box as tall as the font that draws the padding")
    func paddingAloneGetsItsFontsBox() throws {
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityLarge)
        let look = MarkdownLook.conversation
        // Wider than a table's 240 pt at this size: it wraps after its leading padding.
        let cell = StyledText.inline("`SidebarList.tsx`", look: look, font: look.bodyFont(traits), color: .white,
                                     traits: traits)
        let marks = MarkedLayout()
        let storage = NSTextContentStorage()
        let manager = NSTextLayoutManager()
        manager.delegate = marks
        storage.addTextLayoutManager(manager)
        let container = NSTextContainer(size: CGSize(width: 240, height: 0))
        container.lineFragmentPadding = 0
        manager.textContainer = container
        storage.attributedString = cell
        var boxes: [CGRect] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) {
            boxes += ($0 as? MarkedLayoutFragment)?.codeBoxes(scale: 3) ?? []
            return true
        }
        try #require(boxes.count == 2)
        let code = look.inlineCodeFont(traits)
        let padding = try #require(MarkedLayoutFragment.fonts(drawing: "\u{2009}", in: code).first)
        #expect(padding.fontName != code.fontName)
        #expect(abs(boxes[0].height - (padding.ascender - padding.descender + 2)) < 0.01)
        #expect(abs(boxes[1].height - (code.ascender - code.descender + 2)) < 0.01)
        #expect(MarkedLayoutFragment.fonts(drawing: "x", in: code) == [code])
    }

    @Test("a centred or right-aligned text is as wide as its widest line, with a width offered or none")
    func alignedWidthIsTheWidestLine() {
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        let font = MarkdownLook.conversation.bodyFont(traits)
        let words = "Short words"
        let natural = StyledText.inline(words, look: .conversation, font: font, color: .white, traits: traits)
        let widest = TextMeasure.measure(natural, width: 240, scale: 3).lineWidth
        for alignment in [NSTextAlignment.center, .right] {
            let aligned = StyledText.inline(words, look: .conversation, font: font, color: .white, traits: traits,
                                            alignment: alignment)
            #expect(TextMeasure.measure(aligned, width: 240, scale: 3).lineWidth == widest)
            #expect(TextMeasure.measure(aligned, width: nil, scale: 3).lineWidth == widest)
        }
        #expect(widest < 120)

        // Wrapped, its widest line ending with a space: laid out again as wide as that line, it measures the same
        // (its lines don't move over by that space).
        let long = "a centred cell that is long enough to wrap onto a second line"
        let wrapped = TextMeasure.measure(StyledText.inline(long, look: .conversation, font: font, color: .white,
                                                            traits: traits), width: 240, scale: 3).lineWidth
        for alignment in [NSTextAlignment.center, .right] {
            let aligned = StyledText.inline(long, look: .conversation, font: font, color: .white, traits: traits,
                                            alignment: alignment)
            let offered = TextMeasure.measure(aligned, width: 240, scale: 3).lineWidth
            #expect(offered == wrapped)
            #expect(TextMeasure.measure(aligned, width: offered, scale: 3).lineWidth == offered)
        }
    }

    @Test("a centred or right-aligned cell of right-to-left or mixed text is as wide as the SwiftUI text it replaces, with a width offered or none")
    func alignedRightToLeftWidthIsTheTextsWidth() {
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        let look = MarkdownLook.conversation
        for words in ["שלום עולם", "مرحبا 123", "abc שלום"] {
            // The SwiftUI text the cell was drawn with: as wide as its one line.
            let text = MarkdownCache.text(words, look: look).text.font(look.body).fixedSize()
                .environment(\.dynamicTypeSize, .large)
            let swiftUI = UIHostingController(rootView: text).sizeThatFits(in: CGSize(width: 1000, height: 1000)).width
            #expect(swiftUI > 20)
            for alignment in [NSTextAlignment.center, .right] {
                let cell = StyledText.inline(words, look: look, font: look.bodyFont(traits), color: .white,
                                             traits: traits, alignment: alignment)
                for width: CGFloat? in [nil, 240] {
                    let measured = TextMeasure.measure(cell, width: width, scale: 3).lineWidth
                    #expect(abs(measured - swiftUI) < 0.01,
                            "\(words), alignment \(alignment.rawValue), width \(String(describing: width)): \(measured)")
                }
            }
        }
    }

    /// The first paragraph of `text`, drawn at 3x as a selectable text draws it, 300 by 40 pt: its pixels' alpha, row
    /// by row from the top.
    private func drawnAlpha(_ text: NSAttributedString) throws -> [[UInt8]] {
        let marks = MarkedLayout()
        let storage = NSTextContentStorage()
        let manager = NSTextLayoutManager()
        manager.delegate = marks
        storage.addTextLayoutManager(manager)
        let container = NSTextContainer(size: CGSize(width: 300, height: 0))
        container.lineFragmentPadding = 0
        manager.textContainer = container
        storage.attributedString = text
        var first: NSTextLayoutFragment?
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) {
            first = $0
            return false
        }
        let fragment = try #require(first as? MarkedLayoutFragment)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 40), format: format).image { context in
            fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context.cgContext)
        }
        let cg = try #require(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let bitmap = try #require(CGContext(data: &pixels, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                            bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        // Rows from the top: the bitmap's memory starts at its top row.
        return (0..<cg.height).map { y in (0..<cg.width).map { pixels[(y * cg.width + $0) * 4 + 3] } }
    }

    /// The first row of pixels with ink in the first paragraph of `text`, drawn at 3x.
    private func inkTop(_ text: NSAttributedString) throws -> Int {
        try #require(drawnAlpha(text).firstIndex { $0.contains { $0 > 128 } })
    }

    @Test("a diff's lines are rows of their own, 19 pt tall, washed when added or removed, their text drawn centred in them")
    func diffLinesAreCentredRows() throws {
        let traits = StyledText.traits(.large, scale: 3)
        let font = AuroraFont.monoFont(11.5, traits: traits)
        let lines = [DiffLine(kind: .hunk, text: "@@ -1 +1 @@"), DiffLine(kind: .removed, text: "old"),
                     DiffLine(kind: .added, text: "new"), DiffLine(kind: .context, text: "same")]
        let text = StyledText.diff(lines, font: font, indent: 10, lineHeight: 19, roundEnds: false, scale: 3)
        #expect(text.string == "@@ -1 +1 @@\n- old\n+ new\n  same")
        #expect(abs(TextMeasure.measure(text, width: nil, scale: 3).size.height - 4 * 19) < 0.001)
        let string = text.string as NSString
        let washed = ["@@", "- old", "+ new", "  same"].map {
            text.attribute(.atelierLineWash, at: string.range(of: $0).location, effectiveRange: nil) != nil
        }
        #expect(washed == [false, true, true, false])
        // TextKit puts a 19 pt line's room above its text; the text is drawn higher, half the room above it.
        let raise = try #require(text.attribute(.atelierTextRaise, at: 0, effectiveRange: nil) as? CGFloat)
        #expect(raise > 1)
        let bottomed = NSMutableAttributedString(attributedString: text)
        bottomed.removeAttribute(.atelierTextRaise, range: NSRange(location: 0, length: bottomed.length))
        let moved = try inkTop(bottomed) - inkTop(text)
        #expect(abs(CGFloat(moved) - raise * 3) <= 1, "drawn \(moved) px higher for a raise of \(raise) pt")
    }

    @Test("a diff line stays one row: a line break inside it (CR LF, separators, a vertical tab, a form feed) is dropped")
    func aDiffLineStaysOneRow() {
        let traits = StyledText.traits(.large, scale: 3)
        let font = AuroraFont.monoFont(11.5, traits: traits)
        let lines = [DiffLine(kind: .added, text: "a\r\nb\u{2028}c\u{2029}d\u{85}e\u{0B}f\u{0C}g\rh"),
                     DiffLine(kind: .context, text: "next")]
        let text = StyledText.diff(lines, font: font, indent: 10, lineHeight: 19, roundEnds: false, scale: 3)
        #expect(text.string == "+ abcdefgh\n  next")
        #expect(abs(TextMeasure.measure(text, width: nil, scale: 3).size.height - 2 * 19) < 0.001)
    }

    @Test("a diff's washes have round ends when asked: a capsule across the row, its corners left unpainted")
    func roundEndedWashes() throws {
        let traits = StyledText.traits(.large, scale: 3)
        let font = AuroraFont.monoFont(11.5, traits: traits)
        let lines = [DiffLine(kind: .added, text: "new")]
        for round in [false, true] {
            let text = StyledText.diff(lines, font: font, indent: 10, lineHeight: 19, roundEnds: round, scale: 3)
            #expect((text.attribute(.atelierLineWashRound, at: 0, effectiveRange: nil) != nil) == round)
            let alpha = try drawnAlpha(text)
            // The row's top left corner, and the middle of its left end.
            #expect((alpha[0][0] == 0) == round, "round \(round): corner alpha \(alpha[0][0])")
            #expect(alpha[28][0] > 0)
        }
    }
}
