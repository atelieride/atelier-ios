import AtelierCore
import SwiftUI
import Testing
import UIKit
import UIKit.UIGestureRecognizerSubclass
@testable import Atelier

/// The text view a selectable text is drawn in. One test at a time: they share the app's selection and show windows.
@MainActor
@Suite("Selectable text view", .serialized)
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
    func oneSelectionAtATime() throws {
        let selection = TextSelection.shared
        // The selection is the app's: another test may have left one.
        selection.clear()
        var changes: [Bool] = []
        selection.onChange = { changes.append($0) }
        defer { selection.onChange = nil }
        let window = try window()
        defer { window.isHidden = true }
        let first = view("first words")
        let second = view("second words")
        window.rootViewController?.view.addSubview(first)
        window.rootViewController?.view.addSubview(second)

        // Words are selected with the focus, as a hold takes it.
        _ = first.becomeFirstResponder()
        first.selectedRange = NSRange(location: 0, length: 5)
        first.selectionDidChange()
        #expect(selection.active === first)
        _ = second.becomeFirstResponder()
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

        _ = first.becomeFirstResponder()
        first.selectedRange = NSRange(location: 0, length: 5)
        first.selectionDidChange()
        selection.clear()
        #expect(first.selectedRange.length == 0)
        #expect(selection.active == nil)
        #expect(changes == [true, false, true, false])
    }

    @Test("words UIKit marks in a text view without the focus (a link's, under its menu) aren't the reader's selection: nothing begins, and none is left once they go")
    func wordsMarkedWithoutTheFocusSelectNothing() throws {
        let selection = TextSelection.shared
        selection.clear()
        var changes: [Bool] = []
        selection.onChange = { changes.append($0) }
        defer { selection.onChange = nil }
        let window = try window()
        defer { window.isHidden = true }
        let text = view("a link in words")
        window.rootViewController?.view.addSubview(text)

        text.selectedRange = NSRange(location: 2, length: 4)
        text.selectionDidChange()
        #expect(selection.active == nil, "words marked without the focus began a selection")
        #expect(changes.isEmpty)
        // The menu closes and the marking goes, without a word to the text view's delegate.
        text.selectedRange = NSRange(location: 0, length: 0)
        #expect(selection.active == nil)
    }

    /// A shown window of its own, `height` tall, holding `controller`'s view (a plain one when nil). It stands clear of
    /// the status bar and the home indicator: no safe area comes in after its first layout and moves what it shows.
    private func window(height: CGFloat = 100, _ controller: UIViewController? = nil) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 100, width: 390, height: height)
        window.rootViewController = controller ?? UIViewController()
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    @Test("a text view that takes the focus from one with words selected takes the selection over, with no moment of none; a text view that lets the focus go empties its selection")
    func theFocusMovesTheSelection() throws {
        let selection = TextSelection.shared
        selection.clear()
        var changes: [Bool] = []
        selection.onChange = { changes.append($0) }
        defer { selection.onChange = nil }
        let window = try window()
        defer { window.isHidden = true }
        let first = view("first words")
        let second = view("second words")
        window.rootViewController?.view.addSubview(first)
        window.rootViewController?.view.addSubview(second)

        #expect(first.becomeFirstResponder())
        first.selectedRange = NSRange(location: 0, length: 5)
        first.selectionDidChange()
        #expect(changes == [true])
        // A hold on the second view: it takes the focus before it selects its word.
        #expect(second.becomeFirstResponder())
        #expect(selection.active === second)
        #expect(changes == [true])
        #expect(first.selectedRange.length == 0, "the first view kept its words selected")

        second.selectedRange = NSRange(location: 0, length: 6)
        second.selectionDidChange()
        // Another view takes the focus (the composer): nothing is left selected.
        _ = second.resignFirstResponder()
        #expect(second.selectedRange.length == 0, "the view kept its words selected")
        #expect(selection.active == nil)
        #expect(changes == [true, false])
    }

    @Test("a text view that has the focus already begins no selection when asked to take it again: a tap in it after its words were let go holds nothing")
    func theFocusTakenAgainBeginsNothing() throws {
        let selection = TextSelection.shared
        selection.clear()
        var changes: [Bool] = []
        selection.onChange = { changes.append($0) }
        defer { selection.onChange = nil }
        let window = try window()
        defer { window.isHidden = true }
        let text = view("some words")
        window.rootViewController?.view.addSubview(text)

        #expect(text.becomeFirstResponder())
        text.selectedRange = NSRange(location: 0, length: 4)
        text.selectionDidChange()
        // A tap in the text lets its words go; the view keeps the focus.
        text.selectedRange = NSRange(location: 2, length: 0)
        text.selectionDidChange()
        #expect(changes == [true, false])
        #expect(text.becomeFirstResponder())
        #expect(selection.active == nil, "nothing is selected, yet a selection is up")
        #expect(changes == [true, false])
        _ = text.resignFirstResponder()
    }

    /// A conversation list of replies; its card reads a dialog that shows nothing.
    @MainActor
    private final class Replies {
        let controller = ConversationListController()
        private let connection = SessionDialogTests.connection(ScriptedLinkFactory())
        /// What the reader unfolded.
        let state = ConversationViewState()
        /// A new value asks for the bottom, as the "New messages" pill's tap does.
        var scrollRequest = 0

        var list: UICollectionView { controller.view.subviews.compactMap { $0 as? UICollectionView }.first! }

        /// The offset at the list's bottom (its top, for a conversation shorter than the list).
        var bottom: CGFloat {
            let inset = list.adjustedContentInset
            return max(-inset.top, list.contentSize.height + inset.bottom - list.bounds.height)
        }

        /// The list shows replies 1…`count`, entry `tool` a command with output to unfold instead, and below them the
        /// working row while Claude works.
        func show(_ count: Int, working: Bool = false, tool: Int? = nil) {
            let entries = (1...count).map { n in
                n == tool
                    ? Entry(n: n, .tool(ToolCall(tool: "Bash", target: "npm test", status: .ok, summary: "4 lines",
                                                 detail: "PASS one\nPASS two\nPASS three\nTests: 3 passed")))
                    : Entry(n: n, .reply("Reply \(n): a few words, enough for a line or two on a phone's screen."))
            }
            let rows = ConversationRows.make(entries: entries, pending: [], reachedStart: true, loadingOlder: false,
                                             startedOver: false, working: working)
            let content = RowContent.make(rows: rows, entries: entries, pending: [], waitingFor: nil, detail: nil,
                                          since: nil)
            let dialog = connection.openConversation("t1").dialog
            controller.take(ConversationList(
                rows: rows, content: content, style: .conversation, state: state, loadOlder: {}, olderReachable: false,
                bottom: .constant(true), unseen: .constant(0), scrollRequest: scrollRequest,
                card: CardHost(dialog: dialog, openTerminal: {}), cardAway: .constant(false), cardRequest: 0))
        }

        /// The list stands at its bottom, shown.
        func placed() async -> Bool {
            await eventually { self.list.alpha == 1 && abs(self.list.contentOffset.y - self.bottom) < 0.5 }
        }
    }

    @Test("a selection holds the conversation list still; one taken over by another text view (none left, then the next, in one turn) holds it on; once none is left, the list goes back to its bottom")
    func aSelectionHoldsTheList() async throws {
        let selection = TextSelection.shared
        selection.clear()
        let replies = Replies()
        let window = try window(height: 600, replies.controller)
        defer { window.isHidden = true }
        replies.show(30)
        let list = replies.list
        #expect(await replies.placed(), "not placed at its bottom: \(list.contentOffset.y), \(replies.bottom)")

        let first = SelectableTextView()
        let second = SelectableTextView()
        selection.began(first)
        replies.show(32)
        let held = list.contentOffset.y
        #expect(replies.bottom - held > ConversationListController.bottomSlack, "the new replies scrolled into view")

        // The selection moves to another text view: none is left, then the other's, in one turn.
        selection.ended(first)
        selection.began(second)
        try await Task.sleep(for: .milliseconds(400))
        #expect(abs(list.contentOffset.y - held) < 0.5, "the list went for its bottom between the two")
        replies.show(34)
        #expect(abs(list.contentOffset.y - held) < 0.5, "the list follows its bottom again while text is selected")

        selection.ended(second)
        #expect(await eventually { abs(list.contentOffset.y - replies.bottom) < 0.5 }, "the list stayed held")
    }

    @Test("a list held at its bottom stays put when its working row goes before the reply comes, and when it grows taller as the keyboard goes; once the selection ends, it goes back to its bottom")
    func aHeldListStaysAgainstItsContent() async throws {
        let selection = TextSelection.shared
        selection.clear()
        let replies = Replies()
        let window = try window(height: 400, replies.controller)
        defer { window.isHidden = true }
        replies.show(30, working: true)
        let list = replies.list
        #expect(await replies.placed(), "not placed at its bottom: \(list.contentOffset.y), \(replies.bottom)")

        let held = SelectableTextView()
        selection.began(held)
        let offset = list.contentOffset.y
        // Claude is done: the working row goes before the reply is in.
        replies.show(30)
        try await Task.sleep(for: .milliseconds(400))
        #expect(abs(list.contentOffset.y - offset) < 0.5, "the list moved as its working row went")
        // The keyboard goes as the selection takes the focus: the list grows taller.
        window.frame.size.height = 700
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        #expect(abs(list.contentOffset.y - offset) < 0.5, "the list moved as it grew taller")
        // Claude's reply comes.
        replies.show(31)
        try await Task.sleep(for: .milliseconds(400))
        #expect(abs(list.contentOffset.y - offset) < 0.5, "the list moved as the reply came")

        selection.ended(held)
        #expect(await eventually { abs(list.contentOffset.y - replies.bottom) < 0.5 }, "the list stayed held")
        #expect(list.contentInset.bottom == 0, "the room kept under the content stayed")
    }

    @Test("asking for the bottom while text is selected (the New messages pill) clears the selection, and the list goes to its content's end, not into the room the hold kept")
    func askingForTheBottomEndsTheHold() async throws {
        let selection = TextSelection.shared
        selection.clear()
        let replies = Replies()
        let window = try window(height: 400, replies.controller)
        defer { window.isHidden = true }
        replies.show(30)
        let list = replies.list
        #expect(await replies.placed(), "not placed at its bottom: \(list.contentOffset.y), \(replies.bottom)")
        // A word held, the keyboard gone, a reply in.
        let held = SelectableTextView()
        selection.began(held)
        window.frame.size.height = 700
        window.layoutIfNeeded()
        replies.show(31)

        replies.scrollRequest += 1
        replies.show(31)
        #expect(selection.active == nil, "the selection stayed")
        #expect(list.contentInset.bottom == 0, "the room kept under the content stayed")
        #expect(await eventually { abs(list.contentOffset.y - replies.bottom) < 0.5 }, "the list didn't go down")
        withExtendedLifetime(held) {}
    }

    @Test("a row the reader unfolds while text is selected doesn't make the list keep to its bottom again before the selection ends")
    func unfoldingARowKeepsTheHold() async throws {
        let selection = TextSelection.shared
        selection.clear()
        let replies = Replies()
        let window = try window(height: 600, replies.controller)
        defer { window.isHidden = true }
        replies.show(30, tool: 30)
        let list = replies.list
        #expect(await replies.placed(), "not placed at its bottom: \(list.contentOffset.y), \(replies.bottom)")

        let held = SelectableTextView()
        selection.began(held)
        // The command at the bottom unfolds: its output comes into view, the reader's own move.
        let folded = list.contentSize.height
        replies.state.toggleUnfolded(30)
        #expect(await eventually { list.contentSize.height > folded + 20 }, "the command didn't unfold")
        try await Task.sleep(for: .milliseconds(800))
        let offset = list.contentOffset.y
        // Claude goes on: the list holds, the selection still up.
        replies.show(32, tool: 30)
        try await Task.sleep(for: .milliseconds(400))
        #expect(abs(list.contentOffset.y - offset) < 0.5, "the list went back to keeping its bottom")
        selection.ended(held)
    }

    /// The list's offset sampled every 10 ms for `duration`: how far it went from where it was.
    private func farthestMove(of list: UICollectionView, for duration: Duration) async throws -> CGFloat {
        let start = list.contentOffset.y
        var farthest: CGFloat = 0
        let end = ContinuousClock.now + duration
        while ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(10))
            farthest = max(farthest, abs(list.contentOffset.y - start))
        }
        return farthest
    }

    @Test("the composer taking the focus after a hold that took the keyboard down moves nothing, in a conversation longer than the list or shorter: the keyboard coming back up takes the room the hold kept, whether the selection's end comes before the list grows shorter or after")
    func theKeyboardBackTakesTheRoom() async throws {
        for (count, endFirst) in [(30, true), (30, false), (2, true), (2, false)] {
            let selection = TextSelection.shared
            selection.clear()
            let replies = Replies()
            let window = try window(height: 400, replies.controller)
            defer { window.isHidden = true }
            replies.show(count)
            let list = replies.list
            #expect(await replies.placed(), "not placed at its bottom: \(list.contentOffset.y), \(replies.bottom)")
            // A word held, and the keyboard goes.
            let held = SelectableTextView()
            selection.began(held)
            window.frame.size.height = 700
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            let offset = list.contentOffset.y

            // The composer takes the focus: the selection ends, and the keyboard comes back up.
            selection.ended(held)
            if endFirst { try await Task.sleep(for: .milliseconds(30)) }
            window.frame.size.height = 400
            window.layoutIfNeeded()
            let moved = try await farthestMove(of: list, for: .milliseconds(800))
            #expect(moved < 0.5, "\(count) rows moved \(moved) pt as the keyboard came back (end first: \(endFirst))")
            #expect(abs(list.contentOffset.y - offset) < 0.5)
            #expect(list.contentInset.bottom == 0, "the room kept under the content stayed")
            #expect(abs(list.contentOffset.y - replies.bottom) < 0.5, "the list isn't at its bottom")
        }
    }

    @Test("the status bar's tap while text is selected clears the selection; a scroll of the reader's under way as the hold ends goes where they take it, over the room the hold kept (the keyboard gone, or Claude's working row), and the list never glides back to its bottom")
    func aScrollThatEndsTheHoldIsTheReaders() async throws {
        for keyboardWent in [true, false] {
            let selection = TextSelection.shared
            selection.clear()
            let replies = Replies()
            let window = try window(height: 400, replies.controller)
            defer { window.isHidden = true }
            replies.show(30, working: !keyboardWent)
            let list = replies.list
            #expect(await replies.placed(), "not placed at its bottom: \(list.contentOffset.y), \(replies.bottom)")
            // A word held, and room under the content: the keyboard goes (the list grows taller), or Claude is done
            // and the working row goes (the list keeps its height).
            let held = SelectableTextView()
            selection.began(held)
            if keyboardWent {
                window.frame.size.height = 700
                window.layoutIfNeeded()
            } else {
                replies.show(30)
            }
            try await Task.sleep(for: .milliseconds(100))
            #expect(list.contentInset.bottom > 0, "no room under the content (the keyboard went: \(keyboardWent))")

            let controller = replies.controller
            #expect(controller.scrollViewShouldScrollToTop(list))
            #expect(selection.active == nil, "the status bar's tap left the selection up")
            // The selection's end comes while the scroll is under way, and the reader's scroll goes on, well up.
            try await Task.sleep(for: .milliseconds(50))
            list.contentOffset.y -= 600
            controller.scrollViewDidScrollToTop(list)
            // Rows laid out where the scroll went take their real height and can shift it a few points; a glide back
            // to the bottom would go most of the 600 pt the scroll went.
            let moved = try await farthestMove(of: list, for: .milliseconds(800))
            #expect(moved < 40, "moved \(moved) pt after the reader's scroll (the keyboard went: \(keyboardWent))")
            #expect(list.contentInset.bottom == 0, "the room kept under the content stayed")
            #expect(replies.bottom - list.contentOffset.y > 200, "back at its bottom (keyboard went: \(keyboardWent))")
            withExtendedLifetime(held) {}
        }
    }

    /// The selectable texts drawn in `view`, at any depth.
    private func selectableTexts(in view: UIView) -> [SelectableTextView] {
        view.subviews.flatMap { subview in
            (subview as? SelectableTextView).map { [$0] } ?? selectableTexts(in: subview)
        }
    }

    /// The newest reply's text in `list`, pressed: a hold of its own under way (`hold`, began), the focus not taken.
    private func pressNewestReply(in list: UICollectionView) throws -> (text: SelectableTextView,
                                                                         hold: UILongPressGestureRecognizer) {
        let text = try #require(selectableTexts(in: list).max {
            $0.convert($0.bounds, to: list).maxY < $1.convert($1.bounds, to: list).maxY
        })
        let hold = UILongPressGestureRecognizer()
        text.addGestureRecognizer(hold)
        hold.state = .began
        return (text, hold)
    }

    @Test("a hold on the list's text sends the keyboard away before the text takes the focus (UIKit hides it first, its notice before or after the list grows): the selection begins as the list grows taller, and the words pressed stay where they were")
    func aHoldThatSendsTheKeyboardAwayHoldsTheList() async throws {
        let selection = TextSelection.shared
        selection.clear()
        let replies = Replies()
        let window = try window(height: 400, replies.controller)
        defer { window.isHidden = true }
        replies.show(30)
        let list = replies.list
        #expect(await replies.placed(), "not placed at its bottom: \(list.contentOffset.y), \(replies.bottom)")
        let (pressed, hold) = try pressNewestReply(in: list)
        defer { pressed.removeGestureRecognizer(hold) }
        let offset = list.contentOffset.y

        // The keyboard goes and the list grows taller, before the text takes the focus and before any notice of the
        // keyboard's going (UIKit posts it before or after the list grows); then, in the same turn, the text takes it.
        window.frame.size.height = 700
        window.layoutIfNeeded()
        #expect(pressed.becomeFirstResponder())
        try await Task.sleep(for: .milliseconds(300))
        #expect(selection.active === pressed, "no selection began as the list grew")
        #expect(abs(list.contentOffset.y - offset) < 0.5, "the words pressed moved as the keyboard went")
        hold.state = .cancelled
        _ = pressed.resignFirstResponder()
    }

    @Test("a press on the list's text that never takes the focus (a link's menu, a pointer) selects nothing: the list holds for it a turn at most, then follows its bottom again")
    func aPressThatNeverTakesTheFocusLetsTheListGo() async throws {
        let selection = TextSelection.shared
        selection.clear()
        let replies = Replies()
        let window = try window(height: 400, replies.controller)
        defer { window.isHidden = true }
        replies.show(30)
        let list = replies.list
        #expect(await replies.placed(), "not placed at its bottom: \(list.contentOffset.y), \(replies.bottom)")
        let (pressed, hold) = try pressNewestReply(in: list)
        defer { pressed.removeGestureRecognizer(hold) }

        // The keyboard goes as the press is under way, and the text never takes the focus.
        window.frame.size.height = 700
        window.layoutIfNeeded()
        #expect(await eventually { selection.active == nil }, "the press left a selection up")
        // Claude goes on: the list follows its bottom.
        replies.show(32)
        #expect(await eventually { abs(list.contentOffset.y - replies.bottom) < 0.5 }, "the list stayed held")
        hold.state = .cancelled
    }

    @Test("a text view that leaves the window (its row rebuilt) ends the selection it held, even without the focus")
    func aTextGoneFromTheWindowEndsItsSelection() throws {
        let selection = TextSelection.shared
        selection.clear()
        var changes: [Bool] = []
        selection.onChange = { changes.append($0) }
        defer { selection.onChange = nil }
        let window = try window()
        defer { window.isHidden = true }
        let text = view("held words")
        window.rootViewController?.view.addSubview(text)
        selection.began(text)
        #expect(changes == [true])
        text.removeFromSuperview()
        #expect(selection.active == nil, "the selection outlived its text view")
        #expect(changes == [true, false])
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
        let (manager, storage, marks) = laidOut(cell, width: 240)
        defer { withExtendedLifetime((storage, marks)) {} }
        let boxes = codeBoxes(in: manager)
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

    // MARK: Right-to-left words

    /// `text` laid out at `width` as a selectable text lays it out (its marks drawn by `MarkedLayout`).
    private func laidOut(_ text: NSAttributedString, width: CGFloat) -> (NSTextLayoutManager, NSTextContentStorage,
                                                                          MarkedLayout) {
        let marks = MarkedLayout()
        let storage = NSTextContentStorage()
        let manager = NSTextLayoutManager()
        manager.delegate = marks
        storage.addTextLayoutManager(manager)
        let container = NSTextContainer(size: CGSize(width: width, height: 0))
        container.lineFragmentPadding = 0
        manager.textContainer = container
        storage.attributedString = text
        manager.ensureLayout(for: manager.documentRange)
        return (manager, storage, marks)
    }

    /// Where TextKit draws the characters of `range`: the union of their segments, in the container's coordinates.
    private func drawn(_ range: NSRange, in manager: NSTextLayoutManager) throws -> CGRect {
        let document = manager.documentRange.location
        let start = try #require(manager.location(document, offsetBy: range.location))
        let end = try #require(manager.location(document, offsetBy: range.upperBound))
        var union = CGRect.null
        manager.enumerateTextSegments(in: try #require(NSTextRange(location: start, end: end)), type: .standard,
                                      options: []) { _, frame, _, _ in
            if frame.width > 0 { union = union.union(frame) }
            return true
        }
        return union
    }

    /// The inline-code boxes of every paragraph `manager` lays out, in the container's coordinates.
    private func codeBoxes(in manager: NSTextLayoutManager) -> [CGRect] {
        var fragments: [MarkedLayoutFragment] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) {
            if let fragment = $0 as? MarkedLayoutFragment { fragments.append(fragment) }
            return true
        }
        return fragments.flatMap { $0.codeBoxes(scale: 3).map(\.rect) }
    }

    /// `view` alone in a window `width` wide, on black, drawn at 3x once laid out; the size SwiftUI gives it for that
    /// width.
    private func rendered(_ view: some View, width: CGFloat) async throws -> (size: CGSize, image: UIImage) {
        let sized = view.environment(\.dynamicTypeSize, .large)
        let size = UIHostingController(rootView: sized).sizeThatFits(in: CGSize(width: width, height: 1000))
        let host = UIHostingController(rootView: sized.frame(width: width, height: size.height, alignment: .topLeading)
            .background(Color.black))
        host.safeAreaRegions = []
        let window = try window(height: size.height, host)
        defer { window.isHidden = true }
        window.frame.size.width = width
        host.view.frame = window.bounds
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return (size, image)
    }

    /// The first and last columns of pixels with ink in `image` (white words on black), in `rows` (all of them when
    /// nil); nil without any.
    private func inkColumns(_ image: UIImage, rows: Range<Int>? = nil) throws -> ClosedRange<Int>? {
        let cg = try #require(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let bitmap = try #require(CGContext(data: &pixels, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                            bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        let rows = (rows ?? 0..<cg.height).clamped(to: 0..<cg.height)
        let inked = (0..<cg.width).filter { x in
            rows.contains { y in pixels[(y * cg.width + x) * 4] > 96 }
        }
        guard let first = inked.first, let last = inked.last else { return nil }
        return first...last
    }

    @Test("a right-to-left prompt hugs its words as the SwiftUI text did: as wide as them, and drawn where it drew them, flush with the leading edge")
    func aRightToLeftPromptHugsItsWords() async throws {
        for words in ["שלום עולם", "مرحبا 123", "abc שלום"] {
            let old = try await rendered(Text(verbatim: words).font(AuroraFont.ui(15.5)).foregroundStyle(.white)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true), width: 300)
            let new = try await rendered(TypedText(text: words, font: { AuroraFont.uiFont(15.5, traits: $0) },
                                                   color: .white, lineSpacing: 3), width: 300)
            #expect(abs(new.size.width - old.size.width) < 0.01, "\(words): \(new.size) for the text's \(old.size)")
            #expect(new.size.height == old.size.height, "\(words)")
            let oldInk = try #require(try inkColumns(old.image), "\(words)")
            let newInk = try #require(try inkColumns(new.image), "\(words)")
            #expect(abs(newInk.lowerBound - oldInk.lowerBound) <= 1 && abs(newInk.upperBound - oldInk.upperBound) <= 1,
                    "\(words): ink at \(newInk), the text's at \(oldInk) (px)")
        }
    }

    @Test("a right-to-left list item keeps its marker on the leading side and its words right after it, as the SwiftUI marker and text stood")
    func aRightToLeftItemKeepsItsMarkerFirst() throws {
        let traits = StyledText.traits(.large, scale: 3)
        for markdown in ["- שלום עולם", "1. שלום עולם", "- [x] שלום עולם", "- مرحبا بالعالم."] {
            let text = StyledText.prose(Markdown.blocks(markdown), look: .conversation, quoted: false, traits: traits)
            let (manager, storage, marks) = laidOut(text, width: 300)
            let tab = (text.string as NSString).range(of: "\t").location
            let marker = try drawn(NSRange(location: 0, length: tab), in: manager)
            let words = try drawn(NSRange(location: tab + 1, length: text.length - tab - 1), in: manager)
            #expect(marker.minX < 20, "\(markdown): the marker at \(marker)")
            #expect(marker.maxX <= words.minX + 0.01, "\(markdown): the marker \(marker) after the words \(words)")
            #expect(words.minX < 40 && words.maxX < 200, "\(markdown): the words at \(words), not after the marker")
            withExtendedLifetime((storage, marks)) {}
        }
    }

    @Test("inline code gets its box over its characters, where TextKit draws them, in a right-to-left line as in a left-to-right one")
    func inlineCodeIsBoxedInEitherDirection() throws {
        let traits = StyledText.traits(.large, scale: 3)
        for markdown in ["שלום `npm test` עולם", "Run `npm test` now", "`npm` שלום"] {
            let text = StyledText.prose(Markdown.blocks(markdown), look: .conversation, quoted: false, traits: traits)
            let (manager, storage, marks) = laidOut(text, width: 300)
            let code = (text.string as NSString).range(of: "\u{2009}npm( test)?\u{2009}", options: .regularExpression)
            let characters = try drawn(code, in: manager)
            let boxes = codeBoxes(in: manager)
            try #require(boxes.count == 1, "\(markdown): \(boxes)")
            // The box stands on the pixel at or before where the text is laid out: a third of a point at most.
            #expect(abs(boxes[0].minX - characters.minX) < 0.34 && abs(boxes[0].maxX - characters.maxX) < 0.34,
                    "\(markdown): the box \(boxes[0]) over characters drawn at \(characters)")
            withExtendedLifetime((storage, marks)) {}
        }
    }

    @Test("in a right-to-left layout, text stands against the right edge as SwiftUI's leading edge is there: a prompt's lines, and a code block's, which never wrap")
    func aRightToLeftLayoutMirrorsTheText() async throws {
        let words = "Short\nA much longer second line"
        let old = try await rendered(Text(verbatim: words).font(AuroraFont.ui(15.5)).foregroundStyle(.white)
            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            .environment(\.layoutDirection, .rightToLeft), width: 300)
        let new = try await rendered(TypedText(text: words, font: { AuroraFont.uiFont(15.5, traits: $0) },
                                               color: .white, lineSpacing: 3)
            .environment(\.layoutDirection, .rightToLeft), width: 300)
        // The first line's rows: "Short" stands against the right edge of the text in both.
        let firstLine = 0..<45
        let oldShort = try #require(try inkColumns(old.image, rows: firstLine))
        let newShort = try #require(try inkColumns(new.image, rows: firstLine))
        #expect(abs(newShort.lowerBound - oldShort.lowerBound) <= 1
                    && abs(newShort.upperBound - oldShort.upperBound) <= 1,
                "\"Short\" at \(newShort), the text's at \(oldShort) (px)")

        let code = "a\nlonger line"
        // Away from the window's edges, where a scroll view's edge effect blurs what it shows.
        let block = try await rendered(TerminalCodeBlock(text: code, id: nil, state: nil).padding(.vertical, 60)
            .environment(\.layoutDirection, .rightToLeft), width: 300)
        let middle = Int(block.size.height * 3) / 2
        let first = try #require(try inkColumns(block.image, rows: (middle - 60)..<middle),
                                 "the code block shows nothing")
        let second = try #require(try inkColumns(block.image, rows: middle..<(middle + 60)))
        #expect(abs(first.upperBound - second.upperBound) <= 1, "the short line at \(first), the long one at \(second)")
    }

    // MARK: Messages and code

    /// The selectable text views under `view`.
    private func textViews(in view: UIView) -> [SelectableTextView] {
        ((view as? SelectableTextView).map { [$0] } ?? []) + view.subviews.flatMap { textViews(in: $0) }
    }

    @Test("a Terminal code block copies its lines as written: the two columns before each line are drawn as before, never copied")
    func terminalCodeCopiesWithoutItsMargin() async throws {
        Pasteboard.fake = true
        defer { Pasteboard.fake = false }
        let code = "def f():\n    return 1\n\nprint(f())"
        let window = try window(height: 200, UIHostingController(rootView: TerminalCodeBlock(text: code, id: nil,
                                                                                             state: nil)))
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))
        let view = try #require(textViews(in: window).first)
        // Drawn as the SwiftUI text was: each line two spaces in.
        #expect(view.attributedText.string == "  def f():\u{2028}      return 1\u{2028}  \u{2028}  print(f())")
        view.selectedRange = NSRange(location: 0, length: view.attributedText.length)
        view.copy(nil)
        #expect(Pasteboard.copied == code)
        // From the second line's start on: the code's own indent stays.
        let second = (view.attributedText.string as NSString).range(of: "\u{2028}").upperBound
        view.selectedRange = NSRange(location: second, length: view.attributedText.length - second)
        view.copy(nil)
        #expect(Pasteboard.copied == "    return 1\n\nprint(f())")
    }

    @Test("an agent's report offers Copy Message, for the report as it came, in both styles")
    func anAgentsReportIsItsMessage() async throws {
        let report = "Three handlers, all in `Sidebar.tsx`.\n\n- `onKeyDown` on the list"
        let entry = Entry(n: 9, .agent(AgentRun(description: "Find the handlers", status: .ok, report: report)))
        for terminal in [false, true] {
            let state = ConversationViewState()
            state.toggleUnfolded(9)
            let content = RowContent.entry(entry, place: .alone, waiting: false)
            let cell = Group {
                if terminal { TerminalCell(content: content, state: state) } else {
                    ConversationCell(content: content, state: state)
                }
            }
            let window = try window(height: 400, UIHostingController(rootView: cell))
            defer { window.isHidden = true }
            try await Task.sleep(for: .milliseconds(300))
            let views = textViews(in: window)
            #expect(!views.isEmpty, "terminal \(terminal): no text")
            for view in views {
                let host = view.delegate as? SelectableTextHost.Coordinator
                #expect(host?.messageText == report, "terminal \(terminal): \(view.text ?? "")")
            }
        }
    }
}
