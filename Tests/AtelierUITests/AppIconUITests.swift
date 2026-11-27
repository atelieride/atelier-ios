import notify
import XCTest

/// The Home Screen icon is Aurora's until another is picked in Settings › Appearance › App icon; Match theme follows
/// the theme the phone wears, and while Settings is open a theme's change waits for it to close (`-AppIconFollows
/// YES`: the fake host leaves the icon alone otherwise). The probe `app-icon` reads the alternate icon iOS shows
/// ("primary": Aurora's). The simulators are shared: a test that leaves another icon puts Aurora's back.
@MainActor
final class AppIconUITests: AtelierUITestCase {
    private static let follow = ["-AppIconFollows", "YES"]

    /// Waits for the Home Screen to show `name`, answering iOS's notice for each change ("You have changed the icon
    /// for …"): SpringBoard shows it, not the app.
    private func waitForIcon(_ name: String, timeout: TimeInterval = 15, file: StaticString = #filePath,
                             line: UInt = #line) {
        let ok = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["OK"]
        let probe = element("app-icon")
        waitFor(probe, file: file, line: line)
        waitUntil(timeout: timeout, {
            if ok.exists { ok.tap() }
            return probe.value as? String == name
        }, "the Home Screen icon isn't \(name): \(probe.value as? String ?? "?")", file: file, line: line)
    }

    /// Taps until `done` holds. For a moment after its OK, iOS's notice fades out over the app and takes the taps
    /// meant for it, with nothing the app can see: a tap whose effect didn't show is made again, one that reached the
    /// app never is.
    private func tap(_ tap: () -> Void, until done: () -> Bool, _ message: String, file: StaticString = #filePath,
                     line: UInt = #line) {
        for _ in 0..<3 {
            tap()
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline {
                if done() { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
        }
        XCTFail(message, file: file, line: line)
    }

    /// Flips a switch row right after a notice; its switch sits at the trailing end.
    private func flipAfterNotice(_ toggle: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let before = toggle.value as? String
        tap({ toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() },
            until: { toggle.value as? String != before }, "the switch didn't flip", file: file, line: line)
    }

    /// Aurora's icon again, for whoever uses this simulator next.
    private func restoreAurora() {
        launch(paired: true, extra: ["-FakeHostTheme", "aurora"] + Self.follow)
        waitForIcon("primary")
    }

    /// Opens Settings › Appearance › App icon.
    private func openAppIcon() {
        let row = element("look-app-icon")
        tap({ element("open-settings").tap() }, until: { row.exists }, "Settings didn't open")
        row.tap()
        waitFor(element("app-icon-match"))
    }

    /// Back from App icon to Settings.
    private func backToSettings() {
        let match = element("app-icon-match")
        tap({ app.navigationBars.buttons.element(boundBy: 0).tap() }, until: { !match.exists },
            "the picker didn't close")
    }

    func testIconFollowsTheComputersTheme() {
        let signal = "dev.useatelier.ios.uitests.icon.\(UUID().uuidString)"
        openSessions(extra: ["-FakeHostScript", "daylight", "-FakeHostScriptDelay", "0",
                             "-FakeHostScriptSignal", signal] + Self.follow)
        waitForIcon("primary")
        // Match theme, picked by hand: the computer wears Aurora, so the icon stays.
        openAppIcon()
        element("app-icon-match").tap()
        XCTAssertTrue(element("app-icon-match").isSelected, "Match theme isn't picked")
        backToSettings()
        element("settings-done").tap()
        waitFor(element("session-s-polish"))

        // The computer turns to Daylight while the app is in front: its icon follows.
        notify_post(signal)
        waitUntil({ self.app.backgroundLevel() > 200 }, "the app didn't turn to Daylight")
        waitForIcon("AppIconLocal-daylight")
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot("app-icon-01-home-daylight")
        restoreAurora()
    }

    func testPickingAnIcon() {
        openSessions(extra: ["-FakeHostTheme", "ember"] + Self.follow)
        // Aurora's until another is picked, whatever the computer wears.
        waitForIcon("primary")
        let row = element("look-app-icon")
        element("open-settings").tap()
        waitFor(row)
        let shown = "\(row.label) \(row.value as? String ?? "")"
        XCTAssertTrue(shown.contains("Aurora"), "the icon isn't Aurora's at first: \(shown)")
        row.tap()
        let aurora = element("app-icon-aurora")
        waitFor(aurora)
        XCTAssertTrue(aurora.isSelected, "Aurora isn't the icon at first")
        XCTAssertTrue(element("app-icon-match").label.contains("Ember"), "Match theme doesn't name the theme worn")
        shot("app-icon-02-picker")

        // A pick changes it at once, Settings open or not.
        element("app-icon-tide").tap()
        waitForIcon("AppIconLocal-tide")
        XCTAssertTrue(element("app-icon-tide").isSelected, "Tide isn't shown as picked")
        XCTAssertFalse(aurora.isSelected)
        shot("app-icon-03-picked-tide")
        tap({ aurora.tap() }, until: { aurora.isSelected }, "Aurora wasn't picked")
        waitForIcon("primary")
    }

    func testThemesTriedInSettingsChangeTheIconOnClose() {
        openSessions(extra: ["-FakeHostTheme", "tide"] + Self.follow)
        waitForIcon("primary")
        openAppIcon()
        element("app-icon-match").tap()
        waitForIcon("AppIconLocal-tide")
        backToSettings()

        // Customized, themes tried one after another: the icon waits while Settings is open.
        let customize = element("look-customize")
        waitFor(customize)
        appearanceAtTheTop(customize)
        flip(customize)
        waitFor(element("look-theme"))
        element("look-theme").tap()
        waitFor(element("theme-paper"))
        element("theme-paper").tap()
        waitUntil({ self.app.backgroundLevel() > 200 }, "the app didn't turn to Paper")
        element("theme-ink").tap()
        waitUntil({ self.app.backgroundLevel() < 60 }, "the app didn't turn to Ink")
        // Longer than the icon's settle: nothing changes, and iOS shows no notice.
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))
        XCTAssertEqual(element("app-icon").value as? String, "AppIconLocal-tide", "the icon changed with Settings open")
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["OK"].exists,
                       "iOS's notice showed with Settings open")

        // Closing Settings makes the one change.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        waitFor(element("settings-done"))
        element("settings-done").tap()
        waitForIcon("AppIconLocal-ink")
        restoreAurora()
    }
}
