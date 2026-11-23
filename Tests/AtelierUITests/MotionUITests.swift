import XCTest

/// The motion layer: its switches, the setting and (in later tests) what the animations leave on screen.
@MainActor
final class MotionUITests: AtelierUITestCase {
    func testLaunchAnimationSettingIsOnByDefault() {
        launch(paired: true)
        waitFor(element("open-settings")); element("open-settings").tap()
        let toggle = element("launch-animation-toggle")
        waitFor(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
    }
}
