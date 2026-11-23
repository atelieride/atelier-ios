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

    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-UseFakeHost", "YES", "-FakeHostPaired", "YES", "-FakeHostFast", "YES",
                               "-DisableNotifications", "YES", "-FakeHostComputerID", computer] + extra
        app.launch()
    }

    /// Opens a link as a widget's tap does.
    private func follow(_ link: String) throws {
        app.open(try XCTUnwrap(URL(string: link)))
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

    func testOpenLinkOpensTheTerminal() throws {
        launch()
        waitFor(element("session-s-polish"), timeout: 10)
        try follow("atelier://open?c=\(computer)&s=s-refactor")
        waitFor(element("terminal"), timeout: 10)
        waitUntil({ self.element("terminal-title").label.contains("Refactor the sidebar") }, "not that session's terminal")
        waitUntil({ (self.element("terminal").value as? String)?.contains("Allow this command?") == true },
                  "the session's screen didn't show")
        shot("30-link-open")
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
        shot("31-link-new")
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

    func testNewSessionLinkWhileOfflineSaysSo() throws {
        launch(["-FakeHostUnreachable", "YES", "-LinkWaitSeconds", "2"])
        waitFor(element("connection-status"), timeout: 10)
        try follow("atelier://new?c=\(computer)&p=p-notes&k=claude")
        let alert = app.alerts.firstMatch
        waitFor(alert, timeout: 10)
        let message = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Couldn't reach")).firstMatch
        XCTAssertTrue(message.exists, "the alert doesn't say the computer couldn't be reached")
        XCTAssertFalse(element("terminal").exists)
        shot("31b-link-offline")
        alert.buttons.firstMatch.tap()
        waitUntil({ !self.app.alerts.firstMatch.exists }, "the alert stayed")
    }
}
