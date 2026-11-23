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
}
