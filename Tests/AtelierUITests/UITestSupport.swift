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
    /// of a minute. `accountsUnfolded`: how the control center's accounts row starts (folded, whatever an earlier
    /// test left on the shared simulator); nil keeps what the phone remembered.
    func launch(paired: Bool, notifications: Bool = false, appLock: Bool = false, launchAnimation: Bool = false,
                accountsUnfolded: Bool? = false, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-UseFakeHost", "YES", "-FakeHostFast", "YES"]
        if paired { app.launchArguments += ["-FakeHostPaired", "YES"] }
        if !notifications { app.launchArguments += ["-DisableNotifications", "YES"] }
        if appLock {
            app.launchArguments += ["-FakeHostAppLock", "YES", "-FakeAuthentication", "YES", "-AppLockRelockAfter", "1"]
        }
        app.launchArguments += ["-LaunchAnimation", launchAnimation ? "YES" : "NO"]
        if let accountsUnfolded { app.launchArguments += ["-AccountsUnfolded", accountsUnfolded ? "YES" : "NO"] }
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
    func openSessions(accountsUnfolded: Bool? = false, extra: [String] = []) {
        launch(paired: true, accountsUnfolded: accountsUnfolded, extra: extra)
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

/// What the screen shows, read from a screenshot: for checks on the look the app wears.
enum ScreenPixels {
    /// The points in a rect of the screen, every few points: the average of red, green and blue of each, 0–255.
    static func levels(in rect: CGRect) -> [Int] {
        colors(in: rect).map { ($0[0] + $0[1] + $0[2]) / 3 }
    }

    /// The points in a rect of the screen, every few points: the red, green and blue of each, 0–255.
    static func colors(in rect: CGRect) -> [[Int]] {
        let shot = XCUIScreen.main.screenshot()
        let cg = shot.image.cgImage!
        let scale = shot.image.scale
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var colors: [[Int]] = []
        for y in stride(from: Int(rect.minY * scale), to: Int(rect.maxY * scale), by: 3) {
            for x in stride(from: Int(rect.minX * scale), to: Int(rect.maxX * scale), by: 3) {
                guard x >= 0, y >= 0, x < width, y < height else { continue }
                let i = (y * width + x) * 4
                colors.append([Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2])])
            }
        }
        return colors
    }
}

extension XCUIApplication {
    /// How bright the screen's background is: the median of a band along the bottom edge, so a line of text or a row
    /// that happens to lie there doesn't decide it. Under 60 on a dark theme, over 200 on a light one.
    func backgroundLevel() -> Int {
        let window = windows.firstMatch.frame
        let band = ScreenPixels.levels(in: CGRect(x: window.minX, y: window.maxY - 60, width: window.width, height: 56))
            .sorted()
        return band.isEmpty ? 0 : band[band.count / 2]
    }
}
