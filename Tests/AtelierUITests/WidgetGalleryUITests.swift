import XCTest

/// The Debug gallery of every widget (`-WidgetGallery YES`): each widget view at its family's real size, for each
/// fixture, as the Home Screen would show it. `-WidgetGallerySection <widget>` shows one widget alone.
@MainActor
final class WidgetGalleryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func launch(section: String) {
        app = XCUIApplication()
        app.launchArguments = ["-UseFakeHost", "YES", "-DisableNotifications", "YES", "-WidgetGallery", "YES",
                               "-WidgetGallerySection", section, "-LaunchAnimation", "NO"]
        app.launch()
    }

    /// Keeps a screenshot in the result bundle (scripts export them to look at).
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// One widget of the gallery: `gallery-<widget>-<family>-<fixture>`.
    private func widget(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(id) isn't in the gallery", file: file, line: line)
        return element
    }

    /// Drags the gallery up, without the fling a swipe adds, until the widget `id` sits near the top of the screen or
    /// the gallery ends: the next screenshot shows it and what follows whole.
    private func reveal(_ id: String) {
        let target = widget(id)
        let window = app.windows.firstMatch
        for _ in 0..<6 {
            let distance = target.frame.minY - (window.frame.minY + 110)
            guard distance > 20 else { return }
            let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
            let to = from.withOffset(CGVector(dx: 0, dy: -min(distance, window.frame.height * 0.75)))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    /// Whether something inside `container` reads `text` (alone or within a longer label).
    private func shows(_ text: String, in container: XCUIElement) -> Bool {
        container.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists
    }

    func testNeedsYouAndOverview() {
        launch(section: "needs-you")
        // The count and the first in line; "All clear" when nobody waits; "Pair your Mac" before any pairing.
        XCTAssertTrue(shows("Refactor the sidebar", in: widget("gallery-needs-you-small-sample")))
        XCTAssertTrue(shows("All clear", in: widget("gallery-needs-you-small-allClear")))
        XCTAssertTrue(shows("Pair your Mac", in: widget("gallery-needs-you-small-empty")))
        XCTAssertTrue(shows("Updated 25m ago", in: widget("gallery-needs-you-small-stale")))
        // A permission with its wait is answered from the widget (links into the app's Face ID confirmation)…
        let medium = widget("gallery-needs-you-medium-sample")
        XCTAssertTrue(medium.links["Allow"].exists)
        XCTAssertTrue(medium.links["Deny"].exists)
        // …one patched in from a notice has no wait to answer: it only opens the session.
        let patched = widget("gallery-needs-you-medium-patchedWaiting")
        XCTAssertTrue(patched.links["Open"].exists)
        XCTAssertFalse(shows("Allow", in: patched))
        // A question is read in the widget and answered in the session.
        let question = widget("gallery-needs-you-medium-question")
        XCTAssertTrue(shows("Cap the retry backoff", in: question))
        XCTAssertTrue(question.links["Answer"].exists)
        // The arrow is a button that moves on to the next request in the widget itself, without opening the app.
        XCTAssertTrue(medium.buttons["Next request"].exists)
        shot("70-needs-you")
        // The cases a widget must survive, to look at: a patched request, 30 waiting with long titles, stale data,
        // nothing paired.
        reveal("gallery-needs-you-small-patchedWaiting")
        shot("70-needs-you-2")
        reveal("gallery-needs-you-small-stale")
        shot("70-needs-you-3")
        reveal("gallery-needs-you-medium-empty")
        shot("70-needs-you-4")

        launch(section: "overview")
        let overview = widget("gallery-overview-small-sample")
        XCTAssertTrue(shows("Studio Mac", in: overview))
        XCTAssertTrue(shows("Ready for review", in: overview))
        XCTAssertTrue(shows("Pair your Mac", in: widget("gallery-overview-small-empty")))
        shot("71-overview")
    }

    func testSessionsAndSession() {
        launch(section: "sessions")
        // Large: sections by state, needs first, a row opens the session, "+" starts one.
        let large = widget("gallery-sessions-large-sample")
        for text in ["Needs you", "Working", "Ready for review", "Fix the reconnect loop"] {
            XCTAssertTrue(shows(text, in: large), text)
        }
        XCTAssertTrue(large.links["New session"].exists)
        // At most five rows in all, and the rest said in one line.
        let crowded = widget("gallery-sessions-large-crowded")
        let rows = crowded.links.matching(identifier: "widget-session-row").count
        XCTAssertTrue((1...5).contains(rows), "\(rows) rows")
        XCTAssertTrue(shows("more", in: crowded))
        // Medium: the four most recent as tiles; none yet says so.
        let medium = widget("gallery-sessions-medium-sample")
        XCTAssertTrue(shows("Recent sessions", in: medium))
        XCTAssertEqual(medium.links.matching(identifier: "widget-session-row").count, 4)
        XCTAssertTrue(medium.links["New"].exists)
        let none = widget("gallery-sessions-medium-noSessions")
        XCTAssertTrue(shows("No sessions yet", in: none))
        XCTAssertTrue(none.links["New"].exists)
        XCTAssertTrue(shows("Pair your Mac", in: widget("gallery-sessions-large-empty")))
        shot("72-sessions")
        // Old data says how old, in either size.
        XCTAssertTrue(shows("Updated 25m ago", in: widget("gallery-sessions-large-stale")))
        XCTAssertTrue(shows("Updated 25m ago", in: widget("gallery-sessions-medium-stale")))
        reveal("gallery-sessions-large-stale")
        shot("72-sessions-2")

        launch(section: "session")
        let working = widget("gallery-session-small-sample")
        XCTAssertTrue(shows("Snapshot tests for rows", in: working))
        XCTAssertTrue(shows("Working", in: working))
        let ready = widget("gallery-session-small-ready")
        XCTAssertTrue(shows("Ready", in: ready))
        XCTAssertTrue(shows("+86", in: ready))
        XCTAssertTrue(shows("No sessions yet", in: widget("gallery-session-small-noSessions")))
        XCTAssertTrue(shows("Pair your Mac", in: widget("gallery-session-small-empty")))
        shot("73-session")
    }

    func testLaunchersAndUsage() {
        launch(section: "new-session")
        // Medium: up to six tiles, each a link; the last, "Other…", asks in the app.
        let medium = widget("gallery-new-session-medium-sample")
        XCTAssertEqual(medium.links.count, 6)
        XCTAssertTrue(medium.links["Other…"].exists)
        XCTAssertTrue(shows("Claude · Work", in: medium))
        XCTAssertTrue(shows("Terminal", in: medium))
        // Small: four tiles, or one big button.
        XCTAssertEqual(widget("gallery-new-session-small-sample").links.count, 4)
        let one = widget("gallery-new-session-small-oneButton")
        XCTAssertEqual(one.links.count, 1)
        XCTAssertTrue(shows("aurora-web · Claude", in: one))
        XCTAssertTrue(shows("Pair your Mac", in: widget("gallery-new-session-small-empty")))
        shot("74-new-session")
        reveal("gallery-new-session-medium-longNames")
        shot("74-new-session-2")

        launch(section: "usage")
        // The rings of one account, the bars of two; amber from 80%; reset times from the entry's date.
        let small = widget("gallery-usage-small-sample")
        XCTAssertTrue(shows("34%", in: small))
        XCTAssertTrue(shows("2h 14m", in: small))
        let usage = widget("gallery-usage-medium-sample")
        XCTAssertTrue(shows("82%", in: usage))
        XCTAssertTrue(shows("47m", in: usage))
        XCTAssertTrue(shows("Work", in: usage))
        XCTAssertTrue(shows("No data yet", in: widget("gallery-usage-small-noLimits")))
        XCTAssertTrue(shows("No data yet", in: widget("gallery-usage-medium-noLimits")))
        XCTAssertTrue(shows("Pair your Mac", in: widget("gallery-usage-small-empty")))
        // Old data says how old: the small one as the others do, the medium one with its reading's time.
        XCTAssertTrue(shows("Updated 25m ago", in: widget("gallery-usage-small-stale")))
        XCTAssertTrue(shows("as of", in: widget("gallery-usage-medium-stale")))
        shot("75-usage")
        reveal("gallery-usage-medium-oneAccount")
        shot("75-usage-2")
        reveal("gallery-usage-small-stale")
        shot("75-usage-3")
    }

    /// The Lock Screen's widgets, drawn as iOS draws them there (monochrome) on a dark wallpaper.
    func testLockScreenAccessories() {
        launch(section: "lock-screen")
        // Above the clock: the counts in a line; "All clear" when nobody waits; "Pair your Mac" before any pairing.
        XCTAssertTrue(shows("2 waiting · 2 working", in: widget("gallery-needs-you-inline-sample")))
        XCTAssertTrue(shows("All clear", in: widget("gallery-needs-you-inline-allClear")))
        XCTAssertTrue(shows("Pair your Mac", in: widget("gallery-needs-you-inline-empty")))
        // Under it: the first in line, the count, New session, the overview, usage.
        let first = widget("gallery-needs-you-rectangular-sample")
        XCTAssertTrue(shows("Needs you · 2", in: first))
        XCTAssertTrue(shows("Refactor the sidebar", in: first))
        XCTAssertTrue(shows("Bash npm test", in: first))
        XCTAssertTrue(shows("2 sessions waiting", in: widget("gallery-needs-you-circular-sample")))
        XCTAssertTrue(shows("New session", in: widget("gallery-new-session-circular-sample")))
        let overview = widget("gallery-overview-rectangular-sample")
        XCTAssertTrue(shows("Studio Mac", in: overview))
        XCTAssertTrue(shows("2 wait", in: overview))
        XCTAssertTrue(shows("1 ready", in: overview))
        let usage = widget("gallery-usage-rectangular-sample")
        XCTAssertTrue(shows("34%", in: usage))
        XCTAssertTrue(shows("61%", in: usage))
        XCTAssertTrue(shows("No data yet", in: widget("gallery-usage-rectangular-noLimits")))
        // Old data says how old on each panel.
        for id in ["needs-you-rectangular", "overview-rectangular", "usage-rectangular"] {
            XCTAssertTrue(shows("Updated 25m ago", in: widget("gallery-\(id)-stale")), id)
        }
        // While the phone is locked the counts stay. The titles and commands hide: the screenshot shows it (SwiftUI
        // keeps a redacted text's words for accessibility, so the test can't read it).
        XCTAssertTrue(shows("Needs you · 2", in: widget("gallery-needs-you-rectangular-locked")))
        XCTAssertTrue(shows("2 waiting · 2 working", in: widget("gallery-needs-you-inline-locked")))
        XCTAssertTrue(shows("2 sessions waiting", in: widget("gallery-needs-you-circular-locked")))
        shot("76-lock-screen")
        // The cases a Lock Screen widget must survive: all clear, 30 waiting with long titles, stale data, nothing
        // paired.
        reveal("gallery-needs-you-inline-crowded")
        shot("76-lock-screen-2")
        reveal("gallery-needs-you-inline-empty")
        shot("76-lock-screen-3")
    }
}
