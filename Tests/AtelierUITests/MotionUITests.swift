import XCTest

/// The motion layer: its switches and the setting, the launch, and entering a session.
@MainActor
final class MotionUITests: AtelierUITestCase {
    /// The split screen's tests turn the simulator to landscape: the tests after them expect it upright.
    override func tearDown() async throws {
        if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
        try await super.tearDown()
    }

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
        // elements are their whole list rows, and nothing exposes the surfaces inside them, so these follow
        // SessionsView's `listRowInsets`: the banner's 4/16, a row's 16 + its indent (14 under a workspace) and the
        // fake world's spacing (4 above and below a card).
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
        // Sixteen times slower: the opening lasts 9 s; the shot comes 4 s in, half way, far from both ends.
        launchAnimated(extra: ["-MotionScale", "16"])
        waitFor(element("motion-launch-opening"), timeout: 20)
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        let opening = XCUIScreen.main.screenshot()
        XCTAssertTrue(element("motion-launch-opening").exists, "the shot came too late")
        // The first card's far end, which its plate (still near the mark) hasn't reached: nothing of the card's
        // paint may show there before the plate arrives.
        let card = element("motion-launch-target-2").frame
        let farEnd = CGRect(x: card.maxX - 24, y: card.minY, width: 24, height: card.height)
        XCTAssertLessThan(brightest(opening, in: farEnd), 50, "the card's paint showed before its plate got there")
        waitUntil(timeout: 20, { !self.element("motion-launch").exists }, "the launch never left")
        let settings = element("open-settings").frame
        let (r, g, b) = pixel(opening, at: CGPoint(x: settings.midX, y: settings.midY))
        // The backdrop is Aurora's bg0, (8, 8, 15); the toolbar's glass circle reads about (35, 35, 44).
        XCTAssertLessThan(r + g + b, 60, "the toolbar showed through during the opening: \((r, g, b))")
    }

    /// A part that hears of the landing only after its turn (a cell prefetched during the rise and shown later, an
    /// update slower than the step's delay) still comes into place on its own, before the launch's end shows every
    /// part anyway.
    func testNoPartStaysHiddenPastItsTurn() {
        // Sixteen times slower: the last turn comes 3 s after the landing and the launch ends 7.8 s after it; every
        // part hears of the landing 3.5 s late, after its turn.
        launchAnimated(extra: ["-MotionScale", "16", "-LaunchPlacementLag", "3500"])
        waitFor(element("motion-launch-opening"), timeout: 25)
        waitUntil(timeout: 25, { !self.element("motion-launch-opening").exists }, "the plates never landed")
        // After the lag, before the end (seen up to about 1.5 s late): only the parts themselves can have brought
        // them into place.
        RunLoop.current.run(until: Date().addingTimeInterval(4.5))
        let shot = XCUIScreen.main.screenshot()
        XCTAssertTrue(element("motion-launch").exists, "the shot came after the launch's end")
        // Shown (even mid-rise), the computer's name and the first card's title are bright; hidden, only bg0 and
        // the card show.
        for id in ["computer-name", "session-s-polish"] {
            XCTAssertGreaterThan(brightest(shot, in: element(id).frame), 300, "\(id) stayed hidden")
        }
    }

    /// Unlocked while the launch is still landing on the lock screen, the list rises on its own turns to the end:
    /// the launch ending meanwhile doesn't snap the parts still waiting into place.
    func testAnUnlockDuringTheLandingRisesToItsEnd() {
        // Forty times slower: the launch ends 19.4 s after landing on the lock screen. Unlocked about 17 s in, the
        // list's later rows (step 7) wait until about 25 s.
        launchAnimated(appLock: true, extra: ["-MotionScale", "40"])
        waitFor(element("motion-launch-opening"), timeout: 60)
        waitUntil(timeout: 60, { !self.element("motion-launch-opening").exists }, "the plates never landed")
        let landed = Date()
        let unlock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
        RunLoop.current.run(until: landed.addingTimeInterval(17))
        XCTAssertTrue(element("motion-launch").exists, "the launch ended before the unlock")
        unlock.tap()
        // The launch has ended (19.4 s); the first card's turn (step 7) hasn't come.
        RunLoop.current.run(until: landed.addingTimeInterval(21))
        let ended = XCUIScreen.main.screenshot()
        XCTAssertFalse(element("motion-launch").exists, "the shot came before the launch's end")
        let card = element("session-s-polish").frame
        XCTAssertLessThan(brightest(ended, in: card), 90, "the first card snapped into place before its turn")
        waitUntil(timeout: 20, { self.brightest(XCUIScreen.main.screenshot(), in: card) > 300 }, "the card never rose")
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
        // Twenty times slower, the launch would last over 30 s: gone within 3 s of the tap, the tap ended it.
        launchAnimated(extra: ["-MotionScale", "20"])
        waitFor(element("motion-launch"), timeout: 2)
        app.tap()
        waitUntil(timeout: 3, { !self.element("motion-launch").exists }, "the tap didn't skip it")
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
        // Twenty times slower, the launch would last over 30 s: gone within 3 s of the link, the link ended it.
        launchAnimated(extra: ["-MotionScale", "20"])
        waitFor(element("motion-launch"), timeout: 2)
        // A damaged pairing link: the app answers with an alert.
        app.open(URL(string: "atelier://pair?broken")!)
        waitUntil(timeout: 3, { !self.element("motion-launch").exists }, "the link didn't end the launch")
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
        // The mark complete and still: the reference frame for the plates' paint and the Λ.
        shot("motion-09-still")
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

    // MARK: Entering a session

    /// The list with the moments' probes in sight, `scale` times slower.
    private func launchList(scale: Int, extra: [String] = []) {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "\(scale)"] + extra)
        waitFor(element("session-s-polish"), timeout: 10)
    }

    /// Every motion probe on screen.
    private var probes: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'motion-'"))
    }

    func testTheRowYouCameFromLetsGo() {
        launchList(scale: 4)
        scrollTo("session-s-polish").tap()
        waitFor(element("motion-enter"), timeout: 2)
        back()
        waitFor(element("motion-linger"), timeout: 3)
        // The fill stays on the card the person came from.
        let row = element("session-s-polish").frame
        let linger = element("motion-linger").frame
        XCTAssertTrue(row.contains(CGPoint(x: linger.midX, y: linger.midY)), "lingering on \(linger), not on \(row)")
        waitUntil(timeout: 6, { !self.element("motion-linger").exists }, "the selection never let go")
    }

    /// Fast taps across the moment: the row left first lets go at once when the next opens, only one row is ever
    /// lit, and nothing of either stays once they have ended.
    func testQuickBackAndForthLeavesNothingBehind() {
        // Four times slower: a row lets go over 2.5 s, longer than XCTest takes to look at it.
        launchList(scale: 4)
        scrollTo("session-s-polish").tap()
        back()
        waitFor(element("motion-linger"), timeout: 2)
        element("session-s-dev").tap()
        back()
        waitFor(element("motion-linger"), timeout: 2)
        let lit = app.descendants(matching: .any).matching(identifier: "motion-linger")
        XCTAssertEqual(lit.count, 1, "two rows lit at once")
        let row = element("session-s-dev").frame
        let linger = lit.firstMatch.frame
        XCTAssertTrue(row.contains(CGPoint(x: linger.midX, y: linger.midY)), "lingering on \(linger), not on \(row)")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertEqual(probes.count, 0, "left behind: \(probes.allElementsBoundByIndex.map(\.identifier))")
    }

    /// The list beside the terminal on "Atelier Test": landscape, with the split forced. The list then shows only a
    /// few rows: it is scrolled to show the two the tests move between, "Polish empty states" and "dev server" below
    /// it.
    private func launchSplit(scale: Int, extra: [String] = []) -> (XCUIElement, XCUIElement) {
        XCUIDevice.shared.orientation = .landscapeLeft
        launchList(scale: scale, extra: ["-ForceSplit", "YES"] + extra)
        waitFor(element("split-placeholder"))
        let polish = element("session-s-polish")
        let list = app.collectionViews.firstMatch
        // From near the list's bottom, so the drag ends inside it; held at the end, so the list stops there.
        let grip = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
        let lift = element("open-settings").frame.maxY + 16 - polish.frame.minY
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: lift)), withVelocity: .slow,
                   thenHoldForDuration: 0.4)
        let dev = element("session-s-dev")
        waitUntil({ polish.isHittable && dev.isHittable }, "the two rows aren't both on screen")
        return (polish, dev)
    }

    func testSplitSelectionGlides() {
        let (polish, dev) = launchSplit(scale: 4)
        polish.tap()
        waitUntil({ polish.isSelected }, "the first row wasn't selected")
        waitUntil(timeout: 6, { !self.element("motion-enter").exists }, "the terminal column never settled")
        dev.tap()
        waitFor(element("motion-glide"), timeout: 2)
        waitUntil(timeout: 6, { !self.element("motion-glide").exists }, "the selection never landed")
        XCTAssertTrue(dev.isSelected, "the second row isn't selected")
        XCTAssertFalse(polish.isSelected, "the first row is still selected")
        waitUntil(timeout: 6, { self.probes.count == 0 }, "the moment never ended")
    }

    /// Reduce Motion: the selection crossfades from one card to the other; nothing glides.
    func testSplitSelectionCrossfadesWhenReduced() {
        let (polish, dev) = launchSplit(scale: 4, extra: ["-ReduceMotion", "YES"])
        polish.tap()
        waitUntil({ polish.isSelected }, "the first row wasn't selected")
        dev.tap()
        expectAbsent("motion-glide", for: 2)
        XCTAssertTrue(dev.isSelected, "the second row isn't selected")
        XCTAssertFalse(polish.isSelected, "the first row is still selected")
    }

    /// Slow motion, eight times: the push with the card lit, the terminal's parts rising, then back on the list the
    /// card lingering and letting go.
    func testEnteringSlowMotionShots() {
        launchList(scale: 8)
        scrollTo("session-s-polish").tap()
        shot("motion-10-enter-push")
        let entered = Date()
        waitFor(element("motion-enter"), timeout: 2)
        // The push started just before the first shot; the rise starts 1.6 s into it and, on the standard curve, has
        // done most of its way half a second later.
        RunLoop.current.run(until: entered.addingTimeInterval(1.5))
        shot("motion-11-enter-rise")
        waitUntil(timeout: 8, { !self.element("motion-enter").exists }, "the terminal never settled")
        shot("motion-12-entered")
        back()
        waitFor(element("motion-linger"), timeout: 3)
        let back = Date()
        // Held 2.4 s from the list's return (a little before `back`), then 2.56 s of fading, most of it early.
        shot("motion-13-linger")
        RunLoop.current.run(until: back.addingTimeInterval(2.6))
        shot("motion-14-letting-go")
        waitUntil(timeout: 8, { !self.element("motion-linger").exists }, "the selection never let go")
        shot("motion-15-let-go")
    }

    /// Slow motion, ten times, on the split screen: the selection on its way from one card to the next and the
    /// terminal column rising, then landed.
    func testSplitGlideSlowMotionShots() {
        let (polish, dev) = launchSplit(scale: 10)
        polish.tap()
        waitUntil(timeout: 10, { !self.element("motion-enter").exists }, "the terminal column never settled")
        shot("motion-16-split-selected")
        dev.tap()
        let tapped = Date()
        waitFor(element("motion-glide"), timeout: 2)
        // The glide lasts 3.8 s; the column's rise runs from 2 s to 4.8 s.
        RunLoop.current.run(until: tapped.addingTimeInterval(1.4))
        shot("motion-17-split-glide")
        RunLoop.current.run(until: tapped.addingTimeInterval(3))
        shot("motion-18-split-rise")
        waitUntil(timeout: 10, { self.probes.count == 0 }, "the moment never ended")
        shot("motion-19-split-landed")
    }
}
