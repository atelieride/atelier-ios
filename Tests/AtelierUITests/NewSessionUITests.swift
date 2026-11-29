import notify
import XCTest

/// A head's "+" (a window's, a workspace's, an activity's): a tap starts a Claude session there at once, on the
/// account its place's sessions share (else the default), and opens it as the New session sheet's Start would; held,
/// it offers the rest. A slow computer's session opens only if the person stayed on the list.
@MainActor
final class NewSessionUITests: AtelierUITestCase {
    /// A session's screen is up: its conversation, its terminal, or the moment before the computer lists it.
    private var aSessionShows: Bool {
        element("conversation-title").exists || element("terminal-title").exists || element("session-opening").exists
    }

    /// A head's "+", ready for a tap.
    private func plus(_ id: String) -> XCUIElement {
        let plus = scrollTo(id)
        waitUntil({ plus.isEnabled }, "\(id) stayed disabled")
        return plus
    }

    /// Waits for the new session's conversation, checking at every look that no sheet or menu came up instead.
    private func waitForTheNewConversation(file: StaticString = #filePath, line: UInt = #line) {
        let title = element("conversation-title")
        let deadline = Date().addingTimeInterval(10)
        while !(title.exists && title.label.contains("New session")), Date() < deadline {
            XCTAssertFalse(element("new-session-start").exists, "the New session sheet came up", file: file, line: line)
            XCTAssertFalse(app.buttons["New Terminal"].exists, "a menu came up", file: file, line: line)
        }
        XCTAssertTrue(title.exists && title.label.contains("New session"), "the new session didn't open", file: file,
                      line: line)
    }

    // MARK: A tap

    /// A tap on Main's "+": a Claude session starts there and its conversation opens, with no sheet or menu between.
    /// Main's sessions use the default account, so the new one does too and names none.
    func testAHeadsPlusStartsASessionAtOnce() {
        openSessions()
        plus("plus-w-main").tap()
        waitForTheNewConversation()
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertFalse(created.label.contains("account"), created.label)
        // In Main: above Sidebar v2's head.
        let sidebar = element("workspace-w-sidebar")
        waitFor(sidebar)
        XCTAssertLessThan(created.frame.maxY, sidebar.frame.minY, "the new session isn't in Main")
    }

    /// Every Claude session in Sidebar v2 is on Work: a tap on its "+" starts the new one on Work too.
    func testATapStartsOnTheAccountThePlaceShares() {
        openSessions()
        plus("plus-w-sidebar").tap()
        waitForTheNewConversation()
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertTrue(created.label.contains("account Work"), created.label)
    }

    // MARK: Held

    /// Held, Sidebar v2's "+" offers, in this order: what a tap does (its account under it, read with it), the other
    /// account, a terminal, the sheet, and a new activity. Its own menu, not the head's (no Rename). New Terminal
    /// starts one there at once.
    func testHoldingAHeadsPlusOffersTheRest() {
        openSessions()
        plus("plus-w-sidebar").press(forDuration: 1)
        let items = ["New Session, Work", "New Session as Personal", "New Terminal", "More Options…", "New Activity…"]
        waitFor(app.buttons[items[0]])
        for item in items { XCTAssertTrue(app.buttons[item].exists, "the menu has no \(item)") }
        // Work is what a tap uses here: it isn't offered a second time.
        XCTAssertFalse(app.buttons["New Session as Work"].exists, "Work is offered twice")
        XCTAssertFalse(app.buttons["Rename…"].exists, "the head's menu came up, not the +'s")
        let tops = items.map { app.buttons[$0].frame.minY }
        XCTAssertEqual(tops, tops.sorted(), "the items aren't in order: \(zip(items, tops).map { "\($0) \($1)" })")
        shot("24b-head-plus-held")
        app.buttons["New Terminal"].tap()
        let terminal = element("terminal")
        let deadline = Date().addingTimeInterval(10)
        while !terminal.exists, Date() < deadline {
            XCTAssertFalse(element("new-session-start").exists, "New Terminal opened the New session sheet")
        }
        XCTAssertTrue(terminal.exists, "the new terminal didn't open")
        back()
        let created = scrollTo("session-s-new-101")
        let sidebar = element("workspace-w-sidebar")
        waitFor(sidebar)
        XCTAssertGreaterThan(created.frame.minY, sidebar.frame.maxY, "the new terminal isn't in Sidebar v2")
    }

    /// "New Session as Personal", held on Sidebar v2's "+": started at once on the default account, which no row
    /// names.
    func testHoldingOffersAnotherAccount() {
        openSessions()
        plus("plus-w-sidebar").press(forDuration: 1)
        let other = app.buttons["New Session as Personal"]
        waitFor(other)
        other.tap()
        waitForTheNewConversation()
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertFalse(created.label.contains("account"), created.label)
    }

    /// More Options…, held on Review's "+": the New session sheet, Review chosen, nothing started yet.
    func testMoreOptionsOpensTheSheetForThatPlace() {
        openSessions()
        plus("plus-a-review").press(forDuration: 1)
        let more = app.buttons["More Options…"]
        waitFor(more)
        more.tap()
        waitFor(element("new-session-start"))
        let place = element("place-a-review")
        waitFor(place)
        XCTAssertTrue(place.isSelected, "Review isn't the chosen place")
        XCTAssertTrue(element("kind-claude").isSelected, "the sheet isn't on a Claude session")
        XCTAssertFalse(element("session-s-new-101").exists, "something started before Start")
    }

    /// The head's own menu (held on the head) offers the same, and its New Session starts at once too.
    func testAHeadsContextMenuStartsAtOnce() {
        openSessions()
        let head = element("workspace-w-main")
        waitFor(head)
        head.press(forDuration: 1.2)
        // Main's sessions are on the default account: a tap's account, named under New Session.
        let start = app.buttons["New Session, Personal"]
        waitFor(start)
        XCTAssertTrue(app.buttons["Rename…"].exists, "not the head's menu")
        for item in ["New Session as Work", "New Terminal", "More Options…", "New Activity…"] {
            XCTAssertTrue(app.buttons[item].exists, "the head's menu has no \(item)")
        }
        shot("24d-head-context-menu")
        start.tap()
        waitForTheNewConversation()
    }

    // MARK: A slow computer

    /// The Darwin notification that lets this launch's slow computer answer `created` (`answerTheCreate`).
    private var createSignal = ""

    /// The list, on a computer that answers a new session's `created` only once the test posts `createSignal`.
    private func openSessionsOnASlowComputer() {
        createSignal = "dev.useatelier.ios.ui-tests.create.\(UUID().uuidString)"
        openSessions(extra: ["-FakeHostCreateSignal", createSignal])
    }

    /// Taps `plus` and returns once the computer holds the create it sent.
    private func tapAndWaitForTheCreate(_ plus: XCUIElement) {
        let held = XCTDarwinNotificationExpectation(notificationName: "\(createSignal).held")
        plus.tap()
        wait(for: [held], timeout: 10)
    }

    /// The slow computer answers now; then `stays` holds for a while (the answer and a push would both be over within
    /// a second).
    private func answerTheCreate(thenExpect what: String, _ stays: @escaping () -> Bool) {
        notify_post(createSignal)
        let until = Date().addingTimeInterval(4)
        while Date() < until {
            XCTAssertTrue(stays(), "the new session took over \(what)")
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    /// While the computer starts the session, the "+" says so and a second tap sends nothing; once it answers, the
    /// one session opens.
    func testATappedPlusStartsOneSessionOnly() {
        openSessionsOnASlowComputer()
        let main = plus("plus-w-main")
        tapAndWaitForTheCreate(main)
        XCTAssertEqual(main.value as? String, "Starting", "the + doesn't say the session is starting")
        shot("24c-head-plus-starting")
        let second = XCTDarwinNotificationExpectation(notificationName: "\(createSignal).held")
        second.isInverted = true
        main.tap()
        wait(for: [second], timeout: 3)
        notify_post(createSignal)
        waitForTheNewConversation()
        back()
        scrollTo("session-s-new-101")
        XCTAssertFalse(element("session-s-new-102").exists, "a second session started")
        waitUntil({ main.value as? String != "Starting" }, "the + still says starting")
    }

    /// A slow computer answers while Settings is up: Settings stays, nothing opens behind it or once it closes, and
    /// the new session's row shows in the list.
    func testASlowInstantStartLeavesSettingsUp() {
        openSessionsOnASlowComputer()
        tapAndWaitForTheCreate(plus("plus-w-main"))
        element("open-settings").tap()
        let done = element("settings-done")
        waitFor(done)
        answerTheCreate(thenExpect: "Settings") { done.exists && !self.aSessionShows }
        done.tap()
        waitUntil({ !done.exists }, "Settings stayed")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertFalse(aSessionShows, "the new session opened later")
        scrollTo("session-s-new-101")
    }

    /// A slow computer answers once the person has opened another session: that one stays in front, and the new
    /// session's row shows in the list.
    func testASlowInstantStartLeavesAnotherSessionInFront() {
        openSessionsOnASlowComputer()
        tapAndWaitForTheCreate(plus("plus-w-main"))
        scrollTo("session-s-dev").tap()
        let title = element("terminal-title")
        waitUntil({ title.exists && title.label.contains("dev server") }, "dev server's terminal didn't open")
        answerTheCreate(thenExpect: "dev server's terminal") { title.exists && title.label.contains("dev server") }
        back()
        scrollTo("session-s-new-101")
    }

    /// The computer refuses: a toast says what it said, and nothing opens.
    func testARefusedStartSaysWhy() {
        openSessions(extra: ["-FakeHostRefusesCreate", "YES"])
        plus("plus-w-main").tap()
        let toast = element("toast")
        waitFor(toast, timeout: 10)
        XCTAssertTrue(toast.label.contains("The project's folder is missing."), toast.label)
        XCTAssertFalse(aSessionShows, "a session opened")
        XCTAssertFalse(element("session-s-new-101").exists, "a session started")
    }
}
