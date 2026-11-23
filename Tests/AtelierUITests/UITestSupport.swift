import XCTest

/// What every UI test class shares: the app, its launch, and the waiting and scrolling helpers.
@MainActor
class AtelierUITestCase: XCTestCase {
    var app: XCUIApplication!
    /// Whether the window has the action rail, read on the sessions screen (`openSessions`).
    var hasActionRail = false

    override func setUp() async throws {
        continueAfterFailure = false
    }

    /// `launchAnimation`: the opening animation plays (off by default, so tests don't wait for it); `extra` adds
    /// launch arguments. `appLock`: the lock stays on, answered by the stand-in for Face ID (it cancels the lock
    /// screen's own ask and approves a tap on Unlock), and it locks again after a second in the background instead
    /// of a minute.
    func launch(paired: Bool, notifications: Bool = false, appLock: Bool = false, launchAnimation: Bool = false,
                extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-UseFakeHost", "YES", "-FakeHostFast", "YES"]
        if paired { app.launchArguments += ["-FakeHostPaired", "YES"] }
        if !notifications { app.launchArguments += ["-DisableNotifications", "YES"] }
        if appLock {
            app.launchArguments += ["-FakeHostAppLock", "YES", "-FakeAuthentication", "YES", "-AppLockRelockAfter", "1"]
        }
        app.launchArguments += ["-LaunchAnimation", launchAnimation ? "YES" : "NO"]
        app.launchArguments += extra
        app.launch()
    }

    /// Keeps a screenshot in the result bundle (scripts export them to look at).
    func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    func waitFor(_ element: XCUIElement, timeout: TimeInterval = 8, file: StaticString = #filePath,
                         line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(element) didn't appear", file: file, line: line)
    }

    func waitUntil(timeout: TimeInterval = 8, _ condition: @escaping () -> Bool, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(condition(), message, file: file, line: line)
    }

    /// The list is lazy: scrolls until the row is on screen (in `container`, the list by default).
    @discardableResult
    func scrollTo(_ id: String, in container: XCUIElement? = nil, file: StaticString = #filePath,
                          line: UInt = #line) -> XCUIElement {
        let target = element(id)
        let list = container ?? app.collectionViews.firstMatch
        // A row the list hasn't laid out yet (or one gliding in) has no frame: asking whether it can be hit then
        // fails the test instead of answering no.
        let window = app.windows.firstMatch.frame
        let inView = {
            guard target.exists else { return false }
            let frame = target.frame
            return !frame.isEmpty && window.contains(CGPoint(x: frame.midX, y: frame.midY)) && target.isHittable
        }
        var swipes = 0
        while !inView(), swipes < 14 {
            // Laid out but still moving (the list scrolling to a window it opened): wait for it rather than swipe.
            if target.exists, target.frame.isEmpty {
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                if !target.frame.isEmpty { continue }
            }
            list.swipeUp(velocity: .slow)
            swipes += 1
        }
        XCTAssertTrue(inView(), "\(id) never came into view", file: file, line: line)
        // The list may still be gliding: a tap now would land on whatever moves under it.
        var frame = target.frame
        for _ in 0..<20 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            let now = target.frame
            if now == frame { break }
            frame = now
        }
        return target
    }

    func scrollToTop() {
        let list = app.collectionViews.firstMatch
        for _ in 0..<6 { list.swipeDown(velocity: .fast) }
    }

    /// The sessions screen, online; `extra` adds launch arguments.
    func openSessions(extra: [String] = []) {
        launch(paired: true, extra: extra)
        waitFor(element("session-s-polish"), timeout: 10)
        waitUntil({ self.element("connection-status").label.contains("Online") }, "not online")
        // A folded iPhone Duo: the trailing safe area holds the system's status column, and the toolbar's actions
        // sit in it.
        hasActionRail = element("open-settings").frame.minX > app.windows.firstMatch.frame.maxX - 110
    }

    /// Back to the list: the navigation bar's button, or the rail's on a folded Duo.
    func back() {
        let rail = element("rail-back")
        let bar = app.navigationBars.buttons.element(boundBy: 0)
        // The terminal can be on screen a moment before its rail is laid out.
        waitUntil({ rail.exists || bar.exists }, "no way back to the list")
        if rail.exists { rail.tap() } else { bar.tap() }
    }
}
