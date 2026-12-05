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
}
