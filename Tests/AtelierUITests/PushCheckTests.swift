import XCTest

/// A simulated push from end to end: it arrives (silent), and a tap opens that computer's session, read from the
/// sealed payload with the push key the app keeps in the keychain group it shares with its notification service
/// extension. Skipped unless `PUSH_CHECK` names a folder: scripts/push-check.sh runs it
/// (as `TEST_RUNNER_PUSH_CHECK`) and sends a silent `simctl push`, sealed with the key it hands the app, once the test
/// leaves `ready` there; `done` stops it.
@MainActor
final class PushCheckTests: XCTestCase {
    /// The relay's first push vector's key, and a fixed computer: the script seals with them.
    static let pushKey = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
    static let computerID = "8D5E2A1C-4B7F-4E3A-9C21-6F0B8E2D7A11"

    func testAPushArrivesAndATapOpensTheSession() throws {
        guard let markers = ProcessInfo.processInfo.environment["PUSH_CHECK"], !markers.isEmpty else {
            throw XCTSkip("Push check only: scripts/push-check.sh sends the pushes.")
        }
        func mark(_ name: String) {
            FileManager.default.createFile(atPath: (markers as NSString).appendingPathComponent(name), contents: nil)
        }
        // Whatever happens, the script sends no more.
        defer { mark("done") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UseFakeHost", "YES", "-FakeHostFast", "YES", "-FakeHostPaired", "YES",
                               "-FakeHostPushKey", Self.pushKey, "-FakeHostComputerID", Self.computerID,
                               "-LaunchAnimation", "NO"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

        // Notifications on, through Settings and the system's question.
        XCTAssertTrue(app.descendants(matching: .any)["open-settings"].firstMatch.waitForExistence(timeout: 10))
        app.descendants(matching: .any)["open-settings"].firstMatch.tap()
        let turnOn = app.buttons["Turn On Notifications"]
        if turnOn.waitForExistence(timeout: 4) {
            turnOn.tap()
            // The system's question, in the simulator's language: its second button allows. (A simulator that
            // already answered doesn't ask again.)
            let question = springboard.alerts.firstMatch
            if question.waitForExistence(timeout: 8) { question.buttons.element(boundBy: 1).tap() }
        }
        let state = app.descendants(matching: .any)["notifications-state"].firstMatch
        let on = NSPredicate(format: "label CONTAINS 'On'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: on, object: state)], timeout: 8),
                       .completed, "notifications aren't on: \(state.label)")
        app.buttons["settings-done"].tap()

        // Into the background: the banner comes from the system. `simctl push` adds the notification without running
        // the notification service extension, so the banner keeps the relay's generic text; a real APNs push runs it.
        XCUIDevice.shared.press(.home)
        mark("ready")
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS[c] 'needs you' OR label CONTAINS[c] 'Refactor the sidebar'")).firstMatch
        let found = banner.waitForExistence(timeout: 70)
        mark("done")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "28-push-banner"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(found, "no banner")
        let label = XCTAttachment(string: banner.label)
        label.name = "banner label"
        label.lifetime = .keepAlways
        add(label)
        banner.tap()

        // The tap opens that computer's session: its conversation.
        let title = app.descendants(matching: .any)["conversation-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the session didn't open")
        XCTAssertTrue(title.label.contains("Refactor the sidebar"))
        let opened = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        opened.name = "29-push-opened"
        opened.lifetime = .keepAlways
        add(opened)
    }
}
