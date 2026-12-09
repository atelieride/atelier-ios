import notify
import XCTest

/// The conversation's text: how every kind of text in it looks (the shots are the baseline that a change to how the
/// text is drawn is compared with), and how it is selected and copied. The fake host adds a rich reply to
/// s-refactor (`-FakeHostRichReply YES`): every Markdown construct the conversation draws, in one entry. Copies go
/// to the app's stand-in pasteboard (`-FakePasteboard YES`), read through the probe `pasteboard-probe`: a test never
/// touches the real one, which a simulator can share with the Mac.
@MainActor
final class SelectionUITests: AtelierUITestCase {
    private var conversationList: XCUIElement { app.collectionViews["conversation-list"] }

    /// The two text sizes the shots are taken at: the smallest, and the first accessibility one.
    private static let sizes = ["UICTContentSizeCategoryXS", "UICTContentSizeCategoryAccessibilityL"]

    /// s-refactor's conversation with the rich reply (entry 5, after the overview, entry 4), in `style` (nil: the
    /// default, Conversation) and at text size `size` (nil: the default); `more` adds launch arguments.
    func openRichConversation(style: String?, size: String?, more: [String] = []) {
        var extra = ["-FakeHostRichReply", "YES", "-SteadyCaret", "YES", "-FakePasteboard", "YES"] + more
        if let style { extra += ["-ClaudeSessionStyle", style] }
        if let size { extra += ["-UIPreferredContentSizeCategoryName", size] }
        openSessions(extra: extra)
        scrollTo("session-s-refactor").tap()
        waitFor(conversationList, timeout: 10)
        waitFor(element("entry-160"), timeout: 10)
        settle(element("entry-160"))
    }

    // MARK: Moving the conversation

    /// Where the reader sees the conversation: the list below the navigation bar it runs under, above the composer.
    private var viewport: CGRect {
        let list = conversationList.frame
        let bar = app.navigationBars.firstMatch
        let top = bar.exists ? max(list.minY, bar.frame.maxY) : list.minY
        return CGRect(x: list.minX, y: top, width: list.width, height: max(0, list.maxY - top))
    }

    /// Waits for `target` to stand still (the list gliding, a row sizing itself).
    private func settle(_ target: XCUIElement) {
        var last = target.exists ? target.frame : .zero
        for _ in 0..<30 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let now = target.exists ? target.frame : .zero
            if now == last { return }
            last = now
        }
    }

    /// Drags the conversation by `fraction` of its height and holds before letting go, so it doesn't glide on.
    /// `older`: toward older entries (the content goes down).
    private func drag(older: Bool, fraction: CGFloat = 0.4) {
        let from: CGFloat = older ? 0.45 : 0.85
        let to: CGFloat = older ? 0.45 + fraction : 0.85 - fraction
        conversationList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
            .press(forDuration: 0.05, thenDragTo: conversationList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    /// Taps the status bar until the oldest entry is loaded (each tap goes to the top of what is loaded, and the next
    /// older page comes in): the list then stands at the start of the conversation.
    private func goToTheStart() {
        for _ in 0..<12 where !element("entry-1").exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0)).withOffset(CGVector(dx: 0, dy: 25)).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(2))
        }
        waitFor(element("entry-1"), timeout: 10)
        settle(element("entry-1"))
    }

    /// Moves the conversation until `id`'s top (or its end) is on screen, inside the viewport's upper (or lower)
    /// part (`absentIsOlder`: where it is when it isn't laid out yet), then waits for it to stand still.
    private func bring(_ id: String, end: Bool = false, absentIsOlder: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(id)
        let area = viewport
        var previous = CGRect.null
        for _ in 0..<60 {
            settle(target)
            if target.exists, !target.frame.isEmpty {
                let frame = target.frame
                let edge = end ? frame.maxY : frame.minY
                // Where the edge should stand; or anywhere on screen once the list can move it no further (the
                // newest rows can't be scrolled up to the top).
                let wanted = end ? area.midY...(area.maxY - 8) : area.minY...(area.minY + area.height * 0.5)
                if wanted.contains(edge) { return }
                if frame == previous, area.minY...(area.maxY - 8) ~= edge { return }
                previous = frame
                let toward = end ? area.midY : area.minY
                drag(older: edge < toward, fraction: 0.25)
            } else {
                // Not laid out yet: it is toward the oldest entries from the newest, and the other way from the start.
                drag(older: absentIsOlder)
            }
        }
        XCTFail("\(id) never came into view: \(target.exists ? "\(target.frame)" : "absent") in \(area)", file: file, line: line)
    }

    // MARK: The shots

    /// The conversation's text in both styles and at two sizes: the rich reply's top and end, the overview and an
    /// unfolded diff. Shots `look-<style>-<size>-<part>`.
    func testTheConversationsTextLooks() {
        for (style, styleName) in [(nil, "conversation"), ("terminal", "terminal")] as [(String?, String)] {
            for size in Self.sizes {
                let sizeName = size.replacingOccurrences(of: "UICTContentSizeCategory", with: "")
                let name = "look-\(styleName)-\(sizeName)"
                openRichConversation(style: style, size: size)
                // The diff first: it is near the newest entry.
                bring("entry-154", absentIsOlder: true)
                element("entry-154").tap()
                waitFor(element("entry-154-detail"))
                settle(element("entry-154-detail"))
                shot("\(name)-diff")
                goToTheStart()
                bring("entry-4")
                shot("\(name)-overview")
                bring("entry-5")
                waitFor(rich)
                XCTAssertTrue(rich.label.hasPrefix("Claude: Selection sample"), rich.label)
                shot("\(name)-rich")
                bring("entry-5", end: true)
                shot("\(name)-rich-end")
                app.terminate()
            }
        }
    }

    // MARK: Accessibility

    /// In a reply that keeps its parts apart for VoiceOver (the rich reply has a code block), its prose reads as the
    /// SwiftUI texts did, in both styles: a paragraph, a heading, a list item each on its own, its link a link, and
    /// a task's box saying whether the task is done.
    func testTheProseKeepsItsLinksAndTaskStatesForVoiceOver() {
        for style in [nil, "terminal"] as [String?] {
            openRichConversation(style: style, size: nil)
            goToTheStart()
            bring("entry-5")
            waitFor(rich)
            let link = rich.links["link"]
            waitFor(link)
            XCTAssertTrue(rich.staticTexts["Selection sample"].exists, "the heading isn't a text of its own")
            XCTAssertTrue(rich.staticTexts["a done task"].exists, "a task isn't a text of its own")
            XCTAssertTrue(rich.images["Checked"].exists, "the done task doesn't say it is done")
            XCTAssertTrue(rich.images["Unchecked"].exists, "the open task doesn't say it is open")
            app.terminate()
        }
    }

    // MARK: Selecting and copying

    /// What the stand-in pasteboard holds: the probe's label, empty before the first copy.
    private var copied: String { element("pasteboard-probe").label }

    /// An item of the edit menu, as UIKit draws it (a menu item, or a button in the newer bar). Copy, Copy Message
    /// and Select All are on its first page.
    private func menuItem(_ name: String) -> XCUIElement {
        let item = app.menuItems[name]
        return item.exists ? item : app.buttons[name]
    }

    /// The rich reply on screen, in `style`, copies going to the stand-in pasteboard: its probe is there before
    /// anything is copied, so a copy never reaches the real pasteboard.
    private func openTheRichReply(style: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        openRichConversation(style: style, size: nil)
        waitFor(element("pasteboard-probe"), file: file, line: line)
        goToTheStart()
        bring("entry-5", file: file, line: line)
        waitFor(rich, file: file, line: line)
    }

    /// The rich reply's paragraph, "A paragraph with **bold**, …", as accessibility reads it.
    private var paragraph: XCUIElement {
        rich.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "A paragraph with")).firstMatch
    }

    /// The word "paragraph", the second of the paragraph's first line (in both styles: 14 to 84 pt from its start).
    private var wordParagraph: XCUICoordinate {
        paragraph.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 48, dy: 8))
    }

    /// Holds the word "paragraph" as a person does to select it, until the edit menu shows.
    private func holdTheWordParagraph(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(paragraph, file: file, line: line)
        wordParagraph.press(forDuration: 0.8)
        waitUntil({ self.menuItem("Copy").exists }, "holding a word shows no edit menu", file: file, line: line)
    }

    /// Holding a word selects it, as in Notes: the edit menu offers Copy, and right after it Copy Message for the whole
    /// reply.
    func testHoldingAWordSelectsIt() {
        openTheRichReply()
        holdTheWordParagraph()
        shot("selection-word-held")
        let copy = menuItem("Copy"), copyMessage = menuItem("Copy Message")
        XCTAssertTrue(copyMessage.exists, "the edit menu's first page offers no Copy Message")
        XCTAssertLessThan(copy.frame.midX, copyMessage.frame.midX, "Copy Message isn't after Copy")
    }

    /// Copy puts exactly the word held.
    func testCopyPutsTheSelectedWord() {
        openTheRichReply()
        holdTheWordParagraph()
        menuItem("Copy").tap()
        waitUntil({ self.copied == "paragraph" }, "Copy put \"\(copied)\"")
    }

    /// Select All takes the whole run of prose the word is in, from the first heading to the heading before the code
    /// block, across its paragraphs and lists; the code block is a text of its own.
    func testSelectAllCrossesParagraphs() {
        openTheRichReply()
        holdTheWordParagraph()
        menuItem("Select All").tap()
        waitUntil({ self.menuItem("Copy").exists }, "no edit menu over the whole text")
        shot("selection-all")
        menuItem("Copy").tap()
        waitUntil({ self.copied.hasPrefix("Selection sample") }, "Select All, Copy put \"\(copied)\"")
        let text = copied
        XCTAssertTrue(text.contains("A paragraph with bold"), text)
        XCTAssertTrue(text.contains("an open task"), text)
        XCTAssertFalse(text.contains("selectedRange"), "the selection ran into the code block: \(text)")
    }

    /// Copy Message copies the whole reply as Claude wrote it, in Markdown, in both styles.
    func testCopyMessageCopiesTheMarkdown() {
        for style in Self.styles {
            openTheRichReply(style: style)
            holdTheWordParagraph()
            menuItem("Copy Message").tap()
            waitUntil({ self.copied.hasPrefix("# Selection sample") }, "Copy Message put \"\(copied)\"")
            XCTAssertTrue(copied.contains("`inline code`"), copied)
            app.terminate()
        }
    }

    /// Holding a word, then dragging the selection's end handle down onto the next paragraph, takes the words between
    /// them, in both styles: the handles move over a reply's prose as over one text.
    func testTheEndHandleDragsIntoTheNextParagraph() {
        for style in Self.styles {
            openTheRichReply(style: style)
            holdTheWordParagraph()
            // The end handle, at the end of "paragraph" (84 pt from the paragraph's start; 82.5 in the Terminal
            // style), dragged down past the heading after the paragraph ("Lists") onto the list's second item, 25 pt
            // into it: UIKit keeps the handle's end a line or two above the finger, on the heading or the first item.
            let item = rich.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Second step")).firstMatch
            waitFor(item)
            let handle = paragraph.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 83, dy: 8))
            let onto = item.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
                .withOffset(CGVector(dx: 25, dy: 0))
            handle.press(forDuration: 0.3, thenDragTo: onto, withVelocity: .slow, thenHoldForDuration: 0.3)
            waitUntil({ self.menuItem("Copy").exists }, "no edit menu after the handle's drag")
            shot("selection-next-paragraph-\(style ?? "conversation")")
            menuItem("Copy").tap()
            waitUntil({ self.copied.hasPrefix("paragraph with bold") && self.copied.contains("width.\nL") },
                      "the selection didn't reach the next paragraph: Copy put \"\(copied)\"")
            app.terminate()
        }
    }

    /// A prompt's words select too, in both styles, and Copy Message copies the prompt as it was typed.
    func testAPromptIsSelectable() {
        for style in Self.styles {
            openRichConversation(style: style, size: nil)
            waitFor(element("pasteboard-probe"))
            bring("entry-149", absentIsOlder: true)
            let prompt = element("entry-149")
            XCTAssertEqual(prompt.label, "You: Explain the focus handling before you go on.")
            // On its first line: the bubble stands against the trailing edge of the row, as wide as its words; the
            // Terminal style's line runs across the row after its ">".
            prompt.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0)).withOffset(CGVector(dx: 0, dy: 18))
                .press(forDuration: 0.8)
            waitUntil({ self.menuItem("Copy Message").exists }, "holding a prompt's word shows no Copy Message")
            menuItem("Copy Message").tap()
            waitUntil({ self.copied == "Explain the focus handling before you go on." },
                      "Copy Message put \"\(copied)\"")
            app.terminate()
        }
    }

    /// A tap on a reply's text selects nothing and shows no menu, and the composer keeps the keyboard, in both styles.
    func testATapOnTextSelectsNothing() {
        for style in Self.styles {
            openRichConversation(style: style, size: nil)
            // s-refactor waits on a permission: its card's "No, and tell Claude…" opens the composer.
            let amend = element("dialog-amend")
            waitFor(amend, timeout: 10)
            for _ in 0..<10 where !amend.isHittable { drag(older: false) }
            amend.tap()
            waitFor(element("composer-field"))
            waitUntil({ self.app.keyboards.count > 0 }, "the keyboard didn't come")
            goToTheStart()
            bring("entry-5")
            waitFor(paragraph)
            XCTAssertEqual(app.keyboards.count, 1, "the keyboard went before the tap")
            wordParagraph.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            XCTAssertFalse(menuItem("Copy").exists, "a tap showed the edit menu")
            XCTAssertFalse(menuItem("Copy Message").exists, "a tap showed the edit menu")
            XCTAssertEqual(app.keyboards.count, 1, "the tap took the keyboard away from the composer")
            app.terminate()
        }
    }

    /// A tap on a link in a reply's text opens it, in both styles, as before the text could be selected: the app's
    /// stand-in for the browser (`-FakeOpenURL YES`) gets its address, and nothing is selected.
    func testATapOnALinkOpensIt() {
        for style in Self.styles {
            openRichConversation(style: style, size: nil, more: ["-FakeOpenURL", "YES"])
            let opened = element("opened-link-probe")
            waitFor(opened)
            goToTheStart()
            bring("entry-5")
            let link = rich.links["link"]
            waitFor(link)
            XCTAssertEqual(opened.label, "", "a link was open before the tap")
            link.tap()
            waitUntil({ opened.label == "https://example.org" }, "the tap opened no link: \"\(opened.label)\"")
            XCTAssertFalse(menuItem("Copy").exists, "the tap on the link selected")
            app.terminate()
        }
    }

    /// Holding a task's box selects as holding words does, in both styles: the text's edit menu, with Copy and Copy
    /// Message, never an image's (Copy Image, Save to Camera Roll), whose Copy would put a picture on the real
    /// pasteboard and whose Save would ask for the photo library.
    func testHoldingATaskBoxSelects() {
        for style in Self.styles {
            openTheRichReply(style: style)
            let box = rich.images["Checked"]
            waitFor(box)
            hold(box, at: CGVector(dx: box.frame.width / 2, dy: box.frame.height / 2), "the done task's box")
            shot("selection-task-box-\(style ?? "conversation")")
            XCTAssertTrue(menuItem("Copy").exists, "holding the box shows no Copy")
            for item in ["Copy Image", "Save to Camera Roll", "Save to Photos", "Save Image"] {
                XCTAssertFalse(menuItem(item).exists, "holding the box offers \(item)")
            }
            menuItem("Copy").tap()
            waitUntil({ !self.copied.isEmpty }, "Copy put nothing")
            XCTAssertFalse(copied.contains("\u{FFFC}"), "Copy put an image's placeholder: \"\(copied)\"")
            app.terminate()
        }
    }

    /// The middle colour of `rect` on screen, channel by channel: the box behind a word rather than the word's letters.
    private func medianColor(in rect: CGRect) -> [Int] {
        let colors = ScreenPixels.colors(in: rect)
        return (0..<3).map { channel in
            let values = colors.map { $0[channel] }.sorted()
            return values.isEmpty ? 0 : values[values.count / 2]
        }
    }

    /// Inline code shows selected when its words are: the selection's highlight lies over its box, as over the words
    /// around it.
    func testSelectedInlineCodeShowsSelected() {
        openTheRichReply()
        waitFor(paragraph)
        // "inline", the first word of the paragraph's second line, on its box (the box reaches 0 to 99 pt across,
        // 22 to 41 pt down).
        let frame = paragraph.frame
        let word = CGRect(x: frame.minX + 6, y: frame.minY + 25, width: 44, height: 13)
        let before = medianColor(in: word)
        paragraph.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 28, dy: 31)).press(forDuration: 0.8)
        waitUntil({ self.menuItem("Copy").exists }, "holding inline code shows no edit menu")
        menuItem("Copy").tap()
        waitUntil({ self.copied == "inline" }, "Copy put \"\(copied)\"")
        shot("selection-inline-code")
        let after = medianColor(in: word)
        // The highlight is the brand's violet: red and blue rise over the dark box.
        XCTAssertGreaterThan(after[0] + after[2], before[0] + before[2] + 30,
                             "the box hides the selection: \(before) before, \(after) held")
    }

    /// In the Terminal style too, Copy puts exactly the word held.
    func testTerminalStyleSelectsToo() {
        openTheRichReply(style: "terminal")
        holdTheWordParagraph()
        menuItem("Copy").tap()
        waitUntil({ self.copied == "paragraph" }, "Copy put \"\(copied)\"")
    }

    /// A tap on a task's box selects nothing, as a tap on words doesn't, in both styles: no menu, and the composer
    /// keeps the keyboard.
    func testATapOnATaskBoxSelectsNothing() {
        for style in Self.styles {
            openRichConversation(style: style, size: nil)
            // s-refactor waits on a permission: its card's "No, and tell Claude…" opens the composer.
            let amend = element("dialog-amend")
            waitFor(amend, timeout: 10)
            for _ in 0..<10 where !amend.isHittable { drag(older: false) }
            amend.tap()
            waitFor(element("composer-field"))
            waitUntil({ self.app.keyboards.count > 0 }, "the keyboard didn't come")
            goToTheStart()
            bring("entry-5")
            let box = rich.images["Checked"]
            waitFor(box)
            XCTAssertEqual(app.keyboards.count, 1, "the keyboard went before the tap")
            box.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            XCTAssertFalse(menuItem("Copy").exists, "a tap on the box showed the edit menu")
            XCTAssertFalse(menuItem("Copy Message").exists, "a tap on the box showed the edit menu")
            XCTAssertEqual(app.keyboards.count, 1, "the tap on the box took the keyboard away from the composer")
            app.terminate()
        }
    }

    /// A drag of the list that starts on a task's box scrolls the list and selects nothing, in both styles.
    func testADragFromATaskBoxSelectsNothing() {
        for style in Self.styles {
            openTheRichReply(style: style)
            let box = rich.images["Checked"]
            waitFor(box)
            let before = box.frame
            let start = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            // Toward the newest entries, held before letting go so the list doesn't glide on.
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -160)), withVelocity: .slow,
                        thenHoldForDuration: 0.2)
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            XCTAssertFalse(box.exists && abs(box.frame.minY - before.minY) < 40, "the drag didn't move the list")
            XCTAssertFalse(menuItem("Copy").exists, "a drag from the box selected it")
            XCTAssertFalse(menuItem("Copy Message").exists, "a drag from the box selected it")
            app.terminate()
        }
    }

    // MARK: Code, tables and quotes

    /// The rich reply's Swift line, on its own in its code block.
    private static let swiftLine = "let selection = text.selectedRange // a line long enough to scroll sideways inside "
        + "its block on any iPhone width"

    /// A code block's words select on their own, in both styles: holding one, then Select All, takes its whole line as
    /// written (without the Terminal style's two columns before it), and nothing of the prose around the block.
    func testACodeBlockIsSelectable() {
        for style in Self.styles {
            openTheRichReply(style: style)
            bring("entry-5-code-0")
            let code = element("entry-5-code-0")
            // "selection", the second word. Conversation: 12 pt of padding, then four columns of 7.8 pt ("let "), 10 pt
            // down to the line. Terminal: two columns in and four more, of 7.5 pt, no padding.
            let word = style == nil ? CGVector(dx: 74, dy: 18) : CGVector(dx: 78, dy: 8)
            code.coordinate(withNormalizedOffset: .zero).withOffset(word).press(forDuration: 0.8)
            waitUntil({ self.menuItem("Copy").exists }, "holding a word of code shows no edit menu")
            menuItem("Select All").tap()
            waitUntil({ self.menuItem("Copy").exists }, "no edit menu over the whole block")
            shot("selection-code-\(style ?? "conversation")")
            menuItem("Copy").tap()
            waitUntil({ self.copied == Self.swiftLine }, "Select All, Copy put \"\(copied)\"")
            app.terminate()
        }
    }

    /// The lines of s-flaky's last reply's code block (`-FakeHostLongCode YES`): a test file of 40.
    private static let longCode = ["import { describe, expect, it } from \"vitest\";",
                                   "import { backoff } from \"../src/backoff\";", "", "describe(\"backoff\", () => {"]
        + (1...35).map { n in
            "  it(\"caps attempt \(n) at 30 s\", () => expect(backoff(\(n))).toBeLessThanOrEqual(30_000));"
        }
        + ["});"]

    /// A code block longer than 30 lines shows the first 30 and "Show all 40 lines", in both styles: the tap shows the
    /// rest in place, and Select All then takes all 40 lines, as written.
    func testShowAllLinesShowsTheRestAndSelectsIt() {
        for style in Self.styles {
            var extra = ["-FakeHostLongCode", "YES", "-SteadyCaret", "YES", "-FakePasteboard", "YES"]
            if let style { extra += ["-ClaudeSessionStyle", style] }
            openSessions(extra: extra)
            scrollTo("session-s-flaky").tap()
            waitFor(conversationList, timeout: 10)
            waitFor(element("pasteboard-probe"))
            let id = "entry-48-code-0"
            let more = element("\(id)-more")
            waitFor(more, timeout: 10)
            bring("\(id)-more", end: true)
            XCTAssertTrue(more.label.contains("Show all 40 lines"), more.label)
            let code = element(id)
            let lines = code.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "describe(")).firstMatch
            waitFor(lines)
            XCTAssertTrue(lines.label.contains("caps attempt 26 "), "the first 30 lines aren't shown: \(lines.label)")
            XCTAssertFalse(lines.label.contains("caps attempt 27 "), "more than 30 lines are shown: \(lines.label)")
            let folded = code.frame.height
            more.tap()
            waitUntil({ lines.label.contains("caps attempt 35 ") }, "the hidden lines didn't come: \(lines.label)")
            waitUntil({ code.frame.height > folded + 150 },
                      "the block didn't grow: \(code.frame.height), \(folded) folded")
            bring(id)
            // "import", the first line's first word: 12 pt of padding and 10 pt down to the line in the Conversation
            // style, two columns in (7.5 pt each) in the Terminal style.
            let word = style == nil ? CGVector(dx: 35, dy: 18) : CGVector(dx: 37, dy: 8)
            hold(code, at: word, "a word of the code")
            menuItem("Select All").tap()
            waitUntil({ self.menuItem("Copy").exists }, "no edit menu over the whole block")
            menuItem("Copy").tap()
            waitUntil({ self.copied.components(separatedBy: "\n") == Self.longCode },
                      "Select All, Copy put \(copied.components(separatedBy: "\n").count) lines: \"\(copied)\"")
            app.terminate()
        }
    }

    /// A selection's end handle drags along a code line as in prose: the block doesn't take the drag to scroll
    /// sideways, and Copy puts the words the handle went over.
    func testAHandleDragsAlongACodeLine() {
        openTheRichReply()
        bring("entry-5-code-0")
        // The line: 12 pt of padding in, 10 pt down to it.
        let line = element("entry-5-code-0").coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 12, dy: 18))
        // "selection", from four columns of 7.8 pt in to thirteen.
        line.withOffset(CGVector(dx: 8 * 7.8, dy: 0)).press(forDuration: 0.8)
        waitUntil({ self.menuItem("Copy").exists }, "holding a word of code shows no edit menu")
        // Its end handle, at the end of "selection", dragged on to the middle of "selectedRange" (28 columns in).
        line.withOffset(CGVector(dx: 13 * 7.8, dy: 0))
            .press(forDuration: 0.3, thenDragTo: line.withOffset(CGVector(dx: 28 * 7.8, dy: 0)), withVelocity: .slow,
                   thenHoldForDuration: 0.3)
        waitUntil({ self.menuItem("Copy").exists }, "no edit menu after the handle's drag")
        shot("selection-code-handle")
        menuItem("Copy").tap()
        waitUntil({ self.copied.hasPrefix("selection = text.") }, "the handle didn't move: Copy put \"\(copied)\"")
    }

    /// A table's cell selects on its own: holding a file's name in the overview's table selects it (the word up to
    /// its dot) with the edit menu a text's hold shows, Copy Message in it, and Select All takes the whole cell and
    /// nothing of the cells around it. A cell is drawn until the hold: the hold turns it into its text view.
    func testATableCellIsSelectable() {
        openRichConversation(style: nil, size: nil)
        waitFor(element("pasteboard-probe"))
        goToTheStart()
        bring("entry-4")
        let cell = element("entry-4").staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "SidebarList.tsx"))
            .firstMatch
        waitFor(cell)
        cell.press(forDuration: 0.8)
        waitUntil({ self.menuItem("Copy").exists }, "holding a cell's word shows no edit menu")
        XCTAssertTrue(menuItem("Copy Message").exists, "the hold's edit menu has no Copy Message")
        shot("selection-cell-held")
        menuItem("Select All").tap()
        waitUntil({ self.menuItem("Copy").exists }, "no edit menu over the whole cell")
        shot("selection-cell")
        menuItem("Copy").tap()
        waitUntil({ self.copied == "SidebarList.tsx" }, "Select All, Copy put \"\(copied)\"")
    }

    /// A quote's prose selects on its own: holding a word in it, then Select All, takes the quote and nothing after
    /// it.
    func testAQuoteIsSelectable() {
        openTheRichReply()
        bring("entry-5", end: true)
        let quote = rich.staticTexts["A quote with bold inside."]
        waitFor(quote)
        // "quote", the second word.
        quote.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: 8)).press(forDuration: 0.8)
        waitUntil({ self.menuItem("Copy").exists }, "holding a word of a quote shows no edit menu")
        menuItem("Select All").tap()
        waitUntil({ self.menuItem("Copy").exists }, "no edit menu over the whole quote")
        menuItem("Copy").tap()
        waitUntil({ self.copied == "A quote with bold inside." }, "Select All, Copy put \"\(copied)\"")
    }

    // MARK: Tool details, questions and the card

    /// The two conversation styles: the default, Conversation, and Terminal.
    private static let styles: [String?] = [nil, "terminal"]

    /// Holds the point `offset` from `target`'s top-left corner until the edit menu shows, with Copy Message on it:
    /// the selection's own menu, never another one (a Copy there could reach the real pasteboard).
    private func hold(_ target: XCUIElement, at offset: CGVector, _ what: String, file: StaticString = #filePath,
                      line: UInt = #line) {
        target.coordinate(withNormalizedOffset: .zero).withOffset(offset).press(forDuration: 0.8)
        waitUntil({ self.menuItem("Copy Message").exists }, "holding \(what) shows no selection menu", file: file,
                  line: line)
    }

    /// An unfolded tool row's output selects: holding its first word, "PASS", in a test run's output, and Copy puts
    /// that word, in both styles.
    func testAnUnfoldedOutputIsSelectable() {
        for style in Self.styles {
            openRichConversation(style: style, size: nil)
            waitFor(element("pasteboard-probe"))
            bring("entry-146", absentIsOlder: true)
            let row = element("entry-146")
            XCTAssertTrue(row.label.hasPrefix("Bash npm test -- "), row.label)
            row.tap()
            waitFor(element("entry-146-detail"))
            bring("entry-146-detail")
            // "PASS", the output's first word.
            let output = element("entry-146-detail").staticTexts.firstMatch
            waitFor(output)
            hold(output, at: CGVector(dx: 12, dy: 8), "a word of the output")
            menuItem("Copy").tap()
            waitUntil({ self.copied == "PASS" }, "Copy put \"\(copied)\"")
            app.terminate()
        }
    }

    /// An unfolded edit's diff selects as one text, in both styles: Select All and Copy take its lines as they show,
    /// each with its sign; Copy Message copies the diff as it came.
    func testADiffIsSelectable() {
        for style in Self.styles {
            openRichConversation(style: style, size: nil)
            waitFor(element("pasteboard-probe"))
            bring("entry-154", absentIsOlder: true)
            element("entry-154").tap()
            waitFor(element("entry-154-detail"))
            bring("entry-154-detail")
            let detail = element("entry-154-detail")
            // "import", two columns in on the diff's second and third lines (under the hunk's line): 19 pt lines 6 pt
            // down and 20 pt in in the Conversation style; lines a text's height, 48 pt in, in the Terminal style.
            let (word, next) = style == nil ? (CGVector(dx: 44, dy: 34), CGVector(dx: 44, dy: 53))
                : (CGVector(dx: 74, dy: 25), CGVector(dx: 74, dy: 42))
            hold(detail, at: word, "a word of the diff")
            menuItem("Copy Message").tap()
            waitUntil({ self.copied.contains("\n+type Props = {\n") }, "Copy Message put \"\(copied)\"")
            hold(detail, at: next, "a word of the diff's next line")
            menuItem("Select All").tap()
            waitUntil({ self.menuItem("Copy").exists }, "no edit menu over the whole diff")
            shot("selection-diff-\(style ?? "conversation")")
            menuItem("Copy").tap()
            waitUntil({ self.copied.contains("\n+ type Props = {\n") }, "Select All, Copy put \"\(copied)\"")
            XCTAssertTrue(copied.hasPrefix("@@ -1,10 +1,18 @@\n  import type { KeyboardEvent } from \"react\";\n"),
                          copied)
            XCTAssertTrue(copied.contains("\n- import { useSidebar } from \"./useSidebar\";\n"), copied)
            app.terminate()
        }
    }

    /// The dialog card: the list's cell that holds it (the rows' texts can say the same).
    private var card: XCUIElement { conversationList.cells.containing(.any, identifier: "dialog-card").firstMatch }

    /// The permission card's command selects, in both styles: holding its first word, Copy puts that word.
    func testTheCardsCommandIsSelectable() {
        for style in Self.styles {
            openRichConversation(style: style, size: nil)
            waitFor(element("pasteboard-probe"))
            waitFor(element("dialog-card"), timeout: 10)
            let command = card.staticTexts["npm test -- sidebar"]
            waitFor(command)
            settle(command)
            // "npm", the command's first word.
            hold(command, at: CGVector(dx: 10, dy: 8), "a word of the card's command")
            menuItem("Copy").tap()
            waitUntil({ self.copied == "npm" }, "Copy put \"\(copied)\"")
            app.terminate()
        }
    }

    /// An agent's report selects, in both styles, and Copy Message copies the report as the agent wrote it.
    func testAnAgentsReportOffersCopyMessage() {
        for style in Self.styles {
            openTheRichReply(style: style)
            // The agent after the rich reply, the question, the answer, the plan and the task list.
            bring("entry-10")
            element("entry-10").tap()
            waitFor(element("entry-10-detail"))
            bring("entry-10-detail")
            let report = element("entry-10-detail").staticTexts
                .matching(NSPredicate(format: "label BEGINSWITH %@", "Three handlers")).firstMatch
            waitFor(report)
            hold(report, at: CGVector(dx: 20, dy: 8), "a word of the agent's report")
            menuItem("Copy Message").tap()
            waitUntil({ self.copied.hasPrefix("Three handlers, all in `Sidebar.tsx`:\n") },
                      "Copy Message put \"\(copied)\"")
            XCTAssertTrue(copied.hasSuffix("Nothing outside the sidebar listens to these keys."), copied)
            app.terminate()
        }
    }

    /// What Claude asks selects, in both styles: the question on its card (holding its first word, Copy puts it), and
    /// the question in the conversation's "Claude asked" entry (Select All takes the question).
    func testClaudesQuestionIsSelectable() {
        let question = "Which cap should reconnects use?"
        for style in Self.styles {
            var extra = ["-SteadyCaret", "YES", "-FakePasteboard", "YES"]
            if let style { extra += ["-ClaudeSessionStyle", style] }
            openSessions(extra: extra)
            scrollTo("session-s-question").tap()
            waitFor(conversationList, timeout: 10)
            waitFor(element("pasteboard-probe"))
            waitFor(element("dialog-card"), timeout: 10)
            let onCard = card.staticTexts[question]
            waitFor(onCard)
            settle(onCard)
            hold(onCard, at: CGVector(dx: 12, dy: 9), "a word of the card's question")
            menuItem("Copy").tap()
            waitUntil({ self.copied == "Which" }, "Copy put \"\(copied)\"")

            bring("entry-4", absentIsOlder: true)
            let asked = element("entry-4")
            XCTAssertTrue(asked.label.hasPrefix("Claude asked: \(question)"), asked.label)
            // The question's line ("· " before it in the Terminal style): a word on it.
            let line = asked.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", question)).firstMatch
            waitFor(line)
            hold(line, at: CGVector(dx: 30, dy: 8), "a word of the asked question")
            menuItem("Select All").tap()
            waitUntil({ self.menuItem("Copy").exists }, "no edit menu over the whole question")
            menuItem("Copy").tap()
            waitUntil({ self.copied.hasSuffix(question) }, "Select All, Copy put \"\(copied)\"")
            app.terminate()
        }
    }

    // MARK: The list around a selection

    /// s-polish's reply, "Each empty state now says what to do next…", the conversation's newest entry when it opens.
    private var polishReply: XCUIElement { element("entry-4") }

    /// s-polish's short conversation, at its bottom, copies going to the stand-in pasteboard; `extra` adds launch
    /// arguments.
    private func openPolish(extra: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        openSessions(extra: ["-FakePasteboard", "YES", "-SteadyCaret", "YES"] + extra)
        scrollTo("session-s-polish", file: file, line: line).tap()
        waitFor(conversationList, timeout: 10, file: file, line: line)
        waitFor(element("pasteboard-probe"), file: file, line: line)
        waitFor(polishReply, timeout: 10, file: file, line: line)
        settle(polishReply)
    }

    /// The word "empty", the second of s-polish's reply.
    private var wordEmpty: XCUICoordinate {
        polishReply.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 55, dy: 10))
    }

    /// Holds the word "empty" until the edit menu shows.
    private func holdTheWordEmpty(file: StaticString = #filePath, line: UInt = #line) {
        wordEmpty.press(forDuration: 0.8)
        waitUntil({ self.menuItem("Copy").exists }, "holding a word shows no edit menu", file: file, line: line)
    }

    /// Types `text` into the composer and sends it.
    private func send(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = element("composer-field")
        waitFor(field, file: file, line: line)
        field.tap()
        field.typeText(text)
        // The keyboard's rise carries the composer up: a tap while it moves lands where Send was a moment before.
        let button = element("composer-send")
        var last = CGRect.null
        waitUntil({
            let now = button.frame
            defer { last = now }
            return button.isHittable && now == last
        }, "Send kept moving", file: file, line: line)
        button.tap()
    }

    /// On screen in the conversation, below the navigation bar and above the composer, and hittable.
    private func inView(_ target: XCUIElement) -> Bool {
        guard target.exists else { return false }
        let frame = target.frame
        return !frame.isEmpty && viewport.contains(CGPoint(x: frame.midX, y: frame.midY)) && target.isHittable
    }

    /// No selection is left: no edit menu shows, and a tap on `word`, the word that was held, brings none back (a
    /// tap on selected words shows their menu again).
    private func assertNothingSelected(tapping word: XCUICoordinate, _ message: String,
                                       file: StaticString = #filePath, line: UInt = #line) {
        waitUntil({ !self.menuItem("Copy").exists }, "\(message): the edit menu stayed", file: file, line: line)
        word.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertFalse(menuItem("Copy").exists, "\(message): the word is still selected", file: file, line: line)
    }

    /// While a word is selected the list holds still: Claude's answer comes in below without moving the reply held,
    /// and the edit menu stays up. A tap on an empty part of the list clears the selection, and the list goes on to
    /// the newest entry. Each step of the fake Claude waits for the test's signal: the answer comes once the word is
    /// held, however long holding it took.
    func testASelectionHoldsTheListWhileClaudeWrites() {
        let signal = "dev.useatelier.ios.uitests.prompt.\(UUID().uuidString)"
        openPolish(extra: ["-FakeHostPromptSignal", signal])
        send("Add a test")
        waitUntil(timeout: 15, { self.app.keyboards.count == 0 }, "the keyboard stayed after Send")
        // The prompt's entry and the Read Claude starts with.
        notify_post(signal)
        waitFor(element("entry-6"), timeout: 10)
        settle(polishReply)
        holdTheWordEmpty()
        let held = polishReply.frame
        let answer = element("entry-7")
        XCTAssertFalse(answer.exists, "Claude answered before the word was held: nothing came while it was")
        notify_post(signal)
        waitFor(answer, timeout: 15)
        // Rows that come in can move the list a moment after they show.
        settle(polishReply)
        XCTAssertEqual(polishReply.frame.minY, held.minY, accuracy: 1, "the list moved under the selection")
        XCTAssertTrue(menuItem("Copy").exists, "the edit menu went as Claude answered")
        shot("selection-held-while-claude-writes")
        // The list's leading margin, beside the reply: no row there.
        let margin = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: conversationList.frame.minX + 6, dy: held.midY))
        margin.tap()
        waitUntil({ !self.menuItem("Copy").exists }, "the tap beside the text left the selection up")
        waitUntil({ self.inView(answer) }, "the newest entry didn't come into view")
        shot("selection-cleared-newest-in-view")
        assertNothingSelected(tapping: wordEmpty, "after a tap beside the text")
    }

    /// Dragging the list clears the selection: the edit menu doesn't come back once the list stops, so Copy can't be
    /// reached.
    func testScrollingClearsTheSelection() {
        openTheRichReply()
        holdTheWordParagraph()
        // Toward older entries, a little: the paragraph stays on screen.
        drag(older: true, fraction: 0.15)
        settle(paragraph)
        // UIKit brings a selection's menu back once a scroll ends.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertFalse(menuItem("Copy").exists, "the edit menu came back after the drag")
        assertNothingSelected(tapping: wordParagraph, "after a drag")
    }

    /// Tapping the composer clears the selection: the menu goes, and the keyboard comes up for the composer.
    func testTheComposerClearsTheSelection() {
        openPolish()
        holdTheWordEmpty()
        element("composer-field").tap()
        waitUntil({ self.app.keyboards.count > 0 }, "the keyboard didn't come")
        waitUntil({ !self.menuItem("Copy").exists }, "the edit menu stayed with the composer focused")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(menuItem("Copy").exists, "the edit menu came back")
        XCTAssertEqual(app.keyboards.count, 1, "the keyboard went")
    }

    /// A selection doesn't come back with its row: scrolled far toward the newest entries and back, the reply shows no
    /// menu and offers no Copy.
    func testASelectionDoesNotComeBackWithItsRow() {
        openTheRichReply()
        holdTheWordParagraph()
        for _ in 0..<6 { drag(older: false, fraction: 0.4) }
        XCTAssertFalse(paragraph.exists && inView(paragraph), "the reply never left the screen")
        bring("entry-5", absentIsOlder: true)
        waitFor(paragraph)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertFalse(menuItem("Copy").exists, "the selection came back with its row")
        XCTAssertFalse(menuItem("Copy Message").exists, "the selection came back with its row")
    }

    /// Holding a word while the keyboard is up takes the focus from the composer and the keyboard goes: the list
    /// doesn't follow its bottom down meanwhile, so the words pressed stay under the finger.
    func testHoldingAWordWithTheKeyboardUpKeepsTheTextInPlace() {
        openPolish()
        element("composer-field").tap()
        waitUntil({ self.app.keyboards.count > 0 }, "the keyboard didn't come")
        settle(polishReply)
        let pressed = polishReply.frame
        holdTheWordEmpty()
        waitUntil({ self.app.keyboards.count == 0 }, "the keyboard stayed while a word was held")
        settle(polishReply)
        shot("selection-held-keyboard-gone")
        XCTAssertEqual(polishReply.frame.minY, pressed.minY, accuracy: 1, "the words held moved as the keyboard went")
        XCTAssertTrue(menuItem("Copy").exists, "the selection went with the keyboard")
    }

    /// A conversation longer than the screen, at its bottom with the keyboard up: holding a word of the newest reply
    /// takes the keyboard down without moving the words; a drag toward older entries then ends the selection and
    /// leaves the reader where they dragged, the list never going back to its bottom. Only a simulator that shows the
    /// software keyboard can tell: with a hardware keyboard the composer takes the focus and the list keeps its height.
    func testADragAfterTheKeyboardWentLeavesTheReaderWhereTheyDragged() throws {
        openSessions(extra: ["-FakePasteboard", "YES", "-SteadyCaret", "YES"])
        // Allowed from the list, the tests run and Claude says so: the conversation ends with a composer.
        scrollTo("allow-s-refactor").tap()
        scrollTo("session-s-refactor").tap()
        waitFor(conversationList, timeout: 10)
        let reply = element("entry-161")
        waitFor(reply, timeout: 15)
        XCTAssertEqual(reply.label, "Claude: All 42 sidebar tests pass.")
        settle(reply)
        let heightWithoutTheKeyboard = conversationList.frame.height
        element("composer-field").tap()
        waitUntil({ self.app.keyboards.count > 0 }, "the keyboard didn't come")
        settle(reply)
        let pressed = reply.frame
        let heightWithTheKeyboard = conversationList.frame.height
        try XCTSkipIf(heightWithoutTheKeyboard - heightWithTheKeyboard < 100,
                      "this simulator's keyboard takes no room (a hardware keyboard): there is no keyboard to go")
        // "sidebar", its third word.
        reply.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 75, dy: 10)).press(forDuration: 0.8)
        waitUntil({ self.menuItem("Copy").exists }, "holding a word shows no edit menu")
        waitUntil({ self.app.keyboards.count == 0 }, "the keyboard stayed while a word was held")
        settle(reply)
        XCTAssertEqual(reply.frame.minY, pressed.minY, accuracy: 1, "the words held moved as the keyboard went")
        shot("selection-long-keyboard-gone")

        // Toward older entries, by the room the keyboard left and 160 pt more, held before letting go.
        let list = conversationList.frame
        let by = min(0.6, (list.height - heightWithTheKeyboard + 160) / list.height)
        let from = conversationList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let to = conversationList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3 + by))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
        // "The row takes `item`…", a few entries up.
        let older = element("entry-155")
        settle(older)
        shot("selection-long-dragged")
        XCTAssertFalse(menuItem("Copy").exists, "the drag left the selection up")
        // Not back at its bottom: the newest reply stays under the list's lower edge, and the reply dragged to shows.
        XCTAssertTrue(!reply.exists || reply.frame.minY > list.maxY - 8,
                      "the list went back to its bottom: the newest reply at \(reply.frame), the list \(list)")
        XCTAssertTrue(inView(older), "the reply dragged to isn't in view")
    }

    /// A tap on a tool row while a word is selected still unfolds the row.
    func testAToolRowUnfoldsWhileTextIsSelected() {
        openRichConversation(style: nil, size: nil)
        waitFor(element("pasteboard-probe"))
        bring("entry-154", absentIsOlder: true)
        // The reply right under the edit's row: "The row takes `item`…", its second word.
        let reply = element("entry-155")
        waitFor(reply)
        reply.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 45, dy: 10)).press(forDuration: 0.8)
        waitUntil({ self.menuItem("Copy").exists }, "holding a word of the reply shows no edit menu")
        element("entry-154").tap()
        waitFor(element("entry-154-detail"))
    }

    private var rich: XCUIElement { element("entry-5") }
}
