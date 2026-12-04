import notify
import XCTest

/// The `atelier://` links widgets, controls and shortcuts open, against the in-app fake host (paired, fast): the app
/// waits for the computer, then acts.
@MainActor
final class WidgetLinkUITests: XCTestCase {
    private var app: XCUIApplication!
    /// The fake computer's id, so a link can name it.
    private let computer = "6F9619FF-8B86-D011-B42D-00C04FC964FF"

    override func setUp() async throws {
        continueAfterFailure = false
    }

    /// `olderAtelier`: the fake computer's Atelier predates conversations, so a Claude session opens as its terminal
    /// and an allowed request leaves it working, as these link tests expect; off, it opens as its conversation.
    private func launch(_ extra: [String] = [], olderAtelier: Bool = true) {
        app = XCUIApplication()
        app.launchArguments = ["-UseFakeHost", "YES", "-FakeHostPaired", "YES", "-FakeHostFast", "YES",
                               "-DisableNotifications", "YES", "-FakeHostComputerID", computer,
                               "-LaunchAnimation", "NO"] + extra
        if olderAtelier { app.launchArguments += ["-FakeHostOldAtelier", "YES"] }
        app.launch()
    }

    /// Opens a link as a widget's tap does.
    private func follow(_ link: String) throws {
        app.open(try XCTUnwrap(URL(string: link)))
    }

    /// Opens a link through the system into the app as it runs: `XCUIApplication.open` launches the app afresh,
    /// which would drop what the running one holds (an unlock).
    private func followInPlace(_ link: String) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
    }

    /// Keeps a screenshot in the result bundle (scripts export them to look at).
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func waitFor(_ element: XCUIElement, timeout: TimeInterval = 8, file: StaticString = #filePath,
                         line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(element) didn't appear", file: file, line: line)
    }

    private func waitUntil(timeout: TimeInterval = 8, _ condition: @escaping () -> Bool, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(condition(), message, file: file, line: line)
    }

    /// List rows are lazy: swipes until the row is on screen, then waits for the list to stop.
    @discardableResult
    private func scrollTo(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(id)
        let list = app.collectionViews.firstMatch
        var swipes = 0
        while !(target.exists && target.isHittable), swipes < 14 {
            list.swipeUp(velocity: .slow)
            swipes += 1
        }
        XCTAssertTrue(target.exists && target.isHittable, "\(id) never came into view", file: file, line: line)
        var frame = target.frame
        for _ in 0..<20 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            let now = target.frame
            if now == frame { break }
            frame = now
        }
        return target
    }

    func testOpenLinkOpensTheTerminal() throws {
        launch()
        waitFor(element("session-s-polish"), timeout: 10)
        try follow("atelier://open?c=\(computer)&s=s-refactor")
        waitFor(element("terminal"), timeout: 10)
        waitUntil({ self.element("terminal-title").label.contains("Refactor the sidebar") }, "not that session's terminal")
        waitUntil({ (self.element("terminal").value as? String)?.contains("Allow this command?") == true },
                  "the session's screen didn't show")
        shot("60-link-open")
    }

    /// With an Atelier that knows conversations, the same link opens the session's conversation.
    func testOpenLinkOpensTheConversation() throws {
        launch(olderAtelier: false)
        waitFor(element("session-s-polish"), timeout: 10)
        try follow("atelier://open?c=\(computer)&s=s-refactor")
        let title = element("conversation-title")
        waitFor(title, timeout: 10)
        waitUntil({ title.label.contains("Refactor the sidebar") }, "not that session's conversation: \(title.label)")
    }

    /// The conversation keeps following under Open Terminal's live terminal. A link that opens another session
    /// straight from that terminal leaves the conversation out of sight: it must stop following all the same.
    func testALinkFromTheLiveTerminalStopsTheConversationUnderIt() throws {
        launch(["-FakeHostProbe", "YES"], olderAtelier: false)
        waitFor(element("session-s-polish"), timeout: 10)
        try follow("atelier://open?c=\(computer)&s=s-refactor")
        waitFor(element("conversation-title"), timeout: 10)
        waitUntil({ self.probe()["follow"] == 1 }, "not followed once: \(probeLabel)")
        element("conversation-more").tap()
        let openTerminal = app.buttons["Open Terminal"]
        waitFor(openTerminal)
        openTerminal.tap()
        waitFor(element("terminal"), timeout: 10)
        XCTAssertEqual(probe()["unfollow"], 0, "the conversation stopped under the terminal: \(probeLabel)")
        // A plain terminal: nothing of its own to follow.
        try followInPlace("atelier://open?c=\(computer)&s=s-zsh")
        waitUntil({ self.element("terminal-title").exists && self.element("terminal-title").label.contains("zsh") },
                  "the link didn't open the other session")
        waitUntil({ self.probe()["unfollow"] == 1 }, "the conversation is still followed: \(probeLabel)")
        XCTAssertEqual(probe()["follow"], 1, probeLabel)
    }

    /// What the fake host received so far, by message type (`-FakeHostProbe YES`), read field by field.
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

    /// A widget's tap while the app isn't running: the link arrives before the app has finished starting.
    func testLinkAtLaunchOpensTheTerminal() {
        launch(["-OpenLinkAtLaunch", "atelier://open?c=\(computer)&s=s-refactor"])
        waitFor(element("terminal"), timeout: 10)
        waitUntil({ self.element("terminal-title").label.contains("Refactor the sidebar") }, "not that session's terminal")
    }

    func testNewSessionLinkCreatesAndOpensIt() throws {
        launch()
        waitFor(element("session-s-polish"), timeout: 10)
        try follow("atelier://new?c=\(computer)&p=p-notes&k=claude")
        waitFor(element("terminal"), timeout: 10)
        waitUntil({ self.element("terminal-title").label.contains("New session") }, "not the new session's terminal")
        waitUntil({ (self.element("terminal").value as? String)?.contains("Claude Code · notes") == true },
                  "the new session's screen didn't show")
        shot("61-link-new")
    }

    /// Shortcuts, Siri, a control or the Action button run Start a session: the app opens and starts it as a link does
    /// (here the intent runs in the app as it launches, as the system runs it there).
    func testStartSessionIntentOpensANewSession() {
        launch(["-RunStartSessionIntent", "p-notes"])
        waitFor(element("terminal"), timeout: 10)
        waitUntil({ self.element("terminal-title").label.contains("New session") }, "not the new session's terminal")
        waitUntil({ (self.element("terminal").value as? String)?.contains("Claude Code · notes") == true },
                  "the new session's screen didn't show")
        shot("63-intent-new")
    }

    /// "Other…" on a widget opens `atelier://new` without a project: the app asks, in the New session sheet (filled as
    /// the bar's "+" fills it), and starts nothing by itself.
    func testNewLinkWithoutProjectOpensTheSheet() throws {
        launch()
        waitFor(element("session-s-polish"), timeout: 10)
        try follow("atelier://new?c=\(computer)&k=claude")
        waitFor(element("new-session-start"), timeout: 10)
        let place = element("new-session-place")
        // aurora-web's layout may come just after the sheet: its workspace in front then.
        waitUntil({ place.exists && place.label.contains("Sidebar v2") }, "the sheet's place isn't Sidebar v2")
        XCTAssertFalse(element("terminal-title").waitForExistence(timeout: 2), "the link started a session by itself")
        shot("61c-link-new-ask")
    }

    /// Any app can open a link: behind the app lock it waits, and only an unlock lets it act.
    func testNewSessionLinkWaitsForTheAppLock() throws {
        // The stand-in for Face ID cancels the lock screen's own ask and approves a tap on Unlock.
        launch(["-FakeHostAppLock", "YES", "-FakeAuthentication", "YES"])
        let lockScreen = element("lock-screen")
        waitFor(lockScreen, timeout: 10)
        try follow("atelier://new?c=\(computer)&p=p-notes&k=claude")
        waitFor(lockScreen)
        XCTAssertFalse(element("terminal").waitForExistence(timeout: 4), "the link acted behind the lock")
        let unlock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
        waitFor(unlock)
        unlock.tap()
        waitUntil({ !lockScreen.exists }, "still locked")
        waitFor(element("terminal"), timeout: 10)
        waitUntil({ self.element("terminal-title").label.contains("New session") }, "not the new session's terminal")
    }

    /// Unlocked, then out to the Home Screen past the relock delay (none here). A widget's tap brings the app back
    /// while it is still inactive, before the lock comes back: the link must wait for that lock too.
    private func unlockedThenAway() {
        launch(["-FakeHostAppLock", "YES", "-FakeAuthentication", "YES", "-AppLockRelockAfter", "0"])
        let lockScreen = element("lock-screen")
        waitFor(lockScreen, timeout: 10)
        let unlock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
        waitFor(unlock)
        unlock.tap()
        waitUntil({ !lockScreen.exists }, "still locked")
        waitFor(element("session-s-polish"), timeout: 10)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
    }

    func testNewSessionLinkFromTheBackgroundWaitsForTheRelock() throws {
        unlockedThenAway()
        try followInPlace("atelier://new?c=\(computer)&p=p-notes&k=claude")
        let lockScreen = element("lock-screen")
        waitFor(lockScreen, timeout: 10)
        XCTAssertFalse(element("terminal").waitForExistence(timeout: 4), "the link acted behind the lock")
        shot("61d-link-relock")
        let unlock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
        waitFor(unlock)
        unlock.tap()
        waitUntil({ !lockScreen.exists }, "still locked")
        waitFor(element("terminal"), timeout: 10)
        waitUntil({ self.element("terminal-title").label.contains("New session") }, "not the new session's terminal")
    }

    /// The same for Allow: neither the session nor its command shows over the lock, and nothing is sent until the
    /// Face ID of the unlock (which counts for this answer).
    func testAnswerLinkFromTheBackgroundWaitsForTheRelock() throws {
        unlockedThenAway()
        try followInPlace(answerLink("allow"))
        let lockScreen = element("lock-screen")
        waitFor(lockScreen, timeout: 10)
        // The unlock before going away would still count for this answer: sent behind the lock, it would say so
        // in a toast over the lock for a moment.
        XCTAssertFalse(element("toast").waitForExistence(timeout: 4), "the answer went behind the lock")
        XCTAssertFalse(element("answer-sheet").exists, "the sheet shows over the lock")
        XCTAssertFalse(element("answer-request").exists, "the command shows over the lock")
        let unlock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
        waitFor(unlock)
        unlock.tap()
        waitUntil({ !lockScreen.exists }, "still locked")
        let toast = element("toast")
        waitFor(toast, timeout: 10)
        XCTAssertTrue(toast.label.contains("Allowed · Refactor the sidebar"), toast.label)
    }

    // MARK: A slow computer: the new session takes the screen only if the person stayed

    /// The Darwin notification that lets this launch's slow computer answer `created` (`answerTheCreate`).
    private var createSignal = ""

    /// Follows a New session link on a computer that answers only when the test lets it (`answerTheCreate`). Returns
    /// once the computer holds the request: a link's create shows nothing while it is out, so the computer says so.
    private func followSlowNewSessionLink() throws {
        createSignal = "dev.useatelier.ios.ui-tests.create.\(UUID().uuidString)"
        let held = XCTDarwinNotificationExpectation(notificationName: "\(createSignal).held")
        launch(["-FakeHostCreateSignal", createSignal])
        waitFor(element("session-s-polish"), timeout: 10)
        try follow("atelier://new?c=\(computer)&p=p-notes&k=claude")
        wait(for: [held], timeout: 15)
    }

    /// A widget's New session on another account than the default one waits for the computer's accounts, which come
    /// late here (20 s after the state, within a 60 s wait). The person opens another session meanwhile: the link had
    /// already taken over the list, so that is moving on. That session stays in front, and the new one's row shows in
    /// the list.
    func testASlowNewSessionLinkLeavesASessionOpenedWhileItWaits() throws {
        createSignal = "dev.useatelier.ios.ui-tests.create.\(UUID().uuidString)"
        let name = "\(createSignal).held"
        launch(["-FakeHostCreateSignal", createSignal, "-FakeHostUsageLag", "20000", "-LinkWaitSeconds", "60"])
        waitFor(element("session-s-polish"), timeout: 10)
        let heldEarly = XCTDarwinNotificationExpectation(notificationName: name)
        let held = XCTDarwinNotificationExpectation(notificationName: name)
        try follow("atelier://new?c=\(computer)&p=p-notes&k=claude&a=a-work")
        scrollTo("session-s-dev").tap()
        let title = element("terminal-title")
        waitUntil({ title.exists && title.label.contains("dev server") }, "dev server's terminal didn't open")
        // Checked after the tap: a test too slow for the accounts' wait fails here rather than test nothing.
        XCTAssertEqual(XCTWaiter().wait(for: [heldEarly], timeout: 0.1), .timedOut,
                       "the request went out before dev server opened")
        wait(for: [held], timeout: 40)
        answerTheCreate(thenExpect: "dev server's terminal") { title.exists && title.label.contains("dev server") }
        back()
        let row = scrollTo("session-s-new-101")
        XCTAssertTrue(row.label.contains("account Work"), row.label)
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

    /// Back to the list: the navigation bar's button, or the rail's on a folded Duo.
    private func back() {
        let rail = element("rail-back")
        let bar = app.navigationBars.buttons.element(boundBy: 0)
        waitUntil({ rail.exists || bar.exists }, "no way back to the list")
        if rail.exists { rail.tap() } else { bar.tap() }
    }

    /// A widget's New session on a slow computer, and the person opens another session before it answers: that one
    /// stays in front, and the new session's row shows in the list.
    func testASlowNewSessionLinkLeavesAnotherSessionInFront() throws {
        try followSlowNewSessionLink()
        scrollTo("session-s-dev").tap()
        let title = element("terminal-title")
        waitUntil({ title.exists && title.label.contains("dev server") }, "dev server's terminal didn't open")
        answerTheCreate(thenExpect: "dev server's terminal") { title.exists && title.label.contains("dev server") }
        shot("61e-slow-link-other-in-front")
        back()
        scrollTo("session-s-new-101")
    }

    /// The same with Settings opened before the answer: Settings stays, nothing opens under it or once it closes, and
    /// the new session's row shows in the list.
    func testASlowNewSessionLinkLeavesSettingsUp() throws {
        try followSlowNewSessionLink()
        element("open-settings").tap()
        let done = element("settings-done")
        waitFor(done)
        answerTheCreate(thenExpect: "Settings") { done.exists && !self.element("terminal-title").exists }
        shot("61f-slow-link-settings-up")
        done.tap()
        waitUntil({ !done.exists }, "Settings stayed")
        XCTAssertFalse(element("terminal-title").waitForExistence(timeout: 2), "the new session opened later")
        scrollTo("session-s-new-101")
    }

    /// Staying on the list while a slow computer starts the session: its terminal opens when it answers.
    func testASlowNewSessionLinkOpensWhenThePersonStayed() throws {
        try followSlowNewSessionLink()
        notify_post(createSignal)
        let title = element("terminal-title")
        waitUntil(timeout: 10, { title.exists && title.label.contains("New session") },
                  "the new session's terminal didn't open")
    }

    func testNewSessionLinkWhileOfflineSaysSo() throws {
        launch(["-FakeHostUnreachable", "YES", "-LinkWaitSeconds", "2"])
        waitFor(element("connection-status"), timeout: 10)
        try follow("atelier://new?c=\(computer)&p=p-notes&k=claude")
        let alert = app.alerts.firstMatch
        waitFor(alert, timeout: 10)
        let message = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Couldn't reach")).firstMatch
        XCTAssertTrue(message.exists, "the alert doesn't say the computer couldn't be reached")
        XCTAssertFalse(element("terminal").exists)
        shot("61b-link-offline")
        alert.buttons.firstMatch.tap()
        waitUntil({ !self.app.alerts.firstMatch.exists }, "the alert stayed")
    }

    // MARK: Allow and Deny, through Face ID

    /// A widget's Allow or Deny on the fake world's waiting permission: Refactor the sidebar wants `Bash npm test`.
    private func answerLink(_ choice: String, wait: String = "w-refactor-1") -> String {
        "atelier://answer?c=\(computer)&s=s-refactor&w=\(wait)&choice=\(choice)"
    }

    /// Follows an answer link. The stand-in for Face ID cancels the sheet's own ask (so the sheet stays to be seen)
    /// and approves a tap (or, with `failing`, fails it as a face that isn't recognised does).
    private func openAnswerSheet(_ choice: String, wait: String = "w-refactor-1",
                                 failing: Bool = false) throws -> XCUIElement {
        launch(failing ? ["-FakeAuthenticationFails", "YES"] : ["-FakeAuthentication", "YES"])
        waitFor(element("session-s-polish"), timeout: 10)
        try follow(answerLink(choice, wait: wait))
        let sheet = element("answer-sheet")
        waitFor(sheet, timeout: 10)
        return sheet
    }

    /// The row has moved on from the request: no Allow, not waiting.
    private func expectAnswered(_ state: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = scrollTo("session-s-refactor", file: file, line: line)
        waitUntil({ !row.label.contains("waiting for you") && row.label.contains(state) },
                  "the row didn't leave Needs you", file: file, line: line)
        XCTAssertFalse(element("allow-s-refactor").exists, "the row still offers Allow", file: file, line: line)
    }

    func testAllowLinkAsksThenAllows() throws {
        let sheet = try openAnswerSheet("allow")
        XCTAssertTrue(sheet.label.contains("Refactor the sidebar"), sheet.label)
        XCTAssertTrue(element("answer-request").label.contains("Bash npm test"), element("answer-request").label)
        // Its own ask was cancelled: nothing is sent until a tap confirms.
        let allow = element("answer-allow")
        waitFor(allow)
        waitUntil({ allow.isEnabled }, "Allow stayed busy")
        XCTAssertTrue(element("answer-deny").exists)
        shot("62-answer-sheet")
        allow.tap()
        waitUntil({ !sheet.exists }, "the sheet stayed")
        let toast = element("toast")
        waitFor(toast)
        XCTAssertTrue(toast.label.contains("Allowed · Refactor the sidebar"), toast.label)
        // The Mac works on.
        expectAnswered("working")
    }

    func testDenyLinkAsksThenDenies() throws {
        let sheet = try openAnswerSheet("deny")
        let deny = element("answer-deny")
        waitFor(deny)
        waitUntil({ deny.isEnabled }, "Deny stayed busy")
        deny.tap()
        waitUntil({ !sheet.exists }, "the sheet stayed")
        let toast = element("toast")
        waitFor(toast)
        XCTAssertTrue(toast.label.contains("Denied · Refactor the sidebar"), toast.label)
        expectAnswered("ready")
    }

    /// The widget showed a request already answered on the Mac: the sheet says so, never asks, and sends nothing.
    func testAnswerLinkForAChangedRequestSaysSo() throws {
        let sheet = try openAnswerSheet("allow", wait: "w-stale")
        let changed = element("answer-changed")
        waitFor(changed)
        XCTAssertTrue(changed.label.contains("The request changed"), changed.label)
        XCTAssertFalse(element("answer-allow").exists)
        XCTAssertFalse(element("answer-deny").exists)
        shot("62b-answer-changed")
        element("answer-open-session").tap()
        waitUntil({ !sheet.exists }, "the sheet stayed")
        waitFor(element("terminal"), timeout: 10)
        waitUntil({ self.element("terminal-title").label.contains("Refactor the sidebar") }, "not that session's terminal")
        // Nothing was sent: the session still waits for its request, and its bar still offers Allow.
        waitFor(element("session-bar").descendants(matching: .any)["allow-s-refactor"].firstMatch)
    }

    // MARK: Allow and Deny on a notification

    /// Allow on the notification of a permission request, as it launches the app: that session opens with the
    /// confirmation of that very request over it; nothing goes before Face ID, and once allowed the person is on the
    /// session, Claude working on.
    func testAllowOnANotificationOpensTheSessionUnderItsConfirmation() throws {
        launch(["-FakeAuthentication", "YES", "-NotificationActionAtLaunch", "allow"], olderAtelier: false)
        let sheet = element("answer-sheet")
        waitFor(sheet, timeout: 10)
        XCTAssertTrue(sheet.label.contains("Refactor the sidebar"), sheet.label)
        XCTAssertTrue(element("answer-request").label.contains("Bash npm test"), element("answer-request").label)
        // Its own ask was cancelled: nothing is sent until a tap confirms.
        let allow = element("answer-allow")
        waitFor(allow)
        waitUntil({ allow.isEnabled }, "Allow stayed busy")
        shot("62c-notification-allow")
        allow.tap()
        waitUntil({ !sheet.exists }, "the sheet stayed")
        let toast = element("toast")
        waitFor(toast)
        XCTAssertTrue(toast.label.contains("Allowed · Refactor the sidebar"), toast.label)
        // Under it all along: the session the notification was about.
        let title = element("conversation-title")
        waitFor(title)
        XCTAssertTrue(title.label.contains("Refactor the sidebar"), title.label)
        shot("62d-notification-allowed")
    }

    /// A plain tap on the same notification opens the session and asks nothing.
    func testATapOnANotificationOnlyOpensTheSession() throws {
        launch(["-FakeAuthentication", "YES", "-NotificationActionAtLaunch", "open"], olderAtelier: false)
        let title = element("conversation-title")
        waitFor(title, timeout: 10)
        XCTAssertTrue(title.label.contains("Refactor the sidebar"), title.label)
        XCTAssertFalse(element("answer-sheet").waitForExistence(timeout: 2), "a tap asked to answer")
    }

    /// A Face ID that fails (not a cancel) says so in the sheet, and nothing is sent: another tap can try again.
    func testAFailedFaceIDSaysSo() throws {
        let sheet = try openAnswerSheet("allow", failing: true)
        let allow = element("answer-allow")
        waitFor(allow)
        waitUntil({ allow.isEnabled }, "Allow stayed busy")
        XCTAssertFalse(element("answer-error").exists, "the sheet's own ask was cancelled, not failed")
        allow.tap()
        let error = element("answer-error")
        waitFor(error)
        XCTAssertEqual(error.label, "Couldn't confirm it's you. Try again.")
        XCTAssertTrue(sheet.exists, "the sheet went")
        waitUntil({ allow.isEnabled }, "Allow stayed busy")
        shot("62c-answer-failed")
        XCTAssertFalse(element("toast").exists, "something was sent")
    }

    /// Behind the app lock, the Face ID that unlocks the app counts for one answer: the sheet's own ask (which the
    /// stand-in cancels) isn't needed, the answer goes at once. The next answer asks for Face ID again.
    func testAnswerLinkBehindTheLockCountsTheUnlockOnce() throws {
        launch(["-FakeHostAppLock", "YES", "-FakeAuthentication", "YES"])
        let lockScreen = element("lock-screen")
        waitFor(lockScreen, timeout: 10)
        try follow(answerLink("allow"))
        let unlock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
        waitFor(unlock)
        unlock.tap()
        waitUntil({ !lockScreen.exists }, "still locked")
        let toast = element("toast")
        waitFor(toast, timeout: 10)
        XCTAssertTrue(toast.label.contains("Allowed · Refactor the sidebar"), toast.label)
        waitUntil({ !self.element("answer-sheet").exists }, "the sheet stayed")

        // At once (well within the unlock's 10 s), another widget's Deny, for Migrate keychain items' request as the
        // list shows it: the unlock was used up, so the sheet's own ask (cancelled) can't send it; it waits for a tap.
        try followInPlace("atelier://answer?c=\(computer)&s=s-migrate&w=w-migrate-1&choice=deny")
        let second = element("answer-sheet")
        waitFor(second, timeout: 10)
        XCTAssertTrue(second.label.contains("Migrate keychain items"), second.label)
        let deny = element("answer-deny")
        waitFor(deny)
        waitUntil({ deny.isEnabled }, "Deny stayed busy")
        // Long enough for an answer sent by itself to come back refused (the Mac's request has moved on).
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertTrue(deny.exists && deny.isEnabled, "the second answer didn't wait for a tap")
        XCTAssertFalse(element("answer-changed").exists, "the second answer was sent without Face ID")
        // A tap confirms; the Mac has moved on to another request, so the sheet says the request changed.
        deny.tap()
        let changed = element("answer-changed")
        waitFor(changed)
        XCTAssertTrue(changed.label.contains("The request changed"), changed.label)
        element("answer-cancel").tap()
        waitUntil({ !second.exists }, "the sheet stayed")
        // The first answer went: its row works on.
        expectAnswered("working")
    }

    /// The lock and the app switcher's cover are drawn beneath sheets: an answer sheet must not outlive the app
    /// going to the background or locking, or the session and its command would show over the lock.
    func testAnswerSheetClosesWhenTheAppLocks() throws {
        launch(["-FakeHostAppLock", "YES", "-FakeAuthentication", "YES", "-AppLockRelockAfter", "0"])
        let lockScreen = element("lock-screen")
        waitFor(lockScreen, timeout: 10)
        // The unlock's Face ID goes to this first answer…
        try follow(answerLink("allow"))
        let unlock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
        waitFor(unlock)
        unlock.tap()
        waitUntil({ !lockScreen.exists }, "still locked")
        waitFor(element("toast"), timeout: 10)
        waitUntil({ !self.element("answer-sheet").exists }, "the sheet stayed")
        // …so this one's sheet stays, waiting for a tap, its command on screen.
        try followInPlace("atelier://answer?c=\(computer)&s=s-migrate&w=w-migrate-1&choice=deny")
        let sheet = element("answer-sheet")
        waitFor(sheet, timeout: 10)
        waitFor(element("answer-request"))
        waitUntil({ self.element("answer-deny").isEnabled }, "Deny stayed busy")

        // Out to the Home Screen and back: the app locks, and nothing of the sheet shows over the lock.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        waitFor(lockScreen)
        XCTAssertFalse(sheet.exists, "the sheet shows over the lock")
        XCTAssertFalse(element("answer-request").exists, "the command shows over the lock")
        waitFor(unlock)
        unlock.tap()
        waitUntil({ !lockScreen.exists }, "still locked")
        XCTAssertFalse(element("answer-sheet").waitForExistence(timeout: 2), "the sheet came back")
        // Nothing was sent: Migrate keychain items still waits for its request.
        let row = scrollTo("session-s-migrate")
        XCTAssertTrue(row.label.contains("waiting for you"), row.label)
    }
}
