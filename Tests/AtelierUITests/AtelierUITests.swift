import XCTest

/// The app against its in-app fake host: no network, no Keychain, no app lock, a fresh world each launch.
@MainActor
final class AtelierUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func launch(paired: Bool) {
        app = XCUIApplication()
        app.launchArguments = ["-UseFakeHost", "YES", "-FakeHostFast", "YES"]
        if paired { app.launchArguments += ["-FakeHostPaired", "YES"] }
        app.launch()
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
        shot("04-pairing-confirm")
        // "Paired" shows for about a second, too short to rely on under load: check where it leads.
        waitFor(element("computer-name"), timeout: 15)
        XCTAssertEqual(element("computer-name").label, "Studio Mac")
        waitFor(element("session-s-refactor"))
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
        shot("05-enter-code-refused")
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
        waitFor(element("session-s-refactor"), timeout: 15)
        XCTAssertEqual(element("computer-name").label, "Studio Mac")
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

    // MARK: Sessions

    func testSessionsList() {
        launch(paired: true)
        waitFor(element("session-s-refactor"), timeout: 10)
        XCTAssertTrue(element("waiting-banner").exists)
        XCTAssertTrue(element("session-s-dev").exists)
        XCTAssertTrue(element("session-s-limits").exists)
        waitUntil({ self.element("connection-status").label.contains("Online") }, "not online")
        XCTAssertTrue(element("session-s-refactor").label.contains("waiting for you"))
        shot("08-sessions")
    }

    func testOpenTerminalAndType() {
        launch(paired: true)
        waitFor(element("session-s-zsh"), timeout: 10)
        element("session-s-zsh").tap()
        let terminal = element("terminal")
        waitFor(terminal)
        waitUntil({ (terminal.value as? String)?.contains("~/mobile") == true }, "no prompt on screen")
        terminal.tap()
        waitFor(element("key-esc"))
        terminal.typeText("echo hello from the phone\n")
        waitUntil({ (terminal.value as? String)?.contains("\nhello from the phone") == true }, "no echo on screen")
        shot("09-terminal-typing")
        element("key-ctrl").tap()
        XCTAssertEqual(element("key-ctrl").value as? String, "on")
        terminal.typeText("c")
        waitUntil({ (terminal.value as? String)?.contains("^C") == true }, "ctrl-c didn't reach the terminal")
        XCTAssertEqual(element("key-ctrl").value as? String, "off")
    }

    func testClaudeSessionScreen() {
        launch(paired: true)
        waitFor(element("session-s-refactor"), timeout: 10)
        element("session-s-refactor").tap()
        let terminal = element("terminal")
        waitFor(terminal)
        waitUntil({ (terminal.value as? String)?.contains("Allow this command?") == true }, "no permission prompt")
        shot("10-terminal-claude")
    }

    func testFitToDevice() {
        launch(paired: true)
        waitFor(element("session-s-dev"), timeout: 10)
        element("session-s-dev").tap()
        // The fake "Mac window" takes the size a moment after attaching.
        let fit = element("fit-to-device")
        waitFor(fit, timeout: 8)
        shot("11-terminal-scaled")
        fit.tap()
        waitUntil({ !fit.exists }, "Fit to iPhone stayed")
        shot("12-terminal-fitted")
    }

    func testNewSession() {
        launch(paired: true)
        waitFor(element("session-s-refactor"), timeout: 10)
        waitFor(element("new-session"))
        waitUntil({ self.element("new-session").isEnabled }, "+ stayed disabled")
        element("new-session").tap()
        waitFor(element("new-session-start"))
        element("kind-terminal").tap()
        element("project-p-notes").tap()
        shot("13-new-session")
        element("new-session-start").tap()
        waitFor(element("terminal"), timeout: 10)
        waitUntil({ (self.element("terminal").value as? String)?.contains("~/notes") == true }, "new terminal not shown")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        waitFor(element("session-s-new-101"))
    }

    func testSettingsAndUnpair() {
        launch(paired: true)
        waitFor(element("open-settings"), timeout: 10)
        element("open-settings").tap()
        waitFor(element("pair-another"))
        shot("14-settings")
        let row = element("computer-Studio Mac")
        waitFor(row)
        row.swipeLeft()
        app.buttons["Unpair"].firstMatch.tap()
        // The confirmation.
        let confirm = app.sheets.buttons["Unpair"].exists ? app.sheets.buttons["Unpair"] : app.buttons["Unpair"].firstMatch
        waitFor(confirm)
        confirm.tap()
        waitFor(element("welcome-enter-code"), timeout: 8)
    }
}
