import AtelierCore
import Testing
import UIKit
@testable import Atelier

/// What Copy puts on the pasteboard: the selected words as plain text, as they read, without the characters that
/// only shape the drawing (inline code's padding, line separators, the images of task boxes). Only the stand-in
/// pasteboard (`Pasteboard.fake`): a test never touches the real one, which a simulator can share with the Mac.
@MainActor
@Suite("Pasteboard", .serialized)
struct PasteboardTests {
    private let traits = UITraitCollection(preferredContentSizeCategory: .large)

    private func prose(_ markdown: String, look: MarkdownLook = .conversation) -> NSAttributedString {
        StyledText.prose(Markdown.blocks(markdown), look: look, quoted: false, traits: traits)
    }

    /// All of `text`, as Copy puts it.
    private func copied(_ text: NSAttributedString) -> String {
        Pasteboard.plainText(of: text, in: NSRange(location: 0, length: text.length))
    }

    @Test("Copy on selected inline code puts its words, without the thin spaces of its box")
    func copyWithoutThinSpaces() {
        Pasteboard.fake = true
        defer { Pasteboard.fake = false }
        let view = SelectableTextView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 100)
        view.show(prose("`x`"))
        #expect(view.attributedText.string == "\u{2009}x\u{2009}")
        view.selectedRange = NSRange(location: 0, length: view.attributedText.length)
        view.copy(nil)
        #expect(Pasteboard.copied == "x")
    }

    @Test("a copy that would put nothing (a prompt's photo alone) leaves the pasteboard as it was")
    func anEmptyCopyLeavesThePasteboard() {
        Pasteboard.fake = true
        defer { Pasteboard.fake = false }
        Pasteboard.copy("what was copied before")
        let view = SelectableTextView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 100)
        view.show(StyledText.typed("Compare [Image #1] with it", font: .systemFont(ofSize: 15), color: .white,
                                   lineSpacing: 3, markerColor: .red, scale: 3))
        view.selectedRange = (view.attributedText.string as NSString).range(of: "\u{FFFC}")
        #expect(view.selectedRange.length == 1)
        view.copy(nil)
        #expect(Pasteboard.copied == "what was copied before")
        Pasteboard.copy("")
        #expect(Pasteboard.copied == "what was copied before")
    }

    @Test("a selection that ends inside inline code copies the code's words it covers, never its padding")
    func partOfInlineCode() {
        let text = prose("Run `npm test` now")
        let start = (text.string as NSString).range(of: "Run").location
        let end = (text.string as NSString).range(of: "test").location
        #expect(Pasteboard.plainText(of: text, in: NSRange(location: start, length: end - start)) == "Run npm ")
    }

    @Test("a line break inside a paragraph copies as a new line")
    func lineSeparatorsCopyAsNewlines() {
        let text = prose("first line\nsecond line")
        #expect(text.string == "first line\u{2028}second line")
        #expect(copied(text) == "first line\nsecond line")
    }

    @Test("a task's box copies as Markdown writes it, never as an image's placeholder")
    func taskBoxesCopyAsBrackets() {
        let text = prose("- [x] a done task\n- [ ] an open task")
        #expect(text.string.contains("\u{FFFC}"))
        #expect(copied(text) == "[x]\ta done task\n[ ]\tan open task")
    }

    @Test("a rule copies as it is written")
    func rulesCopyAsDashes() {
        #expect(copied(prose("above\n\n---\n\nbelow")) == "above\n---\nbelow")
    }

    @Test("text without marks copies as it is, thin spaces typed in it kept")
    func plainTextCopiesAsItIs() {
        let typed = StyledText.plain("a\u{2009}b and\ttab", font: .systemFont(ofSize: 15), color: .white, lineSpacing: 0)
        #expect(copied(typed) == "a\u{2009}b and\ttab")
    }
}
