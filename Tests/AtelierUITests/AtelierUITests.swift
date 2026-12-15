import notify
import XCTest

/// The app against its in-app fake host: no network, no Keychain, no app lock, a fresh world each launch. The same
/// tests run on "Atelier Test" (iPhone 17 Pro) and on "Atelier Test Duo" (a folded iPhone Duo, whose window keeps the
/// system's status column on its trailing side: the action rail).
@MainActor
final class AtelierUITests: AtelierUITestCase {
    /// Swipes a row left until its swipe action shows (a swipe made while the list settles can be lost).
    @discardableResult
    private func swipeOpen(_ row: XCUIElement, action id: String, file: StaticString = #filePath,
                           line: UInt = #line) -> XCUIElement {
        let action = element(id)
        for _ in 0..<3 where !action.exists {
            row.swipeLeft()
            _ = action.waitForExistence(timeout: 2)
        }
        waitFor(action, file: file, line: line)
        return action
    }

    /// The text field of the alert on screen.
    private var alertField: XCUIElement { app.alerts.textFields.firstMatch }

    /// What the fake host received so far, by message type (`-FakeHostProbe YES`): its summary
    /// "attach N · input N · …" read field by field, so "follow 1" never matches "follow 12".
    private func probe() -> [String: Int] {
        let probe = element("fake-host-probe")
        guard probe.exists else { return [:] }
        var counts: [String: Int] = [:]
        for field in probe.label.components(separatedBy: " · ") {
            let parts = field.split(separator: " ")
            if parts.count == 2, let count = Int(parts[1]) { counts[String(parts[0])] = count }
        }
        return counts
    }

    private var probeLabel: String {
        let probe = element("fake-host-probe")
        return probe.exists ? probe.label : "no probe"
    }

    // MARK: Conversation helpers

    private var conversationList: XCUIElement { app.collectionViews["conversation-list"] }

    /// Opens a session from the list and waits for its conversation.
    @discardableResult
    private func openConversation(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        scrollTo("session-\(id)", file: file, line: line).tap()
        waitFor(conversationList, timeout: 10, file: file, line: line)
        return conversationList
    }

    /// On screen and hittable. A row the list hasn't laid out yet has no frame, and asking whether it can be hit then
    /// fails the test instead of answering no; so does an entry whose middle is under the navigation bar: an entry
    /// counts only inside `conversationViewport`.
    private func isOnScreen(_ target: XCUIElement) -> Bool {
        guard target.exists else { return false }
        let frame = target.frame
        let area = target.identifier.hasPrefix("entry-") && conversationList.exists
            ? conversationViewport : app.windows.firstMatch.frame
        return !frame.isEmpty && area.contains(CGPoint(x: frame.midX, y: frame.midY)) && target.isHittable
    }

    /// Where the reader sees the conversation: the list below the navigation bar it runs under, above the composer.
    /// Rows often sit half under the bar.
    private var conversationViewport: CGRect {
        let list = conversationList.frame
        let bar = app.navigationBars.firstMatch
        let top = bar.exists ? max(list.minY, bar.frame.maxY) : list.minY
        return CGRect(x: list.minX, y: top, width: list.width, height: max(0, list.maxY - top))
    }

    /// The conversation's `entry-<n>` elements (not their details or code blocks) and where they are, read in one
    /// look at the list.
    private func entryFrames() -> [String: CGRect] {
        guard conversationList.exists, let snapshot = try? conversationList.snapshot() else { return [:] }
        var frames: [String: CGRect] = [:]
        var stack = [snapshot]
        while let next = stack.popLast() {
            if next.identifier.wholeMatch(of: /entry-\d+/) != nil { frames[next.identifier] = next.frame }
            stack += next.children
        }
        return frames
    }

    /// A frame to the quarter point: frames read through accessibility carry floating-point noise
    /// (874.0000000000003), which is no move.
    private func steady(_ frame: CGRect) -> CGRect {
        func quarter(_ value: CGFloat) -> CGFloat { (value * 4).rounded() / 4 }
        return CGRect(x: quarter(frame.minX), y: quarter(frame.minY), width: quarter(frame.width),
                      height: quarter(frame.height))
    }

    /// The numbers of the entries the reader can see: the hittable `entry-<n>` elements.
    private func visibleEntries() -> [Int] {
        let viewport = conversationViewport
        return entryFrames()
            .filter { _, frame in !frame.isEmpty && viewport.contains(CGPoint(x: frame.midX, y: frame.midY)) }
            .compactMap { id, _ in element(id).isHittable ? Int(id.dropFirst("entry-".count)) : nil }
            .sorted()
    }

    /// Waits for the conversation to stop moving: two looks in a row find the same entries in the same places.
    private func settleConversation() {
        var last = entryFrames()
        for _ in 0..<30 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let now = entryFrames()
            if now == last { return }
            last = now
        }
    }

    /// Drags the conversation by 40 % of its height, below the navigation bar, and holds before letting go, so it
    /// doesn't glide on: a swipe's glide would carry an entry past the screen. `older`: toward older entries.
    private func dragConversation(older: Bool) {
        let (from, to): (CGFloat, CGFloat) = older ? (0.45, 0.85) : (0.85, 0.45)
        let start = conversationList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
        let end = conversationList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    /// Flicks the conversation toward older entries, from below the navigation bar. The list runs under the bar, and
    /// XCUITest's own swipe on it can start there, where the bar takes the touch.
    private func flickConversationDown() {
        let start = conversationList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        let end = conversationList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// The conversation is lazy: drags it down (toward older entries), or up when the entry is past the ones on
    /// screen, until the entry can be hit, then waits for the list to stop.
    @discardableResult
    private func scrollToEntry(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(id)
        let n = Int(id.dropFirst("entry-".count).prefix { $0.isNumber }) ?? 0
        var drags = 0
        // A list still moving (a card making way, the composer coming in) has rows XCUITest can't hit-test: it fails
        // the test instead of answering "not hittable". Asked only once it stands still.
        settleConversation()
        while !isOnScreen(target), drags < 40 {
            dragConversation(older: !(visibleEntries().max().map { n > $0 } ?? false))
            settleConversation()
            drags += 1
        }
        XCTAssertTrue(isOnScreen(target), "\(id) never came into view", file: file, line: line)
        settleConversation()
        return target
    }

    // MARK: Pairing

    func testPairingByCode() {
        launch(paired: false)
        waitFor(element("welcome-enter-code"))
        shot("01-welcome")
        element("welcome-enter-code").tap()

        let field = app.textFields["code-field"]
        waitFor(field)
        field.typeText("7k4q-9mxd")
        shot("02-enter-code-partial")
        field.typeText("2htr")
        let pair = element("code-pair")
        XCTAssertTrue(pair.isEnabled)
        shot("03-enter-code-complete")
        pair.tap()

        waitFor(app.staticTexts["Confirm on your computer"])
        // A typed code names no computer, and the handshake doesn't either: the name comes once Allow is chosen.
        XCTAssertTrue(app.staticTexts["In Atelier, choose Allow to pair this iPhone."].exists)
        shot("04-pairing-confirm")
        // "Paired" shows for about a second, too short to rely on under load: check where it leads.
        waitFor(element("computer-name"), timeout: 15)
        XCTAssertEqual(element("computer-name").label, "Studio Mac")
        waitFor(element("session-s-polish"))
    }

    func testNotificationsAreExplainedAfterTheFirstPairing() throws {
        launch(paired: false, notifications: true)
        waitFor(element("welcome-enter-code"))
        element("welcome-enter-code").tap()
        let field = app.textFields["code-field"]
        waitFor(field)
        field.typeText("7K4Q9MXD2HTR")
        element("code-pair").tap()
        let intro = element("notifications-later")
        // A simulator that already answered the system's question doesn't ask again.
        guard intro.waitForExistence(timeout: 15) else {
            shot("05-notifications-not-asked")
            waitFor(element("computer-name"))
            throw XCTSkip("Notifications were already decided on this simulator.")
        }
        XCTAssertTrue(app.staticTexts["Know when a session needs you"].exists)
        XCTAssertTrue(element("notifications-allow").exists)
        shot("05-notifications-intro")
        intro.tap()
        waitFor(element("computer-name"))
        waitUntil({ !self.app.staticTexts["Know when a session needs you"].exists }, "the explanation stayed")
    }

    func testRefusedCodeCharactersAreExplained() {
        launch(paired: false)
        waitFor(element("welcome-enter-code"))
        element("welcome-enter-code").tap()
        let field = app.textFields["code-field"]
        waitFor(field)
        field.typeText("7K4U")
        waitFor(app.staticTexts["“U” isn't used in Atelier codes"])
        XCTAssertFalse(element("code-pair").isEnabled)
    }

    func testDeclinedPairingSaysSo() {
        launch(paired: false)
        waitFor(element("welcome-enter-code"))
        element("welcome-enter-code").tap()
        let field = app.textFields["code-field"]
        waitFor(field)
        field.typeText("DENY00000000")
        element("code-pair").tap()
        waitFor(element("pairing-failed"), timeout: 10)
        XCTAssertTrue(app.staticTexts["Pairing declined"].exists)
        XCTAssertTrue(app.staticTexts["Someone chose Deny on the computer."].exists)
        shot("06-pairing-declined")
        element("pairing-retry").tap()
        waitFor(app.staticTexts["Confirm on your computer"])
    }

    func testPairingLinkFromOutside() throws {
        launch(paired: false)
        waitFor(element("welcome-enter-code"))
        let key = String(repeating: "A", count: 43)
        let link = "atelier://pair?v=1&c=7K4Q9MXD2HTR&r=http%3A%2F%2Flocalhost%3A8787&k=\(key)&n=Studio%20Mac"
        // Opening a URL relaunches the automation session, which can outlast the fake's confirmation: check the
        // outcome, the computer paired and its sessions shown.
        app.open(try XCTUnwrap(URL(string: link)))
        waitFor(element("session-s-polish"), timeout: 15)
        XCTAssertEqual(element("computer-name").label, "Studio Mac")
    }

    // MARK: The control center

    /// Under the computer's name, three counters say what waits: the Claude sessions of the open windows that need
    /// the person (permissions, questions, errors), that work, that are done and unread. Nothing else of theirs shows
    /// until a counter is tapped: no banner, no session listed in the panel.
    func testCountersSayWhatWaits() {
        openSessions()
        let panel = element("control-center")
        waitFor(panel)
        XCTAssertEqual(element("counter-needs").label, "Need you, 4")
        XCTAssertEqual(element("counter-working").label, "Working, 2")
        XCTAssertEqual(element("counter-review").label, "To review, 2")
        XCTAssertFalse(element("waiting-banner").exists)
        // The panel holds the counters and the accounts row, nothing taller: no session rows inside it.
        XCTAssertLessThan(panel.frame.height, 160, "the panel grew: \(panel.frame)")
        XCTAssertFalse(element("glance-needs").exists)
        shot("08b-header")
    }

    /// A tap on Need you opens its popup by the counter, the waits first: a permission is answered right there, and a
    /// tap on a session closes the popup and opens it.
    func testNeedYouPopupAnswersAndOpens() {
        openSessions()
        element("counter-needs").tap()
        let popup = element("glance-needs")
        waitFor(popup)
        let rows = ["s-refactor", "s-migrate", "s-question", "s-pairing"].map { element("glance-row-\($0)") }
        XCTAssertTrue(rows.allSatisfy(\.exists), "rows: \(rows.map(\.exists))")
        // Waits before the error, below the counter; with the room this phone has, all of them in sight, none hidden
        // in the popup's scroll.
        XCTAssertLessThan(rows[2].frame.minY, rows[3].frame.minY)
        XCTAssertGreaterThan(rows[0].frame.minY, element("counter-needs").frame.maxY)
        XCTAssertLessThanOrEqual(rows[3].frame.maxY, popup.frame.maxY + 1, "the last row is cut: \(rows[3].frame)")
        shot("08e-need-you")
        element("glance-allow-s-refactor").tap()
        // The computer works on: the session leaves the popup, and the counter follows.
        waitUntil({ !self.element("glance-row-s-refactor").exists }, "the answered session stayed in the popup")
        waitUntil({ self.element("counter-needs").label == "Need you, 3" }, element("counter-needs").label)
        element("glance-row-s-question").tap()
        waitFor(app.collectionViews["conversation-list"], timeout: 10)
        XCTAssertFalse(element("glance-needs").exists)
    }

    /// To review lists the sessions done and unread; a tap opens one. A tap outside closes it, opening nothing.
    func testReviewPopupOpensASession() {
        openSessions()
        element("counter-review").tap()
        waitFor(element("glance-review"))
        XCTAssertTrue(element("glance-row-s-docs").exists)
        XCTAssertTrue(element("glance-row-s-flaky").exists)
        shot("08f-to-review")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        waitUntil({ !self.element("glance-review").exists }, "the popup stayed")
        XCTAssertFalse(app.collectionViews["conversation-list"].exists)
        element("counter-review").tap()
        waitFor(element("glance-review"))
        element("glance-row-s-flaky").tap()
        waitFor(app.collectionViews["conversation-list"], timeout: 10)
    }

    /// A popup whose sessions all leave (the computer moved them on) closes by itself, and its counter, now zero, turns
    /// grey and takes no tap.
    func testAPopupWhoseSessionsLeaveCloses() {
        // "Snapshot tests for rows" finishes, then "Rate limits per room" asks a question: Working empties.
        openSessions(extra: ["-FakeHostScript", "states", "-FakeHostScriptSignal", "control-states",
                             "-FakeHostScriptDelay", "500"])
        element("counter-working").tap()
        waitFor(element("glance-working"))
        XCTAssertTrue(element("glance-row-s-tests").exists)
        notify_post("control-states")
        waitUntil(timeout: 12, { !self.element("glance-working").exists }, "the empty popup stayed up")
        XCTAssertEqual(element("counter-working").label, "Working, 0")
        XCTAssertFalse(element("counter-working").isEnabled, "a zero counter still takes taps")
    }

    /// A link that opens a session while a counter's popup is up takes the popup down for good: back on the list, it
    /// doesn't come up again by itself.
    func testALinkClosesTheCountersPopup() throws {
        let computer = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        openSessions(extra: ["-FakeHostComputerID", computer])
        element("counter-review").tap()
        waitFor(element("glance-review"))
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "atelier://open?c=\(computer)&s=s-docs")))
        waitFor(app.collectionViews["conversation-list"], timeout: 10)
        XCTAssertFalse(element("glance-review").exists, "the popup stayed over the session")
        back()
        waitFor(element("counter-review"))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertFalse(element("glance-review").exists, "the popup came back by itself")
    }

    /// With every window closed on the computer, the accounts still show, under counters at zero.
    func testAccountsShowWithNoWindowOpen() {
        launch(paired: true, extra: ["-FakeHostNoWindows", "YES"])
        waitFor(element("no-windows"), timeout: 10)
        waitFor(element("accounts-row"))
        XCTAssertEqual(element("counter-needs").label, "Need you, 0")
        XCTAssertFalse(element("counter-needs").isEnabled)
    }

    /// At the largest text the panel stays a panel: the counters keep to their columns and the popup to the screen.
    func testControlCenterAtTheLargestText() {
        launch(paired: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let panel = element("control-center")
        waitFor(panel, timeout: 10)
        waitFor(element("accounts-row"))
        let window = app.windows.firstMatch.frame
        XCTAssertLessThan(panel.frame.height, 300, "the panel grew: \(panel.frame)")
        for kind in ["needs", "working", "review"] {
            XCTAssertTrue(panel.frame.contains(element("counter-\(kind)").frame), "counter-\(kind) spills out")
        }
        shot("08j-control-center-xxxl")
        element("counter-needs").tap()
        let popup = element("glance-needs")
        waitFor(popup)
        // At these sizes it comes up as a sheet: read where it rests, not where it slides in from.
        var frame = popup.frame
        waitUntil({
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            defer { frame = popup.frame }
            return popup.frame == frame
        }, "the popup never came to rest")
        shot("08k-need-you-xxxl")
        XCTAssertLessThanOrEqual(popup.frame.maxY, window.maxY + 1, "the popup runs off the screen: \(popup.frame)")
        XCTAssertLessThanOrEqual(popup.frame.maxX, window.maxX + 1, "the popup runs off the screen: \(popup.frame)")
    }

    /// Folded, the Claude accounts take one row: each account's dot and the busiest one. A tap unfolds a usage ring
    /// per account, and the phone remembers it unfolded.
    func testAccountsUnfoldIntoRings() {
        openSessions()
        let row = element("accounts-row")
        XCTAssertEqual(row.value as? String, "folded")
        XCTAssertTrue(row.label.contains("Work at 82 percent of 5 hours"), row.label)
        XCTAssertFalse(element("account-tile-a-work").exists)
        row.tap()
        waitFor(element("account-tile-a-work"))
        XCTAssertTrue(element("account-tile-a-me").exists)
        XCTAssertTrue(element("account-tile-a-me").label.contains("5 hours: 34 percent"), element("account-tile-a-me").label)
        XCTAssertEqual(row.value as? String, "unfolded")
        shot("08g-accounts")
        app.terminate()
        openSessions(accountsUnfolded: nil)
        waitFor(element("account-tile-a-work"))
        row.tap()
        waitUntil({ !self.element("account-tile-a-work").exists }, "the accounts row didn't fold")
        XCTAssertEqual(row.value as? String, "folded")
    }

    /// An account's tile opens its details: both limits and when they reset, then the sessions on it, each opening.
    func testAccountSheetShowsLimitsAndSessions() {
        openSessions(accountsUnfolded: true)
        element("account-tile-a-work").tap()
        waitFor(element("account-sheet"))
        let five = element("account-limit-5h")
        XCTAssertTrue(five.label.contains("82 percent"), five.label)
        // Counted from the fake computer's start, rounded up: 47 minutes, or 46 once a minute has gone by.
        XCTAssertTrue(five.label.contains("resets in 47 minutes") || five.label.contains("resets in 46 minutes"),
                      five.label)
        XCTAssertTrue(element("account-limit-7d").label.contains("40 percent"))
        XCTAssertTrue(element("account-session-s-refactor").exists)
        XCTAssertFalse(element("account-session-s-polish").exists, "a default-account session listed under Work")
        shot("08h-account")
        element("account-session-s-limits").tap()
        waitFor(app.collectionViews["conversation-list"], timeout: 10)
        XCTAssertFalse(element("account-sheet").exists)
    }

    /// With more than three accounts the rings shrink, three to a row, and the row names the worst case: an account
    /// at its limit, in rose, with when it comes back.
    func testManyAccountsShowTheWorstCase() {
        openSessions(extra: ["-FakeHostManyAccounts", "YES"])
        let row = element("accounts-row")
        XCTAssertTrue(row.label.contains("Acme at its limit, back in 38 minutes")
                      || row.label.contains("Acme at its limit, back in 37 minutes"), row.label)
        row.tap()
        let ids = ["a-me", "a-work", "a-acme", "a-studio", "a-research", "a-side"]
        waitFor(element("account-tile-a-side"))
        XCTAssertTrue(ids.allSatisfy { self.element("account-tile-\($0)").exists })
        // VoiceOver says which one is spent, and when it comes back.
        let acme = element("account-tile-a-acme").label
        XCTAssertTrue(acme.contains("at its limit, back in"), acme)
        // Three to a row.
        XCTAssertEqual(element("account-tile-a-studio").frame.minX, element("account-tile-a-me").frame.minX, accuracy: 1)
        XCTAssertGreaterThan(element("account-tile-a-studio").frame.minY, element("account-tile-a-me").frame.maxY)
        shot("08i-many-accounts")
    }

    func testScannerWithoutCameraOffersTheCode() {
        launch(paired: false)
        waitFor(element("welcome-scan"))
        element("welcome-scan").tap()
        // The Simulator has no camera.
        waitFor(element("scanner-unavailable"))
        shot("07-scanner-no-camera")
        app.buttons["Enter code instead"].tap()
        waitFor(app.textFields["code-field"])
    }

    // MARK: The sidebar on the phone

    func testSessionsMirrorTheSidebar() {
        openSessions()
        // The header: the state is the dot on the computer's icon, which VoiceOver reads after the name (the name
        // once, the state once: the words under the name while it isn't online are the icon's, not read again); the
        // control center sits under the name.
        XCTAssertEqual(element("computer-name").label, "Studio Mac")
        XCTAssertEqual(element("connection-status").label, "Online")
        XCTAssertFalse(element("connection-words").exists)
        XCTAssertTrue(element("control-center").exists)
        XCTAssertTrue(element("project-head-p-aurora").exists)
        XCTAssertTrue(element("workspace-w-main").exists)
        // Section labels as the desktop's: the name alone, no count.
        XCTAssertEqual(element("section-idle").label, "Idle")
        // Main's rows: a pinned idle session in bypass mode, a session to resume, a dev server with its port.
        let polish = element("session-s-polish")
        XCTAssertTrue(polish.label.contains("pinned"))
        XCTAssertTrue(polish.label.contains("bypassing permissions"))
        XCTAssertTrue(polish.label.contains("3h ago"))
        XCTAssertTrue(polish.label.contains("profile bash"))
        // As on the desktop, the rows leave the model and its context to the session's own screen.
        XCTAssertFalse(polish.label.contains("Opus"))
        XCTAssertFalse(polish.label.contains("context"))
        XCTAssertTrue(element("resume-r-auth").exists)
        XCTAssertTrue(element("session-s-dev").label.contains("port 5173"))
        let terminalHeight = element("session-s-dev").frame.height
        shot("08-sessions")

        // Sidebar v2: a permission wait with its Deny and Allow, then its Review activity.
        let refactor = scrollTo("allow-s-refactor")
        XCTAssertTrue(refactor.exists)
        XCTAssertTrue(element("session-s-refactor").label.contains("Needs permission: Bash npm test"))
        XCTAssertTrue(element("session-s-refactor").label.contains("account Work"))
        XCTAssertTrue(element("session-s-refactor").label.contains("worktree sidebar-v2"))
        XCTAssertFalse(element("session-s-refactor").label.contains("pull request"))
        XCTAssertTrue(element("activity-a-review").exists)
        let tests = scrollTo("session-s-tests")
        XCTAssertTrue(tests.label.contains("plan mode"))
        XCTAssertTrue(tests.label.contains("2 agents · 1 shell"))
        XCTAssertTrue(tests.label.contains("wakes at "))
        shot("09-sessions-workspaces")

        // Docs starts folded, its dot says one is done.
        let docs = scrollTo("workspace-w-docs")
        XCTAssertEqual(docs.value as? String, "folded")
        XCTAssertTrue(docs.label.contains("1 done"))
        XCTAssertFalse(element("session-s-docs").exists)

        // relay has no layout: one group, by state.
        scrollTo("session-s-question")
        XCTAssertTrue(element("session-s-limits").exists || scrollTo("session-s-limits").exists)
        // A terminal shows its profile as a session does, when it isn't the default one: on a line of its own.
        let logs = scrollTo("session-s-logs")
        XCTAssertTrue(logs.label.contains("profile bash"))
        XCTAssertGreaterThan(logs.frame.height, terminalHeight + 10, "no line for the profile")
        shot("10-sessions-relay")
        scrollTo("session-s-migrate")
        scrollTo("session-s-zsh")
        shot("11-sessions-end")
        // Only the windows open on the computer: design-system's is closed (its Storybook still runs), notes is a
        // recent project.
        XCTAssertFalse(element("project-head-p-design").exists)
        XCTAssertFalse(element("session-s-storybook").exists)
        XCTAssertFalse(element("project-head-p-notes").exists)
    }

    /// A window folds on the phone: its head alone, with the dot of what is most pressing in it.
    func testFoldingAWindow() {
        openSessions()
        let fold = element("fold-p-aurora")
        XCTAssertEqual(fold.value as? String, "open")
        fold.tap()
        waitUntil({ !self.element("session-s-polish").exists }, "aurora-web didn't fold")
        XCTAssertEqual(fold.value as? String, "folded")
        XCTAssertTrue(fold.label.contains("1 waiting"), fold.label)
        XCTAssertFalse(element("workspace-w-main").exists)
        // relay comes up under it.
        waitFor(element("project-head-p-relay"))
        shot("12b-window-folded")
        fold.tap()
        waitFor(element("session-s-polish"))
        XCTAssertEqual(fold.value as? String, "open")
    }

    /// A window's head is a band of its color, as the window's header on the computer, so it never passes for one of
    /// its workspaces; and it wears no dot of its own: on the list, dots are states.
    func testAWindowHeadIsABandOfItsColor() {
        openSessions()
        let aurora = element("project-head-p-aurora").frame
        let main = element("workspace-w-main").frame
        // Between the name and the "+": aurora-web's band (its violet, `--ws-1`) behind the window's head, the list's
        // own background behind its workspace Main's.
        let band = medianColor(behind: aurora)
        let list = medianColor(behind: main)
        XCTAssertGreaterThanOrEqual(band[2] - list[2], 12, "no band behind aurora-web's head: \(band) over \(list)")
        XCTAssertGreaterThan(band[2], band[1] + 8, "aurora-web's band isn't its violet: \(band)")
        // Before the name, nothing as vivid as a window's color: no dot marks the window.
        let start = CGRect(x: aurora.minX + 8, y: aurora.midY - 3, width: 64, height: 6)
        let vivid = ScreenPixels.colors(in: start).map { $0.max()! - $0.min()! }.max() ?? 0
        XCTAssertLessThan(vivid, 80, "a colored dot still marks aurora-web's head")
        shot("12c-window-band")
        // relay's band is its own teal (`--ws-2`). Scrolled to by its fold button: the head's own frame can't always
        // be hit.
        scrollTo("fold-p-relay")
        let relay = medianColor(behind: element("project-head-p-relay").frame)
        XCTAssertGreaterThan(relay[1], relay[0] + 6, "relay's band isn't its teal: \(relay)")
    }

    /// The median red, green and blue along the middle of a head row, between its name and its "+".
    private func medianColor(behind head: CGRect) -> [Int] {
        let strip = CGRect(x: head.midX - 10, y: head.midY - 3, width: head.maxX - 64 - (head.midX - 10), height: 6)
        let pixels = ScreenPixels.colors(in: strip)
        return (0..<3).map { channel in
            let values = pixels.map { $0[channel] }.sorted()
            return values.isEmpty ? 0 : values[values.count / 2]
        }
    }

    /// Swiped away, a window with work going on asks first; kept running, it leaves the list and waits under + ›
    /// Open Window, saying what still runs in it; opened again, it is back.
    func testClosingAWindowAndOpeningItAgain() {
        openSessions()
        // The head's fold button: the container's own frame can't always be hit.
        let head = scrollTo("fold-p-relay")
        let swipe = swipeOpen(head, action: "swipe-close-project-p-relay")
        shot("50-window-swipe")
        swipe.tap()
        let keep = element("close-window-keep")
        waitFor(keep)
        XCTAssertTrue(element("close-window-stop").exists)
        let busy = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '2 sessions and 1 terminal are still busy'"))
        XCTAssertTrue(busy.firstMatch.exists, "the question doesn't say what is busy")
        shot("51-window-close-confirm")
        keep.tap()
        waitFor(element("toast"))
        XCTAssertTrue(element("toast").label.contains("Closed relay"), element("toast").label)
        waitUntil({ !self.element("project-head-p-relay").exists }, "relay's window stayed in the list")
        XCTAssertFalse(element("session-s-limits").exists)

        scrollToTop()
        element("new-session").press(forDuration: 1)
        waitFor(app.buttons["Open Window"])
        app.buttons["Open Window"].tap()
        let relay = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'relay'")).firstMatch
        waitFor(relay)
        XCTAssertTrue(relay.label.contains("4 still running") || app.staticTexts["4 still running"].exists, relay.label)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'notes'")).firstMatch.exists)
        shot("52-open-window-menu")
        relay.tap()
        // The open's toast first: until then the menu's window, empty, still covers the list and no row can be hit.
        waitFor(element("toast"))
        XCTAssertTrue(element("toast").label.contains("Opened relay"), element("toast").label)
        // The list brings the window it opened into view.
        waitFor(element("project-head-p-relay"))
        scrollTo("session-s-limits")
    }

    /// A window with nothing busy closes on one question; from + › Open Window, a closed one comes back with what kept
    /// running in it.
    func testOpeningAClosedWindowWithSomethingRunning() {
        openSessions()
        element("new-session").press(forDuration: 1)
        waitFor(app.buttons["Open Window"])
        app.buttons["Open Window"].tap()
        let design = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'design-system'")).firstMatch
        waitFor(design)
        XCTAssertTrue(design.label.contains("1 still running") || app.staticTexts["1 still running"].exists,
                      design.label)
        design.tap()
        waitFor(element("toast"))
        XCTAssertTrue(element("toast").label.contains("Opened design-system"), element("toast").label)
        // The list brings the window it opened into view, with what kept running in it.
        waitFor(element("project-head-p-design"))
        let storybook = scrollTo("session-s-storybook")
        XCTAssertTrue(storybook.label.contains("port 6006"))
        shot("53a-window-opened")

        // notes, opened: nothing in it yet. Closing it asks once, without anything to keep.
        scrollToTop()
        element("new-session").press(forDuration: 1)
        waitFor(app.buttons["Open Window"])
        app.buttons["Open Window"].tap()
        let notes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'notes'")).firstMatch
        waitFor(notes)
        notes.tap()
        waitFor(element("project-head-p-notes"))
        let head = scrollTo("fold-p-notes")
        waitFor(element("empty-p-notes"))
        shot("53-empty-window")
        swipeOpen(head, action: "swipe-close-project-p-notes").tap()
        let confirm = element("close-window-confirm")
        waitFor(confirm)
        XCTAssertFalse(element("close-window-keep").exists)
        confirm.tap()
        waitUntil({ !self.element("project-head-p-notes").exists }, "notes stayed")
    }

    /// Closing a workspace asks where its rows go: moved, they land in the workspace above, its activity along.
    func testClosingAWorkspaceMovesItsRows() {
        openSessions()
        let sidebar = scrollTo("workspace-w-sidebar")
        let swipe = swipeOpen(sidebar, action: "swipe-close-place-w-sidebar")
        XCTAssertTrue(element("swipe-rename-place-w-sidebar").exists)
        shot("54-workspace-swipe")
        swipe.tap()
        let move = element("close-place-move")
        waitFor(move)
        XCTAssertTrue(move.label.contains("Move Them to Main"), move.label)
        XCTAssertTrue(element("close-place-stop").exists)
        shot("55-workspace-close-confirm")
        move.tap()
        waitFor(element("toast"))
        XCTAssertTrue(element("toast").label.contains("Closed Sidebar v2"), element("toast").label)
        waitUntil({ !self.element("workspace-w-sidebar").exists }, "Sidebar v2 stayed")
        // Its session and its activity are in Main now, which opened to show them.
        let refactor = scrollTo("session-s-refactor")
        XCTAssertTrue(refactor.exists)
        XCTAssertTrue(element("activity-a-review").exists)
        shot("56-workspace-closed")
    }

    /// An activity closed from its menu, its rows stopped: its session waits under Resume.
    func testClosingAnActivityStopsItsRows() {
        openSessions()
        let review = scrollTo("activity-a-review")
        review.press(forDuration: 1.2)
        waitFor(app.buttons["Close Activity…"])
        app.buttons["Close Activity…"].tap()
        let stop = element("close-place-stop")
        waitFor(stop)
        XCTAssertTrue(element("close-place-move").label.contains("Move Them to Sidebar v2"))
        stop.tap()
        waitUntil({ !self.element("activity-a-review").exists }, "Review stayed")
        waitUntil({ !self.element("session-s-tests").exists }, "its session didn't stop")
        scrollTo("resume-s-tests")
    }

    /// The last workspace stays: its head offers no Close.
    func testTheLastWorkspaceStays() {
        openSessions()
        for place in ["w-docs", "w-sidebar"] {
            let head = scrollTo("workspace-\(place)")
            swipeOpen(head, action: "swipe-close-place-\(place)").tap()
            waitUntil({ self.element("close-place-move").exists || self.element("close-place-confirm").exists },
                      "no question for \(place)")
            (element("close-place-move").exists ? element("close-place-move") : element("close-place-confirm")).tap()
            waitUntil({ !self.element("workspace-\(place)").exists }, "\(place) stayed")
        }
        scrollToTop()
        swipeOpen(element("workspace-w-main"), action: "swipe-rename-place-w-main")
        XCTAssertFalse(element("swipe-close-place-w-main").exists)
    }

    func testFoldingAWorkspace() {
        openSessions()
        let docs = scrollTo("workspace-w-docs")
        docs.tap()
        waitUntil({ docs.value as? String == "open" }, "Docs didn't open")
        scrollTo("session-s-docs")
        shot("12-workspace-unfolded")
        element("workspace-w-docs").tap()
        waitUntil({ !self.element("session-s-docs").exists }, "Docs didn't fold")
        // Main folds too, and keeps its dot to itself: nothing going on there.
        scrollToTop()
        element("workspace-w-main").tap()
        waitUntil({ !self.element("session-s-polish").exists }, "Main didn't fold")
    }

    func testAllowFromTheList() {
        openSessions(extra: ["-FakeHostOldAtelier", "YES"])
        scrollTo("allow-s-refactor").tap()
        waitFor(element("toast"))
        XCTAssertTrue(element("toast").label.contains("Allowed"))
        shot("13-allowed")
        // The Mac works on: the row moves to Working, with what it's doing.
        waitUntil({ self.element("session-s-refactor").label.contains("Bash npm test") && !self.element("allow-s-refactor").exists },
                  "the row didn't move on")
        XCTAssertTrue(element("session-s-refactor").label.contains("working"))
    }

    func testARequestThatChangedSaysSo() {
        openSessions(extra: ["-FakeHostOldAtelier", "YES"])
        scrollTo("deny-s-migrate").tap()
        let error = element("answer-error-s-migrate")
        waitFor(error)
        XCTAssertTrue(error.label.contains("The request changed"))
        shot("14-request-changed")
        // The row now shows the request that is really pending. Its prompt has no plain "Yes": Allow says to open
        // the session, on the row and on the terminal's bar; Deny works.
        waitUntil({ self.element("deny-s-migrate").exists && !self.element("answer-error-s-migrate").exists },
                  "no new request")
        element("allow-s-migrate").tap()
        waitUntil({ error.exists && error.label.contains("Open the session to answer") },
                  "the row doesn't say to open the session: \(error.exists ? error.label : "no error")")
        element("session-s-migrate").tap()
        // The terminal's own bar (the list stays behind it in the stack).
        let bar = element("session-bar")
        waitFor(bar)
        let allow = bar.descendants(matching: .any)["allow-s-migrate"].firstMatch
        waitFor(allow)
        allow.tap()
        let barError = bar.descendants(matching: .any)["answer-error-s-migrate"].firstMatch
        waitFor(barError)
        XCTAssertTrue(barError.label.contains("Open the session to answer"), barError.label)
        shot("14b-open-the-session")
        bar.descendants(matching: .any)["deny-s-migrate"].firstMatch.tap()
        waitUntil({ !bar.descendants(matching: .any)["deny-s-migrate"].firstMatch.exists }, "deny didn't take")
    }

    func testRenameAndCloseFromTheRow() {
        openSessions()
        let zsh = scrollTo("session-s-zsh")
        zsh.swipeLeft()
        let rename = element("swipe-rename-s-zsh")
        waitFor(rename)
        shot("15-row-swipe")
        rename.tap()
        let field = alertField
        waitFor(field)
        field.tap()
        field.clearAndType("build shell")
        // The alert lists its buttons more than once; the one on screen is the hittable one. A tap while the
        // keyboard still moves the alert can miss: tapped again until the alert goes.
        for _ in 0..<3 where app.alerts.firstMatch.exists {
            let renameButtons = app.alerts.buttons.matching(NSPredicate(format: "label == 'Rename'"))
                .allElementsBoundByIndex
            renameButtons.first(where: \.isHittable)?.tap()
            _ = app.alerts.firstMatch.waitForNonExistence(timeout: 2)
        }
        XCTAssertFalse(app.alerts.firstMatch.exists, "the rename alert stayed")
        waitUntil({ self.element("session-s-zsh").label.contains("build shell") }, "not renamed")

        element("session-s-zsh").swipeLeft()
        waitFor(element("swipe-close-s-zsh"))
        element("swipe-close-s-zsh").tap()
        let confirm = element("close-confirm")
        waitFor(confirm)
        shot("16-close-confirm")
        confirm.tap()
        waitUntil({ !self.element("session-s-zsh").exists }, "not closed")
    }

    /// A session's close question comes up beside the row it closes, not at the top of the list.
    func testClosingASessionAsksBesideItsRow() {
        openSessions()
        let zsh = scrollTo("session-s-zsh")
        let row = zsh.frame
        swipeOpen(zsh, action: "swipe-close-s-zsh").tap()
        let confirm = element("close-confirm")
        waitFor(confirm)
        // Let the question finish its entrance before reading where it stands.
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        shot("16a-close-confirm-beside-the-row")
        let question = confirm.frame
        // Above or below the row, the question's nearest edge is close to it.
        let gap = question.minY > row.maxY ? question.minY - row.maxY
            : row.minY > question.maxY ? row.minY - question.maxY : 0
        XCTAssertLessThan(gap, 160, "the question \(question) stands far from its row \(row)\n\(app.debugDescription)")
    }

    func testContextMenuOffersTheRowsActions() {
        openSessions()
        element("session-s-polish").press(forDuration: 1.2)
        waitFor(app.buttons["Rename…"])
        XCTAssertTrue(app.buttons["Close Session…"].exists)
        shot("17-row-menu")
        // A row of a project with somewhere else to go can move there.
        XCTAssertTrue(app.buttons["Move to…"].exists)
        app.buttons["Rename…"].tap()
        waitFor(alertField)
        app.alerts.buttons["Cancel"].tap()
    }

    func testResumeAndDismiss() {
        openSessions(extra: ["-FakeHostOldAtelier", "YES"])
        element("resume-r-auth").tap()
        let terminal = element("terminal")
        waitFor(terminal, timeout: 10)
        waitFor(element("terminal-title"))
        XCTAssertTrue(element("terminal-title").label.contains("Auth token rotation"))
        back()
        waitFor(element("session-s-polish"))
        XCTAssertFalse(element("resume-r-auth").exists)
        scrollTo("dismiss-r-storage").tap()
        waitUntil({ !self.element("resume-r-storage").exists }, "not dismissed")
    }

    /// Large text: a row's second line stays one line (the activity gives way, the chips compact) and its third
    /// shows only when there is something to say.
    func testRowsAtLargeText() {
        launch(paired: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        waitFor(element("session-s-polish"), timeout: 10)
        let tests = scrollTo("session-s-tests")
        XCTAssertTrue(tests.label.contains("2 agents · 1 shell"))
        let height = tests.frame.height
        shot("13-rows-large-text")
        // Its name and its second line, nothing else: as tall as a row with a short second line and no chips.
        let question = scrollTo("session-s-question")
        XCTAssertEqual(height, question.frame.height, accuracy: 6, "the second line wrapped")
    }

    /// Not online yet: the dot says so, the state's words show under the computer's name (VoiceOver reads them once,
    /// on the icon), and the list waits as a skeleton.
    func testNotOnlineSaysSoUnderTheName() {
        launch(paired: true, extra: ["-FakeHostUnreachable", "YES"])
        let status = element("connection-status")
        waitFor(status, timeout: 10)
        // Connecting, waiting for the computer or counting down to the next attempt: words, never "Online".
        // (A countdown changes every second: each label is read once.)
        let said = status.label
        XCTAssertFalse(said.isEmpty)
        XCTAssertNotEqual(said, "Online")
        XCTAssertFalse(said.contains("Studio Mac"), "the name is read twice: \(said)")
        // Past the moment an ordinary reconnect has, the words are on screen, read only through the icon.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertFalse(element("connection-words").exists)
        XCTAssertTrue(element("loading-sessions").exists)
        shot("08c-connecting")
    }

    /// A wake-up's time and an account's limits that fall due while nothing else changes (the computer asleep, say)
    /// leave the screen on their own: the row stops showing a time that has passed, the account's ring lets its
    /// limits go.
    func testWhatFallsDueLeavesTheScreen() {
        openSessions(accountsUnfolded: true, extra: ["-FakeHostDueSoon", "YES"])
        let personal = element("account-tile-a-me")
        waitFor(personal)
        XCTAssertTrue(personal.label.contains("5 hours: 34 percent"), personal.label)
        let tests = scrollTo("session-s-tests")
        XCTAssertTrue(tests.label.contains("wakes at "))
        waitUntil(timeout: 25, { !tests.label.contains("wakes at ") }, "the passed wake-up time is still shown")
        XCTAssertTrue(tests.label.contains("a wake-up set"))
        scrollToTop()
        waitUntil(timeout: 4, { personal.label.contains("no limits known yet") },
                  "the ring kept the expired limits: \(personal.label)")
        XCTAssertTrue(element("accounts-row").label.contains("Work at 82 percent"), element("accounts-row").label)
        shot("08d-usage-moved-on")
    }

    /// A widget's usage link opens every account's limits.
    func testUsageOfEveryAccount() throws {
        openSessions()
        app.open(try XCTUnwrap(URL(string: "atelier://usage")))
        waitFor(element("usage-sheet"))
        XCTAssertTrue(app.staticTexts["Personal"].exists)
        XCTAssertTrue(app.staticTexts["Work"].exists)
        shot("18-usage")
        element("usage-done").tap()
    }

    // MARK: Terminals

    func testOpenTerminalAndType() {
        openSessions()
        scrollTo("session-s-zsh").tap()
        let terminal = element("terminal")
        waitFor(terminal)
        waitUntil({ (terminal.value as? String)?.contains("~/mobile") == true }, "no prompt on screen")
        terminal.tap()
        if hasActionRail {
            // Folded Duo: the keys sit in the rail, not above the keyboard.
            waitFor(element("rail-esc"))
            XCTAssertFalse(element("key-esc").exists)
        } else {
            waitFor(element("key-esc"))
        }
        terminal.typeText("echo hello from the phone\n")
        waitUntil({ (terminal.value as? String)?.contains("\nhello from the phone") == true }, "no echo on screen")
        shot("19-terminal-typing")
        let ctrl = hasActionRail ? element("rail-ctrl") : element("key-ctrl")
        ctrl.tap()
        XCTAssertEqual(ctrl.value as? String, "on")
        terminal.typeText("c")
        waitUntil({ (terminal.value as? String)?.contains("^C") == true }, "ctrl-c didn't reach the terminal")
        waitUntil({ ctrl.value as? String == "off" }, "ctrl stayed on")
    }

    /// A shell's terminal on a phone, its prompt on screen, the keyboard closed.
    private func openShellTerminal() -> XCUIElement {
        scrollTo("session-s-zsh").tap()
        let terminal = element("terminal")
        waitFor(terminal)
        waitUntil({ (terminal.value as? String)?.contains("~/mobile") == true }, "no prompt on screen")
        return terminal
    }

    /// On a phone the keys an iPhone lacks stay at the bottom with the keyboard closed, and the keyboard's own key is
    /// the last of them, not in the navigation bar: it opens the keyboard (the keys ride above it, their return key
    /// a new line) and closes it again (the keys stay, their return key Return).
    func testTerminalKeysStayAtTheBottom() throws {
        openSessions()
        try XCTSkipIf(hasActionRail, "a folded Duo keeps its keys in the rail")
        let terminal = openShellTerminal()
        let esc = element("key-esc"), toggle = element("toggle-keyboard"), enter = element("key-newline")
        waitFor(esc)
        let bottom = app.windows.firstMatch.frame.maxY
        XCTAssertEqual(app.keyboards.count, 0, "the keyboard opened by itself")
        XCTAssertGreaterThan(esc.frame.minY, bottom - 110, "the keys aren't at the bottom")
        XCTAssertGreaterThan(toggle.frame.minY, bottom - 110, "the keyboard's key isn't among the keys")
        XCTAssertGreaterThan(toggle.frame.minX, element("key-paste").frame.maxX - 1, "the keyboard's key isn't the last")
        XCTAssertFalse(app.navigationBars.buttons["toggle-keyboard"].exists, "the keyboard's key is still at the top")
        XCTAssertLessThanOrEqual(terminal.frame.maxY, esc.frame.minY + 1, "the keys cover the terminal")
        XCTAssertEqual(enter.label, "Return")
        XCTAssertEqual(toggle.label, "Show keyboard")
        shot("19b-terminal-keys")

        toggle.tap()
        waitUntil({ self.app.keyboards.count > 0 && toggle.label == "Hide keyboard" }, "no keyboard")
        let keyboardTop = app.keyboards.firstMatch.frame.minY
        XCTAssertLessThanOrEqual(esc.frame.maxY, keyboardTop + 1, "the keys aren't above the keyboard")
        XCTAssertLessThanOrEqual(toggle.frame.maxY, keyboardTop + 1, "the keyboard's key isn't above the keyboard")
        XCTAssertEqual(enter.label, "New line")
        shot("19c-terminal-keys-keyboard")

        toggle.tap()
        waitUntil({ self.app.keyboards.count == 0 && toggle.label == "Show keyboard" }, "the keyboard stayed")
        waitUntil({ esc.frame.minY > bottom - 110 }, "the keys didn't go back to the bottom")
        XCTAssertEqual(enter.label, "Return")
    }

    /// With the keyboard closed, the keys' return key is Return: a menu's choice, or here a shell's empty command.
    func testTerminalReturnWithoutTheKeyboard() throws {
        openSessions()
        try XCTSkipIf(hasActionRail, "a folded Duo keeps its keys in the rail")
        let terminal = openShellTerminal()
        let prompts = { ((terminal.value as? String) ?? "").components(separatedBy: "~/mobile").count }
        let before = prompts()
        element("key-newline").tap()
        waitUntil({ prompts() > before }, "Return didn't reach the shell")
        XCTAssertEqual(app.keyboards.count, 0, "the keyboard opened")
    }

    /// Dragging the keys down closes the keyboard, as dragging a conversation down does in Messages; the keys stay.
    func testDraggingTheTerminalKeysDownClosesTheKeyboard() throws {
        openSessions()
        try XCTSkipIf(hasActionRail, "a folded Duo keeps its keys in the rail")
        _ = openShellTerminal()
        let toggle = element("toggle-keyboard")
        waitFor(toggle)
        toggle.tap()
        waitUntil({ self.app.keyboards.count > 0 }, "no keyboard")
        // From the strip above the keys, not from a key: a key would type.
        let keys = element("terminal-keys")
        let start = keys.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 160)))
        waitUntil({ self.app.keyboards.count == 0 }, "the drag didn't close the keyboard")
        waitFor(element("key-esc"))
        XCTAssertEqual(toggle.label, "Show keyboard")
    }

    /// The keys never sit over the lock screen: they go with the lock and come back once unlocked.
    func testTheTerminalKeysGoUnderTheLock() throws {
        launch(paired: true, appLock: true)
        waitFor(lockScreen, timeout: 10)
        unlock()
        waitFor(element("session-s-polish"))
        hasActionRail = element("open-settings").frame.minX > app.windows.firstMatch.frame.maxX - 110
        try XCTSkipIf(hasActionRail, "a folded Duo keeps its keys in the rail")
        _ = openShellTerminal()
        waitFor(element("key-esc"))
        leaveAndComeBack()
        waitFor(lockScreen)
        XCTAssertFalse(element("key-esc").exists, "the keys are over the lock screen")
        shot("19d-terminal-keys-locked")
        unlock()
        waitFor(element("key-esc"))
    }

    func testClaudeSessionScreen() {
        openSessions(extra: ["-FakeHostOldAtelier", "YES"])
        scrollTo("session-s-refactor").tap()
        let terminal = element("terminal")
        waitFor(terminal)
        waitUntil({ (terminal.value as? String)?.contains("Allow this command?") == true }, "no permission prompt")
        // Above the terminal: what it waits for, model and context, and Allow / Deny.
        waitFor(element("terminal-detail"))
        XCTAssertTrue(element("terminal-detail").label.contains("Needs permission: Bash npm test"))
        XCTAssertTrue(element("terminal-context").label.contains("64 percent"))
        XCTAssertTrue(element("allow-s-refactor").exists)
        shot("20-terminal-claude")
        element("allow-s-refactor").tap()
        waitUntil({ self.element("terminal-detail").label.contains("Bash npm test") && !self.element("allow-s-refactor").exists },
                  "the bar didn't follow the answer")
    }

    func testTerminalShowsWhatTheSessionDoes() {
        openSessions(extra: ["-FakeHostOldAtelier", "YES"])
        scrollTo("session-s-tests").tap()
        waitFor(element("terminal-detail"))
        XCTAssertTrue(element("terminal-detail").label.contains("Edit SidebarRow.test.tsx"))
        XCTAssertTrue(element("terminal-context").label.contains("38 percent"))
        if hasActionRail {
            XCTAssertTrue(element("rail-up").exists)
            XCTAssertTrue(element("toggle-keyboard").exists)
        }
        shot("21-terminal-working")
    }

    /// Full-screen Claude Code tracks the mouse, so the phone scrolls it with wheel notches. A drag that stops before
    /// the finger lifts moves it by the finger's travel; a flick keeps it gliding after the lift, as a list does.
    func testFlickGlidesFullScreenClaude() {
        openSessions(extra: ["-FakeHostFullScreenClaude", "YES", "-FakeHostOldAtelier", "YES"])
        scrollTo("session-s-refactor").tap()
        let terminal = element("terminal")
        waitFor(terminal)
        waitUntil({ (terminal.value as? String)?.contains("#400") == true }, "the transcript's end isn't on screen")
        let firstLine = { () -> Int in
            guard let text = terminal.value as? String,
                  let match = text.firstMatch(of: /#(\d{3})/) else { return 0 }
            return Int(match.1) ?? 0
        }
        /// The first line once the screen has stopped moving.
        let settledLine = { () -> Int in
            var line = firstLine()
            for _ in 0..<30 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                let now = firstLine()
                if now == line { break }
                line = now
            }
            return line
        }
        let start = terminal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let end = start.withOffset(CGVector(dx: 0, dy: 160))

        let before = settledLine()
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: XCUIGestureVelocity(300),
                    thenHoldForDuration: 0.6)
        let afterDrag = settledLine()
        let dragged = before - afterDrag
        // Down the screen is back toward earlier lines, about one line per line height of travel.
        XCTAssertGreaterThanOrEqual(dragged, 5, "a slow drag didn't scroll back")
        XCTAssertLessThanOrEqual(dragged, 16, "a slow drag that stopped before the lift still glided")

        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: XCUIGestureVelocity(2500),
                    thenHoldForDuration: 0)
        let flicked = afterDrag - settledLine()
        XCTAssertGreaterThan(flicked, dragged * 2 + 5, "a flick stopped with the finger (\(flicked) vs \(dragged))")
        shot("24-terminal-full-screen-glide")
    }

    func testFitToDevice() {
        openSessions()
        element("session-s-dev").tap()
        // The fake "Mac window" takes the size a moment after attaching.
        let fit = element("fit-to-device")
        waitFor(fit, timeout: 8)
        shot("22-terminal-scaled")
        fit.tap()
        waitUntil({ !fit.exists }, "Fit to iPhone stayed")
        shot("23-terminal-fitted")
    }

    // MARK: Conversations

    /// The computer's Atelier predates conversations: a Claude session opens its terminal, with one quiet line
    /// saying why.
    func testOlderAtelierOpensTheTerminal() {
        openSessions(extra: ["-FakeHostOldAtelier", "YES"])
        scrollTo("session-s-refactor").tap()
        waitFor(element("terminal"), timeout: 10)
        let notice = element("conversation-notice")
        waitFor(notice)
        XCTAssertEqual(notice.label, "The conversation needs a newer Atelier on the computer.")
        XCTAssertFalse(element("conversation-title").exists, "the conversation stayed over the terminal")
        shot("59-older-atelier")
    }

    /// The ring beside ··· is the session's context; a tap shows it with the limits of the account the session runs
    /// as (the default one when it names none), and its lines and cost when the computer sent them.
    func testConversationRingShowsContextAndUsage() {
        openSessions()
        openConversationTitle("s-polish")
        let ring = element("conversation-usage")
        waitFor(ring)
        XCTAssertEqual(ring.value as? String, "12 percent of context used")
        shot("57c-conversation-ring")
        // At 12% the ring is mostly its empty part: that part shows against the bar's glass, or the ring reads as a
        // button switched off.
        let track = ringTrackContrast(ring)
        XCTAssertGreaterThanOrEqual(track.contrast, 60, "the ring's empty part melts into the bar: \(track.detail)")
        ring.tap()
        waitFor(element("session-usage-sheet"))
        XCTAssertEqual(element("session-usage-context").label, "Context, 12 percent used, Opus 5.5")
        let account = element("session-usage-account")
        XCTAssertTrue(account.label.contains("Personal") && account.label.contains("5 hours"), account.label)
        XCTAssertFalse(element("session-usage-totals").exists, "totals shown without any")
        shot("57d-session-usage")
        element("session-usage-done").tap()
        waitUntil({ !self.element("session-usage-sheet").exists }, "the sheet stayed up")

        // Another account's session, nearly full: its own limits, and its lines and cost.
        back()
        openConversationTitle("s-limits")
        waitUntil({ (self.element("conversation-usage").value as? String) == "81 percent of context used" },
                  "the ring kept the last session's context")
        shot("57e-conversation-ring-nearly-full")
        element("conversation-usage").tap()
        waitFor(element("session-usage-sheet"))
        XCTAssertTrue(element("session-usage-account").label.contains("Work"), element("session-usage-account").label)
        let totals = element("session-usage-totals")
        XCTAssertTrue(totals.label.contains("35 removed") && totals.label.contains("Cost: $3.40"),
                      totals.label)
        shot("57f-session-usage-other-account")
    }

    /// How far the bottom of a context ring (its empty part below 50%) stands out from the ring's middle, where the
    /// bar behind it shows: the red, green and blue differences summed, the strongest along the ring's line.
    private func ringTrackContrast(_ ring: XCUIElement) -> (contrast: Int, detail: String) {
        let frame = ring.frame
        // One sample a point straight down from the middle; the 19-point ring's 2.6-point line runs 6.9 to 9.5 out, a
        // point either way since the ring isn't always centred on the button's frame to the point.
        let column = ScreenPixels.colors(in: CGRect(x: frame.midX, y: frame.midY, width: 0.5, height: 11))
        guard column.count >= 11 else { return (0, "only \(column.count) samples in \(frame)") }
        let middle = column[0]
        let line = column[6...10].map { sample in zip(sample, middle).map { abs($0 - $1) }.reduce(0, +) }
        return (line.max() ?? 0, "middle \(middle), line \(Array(column[6...10])), frame \(frame)")
    }

    /// The largest text: the sheet's cards stack their parts, the ring's percentage stays whole.
    func testConversationUsageAtLargeText() {
        openSessions(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        openConversationTitle("s-limits")
        let ring = element("conversation-usage")
        waitFor(ring)
        ring.tap()
        let sheet = element("session-usage-sheet")
        waitFor(sheet)
        shot("57g-session-usage-large-text")
        let totals = element("session-usage-totals")
        for _ in 0..<3 where !isOnScreen(totals) { sheet.swipeUp() }
        waitUntil({ self.isOnScreen(totals) }, "the totals never came into view")
        XCTAssertLessThanOrEqual(totals.frame.maxX, app.frame.maxX, "the totals run off the screen")
        shot("57h-session-usage-large-text-totals")
        // What fills it: each group's numbers under its name, all on screen.
        let messages = element("context-group-messages")
        waitFor(messages, timeout: 10)
        for _ in 0..<6 where !isOnScreen(messages) { sheet.swipeDown() }
        waitUntil({ self.isOnScreen(messages) }, "the groups never came into view")
        XCTAssertLessThanOrEqual(messages.frame.maxX, app.frame.maxX, "a group runs off the screen")
        shot("57m-context-large-text")
    }

    /// The sheet asks the computer what fills the session's context: its steps while it analyses, then the window's
    /// bar and the groups, largest first, a tap opening one on its parts. Reopened, the report is there at once.
    func testConversationUsageShowsWhatFillsTheContext() {
        openSessions(extra: ["-FakeHostContextLag", "4000"])
        openConversationTitle("s-limits")
        element("conversation-usage").tap()
        let sheet = element("session-usage-sheet")
        waitFor(sheet)
        let progress = element("context-breakdown-progress")
        waitFor(progress)
        shot("57i-context-analyzing")
        let messages = element("context-group-messages")
        waitFor(messages, timeout: 10)
        XCTAssertFalse(progress.exists, "the steps stayed after the report")
        // s-limits is at 81% of a 200k window: 162k, mostly the conversation.
        XCTAssertTrue(element("context-window").label.contains("162k of 200k"), element("context-window").label)
        XCTAssertTrue(messages.label.hasPrefix("Messages, 137.5k"), messages.label)
        shot("57j-context-breakdown")
        // The groups go largest first: Messages, then System.
        XCTAssertLessThan(messages.frame.minY, element("context-group-system").frame.minY)
        sheet.swipeUp()
        let mcp = element("context-group-mcp")
        waitUntil({ mcp.isHittable }, "MCP servers never came into reach")
        mcp.tap()
        let details = element("context-details-mcp")
        waitFor(details)
        XCTAssertTrue(app.staticTexts["claude.ai Linear"].exists, "the servers aren't listed")
        XCTAssertTrue(app.staticTexts["3 of 24 tools loaded"].exists, "a server's tools aren't counted")
        shot("57k-context-mcp-open")
        element("session-usage-done").tap()
        waitUntil({ !sheet.exists }, "the sheet stayed up")

        // Again: the last report shows at once, no analysis running (it is fresh).
        element("conversation-usage").tap()
        waitFor(sheet)
        XCTAssertTrue(element("context-group-messages").waitForExistence(timeout: 2), "the last report didn't show")
        XCTAssertFalse(element("context-breakdown-progress").exists, "a fresh report was analysed again")
    }

    /// A computer whose Atelier predates the analysis: the sheet says to update it, and offers nothing to retry.
    func testConversationUsageWithAnOlderAtelier() {
        openSessions(extra: ["-FakeHostPredatesContext", "YES"])
        openConversationTitle("s-polish")
        element("conversation-usage").tap()
        waitFor(element("session-usage-sheet"))
        waitFor(element("context-breakdown-update"))
        XCTAssertFalse(element("context-breakdown-refresh").exists, "an older Atelier is asked again")
        XCTAssertTrue(element("session-usage-account").exists, "the account's limits went")
        shot("57l-context-older-atelier")
    }

    /// A Claude session opens its conversation, followed and never attached. ··· › Open Terminal attaches fitted: the
    /// Mac window keeps its size (Fit to iPhone shows) and nothing resizes it; back, the conversation was followed all
    /// along underneath, never asked for again.
    func testOpenTerminalFromTheConversationIsFitted() {
        openSessions(extra: ["-FakeHostProbe", "YES"])
        scrollTo("session-s-refactor").tap()
        let title = element("conversation-title")
        waitFor(title, timeout: 10)
        XCTAssertTrue(title.label.contains("Refactor the sidebar"), title.label)
        waitUntil({ self.probe()["follow"] == 1 }, "not followed once: \(probeLabel)")
        XCTAssertEqual(probe()["attach"], 0, "the conversation attached the terminal: \(probeLabel)")
        shot("57-conversation-header")
        element("conversation-more").tap()
        let openTerminal = app.buttons["Open Terminal"]
        waitFor(openTerminal)
        shot("57b-conversation-more")
        openTerminal.tap()
        waitFor(element("fit-to-device"), timeout: 10)
        XCTAssertEqual(probe()["attach"], 1, probeLabel)
        XCTAssertEqual(probe()["resize"], 0, "the Mac window was resized: \(probeLabel)")
        shot("58-open-terminal-fitted")
        element("terminal-more").tap()
        let backToChat = app.buttons["Back to Chat"]
        waitFor(backToChat)
        backToChat.tap()
        waitFor(title)
        XCTAssertTrue(title.label.contains("Refactor the sidebar"), title.label)
        XCTAssertEqual(probe()["follow"], 1, "the conversation was followed again: \(probeLabel)")
        XCTAssertEqual(probe()["resize"], 0, "the Mac window was resized: \(probeLabel)")
    }

    /// The live terminal opened from a conversation: its ··· says "Back to Chat", which returns to that same
    /// conversation, and its back arrow leaves the session for the list in one step.
    func testLiveTerminalBackLeavesTheSessionAndMoreGoesBackToTheConversation() {
        openSessions(extra: ["-FakeHostProbe", "YES"])
        let title = openConversationTitle("s-refactor")
        openLiveTerminalFromConversation()
        // ··· › Back to Chat: the conversation under it, still followed.
        let more = element("terminal-more")
        XCTAssertEqual(more.label, "More")
        more.tap()
        let backToChat = app.buttons["Back to Chat"]
        waitFor(backToChat)
        XCTAssertLessThan(backToChat.frame.height, 60, "the item wraps: \(backToChat.frame)")
        shot("58c-terminal-more")
        backToChat.tap()
        waitFor(title)
        XCTAssertTrue(title.label.contains("Refactor the sidebar"), title.label)
        XCTAssertEqual(probe()["follow"], 1, "the conversation was followed again: \(probeLabel)")
        // The back arrow: the list, not the conversation.
        openLiveTerminalFromConversation()
        back()
        waitUntil({ !self.element("terminal").exists }, "the terminal stayed after the back arrow")
        scrollToTop()
        waitFor(element("connection-status"), timeout: 10)
        XCTAssertFalse(title.exists, "the conversation showed on the way back")
        waitUntil({ self.probe()["unfollow"] == 1 }, "the conversation is still followed: \(probeLabel)")
    }

    /// What was typed in the composer survives a visit to the live terminal.
    func testTheComposerKeepsItsDraftThroughTheLiveTerminal() {
        openSessions()
        _ = openConversationTitle("s-refactor")
        let answer = element("dialog-option-1")
        waitFor(answer, timeout: 10)
        answer.tap()
        let field = element("composer-field")
        waitFor(field, timeout: 10)
        field.tap()
        field.typeText("a half-written thought")
        openLiveTerminalFromConversation()
        element("terminal-more").tap()
        app.buttons["Back to Chat"].tap()
        waitFor(field, timeout: 10)
        XCTAssertTrue((field.value as? String)?.contains("a half-written thought") == true,
                      "the draft was lost: \(String(describing: field.value))")
    }

    /// Back from the live terminal, the conversation is drawn again from its newest entry: at its very bottom, even
    /// in long Markdown replies at the smallest text size, where rows come out much smaller than estimated.
    func testBackFromTheLiveTerminalLandsAtTheVeryBottom() {
        openSessions(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXS"])
        openConversation("s-flaky")
        let last = element("entry-47")
        waitFor(last, timeout: 10)
        settleConversation()
        assertAtTheVeryBottom(last)
        openLiveTerminalFromConversation()
        element("terminal-more").tap()
        app.buttons["Back to Chat"].tap()
        waitFor(last, timeout: 10)
        settleConversation()
        shot("50i-back-from-the-terminal-small-text")
        assertAtTheVeryBottom(last)
    }

    /// Beside the list, ··· › Back to Chat swaps the column back to the conversation.
    func testLiveTerminalBesideTheListGoesBackToTheConversation() {
        openSessions(extra: ["-ForceSplit", "YES"])
        let title = openConversationTitle("s-refactor")
        openLiveTerminalFromConversation()
        element("terminal-more").tap()
        app.buttons["Back to Chat"].tap()
        waitFor(title, timeout: 10)
        XCTAssertFalse(element("terminal").exists, "the terminal stayed")
    }

    /// The menu's item stays on one line at the smallest and the default text size.
    func testLiveTerminalMenuItemFitsAtTheSmallestTextSize() {
        launch(paired: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXS"])
        waitFor(element("session-s-polish"), timeout: 10)
        _ = openConversationTitle("s-refactor")
        openLiveTerminalFromConversation()
        element("terminal-more").tap()
        let item = app.buttons["Back to Chat"]
        waitFor(item)
        XCTAssertLessThan(item.frame.height, 60, "the item wraps: \(item.frame)")
        shot("58d-terminal-more-xs")
    }

    /// The edge swipe leaves the session from the live terminal, as the arrow does.
    func testLiveTerminalEdgeSwipeLeavesTheSession() {
        openSessions(extra: ["-FakeHostProbe", "YES"])
        let title = openConversationTitle("s-refactor")
        openLiveTerminalFromConversation()
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 2, dy: 0))
        edge.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        waitUntil({ !self.element("terminal").exists }, "the terminal stayed after the edge swipe")
        scrollToTop()
        waitFor(element("connection-status"), timeout: 10)
        XCTAssertFalse(title.exists, "the conversation showed on the way back")
        waitUntil({ self.probe()["unfollow"] == 1 }, "the conversation is still followed: \(probeLabel)")
    }

    private func openConversationTitle(_ id: String) -> XCUIElement {
        scrollTo("session-\(id)").tap()
        let title = element("conversation-title")
        waitFor(title, timeout: 10)
        return title
    }

    private func openLiveTerminalFromConversation() {
        element("conversation-more").tap()
        let openTerminal = app.buttons["Open Terminal"]
        waitFor(openTerminal)
        openTerminal.tap()
        waitFor(element("terminal"), timeout: 10)
    }

    /// Over full-screen Claude Code, which tracks the mouse, Open Terminal's terminal at the computer's size takes no
    /// touch to the computer: a click or a wheel notch is input, and input takes the size. A tap and a drag stay on the
    /// phone (Claude's screen doesn't scroll, nothing goes); the first key pressed goes, and takes the size. Claude's
    /// screen turns focus reporting on, which the phone's terminal answers by itself as it draws it and as the
    /// keyboard comes: those answers are nobody's input, they stay on the phone, and it keeps the computer's size.
    /// (The probe counts the terminal's answers apart from input.)
    func testOpenTerminalIsViewOnlyUntilTyping() {
        openSessions(extra: ["-FakeHostProbe", "YES", "-FakeHostFullScreenClaude", "YES", "-SteadyCaret", "YES"])
        openConversation("s-refactor")
        element("conversation-more").tap()
        let openTerminal = app.buttons["Open Terminal"]
        waitFor(openTerminal)
        openTerminal.tap()
        let fit = element("fit-to-device")
        waitFor(fit, timeout: 10)
        let terminal = element("terminal")
        waitUntil({ (terminal.value as? String)?.contains("#400") == true }, "full-screen Claude isn't on screen")
        let firstLine = { (terminal.value as? String)?.firstMatch(of: /#(\d{3})/).map { String($0.1) } }
        let before = firstLine()
        XCTAssertEqual(probe()["attach"], 1, probeLabel)
        XCTAssertTrue(fit.exists, "the terminal took the size as it drew Claude's screen")
        terminal.tap()
        let start = terminal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 160)),
                    withVelocity: XCUIGestureVelocity(300), thenHoldForDuration: 0.4)
        XCTAssertEqual(firstLine(), before, "the drag scrolled Claude Code on the computer")
        XCTAssertEqual(probe()["input"], 0, "a tap or a drag reached the computer: \(probeLabel)")
        XCTAssertEqual(probe()["answer"], 0, "the terminal's answers reached the computer: \(probeLabel)")
        XCTAssertEqual(probe()["resize"], 0, "the Mac window was resized: \(probeLabel)")
        XCTAssertTrue(fit.exists, "the terminal took the size with nobody typing")
        shot("58b-open-terminal-view-only")
        XCTAssertTrue(fit.exists && probe()["input"] == 0, "the shot came after something reached the computer")
        // The tap brought the keyboard up: a key typed is the first input, and takes the size.
        waitUntil({ self.app.keyboards.count > 0 }, "the tap didn't bring the keyboard up")
        XCTAssertEqual(probe()["input"], 0, "the keyboard coming up reached the computer: \(probeLabel)")
        XCTAssertEqual(probe()["answer"], 0, "the keyboard's focus report reached the computer: \(probeLabel)")
        XCTAssertTrue(fit.exists, "the terminal took the size as the keyboard came up")
        terminal.typeText("x")
        waitUntil({ (self.probe()["input"] ?? 0) > 0 }, "the key didn't reach the computer: \(probeLabel)")
        XCTAssertEqual(probe()["input"], 1, "something besides the key reached the computer: \(probeLabel)")
        waitUntil({ !fit.exists }, "typing didn't take the size")
        XCTAssertEqual(probe()["resize"], 1, "the computer wasn't told the phone's size: \(probeLabel)")
    }

    /// A key that types nothing (↑ from the keys at the bottom) takes the size as typing does. Atelier takes the size
    /// on input only for typing, so the phone tells it the size itself: the computer's Claude then draws at the
    /// phone's size, and the wheel notches the phone sends from then on scroll a screen drawn for it.
    func testOpenTerminalKeyTakesTheSize() {
        openSessions(extra: ["-FakeHostProbe", "YES", "-FakeHostFullScreenClaude", "YES", "-SteadyCaret", "YES"])
        openConversation("s-refactor")
        element("conversation-more").tap()
        let openTerminal = app.buttons["Open Terminal"]
        waitFor(openTerminal)
        openTerminal.tap()
        let fit = element("fit-to-device")
        waitFor(fit, timeout: 10)
        let terminal = element("terminal")
        waitUntil({ (terminal.value as? String)?.contains("#400") == true }, "full-screen Claude isn't on screen")
        XCTAssertTrue(fit.exists, "the terminal took the size as it drew Claude's screen")
        XCTAssertEqual(probe()["resize"], 0, "the Mac window was resized: \(probeLabel)")
        XCTAssertEqual(probe()["answer"], 0, "the terminal's answers reached the computer: \(probeLabel)")

        (hasActionRail ? element("rail-up") : element("key-up")).tap()
        waitUntil({ !fit.exists }, "the key didn't take the size")
        waitUntil({ self.probe()["resize"] == 1 }, "the computer wasn't told the phone's size: \(probeLabel)")
        XCTAssertEqual(probe()["input"], 1, "the key didn't reach the computer once: \(probeLabel)")

        // The phone has the size: a drag is wheel notches, and Claude's screen, drawn at the phone's size, moves.
        let firstLine = { () -> Int in
            guard let text = terminal.value as? String, let match = text.firstMatch(of: /#(\d{3})/) else { return 0 }
            return Int(match.1) ?? 0
        }
        let before = firstLine()
        let start = terminal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 160)),
                    withVelocity: XCUIGestureVelocity(300), thenHoldForDuration: 0.6)
        waitUntil({ firstLine() < before }, "the drag didn't scroll Claude Code")
        XCTAssertEqual(probe()["resize"], 1, probeLabel)
        shot("58c-open-terminal-key-takes-the-size")
    }

    /// While the phone only looks at full-screen Claude Code, a drag scrolls nothing: Claude keeps its transcript
    /// itself, and a wheel notch would be input, which takes the size. The drag is answered all the same: the fit bar
    /// says what would let it scroll, then goes back to its words, and nothing reaches the computer.
    func testOpenTerminalDragWhileOnlyLookingSaysHowToScroll() {
        openSessions(extra: ["-FakeHostProbe", "YES", "-FakeHostFullScreenClaude", "YES", "-SteadyCaret", "YES"])
        openConversation("s-refactor")
        openLiveTerminalFromConversation()
        let fit = element("fit-to-device")
        waitFor(fit, timeout: 10)
        let terminal = element("terminal")
        waitUntil({ (terminal.value as? String)?.contains("#400") == true }, "full-screen Claude isn't on screen")
        let words = element("fit-bar-words")
        XCTAssertTrue(words.label.hasPrefix("Sized for the computer"), words.label)

        let start = terminal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -160)),
                    withVelocity: XCUIGestureVelocity(300), thenHoldForDuration: 0.1)
        waitUntil({ words.label.hasPrefix("Fit to iPhone to scroll") }, "the drag went unanswered: \(words.label)")
        shot("58e-open-terminal-drag-says-fit")
        XCTAssertEqual(probe()["input"], 0, "the drag reached the computer: \(probeLabel)")
        XCTAssertEqual(probe()["answer"], 0, "the terminal's answers reached the computer: \(probeLabel)")
        XCTAssertEqual(probe()["resize"], 0, "the Mac window was resized: \(probeLabel)")
        XCTAssertTrue(fit.exists, "the drag took the size")
        waitUntil({ words.label.hasPrefix("Sized for the computer") }, "the bar kept asking: \(words.label)")
        XCTAssertEqual(probe()["input"], 0, "something reached the computer: \(probeLabel)")
    }

    /// The conversation opens at its newest entry, and one flick glides it far up as a list does, while the
    /// computer's terminal is never attached, typed into or resized.
    func testConversationOpensAtTheBottomAndFlickScrolls() {
        openSessions(extra: ["-FakeHostProbe", "YES"])
        let list = openConversation("s-refactor")
        let newest = element("entry-160")
        waitFor(newest, timeout: 10)
        waitUntil({ self.isOnScreen(newest) }, "the conversation didn't open at its newest entry")
        shot("50-conversation")
        list.swipeDown(velocity: .fast)
        settleConversation()
        XCTAssertFalse(isOnScreen(newest), "a flick didn't move the conversation")
        let visible = visibleEntries()
        XCTAssertLessThanOrEqual(visible.min() ?? .max, 146, "a flick didn't glide: \(visible)")
        XCTAssertEqual(probe()["attach"], 0, "the conversation attached the terminal: \(probeLabel)")
        XCTAssertEqual(probe()["input"], 0, "the conversation typed into the terminal: \(probeLabel)")
        XCTAssertEqual(probe()["resize"], 0, "the Mac window was resized: \(probeLabel)")
    }

    /// An older page comes in above the reader without moving what they read, and only one: once it is in, the reader
    /// is a page away from the top, and the page before waits until they near it. The fake holds the page until the
    /// test has seen where the reader is.
    func testOlderPagesKeepTheReadersPlace() {
        let signal = "dev.useatelier.ios.uitests.older-page.\(UUID().uuidString)"
        openSessions(extra: ["-FakeHostProbe", "YES", "-FakeHostOlderPageSignal", signal])
        openConversation("s-refactor")
        waitFor(element("entry-160"), timeout: 10)
        // Entry 121 is the oldest of the first page: nearing it asks for the page before.
        let reader = element("entry-121")
        var swipes = 0
        while !isOnScreen(reader), swipes < 30 {
            conversationList.swipeDown(velocity: .slow)
            settleConversation()
            // The first page's follow, then at most one older page's.
            XCTAssertLessThanOrEqual(probe()["follow"] ?? 0, 2, "another older page was asked for: \(probeLabel)")
            swipes += 1
        }
        XCTAssertTrue(isOnScreen(reader), "entry-121 never came into view")
        XCTAssertEqual(probe()["follow"], 2, "the reader neared the top and no older page was asked for: \(probeLabel)")
        settleConversation()
        XCTAssertFalse(element("entry-120").exists, "the older page came before the test let it go")
        let before = reader.frame
        notify_post(signal)
        waitFor(element("entry-120"), timeout: 10)
        settleConversation()
        XCTAssertTrue(isOnScreen(reader), "the older page moved the reader off entry 121: \(visibleEntries())")
        XCTAssertLessThan(abs(reader.frame.minY - before.minY), 40,
                          "the older page moved the reader: \(before.minY) → \(reader.frame.minY)")
        XCTAssertEqual(probe()["follow"], 2, "not one older page: \(probeLabel)")
    }

    /// A tool row unfolds its detail with a tap, staying where it was with its detail in view (though the list is at
    /// the bottom); a rejection says what was said instead; a wide code block scrolls sideways inside the reply, the
    /// list staying put; an interrupted reply says so.
    func testAToolRowUnfolds() {
        openSessions()
        let list = openConversation("s-refactor")
        waitFor(element("entry-160"), timeout: 10)
        let edit = scrollToEntry("entry-154")
        XCTAssertEqual(edit.value as? String, "folded")
        let folded = edit.frame
        edit.tap()
        let detail = element("entry-154-detail")
        waitFor(detail)
        settleConversation()
        XCTAssertEqual(edit.value as? String, "unfolded")
        // The row stays where it was; at most the list moves up for its detail to show, never by all of it (the
        // bottom kept still would push the row up by its whole detail, under the navigation bar).
        XCTAssertTrue(isOnScreen(edit), "the row the reader unfolded left the screen")
        XCTAssertLessThan(folded.minY - edit.frame.minY, detail.frame.height / 2, "the row the reader unfolded moved")
        XCTAssertTrue(isOnScreen(detail), "its detail isn't in view")
        shot("50b-tool-unfolded")
        let rejected = scrollToEntry("entry-156")
        XCTAssertTrue(rejected.label.contains("you said: Run it once"), rejected.label)

        // The code block itself in view, not only its reply: with a card below, the list is half the screen.
        let code = scrollToEntry("entry-152-code-0")
        // The end of its 200-column line, past the screen's edge until the block scrolls.
        let lineEnd = element("entry-152-code-0-end")
        XCTAssertFalse(isOnScreen(lineEnd), "the long line fits on screen")
        let frame = list.frame
        let entries = entryFrames()
        for _ in 0..<4 where !isOnScreen(lineEnd) {
            code.swipeLeft()
            settleConversation()
        }
        XCTAssertTrue(isOnScreen(lineEnd), "the code block didn't scroll sideways")
        XCTAssertEqual(steady(list.frame), steady(frame), "the list moved sideways")
        // Every entry where it was, both ways: the list neither scrolled nor slid.
        XCTAssertEqual(entryFrames().mapValues { steady($0) }, entries.mapValues { steady($0) }, "the list moved")
        shot("50d-wide-code")

        let interrupted = scrollToEntry("entry-150")
        XCTAssertTrue(interrupted.label.hasSuffix("interrupted"), interrupted.label)
    }

    /// A tap on the status bar goes up to the oldest entry loaded and stays there: only the reader's own scrolling
    /// takes the list back to the newest entry, not the rows sizing themselves on the way nor the older page.
    func testTheStatusBarTapStaysAtTheTop() {
        openSessions()
        openConversation("s-refactor")
        let newest = element("entry-160")
        waitFor(newest, timeout: 10)
        waitUntil({ self.isOnScreen(newest) }, "the conversation didn't open at its newest entry")
        settleConversation()
        // The clock's side of the status bar (its middle is the Dynamic Island).
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0)).withOffset(CGVector(dx: 0, dy: 25)).tap()
        waitUntil(timeout: 15, { self.element("entry-120").exists }, "no older page came in above the reader")
        settleConversation()
        XCTAssertFalse(isOnScreen(newest), "the list went back to the newest entry")
    }

    /// The network drops while an older page is on its way, and the app connects again by itself: the older page is
    /// asked for again, and the reader at the top gets its entries.
    func testOlderPagesComeAfterTheLinkComesBack() {
        openSessions(extra: ["-FakeHostDropOnOlderPage", "YES"])
        openConversation("s-refactor")
        waitFor(element("entry-160"), timeout: 10)
        let top = element("conversation-top")
        // Entries older than the first page's (121…160) are in the list: a flick can carry the reader past 120.
        let older = { self.entryFrames().keys.contains { (Int($0.dropFirst("entry-".count)) ?? .max) < 121 } }
        // Up to the top, where the older page is asked for (the top row shows while it loads).
        for _ in 0..<16 where !top.exists && !older() { flickConversationDown() }
        waitUntil(timeout: 20, older, "no older page came in after the link came back")
    }

    /// Another conversation replaces the one read (`/clear` on the computer) while the reader is further up: the list
    /// shows the new one's newest entry, not the empty place where the old one was.
    func testAReplacedConversationShowsItsNewestEntry() {
        // The other conversation comes once the reader is in place, however long that took.
        let signal = "dev.useatelier.ios.uitests.start-over.\(UUID().uuidString)"
        openSessions(extra: ["-FakeHostStartOverSignal", signal])
        openConversation("s-refactor")
        waitFor(element("entry-160"), timeout: 10)
        scrollToEntry("entry-140")
        XCTAssertFalse(isOnScreen(element("entry-160")), "the reader is still at the bottom")
        notify_post(signal)
        // The new conversation is longer than the screen: where the reader was lands in the middle of it.
        let newest = element("entry-60")
        waitUntil(timeout: 15, { self.isOnScreen(newest) && newest.label.hasPrefix("Claude: Five") },
                  "the new conversation's newest entry isn't in view")
        // Its beginning, a screen or more above (the top row is laid out only near the screen), says it is new.
        let top = element("conversation-top")
        for _ in 0..<16 where !top.exists { flickConversationDown() }
        XCTAssertEqual(top.label, "New conversation")
    }

    /// A conversation shorter than the screen sits at its bottom, as a chat does, its working line last: what Claude
    /// is doing and for how long.
    func testAShortConversationSitsAtTheBottom() {
        openSessions()
        openConversation("s-tests")
        let working = element("working-line")
        waitFor(working, timeout: 10)
        let first = element("entry-1")
        waitFor(first)
        settleConversation()
        // The list ends above the composer and the background pill this session has.
        let list = conversationList.frame
        XCTAssertGreaterThan(first.frame.minY, list.midY, "the conversation hangs from the top")
        XCTAssertGreaterThan(working.frame.maxY, list.maxY - 24, "the working line isn't at the bottom")
        XCTAssertNotNil(working.label.wholeMatch(of: /Edit SidebarRow\.test\.tsx, \d+ minutes?( \d+ seconds?)?/),
                        working.label)
        shot("50e-short-conversation")
    }

    /// The list is at its very bottom: `last`, its newest row, ends just above the list's bottom edge (the composer's
    /// top), inside the list's bottom margin, neither hidden under the composer nor short of it.
    private func assertAtTheVeryBottom(_ last: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let list = conversationList.frame
        let end = last.frame.maxY
        XCTAssertLessThanOrEqual(end, list.maxY + 0.5,
                                 "\(last.identifier) ends \(end - list.maxY) pt under the composer: not at the bottom",
                                 file: file, line: line)
        XCTAssertGreaterThan(end, list.maxY - 24, "\(last.identifier) ends \(list.maxY - end) pt above the composer",
                             file: file, line: line)
    }

    /// s-flaky's conversation, whose newest entries are long Markdown replies (paragraphs, lists, bold lines, a tool
    /// row between them), opened and still: it stays at its very bottom, the last reply's last line just above the
    /// composer. Rows laid out on the way down come out smaller than estimated there, and UIKit scrolls back into the
    /// content that shrank: that scroll mustn't outlive the list's placing and pull it up.
    private func longRepliesOpenAtTheVeryBottom(extra: [String] = [], shot name: String) {
        openSessions(extra: extra)
        openConversation("s-flaky")
        let last = element("entry-47")
        waitFor(last, timeout: 10)
        settleConversation()
        shot(name)
        assertAtTheVeryBottom(last)
    }

    func testAConversationOfLongRepliesOpensAtItsVeryBottom() {
        longRepliesOpenAtTheVeryBottom(shot: "50h-long-replies-bottom")
    }

    /// The same at iOS's smallest text size, where the rows come out much smaller than estimated.
    func testAConversationOfLongRepliesOpensAtItsVeryBottomInSmallText() {
        longRepliesOpenAtTheVeryBottom(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXS"],
                                       shot: "50h-long-replies-bottom-small-text")
    }

    /// What runs in a session's background shows in its conversation, in a pill of its own right above the composer,
    /// and in the live terminal's bar: the work chip's counts and the next wake-up, read in words.
    func testConversationShowsWhatRunsInTheBackground() {
        openSessions()
        openConversation("s-tests")
        let pill = element("conversation-background")
        waitFor(pill, timeout: 10)
        XCTAssertTrue(pill.label.hasPrefix("In background: 2 agents, 1 shell. Wakes up at "), pill.label)
        let field = element("composer-field")
        waitFor(field)
        XCTAssertLessThanOrEqual(pill.frame.maxY, field.frame.minY + 1, "the pill isn't above the composer")
        XCTAssertGreaterThanOrEqual(pill.frame.minY, conversationList.frame.maxY - 1, "the pill covers the conversation")
        shot("91-conversation-background")
        let words = pill.label
        openLiveTerminalFromConversation()
        let chips = element("terminal-background")
        waitFor(chips, timeout: 10)
        XCTAssertEqual(chips.label, words)
        shot("92-terminal-background")
    }

    /// The pill follows the computer: once the session's work ends only its wake-up is left in it.
    func testConversationBackgroundPillFollowsTheWork() {
        // The work ends only once the test has seen it: XCTest's launch can take over 15 s, so a script timed from the
        // app's start could end it first.
        let signal = "dev.useatelier.ios.ui-tests.script.\(UUID().uuidString)"
        openSessions(extra: ["-FakeHostScript", "states", "-FakeHostScriptDelay", "500", "-FakeHostScriptSignal", signal])
        openConversation("s-tests")
        let pill = element("conversation-background")
        waitFor(pill, timeout: 10)
        XCTAssertTrue(pill.label.hasPrefix("In background: "), pill.label)
        notify_post(signal)
        waitUntil(timeout: 10, { pill.label.hasPrefix("Wakes up at ") }, "the work stayed in the pill: \(pill.label)")
    }

    /// A tap on the pill lists what runs, one by one, as the computer's Background popover does: each agent and shell
    /// with its command and how long it has run, then the wake-ups. The live terminal's bar opens the same list.
    func testConversationBackgroundListsWhatRuns() {
        openSessions()
        openConversation("s-tests")
        let pill = element("conversation-background")
        waitFor(pill, timeout: 10)
        pill.tap()
        let sheet = element("background-sheet")
        waitFor(sheet, timeout: 5)
        let agent = element("background-item-0")
        waitFor(agent)
        // Started 4 and 12 minutes before the fake computer's first state: a slow launch may add one.
        XCTAssertNotNil(agent.label.wholeMatch(of: /Write the waiting cases, for [45] min/), agent.label)
        let shell = element("background-item-2").label
        XCTAssertNotNil(shell.wholeMatch(of: /Run the row tests, npx vitest --watch src\/sidebar, for 1[23] min/), shell)
        let wake = element("background-wake-0")
        // Due 3 hours after the fake computer's first state: from half a minute on, "2 h 59 min".
        XCTAssertNotNil(wake.label.wholeMatch(of: /Nightly snapshot check, Repeats · in (3 h|2 h 5\d min), at \d\d:\d\d/),
                        wake.label)
        // In the computer's order: the agents' section above the shells', the wake-ups last.
        XCTAssertLessThan(agent.frame.minY, element("background-item-2").frame.minY)
        XCTAssertLessThan(element("background-item-2").frame.minY, wake.frame.minY)
        shot("93-background-sheet")
        element("background-done").tap()
        waitUntil({ !sheet.exists }, "the sheet stayed")
        openLiveTerminalFromConversation()
        let chips = element("terminal-background")
        waitFor(chips, timeout: 10)
        chips.tap()
        waitFor(element("background-sheet"), timeout: 5)
        waitFor(element("background-item-0"))
    }

    /// The largest text: the conversation still opens at its newest entry.
    func testConversationAtLargeText() {
        launch(paired: true,
               extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        waitFor(element("connection-status"), timeout: 10)
        waitUntil({ self.element("connection-status").label.contains("Online") }, "not online")
        openConversation("s-refactor")
        let newest = element("entry-160")
        waitFor(newest, timeout: 10)
        waitUntil({ self.isOnScreen(newest) }, "the conversation didn't open at its newest entry")
        shot("50c-conversation-large-text")
    }

    /// The median brightness inside an element, clear of its edges: its background more than its text, 0–255.
    private func level(inside target: XCUIElement) -> Int {
        let band = ScreenPixels.levels(in: target.frame.insetBy(dx: 24, dy: 6)).sorted()
        return band.isEmpty ? 0 : band[band.count / 2]
    }

    /// The darkest point inside an element: where its text is drawn on a light theme.
    private func darkest(in target: XCUIElement) -> Int {
        ScreenPixels.levels(in: target.frame).min() ?? 255
    }

    /// The conversation wears the computer's look, and a new one at once while it shows: Aurora's night, then
    /// Daylight's when the computer turns to it, its cards, replies and an edit's diff included.
    func testTheConversationFollowsTheComputersLook() {
        let signal = "dev.useatelier.ios.uitests.daylight.\(UUID().uuidString)"
        openSessions(extra: ["-FakeHostScript", "daylight", "-FakeHostScriptDelay", "0",
                             "-FakeHostScriptSignal", signal, "-SteadyCaret", "YES"])
        openConversation("s-refactor")
        waitFor(element("entry-160"), timeout: 10)
        // The edit's diff, unfolded.
        let edit = scrollToEntry("entry-154")
        edit.tap()
        let diff = element("entry-154-detail")
        waitFor(diff)
        settleConversation()
        XCTAssertLessThan(level(inside: diff), 60, "the diff isn't dark in Aurora")
        shot("50f-conversation-aurora-diff")
        // A tool row on its card, and the reply just above it (the permission's card leaves the list half the
        // screen).
        let card = scrollToEntry("entry-157")
        let reply = element("entry-155")
        waitUntil({ self.isOnScreen(reply) }, "the reply isn't on screen with the card")
        XCTAssertLessThan(app.backgroundLevel(), 60, "the conversation isn't in Aurora")
        XCTAssertLessThan(level(inside: card), 60, "the tool card isn't dark in Aurora")
        shot("50f-conversation-aurora")

        notify_post(signal)
        waitUntil({ self.app.backgroundLevel() > 200 }, "the conversation didn't turn to Daylight")
        waitUntil({ self.level(inside: card) > 200 }, "the tool card kept Aurora's colours: \(level(inside: card))")
        waitUntil({ self.darkest(in: reply) < 100 }, "the reply isn't dark ink on Daylight: \(darkest(in: reply))")
        shot("50g-conversation-daylight")
        scrollToEntry("entry-154")
        waitUntil({ self.level(inside: diff) > 200 }, "the diff kept Aurora's colours: \(level(inside: diff))")
        shot("50g-conversation-daylight-diff")
    }

    // MARK: The composer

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
        // The field clears as the text goes, or leaves with the composer (a card takes its place): read in one look,
        // so a field gone between two reads isn't a failure.
        waitUntil({
            guard let now = try? field.snapshot() else { return true }
            return (now.value as? String) != text
        }, "Send didn't take the text", file: file, line: line)
    }

    /// A name for the fake host's prompt signal, this test's own.
    private func promptSignal() -> String {
        "dev.useatelier.ios.uitests.prompt.\(UUID().uuidString)"
    }

    /// A prompt sent while Claude works, its background work shown above the composer: the keyboard goes as the text
    /// does, and the app keeps answering (the ··· menu opens). The field gave the keyboard up inside SwiftUI's update,
    /// which then asked SwiftUI for the next responder in the middle of it: the app froze, every tap unanswered.
    func testSendWithBackgroundWorkKeepsTheAppAnswering() {
        openSessions()
        openConversation("s-tests")
        waitFor(element("conversation-background"), timeout: 10)
        waitFor(element("composer-stop"))
        send("One more check")
        waitUntil(timeout: 15, { !self.app.keyboards.firstMatch.exists }, "the keyboard stayed after Send")
        let more = element("conversation-more")
        waitFor(more, timeout: 15)
        more.tap()
        waitFor(app.buttons["Open Terminal"], timeout: 15)
        shot("51k-sent-with-background-work")
    }

    /// A prompt shows at once as pending, then as its own entry once the transcript has it; while Claude works, the
    /// working line shows above the composer and Stop in it, and both go when the reply comes. Each step of the fake
    /// Claude waits for the test's signal, so each phase holds while the test looks at it.
    func testSendAPromptAndSeeItAnswered() {
        let signal = promptSignal()
        openSessions(extra: ["-FakeHostPromptSignal", signal, "-SteadyCaret", "YES"])
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        let stop = element("composer-stop")
        XCTAssertFalse(stop.exists, "Stop shows while Claude waits for a prompt")
        send("Add a test")
        let field = element("composer-field")
        XCTAssertFalse((field.value as? String)?.contains("Add a test") == true, "the field kept the sent text")
        // Typed into Claude's prompt, not yet in the transcript: the bubble waits, and Claude works already.
        let pending = element("pending-prompt")
        waitFor(pending, timeout: 5)
        waitUntil({ pending.label == "You: Add a test, sent" }, "the prompt never went")
        let working = element("working-line")
        waitFor(working)
        waitFor(stop)
        // The newest rows show above the composer, not under it.
        XCTAssertLessThanOrEqual(working.frame.maxY, field.frame.minY, "the working line is under the composer")
        shot("51a-pending")
        XCTAssertTrue(pending.exists && pending.label.hasSuffix(", sent"), "the shot came after the pending bubble")
        // The transcript writes the prompt, and the Read Claude starts with: the entry takes the bubble's place.
        notify_post(signal)
        let prompt = element("entry-5")
        waitFor(prompt, timeout: 5)
        XCTAssertEqual(prompt.label, "You: Add a test")
        waitFor(element("entry-6"))
        waitUntil({ !pending.exists }, "the pending bubble stayed beside its entry")
        XCTAssertTrue(working.exists && stop.exists, "Claude stopped working before the reply")
        shot("51-working")
        XCTAssertTrue(working.exists && stop.exists, "the shot came after Claude's work")
        // Claude replies, and the work ends.
        notify_post(signal)
        let reply = element("entry-7")
        waitFor(reply, timeout: 5)
        XCTAssertTrue(reply.label.hasPrefix("Claude: "), reply.label)
        waitUntil({ !working.exists && !stop.exists }, "Claude still shows as working")
        XCTAssertTrue(element("composer-send").exists)
    }

    /// A prompt still on its way into the transcript when the session is left is there when the session is opened
    /// again, and its entry takes its place once the transcript has it: leaving never loses what was said.
    func testAPromptOnItsWayStaysWhenTheSessionIsLeft() {
        let signal = promptSignal()
        openSessions(extra: ["-FakeHostPromptSignal", signal, "-SteadyCaret", "YES"])
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        send("Add a test")
        let pending = element("pending-prompt")
        waitFor(pending, timeout: 5)
        waitUntil({ pending.label == "You: Add a test, sent" }, "the prompt never went")
        back()
        waitFor(element("session-s-polish"))
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        waitFor(pending, timeout: 5)
        XCTAssertEqual(pending.label, "You: Add a test, sent")
        shot("51d-pending-back")
        XCTAssertTrue(pending.exists, "the shot came after the pending bubble")
        // The transcript writes the prompt: its entry takes the bubble's place.
        notify_post(signal)
        let prompt = element("entry-5")
        waitFor(prompt, timeout: 5)
        XCTAssertEqual(prompt.label, "You: Add a test")
        waitUntil({ !pending.exists }, "the pending bubble stayed beside its entry")
    }

    /// The first prompt of a new session shows at once, before Claude Code has written anything: "Nothing yet" never
    /// stands in its place while it is on its way.
    func testTheFirstPromptOfANewSessionShowsAtOnce() {
        let signal = promptSignal()
        openSessions(extra: ["-FakeHostPromptSignal", signal, "-SteadyCaret", "YES"])
        let plus = scrollTo("plus-w-sidebar")
        waitUntil({ plus.isEnabled }, "the + stayed disabled")
        plus.press(forDuration: 1)
        let item = app.buttons
            .matching(NSPredicate(format: "label == 'New Session' OR label BEGINSWITH 'New Session, '")).firstMatch
        waitFor(item)
        item.tap()
        let nothingYet = element("conversation-state")
        waitFor(nothingYet, timeout: 10)
        send("Add a test")
        let pending = element("pending-prompt")
        waitFor(pending, timeout: 5)
        waitUntil({ pending.label == "You: Add a test, sent" }, "the prompt never went")
        XCTAssertFalse(nothingYet.exists, "\"Nothing yet\" still shows over the prompt")
        shot("51e-pending-new-session")
        XCTAssertTrue(pending.exists, "the shot came after the pending bubble")
        // The transcript starts with the prompt: its entry takes the bubble's place.
        notify_post(signal)
        let prompt = element("entry-1")
        waitFor(prompt, timeout: 5)
        XCTAssertEqual(prompt.label, "You: Add a test")
        waitUntil({ !pending.exists }, "the pending bubble stayed beside its entry")
    }

    /// Stop interrupts Claude where it is: the running Read says so, and the reply it was working toward never comes.
    func testStopWhileClaudeWorks() {
        let signal = promptSignal()
        openSessions(extra: ["-FakeHostPromptSignal", signal, "-SteadyCaret", "YES"])
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        send("Add a test")
        let stop = element("composer-stop")
        waitFor(stop)
        // The transcript writes the prompt and the Read Claude starts with; the reply waits for the next signal.
        notify_post(signal)
        let read = element("entry-6")
        waitFor(read, timeout: 5)
        XCTAssertTrue(read.label.hasPrefix("Read "), read.label)
        XCTAssertTrue(read.label.contains("running"), read.label)
        stop.tap()
        waitUntil({ read.label.hasSuffix(", interrupted") }, "the running Read wasn't interrupted: \(read.label)")
        waitUntil({ !self.element("working-line").exists && !stop.exists }, "Claude still shows as working")
        // The signal that would bring the reply: Claude let that work go, so none comes.
        notify_post(signal)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertFalse(element("entry-7").exists, "a reply came after Stop: \(element("entry-7").label)")
    }

    /// Entries that come while the reader is further up wait behind the "New messages" pill, which brings them down.
    func testNewMessagesWhileReadingAbove() {
        openSessions(extra: ["-FakeHostClaudeLag", "3000", "-SteadyCaret", "YES"])
        scrollTo("allow-s-refactor").tap()
        openConversation("s-refactor")
        // Claude's reply once the allowed tests ran.
        waitFor(element("entry-161"), timeout: 15)
        settleConversation()
        send("Add a test")
        conversationList.swipeDown()
        conversationList.swipeDown()
        let pill = element("new-messages")
        waitFor(pill, timeout: 10)
        pill.tap()
        let reply = element("entry-164")
        waitUntil({ self.isOnScreen(reply) }, "the reply to the prompt isn't in view")
        XCTAssertTrue(reply.label.hasPrefix("Claude: "), reply.label)
        waitUntil({ !pill.exists }, "the pill stayed at the bottom")
    }

    /// Claude asked something while the prompt was on its way: the text waits unsent in Claude's prompt on the
    /// computer, so it isn't put back here nor shown as sent, and a notice says where it is.
    func testATextLeftOnTheComputerIsSaidSo() {
        openSessions(extra: ["-SteadyCaret", "YES"])
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        let typed = "Check the database"
        send(typed)
        let notice = element("left-on-computer")
        waitFor(notice)
        XCTAssertTrue(element("left-on-computer-open").exists, "the notice doesn't offer the terminal")
        XCTAssertFalse(element("pending-prompt").exists, "the text shows as sent")
        // Nothing on screen holds the text: no field, no bubble.
        for field in app.textFields.allElementsBoundByIndex + app.textViews.allElementsBoundByIndex {
            XCTAssertFalse((field.value as? String)?.contains(typed) == true, "a field holds the text: \(field)")
        }
        let holders = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", typed))
        XCTAssertEqual(holders.count, 0, "something on screen holds the text")
        shot("51b-left-on-computer")
        element("left-on-computer-dismiss").tap()
        waitUntil({ !notice.exists }, "the notice stayed after its ×")
    }

    /// Claude finished, and the prompt sent from here never came into the conversation (the fake's transcript never
    /// writes a prompt about untracked files): its "sent" bubble gives way to a notice saying so, which × closes; the
    /// composer keeps working.
    func testAPromptThatNeverShowsSaysSo() {
        openSessions(extra: ["-SteadyCaret", "YES"])
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        let typed = "Stage the untracked changes"
        send(typed)
        let pending = element("pending-prompt")
        waitFor(pending, timeout: 5)
        let notice = element("missing-prompt")
        waitFor(notice, timeout: 15)
        XCTAssertFalse(pending.exists, "the prompt still shows as sent")
        XCTAssertTrue(app.staticTexts["This message didn't show up in the conversation."].exists, "the notice says nothing")
        XCTAssertTrue(app.staticTexts[typed].exists, "the notice doesn't say which message")
        XCTAssertFalse(element("entry-5").exists, "the prompt's entry came")
        shot("51c-missing-prompt")
        XCTAssertTrue(notice.exists && !pending.exists, "the shot came after the notice")
        element("missing-prompt-dismiss").tap()
        waitUntil({ !notice.exists }, "the notice stayed after its ×")
        send("Add a test")
        let prompt = element("entry-5")
        waitFor(prompt, timeout: 10)
        XCTAssertEqual(prompt.label, "You: Add a test")
    }

    /// `/compact` in `style`: while Claude compacts (the session idle, only its detail saying so), the working line at
    /// the bottom says it with Atelier's word; once done, the command shows above the divider of the compaction it
    /// asked for (Claude Code writes them the other way round), and the line goes. The fake's compaction holds until
    /// the test lets it end.
    private func compactAndLook(_ style: String, shots: String) {
        let signal = promptSignal()
        openSessions(extra: ["-FakeHostPromptSignal", signal, "-SteadyCaret", "YES", "-ClaudeSessionStyle", style])
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        send("/compact")
        let working = element("working-line")
        waitFor(working, timeout: 5)
        XCTAssertEqual(working.label, "Compacting…")
        XCTAssertTrue(element("conversation-title").label.contains("Compacting…"), element("conversation-title").label)
        XCTAssertLessThanOrEqual(working.frame.maxY, element("composer-field").frame.minY,
                                 "the working line is under the composer")
        shot("\(shots)-compacting")
        XCTAssertTrue(working.exists, "the shot came after the compaction")
        notify_post(signal)
        let divider = element("entry-5")
        let command = element("entry-6")
        waitFor(divider, timeout: 5)
        waitFor(command)
        XCTAssertEqual(divider.label, "Conversation compacted")
        XCTAssertEqual(command.label, "You: /compact")
        waitUntil({ !working.exists }, "the working line stayed once the compaction was over")
        settleConversation()
        XCTAssertLessThanOrEqual(command.frame.maxY, divider.frame.minY + 0.5,
                                 "the /compact shows under its divider: \(command.frame) \(divider.frame)")
        XCTAssertFalse(element("pending-prompt").exists, "the /compact still shows as sent")
        shot("\(shots)-compacted")
    }

    func testCompactingShowsAtTheConversationsBottom() {
        compactAndLook("conversation", shots: "51d")
    }

    func testTerminalStyleCompactingShowsAtTheBottom() {
        compactAndLook("terminal", shots: "51e")
    }

    // MARK: The cards

    /// The field has the keyboard's focus.
    private func isFocused(_ field: XCUIElement) -> Bool {
        (field.value(forKey: "hasKeyboardFocus") as? Bool) == true
    }

    /// The card is the conversation's last row, and a tall one goes past the screen's bottom: drags the conversation
    /// toward its end until `id` can be hit.
    @discardableResult
    private func reachInCard(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(id)
        waitFor(target, file: file, line: line)
        for _ in 0..<10 where !isOnScreen(target) {
            dragConversation(older: false)
            settleConversation()
        }
        XCTAssertTrue(isOnScreen(target), "\(id) can't be reached in the card", file: file, line: line)
        return target
    }

    /// s-refactor waits on a Bash permission: the card takes the composer's place with Claude Code's own four
    /// options and the amend link; Yes answers it on the computer, nothing typed into its terminal.
    func testPermissionCardAnswersTheDialog() {
        openSessions(extra: ["-FakeHostProbe", "YES"])
        openConversation("s-refactor")
        let card = element("dialog-card")
        waitFor(card, timeout: 10)
        XCTAssertEqual(card.value as? String, "permission")
        XCTAssertEqual(card.label, "Claude wants to run a command")
        for n in 1...4 { XCTAssertTrue(element("dialog-option-\(n)").exists, "no option \(n)") }
        XCTAssertEqual(element("dialog-option-1").label, "1. Yes")
        XCTAssertEqual(element("dialog-option-4").label, "4. No")
        // The request's row, waiting, shows right above the card: the conversation kept to its bottom.
        let call = element("entry-160")
        waitUntil({ self.isOnScreen(call) }, "the waiting call isn't in view above the card")
        XCTAssertEqual(element("dialog-amend").label, "No, and tell Claude what to do differently")
        XCTAssertFalse(element("composer-field").exists, "the composer shows beside the card")
        shot("52-permission")
        XCTAssertTrue(card.exists && element("dialog-amend").exists, "the shot came after the card")
        element("dialog-option-1").tap()
        waitUntil({ !card.exists }, "the card stayed after Yes")
        waitUntil(timeout: 10, { call.label.contains("done") }, "the call didn't run: \(call.label)")
        XCTAssertEqual(probe()["input"], 0, "the answer was typed into the terminal: \(probeLabel)")
        waitFor(element("composer-field"))
    }

    /// The card is the conversation's last row: dragged toward older entries, it goes down and away with them, so what
    /// was under it can be read; a pill says Claude needs the reader meanwhile, and its tap brings the card back.
    func testTheCardScrollsWithTheConversation() {
        openSessions(extra: ["-ExposeMotion", "YES"])
        openConversation("s-refactor")
        let card = element("dialog-card")
        waitFor(card, timeout: 10)
        waitUntil({ self.isOnScreen(card) }, "the card isn't in view")
        settleConversation()
        let pill = element("card-pill")
        XCTAssertFalse(pill.exists, "the pill shows with the card in view")
        let before = card.frame
        dragConversation(older: true)
        settleConversation()
        waitUntil({ !self.isOnScreen(card) || card.frame.minY > before.minY + 100 },
                  "the card stayed where it was: \(card.frame), before \(before)")
        // Further up, the card out of view: the pill says Claude needs the reader.
        for _ in 0..<3 where isOnScreen(card) {
            dragConversation(older: true)
            settleConversation()
        }
        XCTAssertFalse(isOnScreen(card), "the card stayed in view: \(card.frame)")
        waitFor(pill)
        XCTAssertEqual(pill.label, "Claude needs you")
        // The probe the arrival test reads counts it: once.
        XCTAssertEqual(element("motion-card-pill-shows").value as? String, "1", "the pill's probe doesn't count it")
        shot("52c-card-scrolled-away")
        XCTAssertTrue(pill.exists, "the shot came after the pill went")
        pill.tap()
        waitUntil({ self.isOnScreen(card) && self.isOnScreen(self.element("dialog-option-1")) },
                  "the pill didn't bring the card back")
        waitUntil({ !pill.exists }, "the pill stayed with the card back in view")
    }

    /// s-refactor's permission answered, a prompt about steps: the plan's card comes while the reader is further up.
    /// It doesn't move them: what they read stays where it was, and the pill says Claude needs them; its tap brings
    /// the card. `signal` holds each step of the fake Claude until the test posts it.
    func testACardThatComesWhileReadingAboveWaitsForTheReader() {
        let signal = promptSignal()
        openSessions(extra: ["-FakeHostPromptSignal", signal, "-SteadyCaret", "YES"])
        openConversation("s-refactor")
        let yes = element("dialog-option-1")
        waitFor(yes, timeout: 10)
        yes.tap()
        waitFor(element("composer-field"), timeout: 10)
        send("Prepare the steps")
        // The prompt's entry, then the reader goes further up.
        notify_post(signal)
        settleConversation()
        dragConversation(older: true)
        settleConversation()
        dragConversation(older: true)
        settleConversation()
        let reading = visibleEntries()
        XCTAssertFalse(reading.isEmpty, "nothing in view to keep")
        guard let kept = reading.first.map({ "entry-\($0)" }) else { return }
        let before = element(kept).frame
        // The plan.
        notify_post(signal)
        let pill = element("card-pill")
        waitFor(pill, timeout: 10)
        settleConversation()
        XCTAssertEqual(steady(element(kept).frame), steady(before), "the card moved the reader")
        XCTAssertFalse(isOnScreen(element("dialog-card")), "the card came into view by itself")
        pill.tap()
        let card = element("dialog-card")
        waitUntil({ self.isOnScreen(card) && card.value as? String == "plan" }, "the pill didn't bring the plan")
        waitUntil({ !pill.exists }, "the pill stayed with the card in view")
    }

    /// A card that comes while the reader is at the bottom glides into view, with no pill on the way: the pill's
    /// probe counts every time it came up.
    func testACardThatComesAtTheBottomGlidesIn() {
        openSessions(extra: ["-SteadyCaret", "YES", "-ExposeMotion", "YES"])
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        send("Prepare the steps")
        let card = element("dialog-card")
        waitFor(card, timeout: 10)
        waitUntil({ self.isOnScreen(card) }, "the card didn't come into view")
        settleConversation()
        XCTAssertFalse(element("card-pill").exists, "the pill shows with the card in view")
        let shows = element("motion-card-pill-shows")
        waitFor(shows)
        XCTAssertEqual(shows.value as? String, "0", "the pill came up while the card glided in")
    }

    /// An unfolded plan stays unfolded when its card scrolls far away and back: its cell is reused meanwhile.
    func testAnUnfoldedPlanStaysUnfoldedAcrossScrolling() {
        openSessions(extra: ["-SteadyCaret", "YES"])
        openConversation("s-refactor")
        let yes = element("dialog-option-1")
        waitFor(yes, timeout: 10)
        yes.tap()
        waitFor(element("composer-field"), timeout: 10)
        send("Prepare the steps")
        let plan = element("dialog-plan")
        waitFor(plan, timeout: 10)
        reachInCard("plan-expand").tap()
        waitUntil({ plan.frame.height > 220 }, "the plan didn't unfold: \(plan.frame.height)")
        for _ in 0..<5 {
            dragConversation(older: true)
            settleConversation()
        }
        XCTAssertFalse(plan.exists && isOnScreen(plan), "the plan is still in view")
        element("card-pill").tap()
        waitFor(plan)
        settleConversation()
        XCTAssertGreaterThan(plan.frame.height, 220, "the plan folded again")
    }

    /// No can carry what Claude should do instead: its link arms the composer (the option's chip, the amend wording as
    /// placeholder, the field focused); × brings the card back and keeps the text for when the option is armed again;
    /// sent, the call is turned down with it.
    func testAmendAPermission() {
        openSessions(extra: ["-SteadyCaret", "YES"])
        openConversation("s-refactor")
        let amend = element("dialog-amend")
        waitFor(amend, timeout: 10)
        amend.tap()
        let field = element("composer-field")
        waitFor(field)
        XCTAssertEqual(field.placeholderValue, "No, and tell Claude what to do differently")
        waitUntil({ self.isFocused(field) }, "arming the option didn't put the cursor in the field")
        XCTAssertTrue(app.staticTexts["4. No"].exists, "no chip names the option the text answers")
        let card = element("dialog-card")
        XCTAssertTrue(card.exists, "the card's title row went")
        XCTAssertFalse(element("dialog-option-1").exists, "the options show while the composer takes the text")
        field.typeText("Run the fast tests")
        let cancel = element("composer-cancel-field")
        XCTAssertEqual(cancel.label, "Cancel No, and tell Claude what to do differently")
        cancel.tap()
        waitFor(element("dialog-option-1"))
        XCTAssertFalse(field.exists, "the composer stayed beside the whole card")
        amend.tap()
        waitFor(field)
        XCTAssertEqual(field.value as? String, "Run the fast tests", "the text went with the option")
        element("composer-send").tap()
        waitUntil({ !card.exists }, "the card stayed after the answer")
        let call = element("entry-160")
        waitUntil(timeout: 10, { call.label.contains("failed") && call.label.contains("you said: Run the fast tests") },
                  "the call wasn't turned down with the text: \(call.label)")
    }

    /// s-question asks two questions, one card at a time: each option says what Claude said it means, a tap answers
    /// and the next question comes; "Type something." takes the composer's text; the review page shows the dialog's
    /// own rows, and Submit answers ends it with the answer in the conversation.
    func testQuestionsOneAtATime() {
        openSessions(extra: ["-SteadyCaret", "YES"])
        openConversation("s-question")
        let progress = element("dialog-progress")
        waitFor(progress, timeout: 10)
        XCTAssertEqual(progress.label, "1 of 2")
        let card = element("dialog-card")
        XCTAssertEqual(card.value as? String, "question")
        XCTAssertEqual(element("dialog-option-1").label, "1. 30 seconds, Recovers fast; more reconnects at once")
        XCTAssertTrue(app.staticTexts["Which cap should reconnects use?"].exists, "the question isn't on the card")
        shot("53-question")
        XCTAssertEqual(progress.label, "1 of 2", "the shot came after the first question")
        element("dialog-option-1").tap()
        waitUntil({ progress.label == "2 of 2" }, "the second question didn't come: \(progress.label)")
        reachInCard("dialog-option-3").tap()
        let field = element("composer-field")
        waitFor(field)
        XCTAssertEqual(field.placeholderValue, "Type something.")
        XCTAssertTrue(app.staticTexts["3. Type something."].exists, "no chip names the option the text answers")
        waitUntil({ self.isFocused(field) }, "arming the option didn't put the cursor in the field")
        field.typeText("Yes, at 25%")
        element("composer-send").tap()
        // The review page, which no question of the entry matches: the dialog's rows as they are.
        let rows = element("dialog-rows")
        waitFor(rows, timeout: 10)
        XCTAssertTrue(rows.label.contains("→ Yes, at 25%"), rows.label)
        XCTAssertFalse(progress.exists, "the review page counts as a question")
        let submit = reachInCard("dialog-option-1")
        XCTAssertEqual(submit.label, "1. Submit answers")
        submit.tap()
        waitUntil({ !card.exists }, "the card stayed after Submit answers")
        let answer = element("entry-5")
        waitFor(answer, timeout: 10)
        XCTAssertTrue(answer.label.hasPrefix("You answered: "), answer.label)
    }

    /// A prompt about steps gets a plan: the card shows it in Markdown, folded to its start until "Read the whole
    /// plan", with the plan dialog's own options.
    func testPlanCard() {
        openSessions(extra: ["-SteadyCaret", "YES"])
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        send("Prepare the steps")
        let card = element("dialog-card")
        waitFor(card, timeout: 10)
        XCTAssertEqual(card.value as? String, "plan")
        XCTAssertEqual(card.label, "Claude's plan is ready")
        let plan = element("dialog-plan")
        waitFor(plan)
        XCTAssertTrue(plan.label.contains("Cover the three busiest screens"), plan.label)
        let folded = plan.frame.height
        XCTAssertLessThanOrEqual(folded, 197, "the plan isn't folded")
        XCTAssertEqual(element("dialog-option-1").label, "1. Yes, and use auto mode")
        shot("54-plan")
        XCTAssertEqual(plan.frame.height, folded, "the shot came after the plan unfolded")
        element("plan-expand").tap()
        waitUntil({ plan.frame.height > folded + 20 }, "the plan didn't unfold: \(plan.frame.height)")
        reachInCard("dialog-option-2").tap()
        waitUntil({ !card.exists }, "the card stayed after the plan was approved")
    }

    /// A slash command's menu is answered in the terminal: the card says so, closes the menu from here (Esc on the
    /// computer), or opens the terminal fitted, the computer keeping its size.
    func testMenuCard() {
        openSessions(extra: ["-SteadyCaret", "YES"])
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        send("/agents")
        let close = element("dialog-close-menu")
        waitFor(close, timeout: 10)
        XCTAssertTrue(element("dialog-open-terminal").exists)
        XCTAssertEqual(element("dialog-card").value as? String, "menu")
        shot("55-menu")
        XCTAssertTrue(close.exists, "the shot came after the menu card")
        close.tap()
        waitUntil({ !close.exists }, "the menu card stayed after Close the menu")
        send("/agents")
        let open = element("dialog-open-terminal")
        waitFor(open, timeout: 10)
        open.tap()
        waitFor(element("fit-to-device"), timeout: 10)
    }

    /// A new Claude session in a folder Claude Code hasn't seen asks to trust it first: the card only opens the
    /// terminal (Esc there would exit Claude Code).
    func testTrustCardOnlyOpensTheTerminal() {
        openSessions()
        waitUntil({ self.element("new-session").isEnabled }, "+ stayed disabled")
        openNewSessionSheet()
        choosePlace("project-p-notes")
        element("new-session-start").tap()
        let open = element("dialog-open-terminal")
        waitFor(open, timeout: 15)
        XCTAssertEqual(element("dialog-card").value as? String, "trust")
        XCTAssertFalse(element("dialog-close-menu").exists, "the trust card offers to close it")
        XCTAssertFalse(element("conversation-open-terminal").exists, "the terminal is offered twice")
        // No conversation yet to scroll: the card stands at the bottom, in the composer's place.
        XCTAssertTrue(element("dialog-card-scroll").exists, "the trust card isn't at the screen's bottom")
        shot("55b-trust")
        XCTAssertTrue(open.exists && !element("dialog-close-menu").exists, "the shot came after the trust card")
    }

    /// A dialog the computer can't read goes to the terminal: no options to guess from.
    func testRefusedReadGoesToTheTerminal() {
        openSessions()
        openConversation("s-migrate")
        let open = element("dialog-open-terminal")
        waitFor(open, timeout: 10)
        let card = element("dialog-card")
        XCTAssertEqual(card.value as? String, "refused")
        XCTAssertTrue(card.label.hasPrefix("Answer this one in the terminal"), card.label)
        XCTAssertFalse(element("dialog-option-1").exists, "the card offers options it couldn't read")
        XCTAssertFalse(element("dialog-close-menu").exists)
    }

    /// The largest text: the card, taller than the screen, opens at its top, its title in view; the conversation
    /// scrolls on to its last option (the card doesn't scroll inside itself).
    func testCardAtLargeText() {
        launch(paired: true,
               extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        waitFor(element("connection-status"), timeout: 10)
        waitUntil({ self.element("connection-status").label.contains("Online") }, "not online")
        openConversation("s-refactor")
        let card = element("dialog-card")
        waitFor(card, timeout: 10)
        settleConversation()
        XCTAssertTrue(isOnScreen(card), "the card didn't open at its top")
        XCTAssertFalse(isOnScreen(element("dialog-option-4")), "the card fits the screen: nothing to prove here")
        XCTAssertFalse(element("dialog-card-scroll").exists, "the card scrolls inside itself in the conversation")
        let last = reachInCard("dialog-option-4")
        shot("52b-permission-large-text")
        XCTAssertTrue(last.isHittable, "the shot came after the last option was in reach")
    }

    /// At the largest text a question's card scrolls: the next question opens at its top, its header, "2 of 2" and
    /// the question in view, not scrolled to where the answer to the one before was.
    func testTheNextQuestionOpensAtItsTop() {
        launch(paired: true,
               extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        waitFor(element("connection-status"), timeout: 10)
        waitUntil({ self.element("connection-status").label.contains("Online") }, "not online")
        openConversation("s-question")
        let progress = element("dialog-progress")
        waitFor(progress, timeout: 10)
        reachInCard("dialog-option-2").tap()
        waitUntil({ progress.label == "2 of 2" }, "the second question didn't come: \(progress.label)")
        waitUntil({ self.isOnScreen(progress) }, "the second question opened scrolled down, its \"2 of 2\" out of view")
        XCTAssertTrue(isOnScreen(element("dialog-card")), "the second question's header isn't in view")
        shot("53b-next-question-large-text")
        XCTAssertTrue(progress.label == "2 of 2" && isOnScreen(progress), "the shot came after the second question")
    }

    /// The largest text: a card only the terminal answers is the conversation's last row too, and the conversation
    /// scrolls to its button.
    func testTerminalOnlyCardAtLargeText() {
        launch(paired: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
                                     "-SteadyCaret", "YES"])
        waitFor(element("connection-status"), timeout: 10)
        waitUntil({ self.element("connection-status").label.contains("Online") }, "not online")
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        send("/agents")
        let card = element("dialog-card")
        waitFor(card, timeout: 10)
        XCTAssertEqual(card.value as? String, "menu")
        XCTAssertFalse(element("dialog-card-scroll").exists, "the card scrolls inside itself in the conversation")
        let open = reachInCard("dialog-open-terminal")
        shot("55c-menu-large-text")
        XCTAssertTrue(open.isHittable, "the shot came after the button was in reach")
    }

    // MARK: Terminal style

    /// Settings › Claude sessions: the conversation by default; with Terminal style chosen, a Claude session opens
    /// drawn as Claude Code draws it, its permission as text rows that answer the dialog.
    func testSettingsChoosesTheTerminalStyle() {
        openSessions()
        element("open-settings").tap()
        let conversation = element("style-conversation")
        let terminal = element("style-terminal")
        waitFor(conversation)
        XCTAssertTrue(conversation.isSelected, "Conversation isn't the style at first")
        XCTAssertFalse(terminal.isSelected, "Terminal style is chosen at first")
        shot("57-settings-style")
        XCTAssertTrue(conversation.isSelected && !terminal.isSelected, "the shot came after the choice")
        terminal.tap()
        waitUntil({ terminal.isSelected && !conversation.isSelected }, "Terminal style wasn't chosen")
        element("settings-done").tap()
        openConversation("s-refactor")
        waitUntil({ (self.conversationList.value as? String) == "terminal" }, "the conversation isn't in Terminal style")
        let card = element("dialog-card")
        waitFor(card, timeout: 10)
        XCTAssertEqual(card.value as? String, "permission")
        XCTAssertEqual(element("dialog-option-1").label, "1. Yes")
        // The request's row, waiting, right above the card.
        let call = element("entry-160")
        waitUntil({ self.isOnScreen(call) }, "the waiting call isn't in view above the card")
        shot("56-terminal-style")
        XCTAssertTrue(card.exists && (conversationList.value as? String) == "terminal", "the shot came after the card")
        element("dialog-option-1").tap()
        waitUntil({ !card.exists }, "the card stayed after 1. Yes")
        waitUntil(timeout: 10, { call.label.contains("done") }, "the call didn't run: \(call.label)")
    }

    /// Terminal style's permission, as Claude Code words its keys: "Tab to amend" arms the composer with the amend
    /// wording and × brings the options back; "Esc to cancel" chooses No without text, and the call is turned down.
    func testTerminalStyleEscAndTab() {
        openSessions(extra: ["-ClaudeSessionStyle", "terminal", "-SteadyCaret", "YES"])
        openConversation("s-refactor")
        let escape = element("dialog-escape")
        let amend = element("dialog-amend")
        waitFor(escape, timeout: 10)
        waitFor(amend)
        XCTAssertEqual(conversationList.value as? String, "terminal")
        amend.tap()
        let field = element("composer-field")
        waitFor(field)
        XCTAssertEqual(field.placeholderValue, "No, and tell Claude what to do differently")
        XCTAssertFalse(element("dialog-option-1").exists, "the options show while the composer takes the text")
        element("composer-cancel-field").tap()
        waitFor(escape)
        XCTAssertFalse(field.exists, "the composer stayed beside the whole card")
        escape.tap()
        let card = element("dialog-card")
        waitUntil({ !card.exists }, "the card stayed after Esc to cancel")
        let call = element("entry-160")
        waitUntil(timeout: 10, { call.label.contains("failed") }, "the call wasn't turned down: \(call.label)")
    }

    /// Side by side (a phone on its side), the conversation stays open beside the list: Terminal style chosen in
    /// Settings draws every row of it again at once (Claude's task list, a card, becomes Claude Code's shorter lines),
    /// the reader's place kept.
    func testSwitchingToTheTerminalStyleKeepsTheReadersPlace() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        openSessions(extra: ["-ForceSplit", "YES", "-SteadyCaret", "YES"])
        openConversation("s-refactor")
        // Answered, the permission's card makes way for the composer: the list has the room to read in.
        let yes = element("dialog-option-1")
        waitFor(yes, timeout: 10)
        yes.tap()
        let composer = element("composer-field")
        waitFor(composer, timeout: 10)
        // On its side, the phone shows the list beside the conversation.
        XCUIDevice.shared.orientation = .landscapeLeft
        waitUntil(timeout: 10, { self.element("open-settings").isHittable && composer.exists }, "no split")
        // The split's column follows the conversation again: its list shows once the page is in (the composer shows
        // before it, under "Opening the conversation…").
        waitFor(conversationList, timeout: 10)
        // Claude's task list, a card of its own in the conversation.
        let tasks = scrollToEntry("entry-135")
        // On its side the list is short, and a card is "on screen" with most of it under the navigation bar: it
        // shrinks in Terminal style, which would move its middle out of sight with the reader's place kept. Bring it
        // wholly into view first, so the place is what is checked.
        let under = conversationViewport.minY + 12 - tasks.frame.minY
        if under > 0 {
            let start = conversationList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            let end = start.withOffset(CGVector(dx: 0, dy: under))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
            settleConversation()
        }
        let before = tasks.frame
        XCTAssertGreaterThan(before.minY, conversationViewport.minY, "the task list stays under the bar: \(before)")
        XCTAssertGreaterThan(before.height, 130, "the task list isn't the conversation's card: \(before)")
        XCTAssertEqual(conversationList.value as? String, "conversation")
        element("open-settings").tap()
        let terminal = element("style-terminal")
        waitFor(terminal)
        terminal.tap()
        waitUntil({ terminal.isSelected }, "Terminal style wasn't chosen")
        element("settings-done").tap()
        waitUntil({ (self.conversationList.value as? String) == "terminal" }, "the conversation isn't in Terminal style")
        settleConversation()
        XCTAssertTrue(isOnScreen(tasks), "the reader's place was lost: \(visibleEntries()), \(tasks.frame)")
        XCTAssertLessThan(abs(tasks.frame.minY - before.minY), 40,
                          "the reader's place moved: \(before.minY) → \(tasks.frame.minY)")
        // Drawn again: Claude Code's lines, shorter than the card.
        XCTAssertLessThan(tasks.frame.height, before.height - 30, "the task list wasn't drawn again: \(tasks.frame)")
        XCTAssertFalse(isOnScreen(element("entry-160")), "the list went to the bottom")
    }

    /// The largest text in Terminal style: the mark column grows with the text, so a reply's `⏺` never runs into
    /// its first words. (The mark is hidden from VoiceOver; XCUITest still sees it, with its frame.)
    func testTerminalStyleAtLargeText() {
        launch(paired: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
                                     "-ClaudeSessionStyle", "terminal", "-SteadyCaret", "YES"])
        waitFor(element("connection-status"), timeout: 10)
        waitUntil({ self.element("connection-status").label.contains("Online") }, "not online")
        openConversation("s-refactor")
        // Answered, the permission's card makes way: the list has the room for a reply at this size.
        reachInCard("dialog-option-1").tap()
        waitFor(element("composer-field"), timeout: 10)
        // A reply with code: its paragraphs are elements of their own, where its text starts.
        let reply = scrollToEntry("entry-152")
        let mark = reply.staticTexts.matching(NSPredicate(format: "label == %@", "\u{23FA}\u{FE0E}")).firstMatch
        let words = reply.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "The list's handler"))
            .firstMatch
        waitFor(mark)
        waitFor(words)
        let (markFrame, wordsFrame) = (mark.frame, words.frame)
        // The mark sits on the reply's first line…
        XCTAssertLessThan(abs(markFrame.minY - wordsFrame.minY), markFrame.height / 2, "\(markFrame) \(wordsFrame)")
        // …whole: a column that doesn't grow with the text squeezes the mark's frame and cuts the glyph (to about a
        // quarter of the line's height here), where its own width is about one column of the monospace (0.45 of it).
        XCTAssertGreaterThan(markFrame.width, markFrame.height * 0.4, "the mark is cut by its column: \(markFrame)")
        // …and ends before the first word.
        XCTAssertLessThanOrEqual(markFrame.maxX, wordsFrame.minX,
                                 "the mark runs into the reply's text: \(markFrame) over \(wordsFrame)")
        shot("56b-terminal-style-large-text")
        XCTAssertEqual(steady(words.frame), steady(wordsFrame), "the shot came after the reply moved")
    }

    /// At the largest text in Terminal style, on a phone on its side (each question's card taller than the screen),
    /// the next question opens at its top too: its header, "2 of 2" in view, not scrolled to where the answer to the
    /// one before was.
    func testTerminalStyleNextQuestionOpensAtItsTop() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        launch(paired: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
                                     "-ClaudeSessionStyle", "terminal"])
        waitFor(element("connection-status"), timeout: 10)
        waitUntil({ self.element("connection-status").label.contains("Online") }, "not online")
        openConversation("s-question")
        let progress = element("dialog-progress")
        waitFor(progress, timeout: 10)
        XCUIDevice.shared.orientation = .landscapeLeft
        waitUntil(timeout: 10, { self.app.windows.firstMatch.frame.width > self.app.windows.firstMatch.frame.height },
                  "the phone didn't turn on its side")
        waitFor(progress, timeout: 10)
        XCTAssertEqual(conversationList.value as? String, "terminal")
        reachInCard("dialog-option-2").tap()
        waitUntil({ progress.label == "2 of 2" }, "the second question didn't come: \(progress.label)")
        waitUntil({ self.isOnScreen(progress) }, "the second question opened scrolled down, its \"2 of 2\" out of view")
        XCTAssertTrue(isOnScreen(element("dialog-card")), "the second question's header isn't in view")
        shot("53c-terminal-next-question-large-text")
        XCTAssertTrue(progress.label == "2 of 2" && isOnScreen(progress), "the shot came after the second question")
    }

    /// Terminal style's other cards: a slash command's menu in monospace, closed from here, then a plan to approve as
    /// text rows, its plan in monospace once.
    func testTerminalStyleMenuAndPlanCards() {
        openSessions(extra: ["-ClaudeSessionStyle", "terminal", "-SteadyCaret", "YES"])
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        send("/agents")
        let close = element("dialog-close-menu")
        waitFor(close, timeout: 10)
        let card = element("dialog-card")
        XCTAssertEqual(card.value as? String, "menu")
        XCTAssertTrue(element("dialog-open-terminal").exists)
        shot("55d-terminal-menu")
        XCTAssertTrue(close.exists && card.value as? String == "menu", "the shot came after the menu card")
        close.tap()
        waitUntil({ !close.exists }, "the menu card stayed after Close the menu")

        send("Prepare the steps")
        waitUntil(timeout: 10, { card.exists && card.value as? String == "plan" }, "no plan card")
        let plan = element("dialog-plan")
        waitFor(plan)
        XCTAssertTrue(plan.label.contains("Cover the three busiest screens"), plan.label)
        XCTAssertEqual(element("dialog-option-1").label, "1. Yes, and use auto mode")
        shot("54b-terminal-plan")
        XCTAssertTrue(card.value as? String == "plan" && plan.exists, "the shot came after the plan card")
        reachInCard("dialog-option-2").tap()
        waitUntil({ !card.exists }, "the card stayed after the plan was approved")
    }

    // MARK: New sessions

    /// A tap on a workspace's "+": the New session sheet for it; another place and account picked there.
    func testNewSessionInAWorkspaceWithAnAccount() {
        openSessions()
        let plus = scrollTo("plus-w-sidebar")
        waitUntil({ plus.isEnabled }, "Sidebar v2's + stayed disabled")
        plus.tap()
        waitFor(element("new-session-start"))
        // The workspace whose "+" opened it is chosen, on the account its sessions share.
        let place = element("new-session-place")
        let account = element("new-session-account")
        waitFor(account)
        XCTAssertTrue(place.label.contains("Sidebar v2"), place.label)
        XCTAssertTrue(account.label.contains("Work"), account.label)
        // Review's session is on the default account: the account follows the place.
        choosePlace("place-a-review")
        waitUntil({ account.label.contains("Personal") }, "the account didn't follow Review")
        account.tap()
        let work = element("account-a-work")
        waitFor(work)
        work.tap()
        waitUntil({ account.exists && account.label.contains("Work") }, "Work wasn't chosen")
        shot("25-new-session-place-account")
        element("new-session-start").tap()
        waitFor(element("conversation-title"), timeout: 10)
        back()
        let created = scrollTo("session-s-new-101")
        XCTAssertTrue(created.label.contains("account Work"))
        XCTAssertTrue(element("activity-a-review").exists)
    }

    /// The Darwin notification that lets this launch's slow computer answer `created` (`answerTheCreate`).
    private var createSignal = ""

    /// Opens the New session sheet from the bar's "+" and starts a Claude session where it chose (Sidebar v2), on a
    /// computer that answers only when the test lets it (`answerTheCreate`).
    private func startSlowSession() {
        createSignal = "dev.useatelier.ios.ui-tests.create.\(UUID().uuidString)"
        openSessions(extra: ["-FakeHostCreateSignal", createSignal])
        openNewSessionSheet()
        let start = element("new-session-start")
        start.tap()
        waitUntil({ start.label.contains("Starting") }, "the sheet isn't starting the session")
    }

    /// Off the list (here the New session sheet's place picker), a project is its name in its color, with no dot
    /// beside it: on screen, dots are states.
    func testAProjectIsItsNameInItsColor() {
        openSessions()
        openNewSessionSheet()
        element("new-session-place").tap()
        let row = scrollTo("project-p-relay", in: app.scrollViews.firstMatch).frame
        // Left of the radio: where relay's dot was, and its name.
        let pixels = ScreenPixels.colors(in: CGRect(x: row.minX, y: row.minY + 6, width: row.width * 0.6,
                                                    height: row.height - 12))
        // relay's teal (`--ws-2`, #4BEFD1) drawn as it is: the dot.
        let dot = pixels.filter { zip($0, [0x4B, 0xEF, 0xD1]).allSatisfy { abs($0 - $1) <= 12 } }
        XCTAssertTrue(dot.isEmpty, "a dot of relay's color still marks it (\(dot.count) points)")
        // Its name leans to that teal: where the text is bright, green is well over red.
        let tinted = pixels.filter { $0.reduce(0, +) / 3 > 150 && $0[1] - $0[0] >= 40 }
        XCTAssertFalse(tinted.isEmpty, "relay's name isn't in its color")
        shot("13-project-names")
    }

    /// With project colors off on the computer, a project's name keeps the tone of where it stands: under a terminal's
    /// title, as quiet as the line it is on, never as bright as the title.
    func testAProjectWithNoColorKeepsItsPlacesTone() {
        openSessions(extra: ["-FakeHostProjectColorsOff", "YES"])
        element("session-s-dev").tap()
        let title = element("terminal-title")
        waitUntil({ title.exists && title.label.contains("aurora-web") }, "dev server's terminal didn't open")
        // The subtitle's left half, "aurora-web" centred with the state after it: no text there as bright as the
        // title's (--text-4 tops out near 110, the title's --text near 240).
        let frame = title.frame
        let name = CGRect(x: frame.minX, y: frame.midY + 2, width: frame.width / 2 - 8, height: frame.height / 2 - 2)
        let brightest = ScreenPixels.levels(in: name).max() ?? 0
        XCTAssertLessThan(brightest, 180, "aurora-web's name is as bright as the title above it")
        shot("13b-project-no-color")
    }

    /// The New session sheet, from a tap on the bar's "+", ready to start.
    private func openNewSessionSheet() {
        let plus = element("new-session")
        waitFor(plus)
        waitUntil({ plus.isEnabled }, "+ stayed disabled")
        plus.tap()
        let start = element("new-session-start")
        waitFor(start)
        waitUntil({ start.isEnabled }, "Start stayed disabled")
    }

    /// In the New session sheet: its place picker, then the row `id` there (`place-…` or `project-…`), back on the
    /// sheet.
    private func choosePlace(_ id: String) {
        element("new-session-place").tap()
        scrollTo(id, in: app.scrollViews.firstMatch).tap()
        waitUntil({ !self.element(id).exists && self.element("new-session-start").exists }, "the picker stayed")
    }

    /// A session's screen is up: its conversation, its terminal, or the moment before the computer lists it.
    private var aSessionShows: Bool {
        element("conversation-title").exists || element("terminal-title").exists || element("session-opening").exists
    }

    /// The New session sheet let go while its session is still starting.
    private func cancelStartingSheet() {
        app.buttons["Cancel"].tap()
        waitUntil({ !self.element("new-session-start").exists }, "the new session sheet stayed")
    }

    /// The slow computer answers now; then `stays` holds for a while (the answer, the sheet's going and a push would
    /// all be over within a second).
    private func answerTheCreate(thenExpect what: String, _ stays: @escaping () -> Bool) {
        notify_post(createSignal)
        let until = Date().addingTimeInterval(4)
        while Date() < until {
            XCTAssertTrue(stays(), "the new session took over \(what)")
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    /// A slow computer answers once the person has opened another session: that one stays in front, and the new
    /// session's row shows in the list.
    func testASlowNewSessionLeavesAnotherSessionInFront() {
        startSlowSession()
        cancelStartingSheet()
        element("session-s-dev").tap()
        let title = element("terminal-title")
        waitUntil({ title.exists && title.label.contains("dev server") }, "dev server's terminal didn't open")
        answerTheCreate(thenExpect: "dev server's terminal") { title.exists && title.label.contains("dev server") }
        shot("25b-slow-new-session-other-in-front")
        back()
        scrollTo("session-s-new-101")
    }

    /// A slow computer answers while Settings is up: Settings stays, nothing opens behind it or once it closes, and
    /// the new session's row shows in the list.
    func testASlowNewSessionLeavesSettingsUp() {
        startSlowSession()
        cancelStartingSheet()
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

    /// A slow computer answers while the list's own naming sheet is up: it stays, nothing opens behind it or once it
    /// closes.
    func testASlowNewSessionLeavesTheNamingSheetUp() {
        startSlowSession()
        cancelStartingSheet()
        element("plus-w-main").press(forDuration: 1)
        waitFor(app.buttons["New Activity…"])
        app.buttons["New Activity…"].tap()
        waitFor(placeName)
        answerTheCreate(thenExpect: "the naming sheet") {
            self.placeName.exists && !self.aSessionShows
        }
        element("place-name-cancel").tap()
        waitUntil({ !self.placeName.exists }, "the naming sheet stayed")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertFalse(aSessionShows, "the new session opened later")
        scrollTo("session-s-new-101")
    }

    /// A slow computer answers while a newer New session sheet is up: that sheet stays, ready to start another session
    /// (not "Starting…"), and nothing opens; the first session's row shows in the list.
    func testASlowNewSessionLeavesANewerSheetReady() {
        startSlowSession()
        cancelStartingSheet()
        openNewSessionSheet()
        let start = element("new-session-start")
        answerTheCreate(thenExpect: "the newer sheet") {
            start.exists && start.isEnabled && !start.label.contains("Starting")
                && !self.aSessionShows
        }
        shot("25c-slow-new-session-newer-sheet")
        app.buttons["Cancel"].tap()
        waitUntil({ !start.exists }, "the newer sheet stayed")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertFalse(aSessionShows, "the new session opened later")
        scrollTo("session-s-new-101")
    }

    /// Staying on the sheet while a slow computer starts the session: when it answers, the sheet goes and the new
    /// session's conversation opens.
    func testASlowNewSessionOpensWhenThePersonWaited() {
        startSlowSession()
        notify_post(createSignal)
        let title = element("conversation-title")
        waitUntil({ title.exists && title.label.contains("New session") }, "the new session didn't open")
        XCTAssertFalse(element("new-session-start").exists, "the sheet stayed")
    }

    /// Letting the sheet go while a slow computer starts the session, and staying on the list: the new session's
    /// conversation opens when it answers, as it would have from the sheet.
    func testASlowNewSessionOpensOverTheListThePersonStayedOn() {
        startSlowSession()
        cancelStartingSheet()
        notify_post(createSignal)
        let title = element("conversation-title")
        waitUntil({ title.exists && title.label.contains("New session") }, "the new session didn't open")
    }

    // MARK: Workspaces and activities

    /// The naming sheet's field.
    private var placeName: XCUIElement { app.textFields["place-name-field"] }

    /// Features are turned on only on the computer: a project whose workspaces are off there offers no New
    /// Workspace…, one whose workspaces are on does.
    func testNoNewWorkspaceWhereAtelierHasThemOff() {
        openSessions()
        scrollTo("plus-p-relay").press(forDuration: 1)
        waitFor(app.buttons["New Terminal"])
        // relay's sessions aren't all on one account: a tap's is the default one.
        XCTAssertTrue(app.buttons["New Session, Personal"].exists)
        XCTAssertFalse(app.buttons["New Workspace…"].exists)
        shot("41-project-plus-menu-workspaces-off")
        // The menu goes with a pick: a terminal there, then back to the list.
        app.buttons["New Terminal"].tap()
        waitFor(element("terminal"), timeout: 10)
        back()
        // aurora-web is the first project, above relay.
        scrollToTop()
        scrollTo("plus-p-aurora").press(forDuration: 1)
        waitFor(app.buttons["New Workspace…"])
    }

    /// With Workspaces in every project on in Atelier, a project whose layout predates it offers New Workspace…:
    /// Workspace 1 keeps what was there, the new one (its default name, as the placeholder said) comes to the front,
    /// empty.
    func testNewWorkspaceWithWorkspacesInEveryProject() {
        openSessions(extra: ["-FakeHostWorkspacesEverywhere", "YES"])
        scrollTo("plus-p-relay").press(forDuration: 1)
        waitFor(app.buttons["New Workspace…"])
        XCTAssertTrue(app.buttons["New Session, Personal"].exists)
        XCTAssertTrue(app.buttons["New Terminal"].exists)
        shot("41-project-plus-menu")
        app.buttons["New Workspace…"].tap()
        waitFor(placeName)
        XCTAssertEqual(placeName.placeholderValue, "Workspace 2")
        // Nothing to note: the phone turns nothing on, and the window is open.
        XCTAssertFalse(element("place-name-note").exists)
        shot("42-new-workspace")
        element("place-name-confirm").tap()

        let first = element("workspace-w-new-101")
        waitFor(first)
        XCTAssertTrue(first.label.contains("Workspace 1"))
        XCTAssertFalse(placeName.exists, "the sheet stayed")
        // relay's rows sit in Workspace 1, right under its head.
        let question = element("session-s-question")
        waitUntil({ question.exists && question.frame.minY > first.frame.maxY }, "relay's rows aren't in Workspace 1")
        shot("43-workspace-created")
        let created = scrollTo("workspace-w-new-102")
        XCTAssertTrue(created.label.contains("Workspace 2"))
        XCTAssertTrue(created.label.contains("in front"))
        // The new one is empty.
        scrollTo("empty-p-relay-w-new-102")
        shot("43b-workspace-created-end")
    }

    /// From the bar's "+" held (the rail's on a folded Duo): a workspace in one of the open windows, picked there (the
    /// closed ones aren't offered), with Workspaces in every project on in Atelier.
    func testNewWorkspaceFromTheBar() {
        openSessions(extra: ["-FakeHostWorkspacesEverywhere", "YES"])
        element("new-session").press(forDuration: 1)
        waitFor(app.buttons["New Workspace"])
        app.buttons["New Workspace"].tap()
        waitFor(app.buttons["mobile"])
        XCTAssertFalse(app.buttons["design-system"].exists)
        app.buttons["mobile"].tap()
        waitFor(placeName)
        placeName.tap()
        placeName.typeText("Tokens")
        element("place-name-confirm").tap()
        let created = scrollTo("workspace-w-new-102")
        XCTAssertTrue(created.label.contains("Tokens"))
    }

    /// Activities off in Atelier: none shows, and a workspace's "+" offers no New Activity….
    func testNoNewActivityWhileAtelierHasThemOff() {
        openSessions(extra: ["-FakeHostActivitiesOff", "YES"])
        scrollTo("plus-w-sidebar").press(forDuration: 1)
        waitFor(app.buttons["New Terminal"])
        // Review's session (the default account) counts for Sidebar v2 now, beside Refactor's (Work): no one account.
        XCTAssertTrue(app.buttons["New Session, Personal"].exists)
        XCTAssertFalse(app.buttons["New Activity…"].exists)
        shot("46-workspace-plus-menu-activities-off")
        // The menu goes with a pick: a terminal there, then back to the list.
        app.buttons["New Terminal"].tap()
        waitFor(element("terminal"), timeout: 10)
        back()
        // Review's session sits in its workspace instead.
        XCTAssertFalse(element("activity-a-review").exists)
        scrollTo("session-s-tests")
    }

    /// A new activity in a workspace, named; renamed from its head's menu; then a session swiped into it.
    func testNewActivityRenameItAndMoveASessionIntoIt() {
        openSessions()
        element("plus-w-main").press(forDuration: 1)
        waitFor(app.buttons["New Activity…"])
        app.buttons["New Activity…"].tap()
        waitFor(placeName)
        XCTAssertEqual(placeName.placeholderValue, "New activity")
        placeName.tap()
        placeName.typeText("Hotfix")
        shot("44-new-activity")
        element("place-name-confirm").tap()
        // It opens on the phone, with nothing in it yet.
        let activity = element("activity-a-new-101")
        waitFor(activity)
        XCTAssertTrue(activity.label.contains("Hotfix"))
        waitUntil({ activity.value as? String == "open" }, "the new activity is folded")
        waitFor(element("empty-p-aurora-a-new-101"))
        shot("45-activity-created")

        // Rename, from the head's long-press.
        activity.press(forDuration: 1.2)
        waitFor(app.buttons["Rename…"])
        // Nothing in it yet: a tap's account is the default one.
        XCTAssertTrue(app.buttons["New Session, Personal"].exists)
        app.buttons["Rename…"].tap()
        waitFor(placeName)
        XCTAssertEqual(placeName.value as? String, "Hotfix")
        app.buttons["Clear the name"].tap()
        // A rename needs a name.
        waitUntil({ !self.element("place-name-confirm").isEnabled }, "Rename stays enabled without a name")
        placeName.typeText("Release prep")
        shot("46-rename-activity")
        element("place-name-confirm").tap()
        waitUntil({ activity.label.contains("Release prep") }, "not renamed: \(activity.label)")

        // Move a session into it: the row's swipe, then the place.
        let polish = scrollTo("session-s-polish")
        polish.swipeLeft()
        let swipe = element("swipe-move-s-polish")
        waitFor(swipe)
        shot("47-row-swipe-move")
        swipe.tap()
        let target = element("move-to-a-new-101")
        waitFor(target)
        XCTAssertEqual(element("move-to-w-main").value as? String, "here now")
        XCTAssertTrue(element("move-to-a-review").exists)
        shot("48-move-to")
        target.tap()
        waitFor(element("toast"))
        XCTAssertTrue(element("toast").label.contains("Moved to Release prep"), element("toast").label)
        // Now in the activity: under its head, above what stays in Main.
        waitUntil({
            polish.exists && polish.frame.minY > activity.frame.maxY
                && polish.frame.maxY < self.element("resume-r-auth").frame.minY
        }, "the session didn't move into the activity")
        XCTAssertFalse(element("empty-p-aurora-a-new-101").exists)
        shot("49-moved")
    }

    // MARK: Settings

    func testSettingsAndUnpair() {
        openSessions()
        element("open-settings").tap()
        waitFor(element("pair-another"))
        shot("26-settings")
        // Further down, past Appearance: the sheet's own list, not the sessions beneath it.
        let settings = app.collectionViews.containing(.any, identifier: "pair-another").firstMatch
        scrollTo("notifications-state", in: settings)
        // Opened again, Settings starts at the top and still: a swipe on a list still gliding isn't a row's swipe.
        element("settings-done").tap()
        waitFor(element("session-s-polish"))
        element("open-settings").tap()
        waitFor(element("pair-another"))
        unpairStudioMac()
        waitFor(element("welcome-enter-code"), timeout: 8)
    }

    /// In Settings: swipes the computer's row and confirms.
    private func unpairStudioMac() {
        let row = element("computer-Studio Mac")
        waitFor(row)
        row.swipeLeft()
        app.buttons["Unpair"].firstMatch.tap()
        // The confirmation.
        let confirm = app.sheets.buttons["Unpair"].exists ? app.sheets.buttons["Unpair"] : app.buttons["Unpair"].firstMatch
        waitFor(confirm)
        confirm.tap()
    }

    // MARK: App lock

    private var lockScreen: XCUIElement { element("lock-screen") }

    /// The lock screen's button: its label names the method ("Unlock with Face ID", "… with Passcode").
    private var unlockButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
    }

    /// Out to the Home Screen for longer than the lock waits (a second with `appLock`), and back.
    private func leaveAndComeBack() {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
    }

    /// No lock screen appears now (given time to animate in).
    private func expectUnlocked(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(lockScreen.waitForExistence(timeout: 2), message, file: file, line: line)
    }

    private func unlock() {
        waitFor(unlockButton)
        unlockButton.tap()
        waitUntil({ !self.lockScreen.exists }, "still locked")
    }

    /// Nothing to protect before a pairing: no lock at launch or on coming back. The first pairing doesn't lock at
    /// once; from then on a return from the background does, until the last computer is unpaired.
    func testTheLockWaitsForAPairing() {
        launch(paired: false, appLock: true)
        waitFor(element("welcome-enter-code"))
        expectUnlocked("locked at launch with nothing paired")
        leaveAndComeBack()
        expectUnlocked("locked on coming back with nothing paired")

        element("welcome-enter-code").tap()
        let field = app.textFields["code-field"]
        waitFor(field)
        field.typeText("7K4Q9MXD2HTR")
        element("code-pair").tap()
        waitFor(element("session-s-polish"), timeout: 15)
        expectUnlocked("locked right after the first pairing")

        leaveAndComeBack()
        waitFor(lockScreen)
        XCTAssertTrue(app.staticTexts["Atelier is locked"].exists)
        shot("30-locked")
        unlock()
        waitFor(element("session-s-polish"))

        element("open-settings").tap()
        unpairStudioMac()
        waitFor(element("welcome-enter-code"), timeout: 8)
        leaveAndComeBack()
        expectUnlocked("locked after the last computer was unpaired")
        XCTAssertTrue(element("welcome-enter-code").exists)
    }

    /// Paired: locked at launch, and the Settings toggle turns the lock off and on again.
    func testLockedAtLaunchOncePairedAndTheToggle() {
        launch(paired: true, appLock: true)
        waitFor(lockScreen, timeout: 10)
        unlock()
        waitFor(element("session-s-polish"))

        func setLock(_ on: Bool) {
            element("open-settings").tap()
            // Below the sections above it: the sheet's own list scrolls to it.
            scrollTo("app-lock-toggle", in: app.collectionViews["settings-list"])
            let toggle = app.switches["app-lock-toggle"]
            waitFor(toggle)
            XCTAssertTrue(toggle.isEnabled, "the toggle is off limits")
            if (toggle.value as? String == "1") != on {
                // The switch itself: the row's middle isn't always on it.
                let control = toggle.switches.firstMatch
                (control.exists ? control : toggle).tap()
                waitUntil({ (toggle.value as? String == "1") == on }, "the toggle didn't change")
            }
            element("settings-done").tap()
            waitFor(element("session-s-polish"))
        }

        setLock(false)
        leaveAndComeBack()
        expectUnlocked("locked with the lock turned off")
        setLock(true)
        leaveAndComeBack()
        waitFor(lockScreen)
        unlock()
    }

    // MARK: Layout

    /// On a folded iPhone Duo the sessions screen's actions sit in the rail under the clock, and the content fills
    /// the rest; elsewhere they are in the navigation bar.
    func testActionsFollowTheWindow() {
        openSessions(extra: ["-FakeHostOldAtelier", "YES"])
        let window = app.windows.firstMatch.frame
        let settings = element("open-settings").frame
        let plus = element("new-session").frame
        // The header's pill: its frame is its own (a row's spans the list's cell).
        let row = element("control-center").frame
        if hasActionRail {
            XCTAssertGreaterThan(settings.minX, row.maxX, "settings isn't in the rail")
            XCTAssertGreaterThan(plus.minY, settings.maxY, "the rail isn't vertical")
            XCTAssertLessThan(row.maxX, window.maxX - 60, "the content runs under the rail")
            // The terminal's back, keyboard and keys sit in the rail too.
            element("session-s-polish").tap()
            waitFor(element("rail-back"))
            let keys = ["rail-back", "toggle-keyboard", "rail-esc", "rail-tab", "rail-ctrl", "rail-newline", "rail-up",
                        "rail-down", "rail-left", "rail-right"]
            // In the column, clear of the display's edge and corners, as the system's own rail items are.
            func checkRail(_ keys: [String]) {
                for id in keys {
                    let frame = element(id).frame
                    XCTAssertGreaterThan(frame.minX, row.maxX, "\(id) isn't in the rail")
                    XCTAssertLessThanOrEqual(frame.maxX, window.maxX - 12, "\(id) runs into the display's edge")
                }
            }
            checkRail(keys)
            XCTAssertFalse(app.navigationBars.firstMatch.exists, "the terminal keeps a navigation bar")
            shot("27-duo-terminal-rail")
            // With the keyboard up the keys stay above it.
            element("toggle-keyboard").tap()
            waitUntil({ self.element("toggle-keyboard").label == "Hide keyboard" }, "no keyboard")
            let keyboardTop = app.keyboards.firstMatch.frame.minY
            checkRail(keys)
            for id in keys { XCTAssertLessThan(element(id).frame.maxY, keyboardTop, "\(id) is under the keyboard") }
            shot("27b-duo-terminal-rail-keyboard")
            element("toggle-keyboard").tap()
            element("rail-back").tap()
            waitFor(element("session-s-polish"))
        } else {
            XCTAssertLessThan(abs(settings.midY - plus.midY), 4, "the bar's actions aren't on one line")
            XCTAssertLessThan(row.maxX, window.maxX - 15)
        }
    }
}

extension XCUIElement {
    /// Replaces a text field's content.
    func clearAndType(_ text: String) {
        if let current = value as? String, !current.isEmpty {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        typeText(text)
    }
}
