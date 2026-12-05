import notify
import XCTest

/// A head's "+" (a window's, a workspace's, an activity's): a tap opens the New session sheet for its place, on the
/// account most likely there (its sessions', else the nearest ones'), with an optional name; held, it offers a Claude
/// session at once (on that account, or another), a terminal and a new place. A slow computer's session opens only if
/// the person stayed on the list. The bar's "+" opens the same sheet already filled (where the person was last, else
/// the workspace in front), each choice saying why, with pickers to change them and recent places to start in at once;
/// held, it offers the menu it always had.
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

    /// Holds `plus` and picks its menu's first item, a Claude session there at once.
    private func startAtOnce(_ plus: XCUIElement) {
        plus.press(forDuration: 1)
        let item = app.buttons.matching(NSPredicate(format: "label == 'New Session' OR label BEGINSWITH 'New Session, '"))
            .firstMatch
        waitFor(item)
        item.tap()
    }

    /// Waits for the new session's conversation, checking at every look that no sheet or menu came up instead.
    private func waitForTheNewConversation(timeout: TimeInterval = 10, file: StaticString = #filePath,
                                           line: UInt = #line) {
        let title = element("conversation-title")
        let deadline = Date().addingTimeInterval(timeout)
        while !(title.exists && title.label.contains("New session")), Date() < deadline {
            XCTAssertFalse(element("new-session-start").exists, "the New session sheet came up", file: file, line: line)
            XCTAssertFalse(app.buttons["New Terminal"].exists, "a menu came up", file: file, line: line)
        }
        XCTAssertTrue(title.exists && title.label.contains("New session"), "the new session didn't open", file: file,
                      line: line)
    }

    // MARK: A tap

    /// A new, empty activity in Sidebar v2, whose own session is on Work: a tap on its "+" opens the sheet for it, on
    /// Work ("like the sessions in Sidebar v2"), with no other places to start in and no keyboard until the name field
    /// is tapped. A name typed there, then Return, starts the session named so, in the activity, on Work.
    func testAHeadsPlusOpensTheSheetForItsPlaceToNameTheSession() {
        openSessions()
        plus("plus-w-sidebar").press(forDuration: 1)
        waitFor(app.buttons["New Activity…"])
        app.buttons["New Activity…"].tap()
        let placeName = app.textFields["place-name-field"]
        waitFor(placeName)
        element("place-name-confirm").tap()
        plus("plus-a-new-101").tap()
        let start = element("new-session-start")
        waitFor(start)
        waitUntil({ start.isEnabled }, "Start stayed disabled")
        XCTAssertEqual(start.label, "Start in New activity")
        XCTAssertTrue(element("new-session-place").label.contains("New activity"), element("new-session-place").label)
        let account = element("new-session-account")
        waitFor(account)
        XCTAssertTrue(account.label.contains("Work"), account.label)
        XCTAssertTrue(account.label.contains("like the sessions in Sidebar v2"), account.label)
        let recents = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'new-session-recent-'"))
        XCTAssertEqual(recents.count, 0, "a head's sheet offers other places")
        XCTAssertEqual(app.keyboards.count, 0, "the keyboard came up by itself")
        XCTAssertFalse(element("session-s-new-101").exists, "something started before Start")
        shot("24a-head-plus-sheet")
        let name = element("new-session-name")
        name.tap()
        name.typeText("Fix the login\n")
        let title = element("conversation-title")
        waitUntil(timeout: 10, { title.exists && title.label.contains("Fix the login") },
                  "the new session didn't open with its name")
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertTrue(created.label.contains("Fix the login"), created.label)
        XCTAssertTrue(created.label.contains("account Work"), created.label)
        // In the new activity: below its head.
        let activity = element("activity-a-new-101")
        waitFor(activity)
        XCTAssertGreaterThan(created.frame.minY, activity.frame.maxY, "the new session isn't in the new activity")
    }

    /// Held, Sidebar v2's "+" starts at once, on Work, the account Sidebar v2's sessions use.
    func testATapStartsOnTheAccountThePlaceShares() {
        openSessions()
        startAtOnce(plus("plus-w-sidebar"))
        waitForTheNewConversation()
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertTrue(created.label.contains("account Work"), created.label)
    }

    /// The accounts come with the usage, here long after the sessions: a tap on Sidebar v2's "+" before then waits for
    /// them, the "+" saying it is starting, and the session starts on Work, the account Sidebar v2's sessions share,
    /// not on the default one for want of a list.
    func testATapBeforeTheAccountsComeWaitsForThem() {
        openSessions(extra: ["-FakeHostUsageLag", "30000", "-LinkWaitSeconds", "90"])
        let sidebar = plus("plus-w-sidebar")
        startAtOnce(sidebar)
        // Checked after the tap: a test too slow for the usage's lag fails here rather than test nothing. The control
        // center's accounts row shows once the accounts have come.
        XCTAssertFalse(element("accounts-row").exists, "the accounts came before the tap")
        XCTAssertEqual(sidebar.value as? String, "Starting", "the + doesn't say the session is starting")
        XCTAssertFalse(element("session-s-new-101").exists, "the session started before the accounts came")
        waitFor(element("accounts-row"), timeout: 40)
        waitForTheNewConversation(timeout: 15)
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertTrue(created.label.contains("account Work"), created.label)
    }

    /// A computer that lists no accounts within a link's wait (3 s here) isn't waited for any longer: a tap's session
    /// starts then, on the default account, and the sheet's Start comes within as long.
    func testNoAccountsAreWaitedForLongerThanALink() {
        openSessions(extra: ["-FakeHostUsageLag", "600000", "-LinkWaitSeconds", "3"])
        startAtOnce(plus("plus-w-sidebar"))
        waitForTheNewConversation(timeout: 15)
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertFalse(created.label.contains("account"), created.label)
        scrollToTop()
        openTheSheet()
        XCTAssertFalse(element("new-session-account").exists, "an account row without accounts")
    }

    // MARK: Held

    /// Held, Sidebar v2's "+" offers, in this order: a session at once (its account under it, read with it), the other
    /// account, a terminal, and a new activity; not the sheet, which its tap opens. Its own menu, not the head's (no
    /// Rename). New Terminal starts one there at once.
    func testHoldingAHeadsPlusOffersTheRest() {
        openSessions()
        plus("plus-w-sidebar").press(forDuration: 1)
        let items = ["New Session, Work", "New Session as Personal", "New Terminal", "New Activity…"]
        waitFor(app.buttons[items[0]])
        for item in items { XCTAssertTrue(app.buttons[item].exists, "the menu has no \(item)") }
        XCTAssertFalse(app.buttons["More Options…"].exists, "the + offers the sheet its tap opens")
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

    /// A tap on Review's "+": the New session sheet, Review chosen (its picker marks it), nothing started yet.
    func testATapOpensTheSheetForThatPlace() {
        openSessions()
        plus("plus-a-review").tap()
        let start = element("new-session-start")
        waitFor(start)
        XCTAssertEqual(start.label, "Start in Review")
        XCTAssertTrue(element("kind-claude").isSelected, "the sheet isn't on a Claude session")
        let row = element("new-session-place")
        XCTAssertTrue(row.label.contains("Review"), row.label)
        row.tap()
        let place = element("place-a-review")
        waitFor(place)
        XCTAssertTrue(place.isSelected, "Review isn't the chosen place")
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

    /// Starts a session at once from `plus` (held) and returns once the computer holds the create it sent.
    private func tapAndWaitForTheCreate(_ plus: XCUIElement) {
        let held = XCTDarwinNotificationExpectation(notificationName: "\(createSignal).held")
        startAtOnce(plus)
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

    /// While the computer starts the session, the "+" says so and a tap on it does nothing (no sheet, nothing sent);
    /// once it answers, the one session opens.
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
        XCTAssertFalse(element("new-session-start").exists, "a tap on the busy + opened the sheet")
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

    /// The computer refuses: a toast says what it said, nothing opens, and the "+" is free again.
    func testARefusedStartSaysWhy() {
        openSessions(extra: ["-FakeHostRefusesCreate", "YES"])
        let main = plus("plus-w-main")
        startAtOnce(main)
        let toast = element("toast")
        waitFor(toast, timeout: 10)
        XCTAssertTrue(toast.label.contains("The project's folder is missing."), toast.label)
        XCTAssertFalse(aSessionShows, "a session opened")
        XCTAssertFalse(element("session-s-new-101").exists, "a session started")
        waitUntil({ main.value as? String != "Starting" }, "the + still says starting")
    }

    // MARK: The bar's "+"

    /// The bar's "+", ready for a tap.
    private func barsPlus() -> XCUIElement {
        let plus = element("new-session")
        waitFor(plus)
        waitUntil({ plus.isEnabled }, "the bar's + stayed disabled")
        return plus
    }

    /// The New session sheet, from a tap on the bar's "+", ready to start: returns its Start.
    @discardableResult
    private func openTheSheet() -> XCUIElement {
        barsPlus().tap()
        let start = element("new-session-start")
        waitFor(start)
        waitUntil({ start.isEnabled }, "Start stayed disabled")
        return start
    }

    /// The new Claude session's conversation, once the computer has started it (the sheet goes on the way).
    private func waitForItsConversation() {
        let title = element("conversation-title")
        waitUntil(timeout: 10, { title.exists && title.label.contains("New session") }, "the new session didn't open")
    }

    /// A tap on the bar's "+": the sheet comes up filled, each choice saying why (a fresh phone remembers nothing, so
    /// the workspace in front; Sidebar v2's sessions are all on Work). Start, the one more tap, starts it there.
    func testTheBarsPlusOpensTheSheetAlreadyFilled() {
        openSessions()
        let start = openTheSheet()
        let place = element("new-session-place")
        waitFor(place)
        XCTAssertTrue(place.label.contains("Sidebar v2") && place.label.contains("in front"), place.label)
        let account = element("new-session-account")
        waitFor(account)
        XCTAssertTrue(account.label.contains("Work") && account.label.contains("like the other sessions here"),
                      account.label)
        XCTAssertEqual(start.label, "Start in Sidebar v2")
        XCTAssertFalse(element("new-session-warning").exists, "Work isn't near its limit")
        shot("24-new-session")
        start.tap()
        waitForItsConversation()
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertTrue(created.label.contains("account Work"), created.label)
    }

    /// A session opened on the phone is where the person was last: the sheet starts there next time.
    func testTheSheetRemembersWhereYouWere() {
        openSessions()
        scrollTo("session-s-limits").tap()
        let title = element("conversation-title")
        waitUntil(timeout: 10, { title.exists && title.label.contains("Rate limits per room") },
                  "Rate limits per room didn't open")
        back()
        scrollToTop()
        openTheSheet()
        let place = element("new-session-place")
        waitFor(place)
        XCTAssertTrue(place.label.contains("relay") && place.label.contains("where you were last"), place.label)
        XCTAssertEqual(element("new-session-start").label, "Start in relay")
    }

    /// The place's row opens its picker, a tap there chooses and comes back; the account follows the place (Main's
    /// sessions are on the default one) until one is picked by hand, which then starts the session.
    func testPickingAnotherPlaceAndAccount() {
        openSessions()
        let start = openTheSheet()
        element("new-session-place").tap()
        let main = element("place-w-main")
        waitFor(main)
        XCTAssertTrue(element("place-w-sidebar").isSelected, "the picker doesn't mark the current place")
        shot("24e-place-picker")
        main.tap()
        let place = element("new-session-place")
        waitUntil({ place.exists && place.label.contains("Main") }, "Main wasn't chosen")
        let account = element("new-session-account")
        XCTAssertTrue(account.label.contains("Personal") && account.label.contains("default"), account.label)
        XCTAssertEqual(start.label, "Start in Main")
        account.tap()
        let work = element("account-a-work")
        waitFor(work)
        XCTAssertTrue(element("account-a-me").isSelected, "the picker doesn't mark the current account")
        shot("24f-account-picker")
        work.tap()
        waitUntil({ account.exists && account.label.contains("Work") }, "Work wasn't chosen")
        start.tap()
        waitForItsConversation()
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertTrue(created.label.contains("account Work"), created.label)
    }

    /// An account picked by hand stays when the place changes: Work picked in Sidebar v2 (where it is also the one
    /// suggested), then Main, whose sessions would take the default one. The session starts in Main on Work.
    func testAnAccountPickedByHandStaysAcrossPlaces() {
        openSessions()
        let start = openTheSheet()
        let account = element("new-session-account")
        waitFor(account)
        account.tap()
        let work = element("account-a-work")
        waitFor(work)
        work.tap()
        waitUntil({ account.exists && account.label.contains("Work") }, "Work wasn't chosen")
        element("new-session-place").tap()
        let main = element("place-w-main")
        waitFor(main)
        main.tap()
        let place = element("new-session-place")
        waitUntil({ place.exists && place.label.contains("Main") }, "Main wasn't chosen")
        XCTAssertTrue(account.label.contains("Work"), account.label)
        XCTAssertEqual(start.label, "Start in Main")
        start.tap()
        waitForItsConversation()
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertTrue(created.label.contains("account Work"), created.label)
    }

    /// The accounts come with the usage, here long after the sessions: until then the sheet starts no Claude session
    /// (Start and the recent places wait), since it can't tell which account the place takes. A terminal needs none.
    /// Once they come, the account row shows Work and Start is there.
    func testTheSheetWaitsForTheAccounts() {
        openSessions(extra: ["-FakeHostUsageLag", "30000", "-LinkWaitSeconds", "90"])
        barsPlus().tap()
        let start = element("new-session-start")
        let relay = element("new-session-recent-p-relay")
        waitFor(start)
        waitFor(relay)
        // Checked once the sheet is up: a test too slow for the usage's lag fails here rather than test nothing.
        XCTAssertFalse(element("new-session-account").exists, "the accounts came before the sheet")
        XCTAssertFalse(start.isEnabled, "Start doesn't wait for the accounts")
        XCTAssertFalse(relay.isEnabled, "a recent place doesn't wait for the accounts")
        element("kind-terminal").tap()
        waitUntil({ start.isEnabled && relay.isEnabled }, "a terminal waits for the accounts")
        element("kind-claude").tap()
        waitUntil({ !start.isEnabled }, "Start doesn't wait for the accounts")
        let account = element("new-session-account")
        waitFor(account, timeout: 40)
        XCTAssertTrue(account.label.contains("Work"), account.label)
        waitUntil({ start.isEnabled && relay.isEnabled }, "Start didn't come with the accounts")
    }

    /// The refusal under Start or a recent place, within the sheet's visible part; the sheet stays and nothing opens.
    private func expectTheRefusalInView(file: StaticString = #filePath, line: UInt = #line) {
        let error = element("new-session-error")
        waitFor(error, timeout: 10, file: file, line: line)
        XCTAssertEqual(error.label, "The project's folder is missing.", file: file, line: line)
        let visible = app.scrollViews.firstMatch.frame.intersection(app.windows.firstMatch.frame)
        waitUntil({ error.isHittable && visible.contains(error.frame) },
                  "the refusal is out of view: \(error.frame) in \(visible)", file: file, line: line)
        XCTAssertTrue(element("new-session-start").exists, "the sheet went", file: file, line: line)
        XCTAssertFalse(aSessionShows, "a session opened", file: file, line: line)
        XCTAssertFalse(element("session-s-new-101").exists, "a session started", file: file, line: line)
    }

    /// The computer refuses what the sheet starts: its words show right under Start, in view even with the warning
    /// above it (the half-height sheet's longest case), and the sheet stays. A recent place refused says so the same
    /// way, in a sheet opened again.
    func testARefusedStartInTheSheetSaysWhy() {
        openSessions(extra: ["-FakeHostRefusesCreate", "YES", "-FakeHostWorkFiveHour", "93"])
        let start = openTheSheet()
        waitFor(element("new-session-warning"))
        start.tap()
        expectTheRefusalInView()
        shot("24o-new-session-refused")
        app.buttons["Cancel"].tap()
        waitUntil({ !self.element("new-session-start").exists }, "the sheet stayed")
        openTheSheet()
        XCTAssertFalse(element("new-session-error").exists, "a new sheet shows the last one's refusal")
        let relay = element("new-session-recent-p-relay")
        waitFor(relay)
        // Wholly in sight, as a person sees it before a tap: the sheet pulled up while the pills are under its edge.
        let window = app.windows.firstMatch.frame
        for _ in 0..<4 where !(relay.isHittable && window.contains(relay.frame)) {
            app.scrollViews.firstMatch.swipeUp(velocity: .slow)
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        }
        XCTAssertTrue(window.contains(relay.frame), "relay's pill never came into view: \(relay.frame)")
        relay.tap()
        expectTheRefusalInView()
        shot("24p-new-session-refused-recent")
    }

    /// The largest text, Start reached by scrolling: the refusal still shows in view under it.
    func testARefusedStartAtTheLargestTextSaysWhy() {
        openSessions(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
                             "-FakeHostRefusesCreate", "YES", "-FakeHostWorkFiveHour", "93"])
        openTheSheet()
        scrollTo("new-session-start", in: app.scrollViews.firstMatch).tap()
        expectTheRefusalInView()
        shot("24q-new-session-refused-large-text")
    }

    /// Or start in: the places of the most recently active sessions, never the one chosen; a tap on one starts there
    /// at once, as Start would.
    func testARecentPlaceStartsThere() {
        openSessions()
        openTheSheet()
        let relay = element("new-session-recent-p-relay")
        waitFor(relay)
        XCTAssertTrue(element("new-session-recent-p-mobile").exists, "mobile isn't offered")
        XCTAssertTrue(element("new-session-recent-a-review").exists, "Review isn't offered")
        XCTAssertFalse(element("new-session-recent-w-sidebar").exists, "the chosen place is offered again")
        relay.tap()
        waitForItsConversation()
        back()
        let created = scrollTo("session-s-new-101")
        // relay's sessions aren't all on one account: the default one, which no row names.
        XCTAssertFalse(created.label.contains("account"), created.label)
        let head = element("project-head-p-relay")
        XCTAssertTrue(head.exists && head.frame.maxY < created.frame.minY, "the new session isn't under relay's head")
        let next = element("project-head-p-mobile")
        if next.exists { XCTAssertLessThan(created.frame.maxY, next.frame.minY, "the new session isn't in relay") }
    }

    /// While the sheet is up, sessions elsewhere finish their turn or ask (Review's, then relay's), which changes the
    /// places the computer was active in last: the pills (a tap starts there at once) and the place hold still, never
    /// moving under a finger. A sheet opened afterwards shows the new order.
    func testTheSheetHoldsStillWhileTheComputerChanges() {
        let signal = "dev.useatelier.ios.ui-tests.script.\(UUID().uuidString)"
        openSessions(extra: ["-FakeHostScript", "states", "-FakeHostScriptDelay", "500", "-FakeHostScriptSignal", signal])
        openTheSheet()
        let place = element("new-session-place")
        let pills = ["p-relay", "p-mobile", "a-review"].map { element("new-session-recent-\($0)") }
        for pill in pills { waitFor(pill) }
        // Once the sheet's rows have risen into place.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let label = place.label
        let frames = pills.map(\.frame)
        notify_post(signal)
        // Review's session finishes 0.5 s after the signal, relay's asks 2 s later.
        let until = Date().addingTimeInterval(4.5)
        while Date() < until {
            XCTAssertEqual(pills.map(\.frame), frames, "a pill moved under the finger")
            XCTAssertEqual(place.label, label, "the place changed under the finger")
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        app.buttons["Cancel"].tap()
        waitUntil({ !self.element("new-session-start").exists }, "the sheet stayed")
        // The changes did come: relay's session asks, and a new sheet puts the places active last first.
        let limits = scrollTo("session-s-limits")
        XCTAssertTrue(limits.label.contains("Has a question"), limits.label)
        openTheSheet()
        let order = ["p-relay", "a-review", "p-mobile"].map { element("new-session-recent-\($0)") }
        for pill in order { waitFor(pill) }
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let lefts = order.map(\.frame.minX)
        XCTAssertEqual(lefts, lefts.sorted(), "a new sheet doesn't show the latest activity first: \(lefts)")
    }

    /// Work near its 5-hour limit: the sheet still chooses it (never a silent switch), says so, and offers the other
    /// account in one tap.
    func testAnAccountNearItsLimitIsOnlyWarned() {
        openSessions(extra: ["-FakeHostWorkFiveHour", "93"])
        openTheSheet()
        let warning = element("new-session-warning")
        waitFor(warning)
        XCTAssertEqual(warning.label, "Work has used 93% of its 5-hour limit.")
        let account = element("new-session-account")
        XCTAssertTrue(account.label.contains("Work"), account.label)
        let other = element("new-session-use-other")
        XCTAssertEqual(other.label, "Use Personal")
        shot("24g-near-limit")
        other.tap()
        waitUntil({ account.label.contains("Personal") }, "the other account wasn't chosen")
        waitUntil({ !warning.exists }, "the warning stayed")
    }

    /// Terminal chosen: no account to start it on, so no account row and no warning, even with Work near its limit.
    func testATerminalNeedsNoAccount() {
        openSessions(extra: ["-FakeHostWorkFiveHour", "93"])
        let start = openTheSheet()
        let account = element("new-session-account")
        waitFor(account)
        waitFor(element("new-session-warning"))
        element("kind-terminal").tap()
        waitUntil({ !account.exists }, "a terminal offers an account")
        XCTAssertFalse(element("new-session-warning").exists, "a terminal warns about an account")
        XCTAssertEqual(start.label, "Open terminal in Sidebar v2")
    }

    /// One account on the computer: nothing to choose, so no account row in the sheet, and a head's "+" held names
    /// no account under New Session and offers no New Session as….
    func testOneAccountShowsNoAccountRow() {
        openSessions(extra: ["-FakeHostOneAccount", "YES"])
        // The accounts come with the usage, after the state: the control center's accounts row shows them.
        waitFor(element("accounts-row"))
        openTheSheet()
        XCTAssertFalse(element("new-session-account").waitForExistence(timeout: 2), "one account has a row")
        XCTAssertFalse(element("new-session-warning").exists)
        app.buttons["Cancel"].tap()
        waitUntil({ !self.element("new-session-start").exists }, "the sheet stayed")
        plus("plus-w-sidebar").press(forDuration: 1)
        waitFor(app.buttons["New Terminal"])
        XCTAssertTrue(app.buttons["New Session"].exists, "New Session names an account")
        let startAs = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'New Session as'"))
        XCTAssertEqual(startAs.count, 0, "one account is offered as another")
    }

    /// A light theme: the sheet and its pickers wear it (dark words on a light sheet), the warning included.
    func testTheSheetInALightTheme() {
        openSessions(extra: ["-FakeHostTheme", "daylight", "-FakeHostWorkFiveHour", "93"])
        openTheSheet()
        waitFor(element("new-session-warning"))
        // The half-height sheet covers the screen's bottom: beside Start, its side margin is the sheet's own background.
        let window = app.windows.firstMatch.frame
        let margin = ScreenPixels.levels(in: CGRect(x: window.minX + 2, y: window.maxY - 60, width: 10, height: 56))
            .sorted()
        XCTAssertGreaterThan(margin.isEmpty ? 0 : margin[margin.count / 2], 200, "the sheet isn't light")
        shot("24i-new-session-daylight")
        element("new-session-place").tap()
        waitFor(element("place-w-main"))
        shot("24j-place-picker-daylight")
        // Back from the picker: its own bar, not the list's behind the sheet.
        app.navigationBars["Start in"].buttons.firstMatch.tap()
        element("new-session-account").tap()
        waitFor(element("account-a-work"))
        shot("24k-account-picker-daylight")
    }

    /// The largest text: the sheet's rows grow and wrap within the screen's width, and Start is reached by scrolling.
    func testTheSheetAtTheLargestText() {
        openSessions(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
                            "-FakeHostWorkFiveHour", "93"])
        openTheSheet()
        let window = app.windows.firstMatch.frame
        for id in ["new-session-place", "new-session-account"] {
            let row = element(id)
            waitFor(row)
            XCTAssertLessThanOrEqual(row.frame.maxX, window.maxX, "\(id) runs off the screen")
        }
        shot("24l-new-session-large-text")
        element("new-session-place").tap()
        let main = element("place-w-main")
        waitFor(main)
        XCTAssertLessThanOrEqual(main.frame.maxX, window.maxX, "a place runs off the screen")
        shot("24m-place-picker-large-text")
        // Back from the picker: its own bar, not the list's behind the sheet.
        app.navigationBars["Start in"].buttons.firstMatch.tap()
        let start = scrollTo("new-session-start", in: app.scrollViews.firstMatch)
        XCTAssertLessThanOrEqual(start.frame.maxX, window.maxX, "Start runs off the screen")
        // The other account's button goes under the warning's words: beside them it was squeezed into a circle.
        let warning = element("new-session-warning"), other = element("new-session-use-other")
        XCTAssertGreaterThanOrEqual(other.frame.minY, warning.frame.maxY - 1,
                                    "Use Personal is beside the warning: \(other.frame), \(warning.frame)")
        shot("24n-new-session-large-text-start")
    }

    /// Held, the bar's "+" offers its menu: New Terminal opens the sheet on Terminal, and a closed window picked there
    /// opens with its terminal.
    func testHoldingTheBarsPlusOffersTheMenu() {
        openSessions()
        barsPlus().press(forDuration: 1)
        waitFor(app.buttons["New Terminal"])
        XCTAssertTrue(app.buttons["New Session"].exists)
        // aurora-web is the one open window with workspaces on, so the bar offers it alone.
        XCTAssertTrue(app.buttons["New Workspace…"].exists)
        XCTAssertFalse(app.buttons["New Workspace"].exists)
        shot("40-plus-menu")
        app.buttons["New Terminal"].tap()
        let start = element("new-session-start")
        waitFor(start)
        // The menu chose the kind.
        XCTAssertTrue(element("kind-terminal").isSelected)
        element("new-session-place").tap()
        let notes = scrollTo("project-p-notes", in: app.scrollViews.firstMatch)
        XCTAssertTrue(notes.label.contains("opens its window"), notes.label)
        notes.tap()
        waitUntil({ start.exists && start.label == "Open terminal in notes" }, "notes wasn't chosen")
        shot("24h-new-terminal-elsewhere")
        start.tap()
        waitFor(element("terminal"), timeout: 10)
        waitUntil({ (self.element("terminal").value as? String)?.contains("~/notes") == true },
                  "new terminal not shown")
        back()
        scrollTo("session-s-new-101")
    }
}
