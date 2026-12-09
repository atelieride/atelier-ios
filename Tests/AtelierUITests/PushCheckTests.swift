import XCTest

/// A simulated push from end to end: it arrives (silent), and a tap opens that computer's session, read from the
/// sealed payload with the push key the app keeps in the keychain group it shares with its notification service
/// extension; with its request's wait, the pressed banner's Allow opens that session under the request's
/// confirmation. Skipped unless `PUSH_CHECK` names a folder: scripts/push-check.sh runs it
/// (as `TEST_RUNNER_PUSH_CHECK`) and sends a silent `simctl push`, sealed with the key it hands the app, once the test
/// leaves `ready` there; `done` stops it.
@MainActor
final class PushCheckTests: XCTestCase {
    /// The relay's first push vector's key, and a fixed computer: the script seals with them.
    static let pushKey = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
    static let computerID = "8D5E2A1C-4B7F-4E3A-9C21-6F0B8E2D7A11"

    func testAPushArrivesAndATapOpensTheSession() throws {
        let markers = try Self.markers()
        // Whatever happens, the script sends no more.
        defer { Self.mark("done", in: markers) }
        continueAfterFailure = false
        let (app, banner) = try bannerArrives(markers: markers)
        banner.tap()

        // The tap opens that computer's session: its conversation.
        let title = app.descendants(matching: .any)["conversation-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the session didn't open")
        XCTAssertTrue(title.label.contains("Refactor the sidebar"))
        shot("29-push-opened")
    }

    /// The notice carries its request's wait (`push-check.sh --answer`): pressed, the banner offers Allow and Deny;
    /// Allow opens the app on that session, the confirmation of that very request over it, and nothing is answered
    /// before it.
    func testAllowOnAPushOpensItsConfirmation() throws {
        let markers = try Self.markers()
        defer { Self.mark("done", in: markers) }
        continueAfterFailure = false
        let (app, banner) = try bannerArrives(markers: markers, extra: ["-FakeAuthentication", "YES"])
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        banner.press(forDuration: 1.2)
        let allow = springboard.buttons["Allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 8), "the pressed banner offers no Allow")
        XCTAssertTrue(springboard.buttons["Deny"].exists, "the pressed banner offers no Deny")
        shot("28b-push-actions")
        allow.tap()

        let sheet = app.descendants(matching: .any)["answer-sheet"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), "Allow didn't bring up the confirmation")
        XCTAssertTrue(sheet.label.contains("Refactor the sidebar"), sheet.label)
        shot("29b-push-confirmation")
        // Nothing went yet: the stand-in for Face ID cancelled the sheet's own ask, and Cancel leaves the session.
        app.buttons["answer-cancel"].tap()
        let title = app.descendants(matching: .any)["conversation-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the session isn't under the confirmation")
        XCTAssertTrue(title.label.contains("Refactor the sidebar"))
    }

    private static func markers() throws -> String {
        guard let markers = ProcessInfo.processInfo.environment["PUSH_CHECK"], !markers.isEmpty else {
            throw XCTSkip("Push check only: scripts/push-check.sh sends the pushes.")
        }
        return markers
    }

    private static func mark(_ name: String, in markers: String) {
        FileManager.default.createFile(atPath: (markers as NSString).appendingPathComponent(name), contents: nil)
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Turns notifications on, goes to the Home Screen, says the script may push, and waits for the banner.
    private func bannerArrives(markers: String, extra: [String] = []) throws -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFakeHost", "YES", "-FakeHostFast", "YES", "-FakeHostPaired", "YES",
                               "-FakeHostPushKey", Self.pushKey, "-FakeHostComputerID", Self.computerID,
                               "-LaunchAnimation", "NO"] + extra
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

        // Notifications on, through Settings and the system's question.
        XCTAssertTrue(app.descendants(matching: .any)["open-settings"].firstMatch.waitForExistence(timeout: 10))
        app.descendants(matching: .any)["open-settings"].firstMatch.tap()
        // Settings is a lazy list: its Notifications section exists only once scrolled into view.
        let state = app.descendants(matching: .any)["notifications-state"].firstMatch
        for _ in 0..<10 where !state.exists {
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        }
        let turnOn = app.buttons["Turn On Notifications"]
        if turnOn.waitForExistence(timeout: 4) {
            turnOn.tap()
            // The system's question, in the simulator's language: its second button allows. (A simulator that
            // already answered doesn't ask again.)
            let question = springboard.alerts.firstMatch
            if question.waitForExistence(timeout: 8) { question.buttons.element(boundBy: 1).tap() }
        }
        let on = NSPredicate(format: "label CONTAINS 'On'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: on, object: state)], timeout: 8),
                       .completed, "notifications aren't on: \(state.label)")
        app.buttons["settings-done"].tap()

        // Into the background: the banner comes from the system. `simctl push` adds the notification without running
        // the notification service extension, so the banner keeps the relay's generic text; a real APNs push runs it.
        XCUIDevice.shared.press(.home)
        Self.mark("ready", in: markers)
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS[c] 'needs you' OR label CONTAINS[c] 'Refactor the sidebar'")).firstMatch
        let found = banner.waitForExistence(timeout: 70)
        Self.mark("done", in: markers)
        shot("28-push-banner")
        XCTAssertTrue(found, "no banner")
        let label = XCTAttachment(string: banner.label)
        label.name = "banner label"
        label.lifetime = .keepAlways
        add(label)
        return (app, banner)
    }
}
