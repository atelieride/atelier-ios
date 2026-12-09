import XCTest

/// "Try without a computer": the welcome's way in for someone without Atelier, the made-up computer's sessions, and the
/// way back out to the welcome, the real app untouched.
@MainActor
final class DemoUITests: AtelierUITestCase {
    func testTheDemoShowsMadeUpSessionsAndLeadsBackToTheWelcome() {
        launch(paired: false)
        waitFor(element("welcome-scan"))
        // Under the pairing steps: the demo, and Atelier on the site.
        scrollTo("welcome-demo")
        XCTAssertTrue(element("welcome-get-atelier").exists, "no way to get Atelier from the welcome")
        XCTAssertTrue(element("welcome-send-link").exists, "no way to send Atelier's link to a computer")
        shot("demo-01-welcome")

        element("welcome-demo").tap()
        waitFor(element("demo-bar"))
        // The made-up computer's sessions, the one that needs you among them.
        waitFor(element("session-s-refactor"), timeout: 12)
        // VoiceOver hears that it's a demo before the hint.
        XCTAssertTrue(element("demo-hint").label.hasPrefix("Demo."), element("demo-hint").label)
        shot("demo-02-sessions")

        // A session opens as in the real app, the bar still over it.
        element("session-s-refactor").tap()
        waitUntil({ !self.element("session-s-refactor").isHittable }, "the session didn't open")
        XCTAssertTrue(element("demo-exit").isHittable, "the demo's Exit is covered")
        shot("demo-03-session")

        // Exit leaves nothing behind: the welcome, unpaired, as before.
        element("demo-exit").tap()
        waitFor(element("welcome-scan"))
        waitUntil({ !self.element("demo-bar").exists }, "the demo bar stayed")
    }
}
