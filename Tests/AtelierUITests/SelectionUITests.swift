import XCTest

/// The conversation's text: how every kind of text in it looks (the shots are the baseline that a change to how the
/// text is drawn is compared with), and, later, how it is selected and copied. The fake host adds a rich reply to
/// s-refactor (`-FakeHostRichReply YES`): every Markdown construct the conversation draws, in one entry.
@MainActor
final class SelectionUITests: AtelierUITestCase {
    private var conversationList: XCUIElement { app.collectionViews["conversation-list"] }

    /// The two text sizes the shots are taken at: the smallest, and the first accessibility one.
    private static let sizes = ["UICTContentSizeCategoryXS", "UICTContentSizeCategoryAccessibilityL"]

    /// s-refactor's conversation with the rich reply (entry 5, after the overview, entry 4), in `style` (nil: the
    /// default, Conversation) and at text size `size` (nil: the default).
    func openRichConversation(style: String?, size: String?) {
        var extra = ["-FakeHostRichReply", "YES", "-SteadyCaret", "YES"]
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

    private var rich: XCUIElement { element("entry-5") }
}
