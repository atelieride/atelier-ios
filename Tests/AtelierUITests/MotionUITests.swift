import XCTest

/// The motion layer: its switches and the setting, and the launch.
@MainActor
final class MotionUITests: AtelierUITestCase {
    func testLaunchAnimationSettingIsOnByDefault() {
        launch(paired: true)
        waitFor(element("open-settings")); element("open-settings").tap()
        let toggle = element("launch-animation-toggle")
        waitFor(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
    }

    func testMotionProbesShowOnlyWhenExposed() {
        launchAnimated(extra: ["-MotionScale", "8"])
        waitFor(element("motion-launch"), timeout: 2)

        app.terminate()
        launch(paired: true, launchAnimation: true, extra: ["-MotionScale", "8"])
        // The launch plays all the same; only its probe is out of accessibility's sight.
        expectAbsent("motion-launch", for: 1.5)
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

    // MARK: The launch

    /// The launch's tests see its probes.
    private func launchAnimated(paired: Bool = true, appLock: Bool = false, extra: [String] = []) {
        launch(paired: paired, appLock: appLock, launchAnimation: true, extra: ["-ExposeMotion", "YES"] + extra)
    }

    /// XCTest hands the app over about 3 s after its first frame (its launch waits for the app to settle), when a
    /// full-speed launch (about 1.7 s) is over: the tests that watch it leave play it four times slower.
    private let watchable = ["-MotionScale", "4"]

    /// The element never shows up during the whole span.
    private func expectAbsent(_ id: String, for seconds: TimeInterval, file: StaticString = #filePath,
                              line: UInt = #line) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if element(id).exists {
                XCTFail("\(id) showed up", file: file, line: line)
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }

    func testLaunchCoversThenLeavesByItself() {
        launchAnimated(extra: watchable)
        waitFor(element("motion-launch"), timeout: 2)
        waitUntil(timeout: 8, { !self.element("motion-launch").exists }, "the launch never left")
        XCTAssertTrue(element("session-s-polish").exists)
        // Nothing of it stays in the way: the list answers taps.
        XCTAssertTrue(element("session-s-polish").isHittable)
        XCTAssertTrue(element("open-settings").isHittable)
    }

    /// The plates end exactly where the surfaces rest: nothing jumps when the overlay hands over to them.
    func testThePlatesLandExactlyOnTheSurfaces() {
        launchAnimated(extra: ["-MotionScale", "8"])
        waitFor(element("motion-launch-opening"), timeout: 12)
        let targets = (0..<3).map { element("motion-launch-target-\($0)").frame }
        waitUntil(timeout: 12, { !self.element("motion-launch").exists }, "the launch never left")
        // Back plate to front: the usage pill, the waiting banner, the first card. The banner's and the card's
        // elements are their whole list rows: each sits inside by its row's insets (the card is indented 14 pt
        // under its workspace).
        let surfaces: [(String, UIEdgeInsets)] = [
            ("usage-summary", .zero),
            ("waiting-banner", UIEdgeInsets(top: 4, left: 16, bottom: 4, right: 16)),
            ("session-s-polish", UIEdgeInsets(top: 4, left: 30, bottom: 4, right: 16)),
        ]
        for (target, (id, insets)) in zip(targets, surfaces) {
            let surface = element(id).frame.inset(by: insets)
            XCTAssertEqual(target.minX, surface.minX, accuracy: 0.5, "\(id): \(target) vs \(surface)")
            XCTAssertEqual(target.minY, surface.minY, accuracy: 0.5, "\(id): \(target) vs \(surface)")
            XCTAssertEqual(target.width, surface.width, accuracy: 0.5, "\(id): \(target) vs \(surface)")
            XCTAssertEqual(target.height, surface.height, accuracy: 0.5, "\(id): \(target) vs \(surface)")
        }
    }

    /// Nothing of the app shows while the plates travel: the toolbar's buttons (glass included) stay under the
    /// overlay until it goes.
    func testTheAppStaysCoveredUntilTheLanding() {
        launchAnimated(extra: ["-MotionScale", "8"])
        waitFor(element("motion-launch-opening"), timeout: 12)
        // Most of the way through the opening (480 ms + 80 ms of stagger, eight times slower).
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        let opening = XCUIScreen.main.screenshot()
        XCTAssertTrue(element("motion-launch-opening").exists, "the shot came too late")
        waitUntil(timeout: 12, { !self.element("motion-launch").exists }, "the launch never left")
        let settings = element("open-settings").frame
        let (r, g, b) = pixel(opening, at: CGPoint(x: settings.midX, y: settings.midY))
        // The backdrop is Aurora's bg0, (8, 8, 15); the toolbar's glass circle reads about (35, 35, 44).
        XCTAssertLessThan(r + g + b, 60, "the toolbar showed through during the opening: \((r, g, b))")
    }

    /// Rows the list lays out once the rise has begun (scrolled in) wait for their turn like the others, rather
    /// than showing at once.
    func testRowsThatComeInDuringTheRiseWaitForTheirTurn() {
        // Forty-five times slower: the last rows' turn comes 8.4 s after the landing, well after XCTest has
        // scrolled and looked (about 4.5 s).
        launchAnimated(extra: ["-MotionScale", "45"])
        waitFor(element("motion-launch-opening"), timeout: 45)
        waitUntil(timeout: 45, { !self.element("motion-launch-opening").exists }, "the plates never landed")
        app.collectionViews.firstMatch.swipeUp()
        let scrolled = XCUIScreen.main.screenshot()
        // Rows wholly in the list's visible part, below the toolbar.
        let window = app.windows.firstMatch.frame
        let visible = CGRect(x: window.minX, y: window.minY + 120, width: window.width, height: window.height - 140)
        let rows = ["s-refactor", "s-docs", "s-limits", "s-question", "s-flaky", "s-logs", "s-pairing", "s-migrate"]
            .map { element("session-\($0)") }
            .filter { $0.exists && visible.contains($0.frame) }
            .map { ($0.identifier, $0.frame) }
        XCTAssertFalse(rows.isEmpty, "no row came in")
        // Hidden, a row shows only the backdrop, (8, 8, 15); shown, its title is near white.
        for (id, frame) in rows {
            XCTAssertLessThan(brightest(scrolled, in: frame), 90, "\(id) showed before its turn")
        }
        waitUntil(timeout: 30, { !self.element("motion-launch").exists }, "the launch never left")
        let risen = XCUIScreen.main.screenshot()
        for (id, frame) in rows {
            XCTAssertGreaterThan(brightest(risen, in: frame), 300, "\(id) never rose")
        }
    }

    /// A screenshot's colour at a point of the screen, 0–255 per channel.
    private func pixel(_ shot: XCUIScreenshot, at point: CGPoint) -> (Int, Int, Int) {
        let image = shot.image
        let cg = image.cgImage!
        let x = Int(point.x * image.scale), y = Int(point.y * image.scale)
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: -x, y: y - cg.height + 1, width: cg.width, height: cg.height))
        return (Int(rgba[0]), Int(rgba[1]), Int(rgba[2]))
    }

    /// The brightest pixel (red + green + blue) of a screenshot inside a rect of the screen, every few pixels.
    private func brightest(_ shot: XCUIScreenshot, in rect: CGRect) -> Int {
        let image = shot.image
        let cg = image.cgImage!
        let (width, height) = (cg.width, cg.height)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &rgba, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let scale = image.scale
        let xs = max(Int(rect.minX * scale), 0)..<min(Int(rect.maxX * scale), width)
        let ys = max(Int(rect.minY * scale), 0)..<min(Int(rect.maxY * scale), height)
        var best = 0
        for y in stride(from: ys.lowerBound, to: ys.upperBound, by: 3) {
            for x in stride(from: xs.lowerBound, to: xs.upperBound, by: 3) {
                let o = (y * width + x) * 4
                best = max(best, Int(rgba[o]) + Int(rgba[o + 1]) + Int(rgba[o + 2]))
            }
        }
        return best
    }

    func testATapSkipsTheLaunch() {
        launchAnimated(extra: ["-MotionScale", "8"])
        waitFor(element("motion-launch"), timeout: 2)
        app.tap()
        waitUntil(timeout: 1, { !self.element("motion-launch").exists }, "the tap didn't skip it")
        XCTAssertTrue(element("session-s-polish").isHittable)
    }

    func testLaunchAnimationOffShowsNoLaunch() {
        launch(paired: true, launchAnimation: false, extra: ["-ExposeMotion", "YES"])
        expectAbsent("motion-launch", for: 1.5)
        waitFor(element("session-s-polish"))
    }

    func testLaunchDoesNotReplayAfterBackground() {
        launchAnimated(extra: watchable)
        waitFor(element("motion-launch"), timeout: 2)
        waitUntil(timeout: 8, { !self.element("motion-launch").exists }, "the launch never left")
        XCUIDevice.shared.press(.home)
        app.activate()
        expectAbsent("motion-launch", for: 1.5)
        XCTAssertTrue(element("session-s-polish").exists)
    }

    func testLaunchFadesWhenTheMacDoesNotAnswer() {
        // Twice slower, the cap comes 6 s after the first frame; the Mac still hasn't answered then.
        launchAnimated(extra: ["-FakeHostConnectDelay", "10000", "-MotionScale", "2"])
        waitFor(element("motion-launch"), timeout: 2)
        waitUntil(timeout: 8, { !self.element("motion-launch").exists }, "the launch waited for the Mac")
        XCTAssertTrue(element("connection-status").label.contains("Connecting"),
                      "the Mac answered before the launch left: \(element("connection-status").label)")
    }

    func testNavigationDuringTheLaunchEndsIt() {
        launchAnimated(extra: ["-MotionScale", "8"])
        waitFor(element("motion-launch"), timeout: 2)
        // A damaged pairing link: the app answers with an alert.
        app.open(URL(string: "atelier://pair?broken")!)
        waitUntil(timeout: 1, { !self.element("motion-launch").exists }, "the link didn't end the launch")
        waitFor(app.alerts.firstMatch)
    }

    func testWelcomeGathersOntoItsMark() {
        // Ten times slower: halfway, the plates are on their way to the Welcome mark.
        launchAnimated(paired: false, extra: ["-MotionScale", "10"])
        waitFor(element("motion-launch"), timeout: 2)
        waitFor(element("motion-launch-opening"), timeout: 12)
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))
        shot("motion-08-welcome-gathering")
        waitUntil(timeout: 16, { !self.element("motion-launch").exists }, "the launch never left")
        waitFor(element("welcome-enter-code"))
        XCTAssertTrue(element("welcome-enter-code").isHittable)
        shot("motion-01-welcome")
    }

    func testLockGathersThenTheListRises() {
        launchAnimated(appLock: true, extra: watchable)
        waitFor(element("motion-launch"), timeout: 2)
        waitUntil(timeout: 8, { !self.element("motion-launch").exists }, "the launch never left")
        waitFor(element("lock-screen"))
        let unlock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
        waitFor(unlock)
        XCTAssertTrue(unlock.isHittable)
        shot("motion-07-locked")
        unlock.tap()
        waitUntil({ !self.element("lock-screen").exists }, "still locked")
        waitFor(element("session-s-polish"))
        waitUntil(timeout: 2, { self.element("session-s-polish").isHittable }, "the list never rose")
    }

    func testReduceMotionShowsTheStillMark() {
        // The still mark holds 0.6 s then dissolves: eight times slower, it is still there when XCTest looks.
        launchAnimated(extra: ["-ReduceMotion", "YES", "-MotionScale", "8"])
        waitFor(element("motion-launch-still"), timeout: 2)
        XCTAssertFalse(element("motion-launch").exists)
        waitUntil(timeout: 8, { !self.element("motion-launch-still").exists }, "the still mark never left")
        XCTAssertFalse(element("motion-launch").exists)
        XCTAssertTrue(element("session-s-polish").isHittable)
    }

    /// Slow motion, twenty times: the plates leafing and the Λ half drawn, counted from when XCTest hands the app
    /// over (between its first frame and 3 s later); then, counted from the moment the plates leave the mark, the
    /// plates opening, landed on the surfaces, and the parts rising.
    func testLaunchSlowMotionShots() {
        launchAnimated(extra: ["-MotionScale", "20"])
        let start = Date()
        waitFor(element("motion-launch"), timeout: 2)
        RunLoop.current.run(until: start.addingTimeInterval(1.5))
        shot("motion-02-leaf")
        RunLoop.current.run(until: start.addingTimeInterval(7))
        shot("motion-03-lambda")
        waitFor(element("motion-launch-opening"), timeout: 20)
        let open = Date()
        // 250 ms of the opening; 520 ms, just before the plates hand over to the surfaces; 200 ms into the rise.
        for (at, name) in [(5.0, "motion-04-opening"), (10.4, "motion-05-landed"), (15.2, "motion-06-rise")] {
            RunLoop.current.run(until: open.addingTimeInterval(at))
            shot(name)
        }
        waitUntil(timeout: 12, { !self.element("motion-launch").exists }, "the launch never left")
    }
}
