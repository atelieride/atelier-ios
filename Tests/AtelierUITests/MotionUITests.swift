import XCTest

/// The motion layer: its switches and the setting.
@MainActor
final class MotionUITests: AtelierUITestCase {
    func testLaunchAnimationSettingIsOnByDefault() {
        launch(paired: true)
        waitFor(element("open-settings")); element("open-settings").tap()
        let toggle = element("launch-animation-toggle")
        waitFor(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
    }

    func testMotionProbesShowOnlyWhenExposedAndLeaveWhatTheyMarkAlone() {
        launch(paired: true, extra: ["-ExposeMotion", "YES"])
        waitFor(element("open-settings")); element("open-settings").tap()
        waitFor(element("motion-settings"))
        // The probe marks the whole screen, and the screen's own elements stay reachable.
        waitFor(element("launch-animation-toggle"))
        XCTAssertTrue(element("launch-animation-toggle").isHittable)

        app.terminate()
        launch(paired: true)
        waitFor(element("open-settings")); element("open-settings").tap()
        waitFor(element("launch-animation-toggle"))
        XCTAssertFalse(element("motion-settings").exists)
    }

    func testLaunchAnimationSettingCanBeTurnedOff() {
        launch(paired: true)
        waitFor(element("open-settings")); element("open-settings").tap()
        let toggle = element("launch-animation-toggle")
        waitFor(toggle)
        // The row's middle is its label: the switch sits at the trailing end.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        waitUntil({ self.element("launch-animation-toggle").value as? String == "0" }, "the switch didn't turn off")

        element("settings-done").tap()
        waitFor(element("open-settings")); element("open-settings").tap()
        waitFor(element("launch-animation-toggle"))
        XCTAssertEqual(element("launch-animation-toggle").value as? String, "0")
    }
}
