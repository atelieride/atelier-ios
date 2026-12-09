import notify
import XCTest

/// The motion layer: its switches and the setting, the launch, and entering a session.
@MainActor
final class MotionUITests: AtelierUITestCase {
    /// Entering a session is the terminal's moment: a Claude session opens as its terminal here, as with an Atelier
    /// older than conversations (`-FakeHostOldAtelier`), so the moments' tests watch the screen that has them.
    override func launch(paired: Bool, notifications: Bool = false, appLock: Bool = false,
                         launchAnimation: Bool = false, accountsUnfolded: Bool? = false, extra: [String] = []) {
        super.launch(paired: paired, notifications: notifications, appLock: appLock, launchAnimation: launchAnimation,
                     accountsUnfolded: accountsUnfolded, extra: ["-FakeHostOldAtelier", "YES"] + extra)
    }

    /// The split screen's tests turn the simulator to landscape: the tests after them expect it upright.
    override func tearDown() async throws {
        if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
        try await super.tearDown()
    }

    /// Settings' Launch animation switch, below the sections above it: the sheet's own list scrolls to it.
    private func launchAnimationToggle() -> XCUIElement {
        waitFor(element("settings-done"))
        return scrollTo("launch-animation-toggle", in: app.collectionViews["settings-list"])
    }

    func testLaunchAnimationSettingIsOnByDefault() {
        launch(paired: true)
        waitFor(element("open-settings")); element("open-settings").tap()
        let toggle = launchAnimationToggle()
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
        let toggle = launchAnimationToggle()
        // The row's middle is its label: the switch sits at the trailing end.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        waitUntil({ self.element("launch-animation-toggle").value as? String == "0" }, "the switch didn't turn off")

        element("settings-done").tap()
        waitFor(element("open-settings")); element("open-settings").tap()
        XCTAssertEqual(launchAnimationToggle().value as? String, "0")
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

    /// An element as one snapshot saw it.
    private struct Seen {
        let frame: CGRect
        let label: String
        let value: String
    }

    /// The elements on screen by identifier, from one snapshot of the app: the screen at a single instant. Two
    /// queries in a row (is it there, then where is it) can straddle the end of a moment and fail on an element gone
    /// in between; a snapshot can't. Depth first in order, so an identifier's first element is the one
    /// `element(_:)` finds.
    private func seenNow(file: StaticString = #filePath, line: UInt = #line) -> [String: [Seen]] {
        var root: (any XCUIElementSnapshot)?
        for _ in 0..<3 where root == nil {
            root = try? app.snapshot()
            if root == nil { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        }
        guard let root else {
            XCTFail("no snapshot of the app", file: file, line: line)
            return [:]
        }
        var seen: [String: [Seen]] = [:]
        var stack = [root]
        while let node = stack.popLast() {
            if !node.identifier.isEmpty {
                seen[node.identifier, default: []].append(Seen(frame: node.frame, label: node.label,
                                                               value: node.value as? String ?? ""))
            }
            stack.append(contentsOf: node.children.reversed())
        }
        return seen
    }

    /// The frames of the elements on screen by identifier, from one snapshot (`seenNow`).
    private func framesNow(file: StaticString = #filePath, line: UInt = #line) -> [String: [CGRect]] {
        seenNow(file: file, line: line).mapValues { $0.map(\.frame) }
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
        expectThePlatesLandOnTheSurfaces(extra: ["-MotionScale", "8"])
    }

    /// The usage comes a while after the sessions, as from a computer that reads the limits later: the plates,
    /// already on their way, re-aim and still land on the topmost three surfaces of the list as it is laid out then.
    func testThePlatesReAimAtASurfaceThatComesLate() {
        // Eight times slower, the plates leave the mark 4.8 s after the first frame and land 4.5 s later; the usage
        // comes 6 s after the first state, while they fly.
        expectThePlatesLandOnTheSurfaces(extra: ["-MotionScale", "8", "-FakeHostUsageLag", "6000"])
    }

    /// Plays the launch and checks where the plates land, back plate to front: the control center takes the back two
    /// (the only surface above the list on screen), the Review activity's band the front one (the rows are flat: no
    /// surface of theirs). The targets the plates last flew to (a surface laid out a moment late, the accounts after
    /// the sessions, re-aims them) are read as they land, where they stay until the parts have risen; the surfaces,
    /// which a plate landed on and so stay put, once the launch is over, by the probe each carries then (a band's,
    /// one part behind each row it spans, put together): while a row's other parts are still hidden, XCTest can take
    /// its list cell for its one shown element, with the cell's frame.
    private func expectThePlatesLandOnTheSurfaces(extra: [String], file: StaticString = #filePath,
                                                  line: UInt = #line) {
        launchAnimated(extra: extra)
        waitFor(element("motion-launch-landing"), timeout: 30, file: file, line: line)
        let landing = framesNow(file: file, line: line)
        let targets = (0..<3).compactMap { landing["motion-launch-target-\($0)"]?.first }
        XCTAssertEqual(targets.count, 3, "the plates' targets weren't there as they landed", file: file, line: line)
        waitUntil(timeout: 12, { !self.element("motion-launch").exists }, "the launch never left", file: file,
                  line: line)
        // Each surface a plate landed on: its probe's parts together (a band has one behind each row).
        let probes = framesNow(file: file, line: line)
        let surfaces = ["control-center", "control-center", "band-a-review"].map { id in
            (id, (probes["motion-surface-\(id)"] ?? []).reduce(CGRect.null) { $0.union($1) })
        }
        let misses = zip(targets, surfaces).filter { target, surface in
            surface.1.isNull || [target.minX - surface.1.minX, target.minY - surface.1.minY,
                                 target.width - surface.1.width, target.height - surface.1.height]
                .contains { abs($0) > 0.5 }
        }
        XCTAssertTrue(misses.isEmpty, misses.map { "\($0.1.0): plate on \($0.0), surface at \($0.1.1)" }
            .joined(separator: "; "), file: file, line: line)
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
        // The front plate's surface (the activity's band), at its far end, which the plate (still near the mark)
        // hasn't reached: nothing of the band's paint, nor of its rows, may show there before the plate arrives.
        let surface = element("motion-launch-target-2").frame
        let farEnd = CGRect(x: surface.maxX - 24, y: surface.minY, width: 24, height: surface.height)
        XCTAssertLessThan(brightest(opening, in: farEnd), 50, "the surface's paint showed before its plate got there")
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
        // Still landing when looked at after the shot: the shot came before the launch's end showed every part.
        XCTAssertTrue(element("motion-launch-landing").exists, "the shot came after the launch's end")
        // Shown (even mid-rise), the computer's name and the first row's title are bright; hidden, only bg0 shows
        // (rows are flat).
        for id in ["computer-name", "session-s-polish"] {
            XCTAssertGreaterThan(brightest(shot, in: element(id).frame), 300, "\(id) stayed hidden")
        }
    }

    /// Unlocked while the launch is still landing on the lock screen, the list rises on its own turns to the end:
    /// the launch ending meanwhile doesn't snap the parts still waiting into place.
    func testAnUnlockDuringTheLandingRisesToItsEnd() {
        // Forty times slower: the launch ends 19.4 s after landing on the lock screen. Unlocked 15 s in, the list's
        // later rows (step 7) wait 7.4 s more, until 22.4 s.
        launchAnimated(appLock: true, extra: ["-MotionScale", "40"])
        waitFor(element("motion-launch-opening"), timeout: 60)
        waitUntil(timeout: 60, { !self.element("motion-launch-opening").exists }, "the plates never landed")
        let landed = Date()
        let unlock = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
        RunLoop.current.run(until: landed.addingTimeInterval(15))
        unlock.tap()
        // Still landing when looked at after the tap: the unlock came before the launch's end. A late tap fails here
        // rather than passing for want of a launch to end.
        XCTAssertTrue(element("motion-launch-landing").exists, "the unlock came after the landing had ended")
        // The launch has ended (19.4 s); the first row's turn (step 7) hasn't come.
        RunLoop.current.run(until: landed.addingTimeInterval(20.5))
        let ended = XCUIScreen.main.screenshot()
        XCTAssertFalse(element("motion-launch").exists, "the shot came before the launch's end")
        let row = element("session-s-polish").frame
        XCTAssertLessThan(brightest(ended, in: row), 90, "the first row snapped into place before its turn")
        waitUntil(timeout: 20, { self.brightest(XCUIScreen.main.screenshot(), in: row) > 300 }, "the row never rose")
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
            // Read inside the list's margins, where the row's own content is: the list's scroll indicator, still
            // showing after the swipe, runs down its trailing edge across the cells' frames (what a query answers
            // with while a row's parts are hidden).
            .map { ($0.identifier, $0.frame.insetBy(dx: 16, dy: 0)) }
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
        pixel(shot.image.cgImage!, scale: shot.image.scale, at: point)
    }

    /// An image of the screen's colour at a point of the screen, 0–255 per channel.
    private func pixel(_ cg: CGImage, scale: CGFloat, at point: CGPoint) -> (Int, Int, Int) {
        let x = Int(point.x * scale), y = Int(point.y * scale)
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: -x, y: y - cg.height + 1, width: cg.width, height: cg.height))
        return (Int(rgba[0]), Int(rgba[1]), Int(rgba[2]))
    }

    /// The brightest pixel (red + green + blue) of a screenshot inside a rect of the screen, every few pixels.
    private func brightest(_ shot: XCUIScreenshot, in rect: CGRect) -> Int {
        brightest(shot.image.cgImage!, scale: shot.image.scale, in: rect)
    }

    /// A screenshot's pixels as the screen shows them: in landscape the capture keeps the display's upright raster,
    /// the screen's top along its right side.
    private func upright(_ shot: XCUIScreenshot) -> CGImage {
        var image = shot.image
        let window = app.windows.firstMatch.frame
        if window.width > window.height, image.size.width < image.size.height, let raw = image.cgImage {
            image = UIImage(cgImage: raw, scale: image.scale, orientation: .right)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }.cgImage!
    }

    /// The brightest pixel (red + green + blue) of an image of the screen inside a rect of it, every few pixels.
    private func brightest(_ cg: CGImage, scale: CGFloat, in rect: CGRect) -> Int {
        let (width, height) = (cg.width, cg.height)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &rgba, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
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

    /// The launch's signpost covers its motion alone: open while the mark draws itself, closed while the finished
    /// mark waits for the Mac (nothing moves), open again from the plates' opening to the last part's rise.
    func testTheLaunchIsNotSignedWhileTheMarkWaits() {
        // Eight times slower: the mark is done 4.8 s in, after XCTest hands the app over (about 3 s); the Mac answers
        // 9 s in, well before the cap (24 s).
        launchAnimated(extra: ["-MotionScale", "8", "-FakeHostConnectDelay", "9000"])
        waitFor(element("motion-launch"), timeout: 2)
        XCTAssertTrue(element("motion-signpost-launch").exists, "the mark drawing itself isn't signed")
        waitUntil(timeout: 5, { !self.element("motion-signpost-launch").exists },
                  "the interval stayed open while the finished mark waited for the Mac")
        XCTAssertTrue(element("motion-launch").exists, "the launch was over")
        XCTAssertFalse(element("motion-launch-opening").exists, "the plates left before the Mac answered")
        waitFor(element("motion-launch-opening"), timeout: 12)
        XCTAssertTrue(element("motion-signpost-launch").exists, "the plates' opening isn't signed")
        waitUntil(timeout: 20, { !self.element("motion-launch").exists }, "the launch never left")
        XCTAssertFalse(element("motion-signpost-launch").exists, "the interval outlived the launch")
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

    /// The fake computer's id, so a link can name it.
    private let computer = "6F9619FF-8B86-D011-B42D-00C04FC964FF"

    /// A link that launches the app (a widget's or a notification's tap) opens its session as the app starts: the
    /// launch, playing from the first frame, ends as the terminal comes rather than playing on over it.
    func testALinkAtLaunchEndsTheLaunch() {
        // Twenty times slower, the launch would last over 30 s.
        launchAnimated(extra: ["-MotionScale", "20", "-FakeHostComputerID", computer,
                               "-OpenLinkAtLaunch", "atelier://open?c=\(computer)&s=s-refactor"])
        waitFor(element("terminal"), timeout: 10)
        waitUntil(timeout: 3, { !self.element("motion-launch").exists }, "the launch played on over the terminal")
        XCTAssertTrue(element("terminal-title").label.contains("Refactor the sidebar"), "not the link's session")
    }

    /// A link that launches the app onto a sheet (New session with no project, from a widget's "Other…"): the launch
    /// ends as the sheet comes.
    func testASheetAtLaunchEndsTheLaunch() {
        // Twenty times slower, the launch would last over 30 s.
        launchAnimated(extra: ["-MotionScale", "20", "-FakeHostComputerID", computer,
                               "-OpenLinkAtLaunch", "atelier://new?c=\(computer)&k=claude"])
        waitFor(element("new-session-start"), timeout: 10)
        waitUntil(timeout: 3, { !self.element("motion-launch").exists }, "the launch played on over the sheet")
    }

    /// Away in the middle of the launch (Home pressed while the finished mark waits for the computer), then back: the
    /// app shows as it is, and the launch neither carries on nor plays again.
    func testBackFromTheBackgroundMidLaunchShowsTheApp() {
        // Twenty times slower: the mark is done 12 s in and waits, unsigned, for the computer, which answers 30 s in
        // (the cap comes at 60 s).
        launchAnimated(extra: ["-MotionScale", "20", "-FakeHostConnectDelay", "30000"])
        waitFor(element("motion-launch"), timeout: 2)
        waitUntil(timeout: 20, { !self.element("motion-signpost-launch").exists }, "the mark never finished")
        XCTAssertTrue(element("motion-launch").exists, "the launch was over before the mark waited")
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        app.activate()
        waitUntil(timeout: 3, { !self.element("motion-launch").exists }, "the launch was still up on the way back")
        expectAbsent("motion-launch", for: 3)
        XCTAssertTrue(element("computer-name").exists, "the app beneath isn't there")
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

    /// Every motion probe on screen, from one snapshot.
    private var probes: [String] {
        framesNow().keys.filter { $0.hasPrefix("motion-") }.sorted()
    }

    /// The probes of moments under way: all but `motion-lit`, which marks a lit row at rest too.
    private var movingProbes: XCUIElementQuery {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'motion-' AND identifier != 'motion-lit'"))
    }

    /// The frames of the lit rows, each read from the row's own selection box, from one snapshot: a box letting go
    /// while they're read can't fail the read.
    private var litRows: [CGRect] {
        lit(in: framesNow())
    }

    /// The lit rows' boxes in a snapshot, those on screen: a box whose list a push has taken away has no frame.
    private func lit(in now: [String: [CGRect]]) -> [CGRect] {
        (now["motion-lit"] ?? []).filter { !$0.isEmpty }
    }

    /// At most one row is lit, and if one is, it is `row`'s: the boxes and the row read at the same instant (now, or
    /// in `snapshot`), so a push taking the list away meanwhile can't take the row from under its box.
    private func expectAtMostOneLit(on row: String, in snapshot: [String: [CGRect]]? = nil,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let now = snapshot ?? framesNow(file: file, line: line)
        let lit = lit(in: now)
        XCTAssertLessThanOrEqual(lit.count, 1, "\(lit.count) rows lit at once: \(lit)", file: file, line: line)
        if let box = lit.first {
            let frame = now[row]?.first ?? .null
            XCTAssertTrue(frame.contains(CGPoint(x: box.midX, y: box.midY)), "lit: \(box), not \(row) at \(frame)",
                          file: file, line: line)
        }
    }

    /// Exactly one row is lit, `row`'s (both read at the same instant).
    private func isTheOnlyLit(_ row: String) -> Bool {
        let now = framesNow()
        let lit = lit(in: now)
        guard lit.count == 1, let frame = now[row]?.first else { return false }
        return frame.contains(CGPoint(x: lit[0].midX, y: lit[0].midY))
    }

    func testTheRowYouCameFromLetsGo() {
        launchList(scale: 4)
        scrollTo("session-s-polish").tap()
        waitFor(element("motion-enter"), timeout: 2)
        back()
        // The box stays on the row the person came from: both read at the same instant.
        var now: [String: [CGRect]] = [:]
        waitUntil(timeout: 3, { now = self.framesNow(); return now["motion-linger"] != nil }, "the row never lingered")
        let row = now["session-s-polish"]?.first ?? .null, linger = now["motion-linger"]?.first ?? .null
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
        // The first row let go at once: as the push takes the list away, only the row just tapped is lit.
        expectAtMostOneLit(on: "session-s-dev")
        back()
        // One look at the row letting go: the lit boxes, the linger and the row, all at the same instant.
        var now: [String: [CGRect]] = [:]
        waitUntil(timeout: 2, { now = self.framesNow(); return now["motion-linger"] != nil }, "the row never let go")
        expectAtMostOneLit(on: "session-s-dev", in: now)
        let row = now["session-s-dev"]?.first ?? .null, linger = now["motion-linger"]?.first ?? .null
        XCTAssertTrue(row.contains(CGPoint(x: linger.midX, y: linger.midY)), "lingering on \(linger), not on \(row)")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        let left = probes
        XCTAssertTrue(left.isEmpty, "left behind: \(left)")
    }

    /// A row scrolled away while it lets go has let go: it doesn't light up again when it comes back.
    func testARowScrolledAwayWhileLettingGoDoesNotLightAgain() {
        // Sixteen times slower: the row holds its box 4.8 s after the return, time to scroll it away.
        launchList(scale: 16)
        scrollTo("session-s-polish").tap()
        back()
        waitFor(element("motion-linger"), timeout: 3)
        let list = app.collectionViews.firstMatch
        for _ in 0..<3 { list.swipeUp(velocity: .fast) }
        waitUntil({ !self.element("session-s-polish").exists }, "the row never left the screen")
        // Past the end the linger would have had (4.8 s held, 5.1 s fading).
        RunLoop.current.run(until: Date().addingTimeInterval(11))
        scrollToTop()
        waitFor(element("session-s-polish"))
        expectAbsent("motion-linger", for: 2)
        XCTAssertTrue(litRows.isEmpty, "a row came back lit: \(litRows)")
    }

    /// The list beside the terminal on "Atelier Test": landscape, with the split forced. The list then shows only a
    /// few rows: it is scrolled to show the two the tests move between, "Polish empty states" and "dev server" below
    /// it.
    private func launchSplit(scale: Int, extra: [String] = []) -> (XCUIElement, XCUIElement) {
        XCUIDevice.shared.orientation = .landscapeLeft
        launchList(scale: scale, extra: ["-ForceSplit", "YES"] + extra)
        waitFor(element("split-placeholder"))
        let polish = element("session-s-polish")
        let dev = element("session-s-dev")
        let list = app.collectionViews.firstMatch
        // From near the list's bottom, so the drag ends inside it; held at the end, so the list stops there.
        let grip = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
        let top = element("open-settings").frame.maxY + 16
        // The list can take only part of a drag: on a loaded Mac it may stand still as the finger sets off and follow
        // only the rest, leaving "dev server" below the edge. While that row isn't on screen, drag again for what is
        // left, measured from where the list is now.
        for _ in 0..<3 {
            if dev.exists && dev.isHittable { break }
            let lift = top - polish.frame.minY
            if lift >= 0 { break }
            grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: lift)), withVelocity: .slow,
                       thenHoldForDuration: 0.4)
        }
        waitUntil({ polish.isHittable && dev.isHittable }, "the two rows aren't both on screen")
        return (polish, dev)
    }

    func testSplitSelectionGlides() {
        let (polish, dev) = launchSplit(scale: 4)
        polish.tap()
        waitUntil({ polish.isSelected }, "the first row wasn't selected")
        waitUntil({ self.isTheOnlyLit("session-s-polish") }, "the first row isn't the lit one")
        waitUntil(timeout: 6, { !self.element("motion-enter").exists }, "the terminal column never settled")
        dev.tap()
        waitFor(element("motion-glide"), timeout: 2)
        // On its way, the selection is the pill: never two rows lit.
        while element("motion-glide").exists { expectAtMostOneLit(on: "session-s-dev") }
        // Landed: the new row wears the box itself.
        waitUntil({ self.isTheOnlyLit("session-s-dev") }, "the box didn't land on the new row: \(litRows)")
        XCTAssertTrue(dev.isSelected, "the second row isn't selected")
        XCTAssertFalse(polish.isSelected, "the first row is still selected")
        waitUntil(timeout: 6, { self.movingProbes.count == 0 }, "the moment never ended")
    }

    /// On its way, the selection is the box a selected row wears: the same tint, the theme's `bg-sel`. Read as the pill
    /// arrives over the row it flies to (still unlit, waiting for it), then on that row's own box once it has landed.
    func testTheGlidingPillIsTheSelectionBox() {
        // Forty times slower: the glide lasts 15.2 s. At 12.5 s the pill has all but arrived (the soft spring's
        // overshoot is under 2 pt by then); the hand-over to the row's own box then takes 6.4 s.
        let (polish, dev) = launchSplit(scale: 40)
        polish.tap()
        waitUntil(timeout: 30, { !self.element("motion-enter").exists }, "the terminal column never settled")
        let tapped = Date()
        dev.tap()
        waitFor(element("motion-glide"), timeout: 2)
        RunLoop.current.run(until: tapped.addingTimeInterval(12.5))
        let gliding = XCUIScreen.main.screenshot()
        XCTAssertTrue(element("motion-glide").exists, "the pill had landed before the shot")
        waitUntil(timeout: 30, { self.isTheOnlyLit("session-s-dev") }, "the box didn't land on the new row")
        RunLoop.current.run(until: Date().addingTimeInterval(7))
        let landed = XCUIScreen.main.screenshot()
        // Clear of the row's text: before its tile, and along its bottom edge part way across.
        let box = litRows[0]
        let points = [CGPoint(x: box.minX + 5, y: box.midY), CGPoint(x: box.minX + box.width * 0.6, y: box.maxY - 4)]
        for point in points {
            let pill = pixel(upright(gliding), scale: gliding.image.scale, at: point)
            let own = pixel(upright(landed), scale: landed.image.scale, at: point)
            let close = abs(pill.0 - own.0) <= 3 && abs(pill.1 - own.1) <= 3 && abs(pill.2 - own.2) <= 3
            XCTAssertTrue(close, "the pill isn't the box at \(point): \(pill), the row's own box \(own)")
        }
    }

    /// Tapped again while the selection is on its way, the pill sets off from where it is: nothing jumps.
    func testARetapMidGlideLeavesFromWhereThePillIs() {
        // Twenty times slower: the glide lasts 7.6 s, and the second tap comes well inside it.
        let (polish, dev) = launchSplit(scale: 20)
        polish.tap()
        waitUntil(timeout: 15, { !self.element("motion-enter").exists }, "the terminal column never settled")
        let first = polish.frame
        let second = dev.frame
        dev.tap()
        waitFor(element("motion-glide"), timeout: 2)
        // By coordinate: the flight's probe may lie over the row.
        polish.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // The probe stands where the new flight left from: part way between the rows, not on either.
        let start = element("motion-glide").frame
        XCTAssertGreaterThan(start.minY, first.minY + 8, "the new flight left from the first row: \(start)")
        XCTAssertLessThan(start.minY, second.minY - 4, "the pill jumped to the second row first: \(start)")
        waitUntil(timeout: 20, { self.isTheOnlyLit("session-s-polish") }, "the box didn't land back on the first row")
    }

    /// From the placeholder, the terminal comes in from 48 pt to the right and lands: its frame is read early and late.
    /// A plain terminal's: a Claude session's screen asks for its conversation first and shows the terminal only once
    /// the older Atelier refuses it, by then partway through the spring.
    func testSplitTerminalSpringsIn() {
        // Forty times slower: the spring lasts 21 s, so a read right after the tap is well inside it.
        let (_, dev) = launchSplit(scale: 40)
        dev.tap()
        let terminal = element("session-bar")
        waitFor(terminal, timeout: 10)
        let early = terminal.frame.minX
        shot("split-spring-mid")
        XCTAssertTrue(element("motion-elastic").exists, "the spring's probe isn't up")
        waitUntil(timeout: 40, { !self.element("motion-elastic").exists }, "the spring never ended")
        waitUntil(timeout: 8, { !self.element("split-placeholder").exists }, "the placeholder stayed")
        let landed = terminal.frame.minX
        shot("split-spring-landed")
        XCTAssertGreaterThan(early - landed, 4, "the terminal didn't come in from the right: \(early) then \(landed)")
        XCTAssertLessThan(early - landed, 60, "the terminal started too far right: \(early) then \(landed)")
        waitUntil(timeout: 30, { self.movingProbes.count == 0 }, "the moment never ended")
        XCTAssertEqual(terminal.frame.minX, landed, accuracy: 1, "the terminal kept moving")
    }

    /// Switching from one session to another is the rise, not the spring: the terminal never leaves its x.
    func testSwitchingSessionsDoesNotSpring() {
        let (polish, dev) = launchSplit(scale: 10)
        polish.tap()
        waitUntil(timeout: 15, { self.movingProbes.count == 0 }, "the first entry never ended")
        let landed = element("session-bar").frame.minX
        dev.tap()
        waitFor(element("motion-glide"), timeout: 2)
        XCTAssertFalse(element("motion-elastic").exists, "switching sessions sprang")
        let terminal = element("session-bar")
        waitFor(terminal, timeout: 4)
        XCTAssertEqual(terminal.frame.minX, landed, accuracy: 1, "the terminal slid sideways")
    }

    /// A split that appears with a session already open (a rotation, an unfold) shows it where it belongs.
    func testSplitAppearingWithASessionOpenDoesNotSpring() {
        launchList(scale: 20, extra: ["-ForceSplit", "YES"])
        element("session-s-polish").tap()
        waitFor(element("session-bar"), timeout: 10)
        waitUntil(timeout: 30, { self.movingProbes.count == 0 }, "the entry never ended")
        XCTAssertFalse(element("split-placeholder").exists)
        XCUIDevice.shared.orientation = .landscapeLeft
        waitFor(element("session-bar"), timeout: 10)
        // Polled for a while: a spring would show its probe at once and last ten seconds.
        let until = Date().addingTimeInterval(3)
        while Date() < until {
            XCTAssertFalse(element("motion-elastic").exists, "the terminal sprang on rotating")
        }
    }

    /// The open session's title shows once over its terminal: on a phone, and beside the list once turned on its side.
    func testTheTerminalShowsItsTitleOnce() {
        launchList(scale: 1, extra: ["-ForceSplit", "YES"])
        element("session-s-polish").tap()
        let bar = element("session-bar")
        waitFor(bar, timeout: 10)
        waitUntil(timeout: 10, { self.movingProbes.count == 0 }, "the entry never ended")
        shot("motion-45-title-once-phone")
        let phone = titlesOverTheTerminal("Polish empty states")
        XCTAssertEqual(phone.count, 1, "on a phone: \(phone)")
        XCUIDevice.shared.orientation = .landscapeLeft
        // Side by side: the list's bar is on screen beside the terminal.
        waitUntil(timeout: 10, { self.element("open-settings").isHittable && bar.exists }, "no split")
        waitUntil(timeout: 10, { self.movingProbes.count == 0 }, "the split never settled")
        shot("motion-46-title-once-split")
        let split = titlesOverTheTerminal("Polish empty states")
        XCTAssertEqual(split.count, 1, "beside the list: \(split)")
    }

    /// Where `title` shows above the terminal, in its column: the navigation bar and the session bar, from the bar's
    /// leading edge (the list's rows, beside it, don't count) down to the bar's bottom. A match inside another one is
    /// the same place (the navigation bar's title also lists its text alone). Each as its identifier, label and frame.
    private func titlesOverTheTerminal(_ title: String) -> [String] {
        let bar = element("session-bar").frame
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title))
            .allElementsBoundByIndex
            .map { (frame: $0.frame, text: "\($0.identifier): \($0.label)") }
            .filter { !$0.frame.isEmpty && $0.frame.minX >= bar.minX - 1 && $0.frame.maxY <= bar.maxY + 1 }
        return found.enumerated()
            .filter { index, match in
                !found.enumerated().contains { other, outer in
                    other != index && outer.frame.insetBy(dx: -1, dy: -1).contains(match.frame)
                        && (outer.frame != match.frame || other < index)
                }
            }
            .map { "\($0.element.text) \($0.element.frame)" }
    }

    /// Closing the open session dissolves back to the placeholder.
    func testSplitBackToThePlaceholderDissolves() {
        let (polish, _) = launchSplit(scale: 10)
        polish.tap()
        waitUntil(timeout: 15, { self.movingProbes.count == 0 }, "the entry never ended")
        polish.swipeLeft()
        waitFor(element("swipe-close-s-polish"))
        element("swipe-close-s-polish").tap()
        waitFor(element("close-confirm"))
        element("close-confirm").tap()
        waitFor(element("motion-dissolve"), timeout: 2)
        shot("split-dissolve-mid")
        waitFor(element("split-placeholder"), timeout: 4)
        waitUntil(timeout: 8, { self.movingProbes.count == 0 }, "the dissolve never ended")
    }

    /// Beside the list there is no push to wait for: the terminal starts rising into its column at once.
    func testTheSplitTerminalRisesAtOnce() {
        // Ten times slower: had it waited as a phone waits for its push (200 ms), the column would stay empty 2 s.
        let (polish, dev) = launchSplit(scale: 10)
        polish.tap()
        waitUntil(timeout: 10, { !self.element("motion-enter").exists }, "the terminal column never settled")
        let plus = element("new-session").frame
        let before = Date()
        dev.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let shot = XCUIScreen.main.screenshot()
        XCTAssertLessThan(Date().timeIntervalSince(before), 1.8, "the shot came too late to tell")
        let image = upright(shot)
        XCTAssertGreaterThan(brightest(image, scale: shot.image.scale, in: plus), 300, "the shot isn't upright")
        // The session bar's first line, under the column's own navigation bar: the title once it shows.
        let list = app.collectionViews.firstMatch.frame
        let window = app.windows.firstMatch.frame
        let keys = element("toggle-keyboard").frame
        let bar = CGRect(x: list.maxX + 8, y: keys.maxY + 6, width: window.maxX - list.maxX - 16, height: 56)
        XCTAssertGreaterThan(brightest(image, scale: shot.image.scale, in: bar), 300, "the terminal column was empty")
    }

    /// Reduce Motion: the selection crossfades from one row to the other; nothing glides.
    func testSplitSelectionCrossfadesWhenReduced() {
        let (polish, dev) = launchSplit(scale: 4, extra: ["-ReduceMotion", "YES"])
        polish.tap()
        waitUntil({ polish.isSelected }, "the first row wasn't selected")
        dev.tap()
        expectAbsent("motion-glide", for: 2)
        XCTAssertTrue(dev.isSelected, "the second row isn't selected")
        XCTAssertFalse(polish.isSelected, "the first row is still selected")
        XCTAssertTrue(isTheOnlyLit("session-s-dev"), "the box didn't move to the new row: \(litRows)")
    }

    /// Slow motion, eight times: the push with the row lit, the terminal's parts rising, then back on the list the
    /// row lingering and letting go.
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

    /// Slow motion, ten times, on the split screen: the selection on its way from one row to the next and the
    /// terminal column rising, then landed.
    func testSplitGlideSlowMotionShots() {
        let (polish, dev) = launchSplit(scale: 10)
        polish.tap()
        waitUntil(timeout: 10, { !self.element("motion-enter").exists }, "the terminal column never settled")
        shot("motion-16-split-selected")
        dev.tap()
        let tapped = Date()
        waitFor(element("motion-glide"), timeout: 2)
        // The glide lasts 3.8 s, most of its way early on the soft spring; the column rises from the tap for 2.8 s.
        RunLoop.current.run(until: tapped.addingTimeInterval(0.5))
        shot("motion-17-split-glide")
        RunLoop.current.run(until: tapped.addingTimeInterval(1.2))
        shot("motion-18-split-rise")
        waitUntil(timeout: 10, { self.movingProbes.count == 0 }, "the moment never ended")
        shot("motion-19-split-landed")
    }

    // MARK: Sheets in depth

    /// Opens New session with a tap on the bar's "+" (a half-height sheet).
    private func openNewSession() {
        waitFor(element("new-session"))
        waitUntil({ self.element("new-session").isEnabled }, "+ stayed disabled")
        element("new-session").tap()
        waitFor(element("new-session-start"))
    }

    /// A sheet up at half height: the app behind recedes (its own row shrinks, its own probe shows) and the sheet's
    /// first rows rise in; closing, the app returns to full size at once, not after the sheet has gone.
    func testSheetsOpenInDepth() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "8"])
        let row = element("session-s-polish")
        waitFor(row, timeout: 10)
        let full = row.frame.width
        openNewSession()
        waitFor(element("motion-cascade"), timeout: 3)
        waitFor(element("motion-depth"), timeout: 3)
        waitUntil(timeout: 10, { !self.element("motion-cascade").exists }, "the rows never settled")
        XCTAssertTrue(element("motion-depth").exists, "the recede ended with the cascade")
        waitUntil(timeout: 4, { row.frame.width < full - 5 }, "the sessions screen never shrank (\(row.frame.width) of \(full))")
        app.buttons["Cancel"].tap()
        // The system's dismissal isn't slowed; the app is back at full size within it, probe gone.
        waitUntil(timeout: 0.5, { !self.element("motion-depth").exists }, "the app stayed receded after Cancel")
        waitUntil(timeout: 1, { abs(row.frame.width - full) < 1 }, "the sessions screen didn't return to full size")
    }

    /// The sheet's signpost covers its motion alone: it closes once the rows have risen, while the sheet stays up.
    func testTheSheetIsSignedOnlyWhileItArrives() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "8"])
        waitFor(element("session-s-polish"), timeout: 10)
        openNewSession()
        XCTAssertTrue(element("motion-signpost-sheet").exists, "the arrival isn't signed")
        waitUntil(timeout: 10, { !self.element("motion-cascade").exists }, "the rows never settled")
        waitUntil(timeout: 1, { !self.element("motion-signpost-sheet").exists },
                  "the interval stayed open with the sheet at rest")
        XCTAssertTrue(element("new-session-start").exists, "the sheet went")
    }

    /// Dragged to full height the sheet no longer recedes the app (iOS does); back to half height it does again.
    func testDraggingASheetToFullHeightRemovesTheRecede() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "4"])
        waitFor(element("session-s-polish"), timeout: 10)
        openNewSession()
        waitFor(element("motion-depth"), timeout: 3)
        let window = app.windows.firstMatch
        func at(_ y: CGFloat) -> XCUICoordinate { window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)) }
        // The half-height sheet's top edge is about 47% down the screen.
        at(0.49).press(forDuration: 0.1, thenDragTo: at(0.1))
        waitUntil(timeout: 4, { !self.element("motion-depth").exists }, "the app stayed receded behind a full-height sheet")
        at(0.07).press(forDuration: 0.1, thenDragTo: at(0.6))
        waitFor(element("motion-depth"), timeout: 4)
    }

    /// At full height iOS recedes the app by itself: nothing is added.
    func testFullHeightSheetDoesNotRecede() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "4"])
        waitFor(element("session-s-polish"), timeout: 10)
        waitFor(element("open-settings")); element("open-settings").tap()
        waitFor(element("settings-done"))
        expectAbsent("motion-depth", for: 1.5)
    }

    /// Reduce Motion: neither the recede nor the cascade.
    func testReduceMotionSheetsDoNotRecede() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "4", "-ReduceMotion", "YES"])
        waitFor(element("session-s-polish"), timeout: 10)
        openNewSession()
        expectAbsent("motion-cascade", for: 1.5)
        expectAbsent("motion-depth", for: 1)
    }

    /// Start tapped as soon as the sheet is up, while its rows still rise, starts the session: on its side (where the
    /// sheet fills the screen) as upright. The default place is below the fold, so the terminal opens with no spark.
    func testStartWhileTheRowsRiseStartsTheSession() {
        for (orientation, way) in [(UIDeviceOrientation.landscapeLeft, "on its side"), (.portrait, "upright")] {
            XCUIDevice.shared.orientation = orientation
            launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "8"])
            waitFor(element("session-s-polish"), timeout: 10)
            openNewSession()
            XCTAssertTrue(element("motion-cascade").exists, "\(way): the rows had already settled")
            let start = element("new-session-start")
            start.tap()
            waitUntil(timeout: 5, { !start.exists }, "\(way): the Start tapped while the rows rose was lost")
            waitFor(element("terminal-title"), timeout: 10)
            app.terminate()
        }
    }

    /// Slow motion, eight times: the app mid-recede under the half-height sheet, the rows mid-rise, then the app
    /// still receding as the sheet goes.
    func testSheetsSlowMotionShots() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "8"])
        waitFor(element("session-s-polish"), timeout: 10)
        waitFor(element("new-session")); element("new-session").tap()
        let opened = Date()
        waitFor(element("motion-depth"), timeout: 3)
        shot("motion-20-sheet-recede")
        RunLoop.current.run(until: opened.addingTimeInterval(3.2))
        shot("motion-21-sheet-cascade")
        waitUntil(timeout: 12, { !self.element("motion-cascade").exists }, "the rows never settled")
        shot("motion-22-sheet-up")
        app.buttons["Cancel"].tap()
        shot("motion-23-sheet-closing")
    }

    // MARK: The liquid selector

    /// Terminal chosen: the highlight stretches (its probe shows, then goes) and the start button follows.
    func testSelectorStretches() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "4"])
        waitFor(element("session-s-polish"), timeout: 10)
        openNewSession()
        waitUntil(timeout: 10, { !self.element("motion-cascade").exists }, "the rows never settled")
        element("kind-terminal").tap()
        waitFor(element("motion-stretch"), timeout: 3)
        waitUntil(timeout: 10, { !self.element("motion-stretch").exists }, "the stretch never ended")
        XCTAssertEqual(element("new-session-start").label, "Open terminal in Sidebar v2")
        XCTAssertTrue(element("kind-terminal").isSelected)
    }

    /// Reduce Motion: the highlight dissolves (its own probe, never the stretch's) and the kind still switches.
    func testSelectorDissolvesWhenReduced() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "10", "-ReduceMotion", "YES"])
        waitFor(element("session-s-polish"), timeout: 10)
        openNewSession()
        waitUntil(timeout: 10, { !self.element("motion-cascade").exists }, "the rows never settled")
        element("kind-terminal").tap()
        waitFor(element("motion-dissolve"), timeout: 3)
        XCTAssertFalse(element("motion-stretch").exists, "Reduce Motion stretched the highlight")
        waitUntil(timeout: 10, { !self.element("motion-dissolve").exists }, "the dissolve never ended")
        expectAbsent("motion-stretch", for: 0.5)
        XCTAssertEqual(element("new-session-start").label, "Open terminal in Sidebar v2")
        XCTAssertTrue(element("kind-terminal").isSelected)
    }

    /// Slow motion, eight times: the highlight over both halves, a second tap taking it back from where it is, then landed.
    func testSelectorSlowMotionShots() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "8"])
        waitFor(element("session-s-polish"), timeout: 10)
        openNewSession()
        waitUntil(timeout: 12, { !self.element("motion-cascade").exists }, "the rows never settled")
        let tapped = Date()
        element("kind-terminal").tap()
        // 420 ms at x8 is 3.4 s; the highlight covers both halves from 45% of the way.
        RunLoop.current.run(until: tapped.addingTimeInterval(1.1))
        shot("motion-24-selector-stretched")
        // Back to Claude from where the highlight is, with no jump.
        element("kind-claude").tap()
        RunLoop.current.run(until: tapped.addingTimeInterval(1.5))
        shot("motion-25-selector-handed-over")
        waitUntil(timeout: 10, { !self.element("motion-stretch").exists }, "the stretch never ended")
        shot("motion-26-selector-landed")
        XCTAssertTrue(element("kind-claude").isSelected)
        XCTAssertEqual(element("new-session-start").label, "Start in Sidebar v2")
    }

    // MARK: A new session's spark

    /// The New session sheet from a tap on the bar's "+", then Start. `inMain`: started in the Main workspace (picked
    /// in the sheet's place picker), so its row lands on screen under "Polish empty states"; otherwise where the sheet
    /// chose, Sidebar v2 (in front), below the fold. The place's row is tapped once the sheet's rows have settled.
    /// Returns when Start was tapped: the dot sets off about a second later, once the tap has landed and the sheet has
    /// gone (XCTest sees its probe only well after that).
    @discardableResult
    private func startNewSession(inMain: Bool = true, settle: TimeInterval = 15) -> Date {
        let button = element("new-session")
        waitFor(button)
        waitUntil({ button.isEnabled }, "new-session stayed disabled")
        button.tap()
        waitFor(element("new-session-start"))
        if inMain {
            // A row still rising moves under a tap: the place's row is tapped once the rows have settled. Start needs
            // no wait.
            waitUntil(timeout: settle, { !self.element("motion-cascade").exists }, "the sheet's rows never settled")
            element("new-session-place").tap()
            scrollTo("place-w-main", in: app.scrollViews.firstMatch).tap()
            let place = element("new-session-place")
            waitUntil({ place.exists && place.label.contains("Main") }, "Main wasn't chosen")
        }
        let start = element("new-session-start")
        let tapped = Date()
        start.tap()
        return tapped
    }

    /// A Claude session started at once from a head's "+" `plus` (a tap, no sheet); Main's lands on screen under
    /// "Polish empty states". Returns when the "+" was tapped: the dot sets off about a second later, once the tap has
    /// landed, the computer has answered and the arrival has waited as long as a sheet takes to go.
    @discardableResult
    private func startAtOnce(from plus: String) -> Date {
        let button = element(plus)
        waitFor(button)
        waitUntil({ button.isEnabled }, "\(plus) stayed disabled")
        // Held: its menu's first item starts a session there at once (a tap opens the New session sheet).
        button.press(forDuration: 1)
        let item = app.buttons.matching(NSPredicate(format: "label == 'New Session' OR label BEGINSWITH 'New Session, '"))
            .firstMatch
        waitFor(item)
        let tapped = Date()
        item.tap()
        return tapped
    }

    /// The split screen with Main's head just under the toolbar: its "+", "Polish empty states" and the row a new
    /// session in Main gets are all on screen (Main's "+" held starts there, no sheet).
    private func launchSplitAtMain(scale: Int, extra: [String] = []) {
        XCUIDevice.shared.orientation = .landscapeLeft
        launchList(scale: scale, extra: ["-ForceSplit", "YES"] + extra)
        waitFor(element("split-placeholder"))
        let head = element("plus-w-main")
        waitFor(head)
        let list = app.collectionViews.firstMatch
        // From near the list's bottom, so the drag ends inside it; held at the end, so the list stops there.
        let grip = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
        let lift = element("open-settings").frame.maxY + 8 - head.frame.minY
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: lift)), withVelocity: .slow,
                   thenHoldForDuration: 0.4)
        waitUntil({ head.isHittable && self.element("session-s-polish").isHittable },
                  "Main's head and its first row aren't both on screen")
    }

    /// The sheet goes, a dot flies to the new row, and only then the terminal opens; nothing of the moment stays.
    func testNewSessionSparksThenOpens() {
        // Twelve times slower the terminal opens 6.2 s into the flight, well after XCTest first sees the dot.
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "12"])
        waitFor(element("session-s-polish"), timeout: 10)
        startNewSession()
        waitFor(element("motion-spark"), timeout: 6)
        XCTAssertFalse(element("terminal-title").exists, "the terminal opened before the spark")
        waitFor(element("terminal-title"), timeout: 12)
        waitUntil(timeout: 12, { !self.element("motion-ring").exists }, "the ring stayed")
        waitUntil(timeout: 12, { self.movingProbes.count == 0 }, "the moment never ended")
    }

    /// The decision comes as a sheet would have gone (0.35 s after `created`, here from Main's "+", started at once):
    /// a row that shows only later (its computer's next state late) gets no spark, and the terminal opens then, never
    /// later than without the spark.
    func testNewSessionDecidesAsTheSheetGoes() {
        // The new session reaches the list 1.5 s after `created`, well after the decision (0.35 s).
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "4", "-FakeHostCreatedStateLag", "1500"])
        waitFor(element("session-s-polish"), timeout: 10)
        startAtOnce(from: "plus-w-main")
        let deadline = Date().addingTimeInterval(8)
        while !element("terminal-title").exists, Date() < deadline {
            XCTAssertFalse(element("motion-spark").exists, "a dot flew to a row that came after the sheet had gone")
        }
        XCTAssertTrue(element("terminal-title").exists, "the terminal never opened")
        // A dot would have flown 2.2 s.
        expectAbsent("motion-spark", for: 2)
    }

    /// No row on screen to fly to (the default place is below the fold): no dot, and the terminal opens as the sheet
    /// goes, as it did before the spark. Nothing of the app's own moves, so nothing is signed.
    func testNewSessionOffScreenOpensAtOnce() {
        // Ten times slower: a dot would open the terminal 5.2 s after the sheet has gone; without one it opens as the
        // sheet goes (0.35 s, not slowed) and the system's push takes half a second.
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "10"])
        waitFor(element("session-s-polish"), timeout: 10)
        let tapped = startNewSession(inMain: false)
        let deadline = tapped.addingTimeInterval(12)
        // Timed by what the reads find, never by how long they take (XCTest's tap and each read take from under half
        // a second to well over one, as busy as the Mac is): a late open shows as a read that began well after an
        // earlier one had found the sheet gone and still missed the terminal. Each read is one snapshot, so the
        // sheet, the dot and the terminal are seen at the same instant.
        var sheetGone: Date?, lastMiss: Date?, opened = false
        while !opened, Date() < deadline {
            let began = Date()
            let now = framesNow()
            XCTAssertNil(now["motion-spark"], "a dot flew to a row off screen")
            XCTAssertNil(now["motion-signpost-new-session"], "the open was signed with nothing of the app's moving")
            opened = now["terminal-title"] != nil
            if !opened, sheetGone != nil { lastMiss = began }
            if sheetGone == nil, now["new-session-start"] == nil { sheetGone = Date() }
        }
        shot("motion-36-no-spark-opened")
        XCTAssertTrue(opened, "the terminal never opened")
        if let sheetGone, let lastMiss {
            let late = lastMiss.timeIntervalSince(sheetGone)
            XCTAssertLessThan(late, 3.5, "the terminal was still shut \(late) s after the sheet had gone")
        }
        expectAbsent("motion-signpost-new-session", for: 2)
    }

    /// Reduce Motion: no dot and no ring; the terminal opens all the same. The row lands on screen (checked on the
    /// way back), so only Reduce Motion kept the spark away.
    func testNewSessionWithoutSparkWhenReduced() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "4", "-ReduceMotion", "YES"])
        waitFor(element("session-s-polish"), timeout: 10)
        startNewSession()
        let deadline = Date().addingTimeInterval(8)
        while !element("terminal-title").exists, Date() < deadline {
            XCTAssertFalse(element("motion-spark").exists, "Reduce Motion showed the spark")
            XCTAssertFalse(element("motion-ring").exists, "Reduce Motion showed the ring")
        }
        waitFor(element("terminal-title"), timeout: 1)
        back()
        waitFor(element("session-s-new-101"))
        XCTAssertTrue(element("session-s-new-101").isHittable, "the new row was off screen: no spark to keep away")
    }

    /// The dot leaves from the head's "+" that started the session (here Main's, held), not from the bar's.
    func testNewSessionSparkLeavesFromThePlusThatOpenedIt() {
        // Twenty times slower: the dot flies 11.2 s, slow at first, so a read just after it shows finds it by its +.
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "20"])
        waitFor(element("session-s-polish"), timeout: 10)
        let plus = element("plus-w-main")
        waitFor(plus)
        let head = plus.frame
        let bar = element("new-session").frame
        startAtOnce(from: "plus-w-main")
        let spark = element("motion-spark")
        waitFor(spark, timeout: 6)
        let dot = spark.frame
        let fromHead = hypot(dot.midX - head.midX, dot.midY - head.midY)
        let fromBar = hypot(dot.midX - bar.midX, dot.midY - bar.midY)
        XCTAssertLessThan(fromHead, 14, "the dot set off at \(dot), not from Main's + at \(head)")
        XCTAssertGreaterThan(fromBar, 60, "the dot set off from the bar's + at \(bar)")
        waitFor(element("terminal-title"), timeout: 20)
    }

    /// The new row tapped while its dot flies: the terminal opens from the tap, and the dot goes with it rather than
    /// flying on over the terminal.
    func testTappingTheNewRowMidFlightEndsTheSpark() {
        // Twenty times slower: the dot would fly 11 s.
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "20"])
        waitFor(element("session-s-polish"), timeout: 10)
        startAtOnce(from: "plus-w-main")
        waitFor(element("motion-spark"), timeout: 10)
        element("session-s-new-101").tap()
        waitFor(element("terminal-title"), timeout: 10)
        waitUntil(timeout: 3, { !self.element("motion-spark").exists }, "the dot flew on over the terminal")
    }

    /// Split screen: over the placeholder the new session's terminal opens in a circle from the column's leading edge
    /// at the new row's height, never with the spring; the ring spreads around the new row's avatar meanwhile.
    func testNewSessionOverThePlaceholderOpensInACircle() {
        // Eight times slower: the dot flies 4.5 s; the ring and the circle start 4.2 s in, the circle opening for 5 s
        // after the dot is down.
        launchSplitAtMain(scale: 8)
        let tapped = startAtOnce(from: "plus-w-main")
        waitFor(element("motion-spark"), timeout: 6)
        // Counted from the tap: the dot halfway, then the ring spreading as the circle is about to open.
        RunLoop.current.run(until: tapped.addingTimeInterval(3.2))
        shot("motion-31-split-spark")
        RunLoop.current.run(until: tapped.addingTimeInterval(5.6))
        shot("motion-32-split-ring")
        let ring = element("motion-ring")
        waitFor(ring, timeout: 6)
        // Around the avatar: 30 pt, inside the row's 10 pt padding (and the tile's 1 pt drop).
        let row = element("session-s-new-101").frame
        let avatar = CGPoint(x: row.minX + 10 + 15, y: row.minY + 10 + 15)
        XCTAssertEqual(ring.frame.midX, avatar.x, accuracy: 4, "the ring spread at \(ring.frame), not around \(avatar)")
        XCTAssertEqual(ring.frame.midY, avatar.y, accuracy: 4, "the ring spread at \(ring.frame), not around \(avatar)")
        let circle = element("motion-circle")
        let deadline = Date().addingTimeInterval(12)
        while !circle.exists, Date() < deadline {
            XCTAssertFalse(element("motion-elastic").exists, "the terminal sprang in")
        }
        XCTAssertTrue(circle.exists, "the column never opened in a circle")
        // The probe marks the circle's center.
        let center = circle.frame
        XCTAssertGreaterThan(center.midY, row.minY, "the circle opened above the new row: \(center), row \(row)")
        XCTAssertLessThan(center.midY, row.maxY, "the circle opened below the new row: \(center), row \(row)")
        RunLoop.current.run(until: tapped.addingTimeInterval(8.2))
        shot("motion-33-split-circle")
        XCTAssertFalse(element("motion-elastic").exists, "the terminal sprang in")
        waitUntil(timeout: 12, { !circle.exists }, "the circle never finished opening")
        let bar = element("session-bar")
        waitFor(bar)
        XCTAssertEqual(center.midX, bar.frame.minX, accuracy: 6,
                       "the circle didn't open from the column's leading edge: \(center), column at \(bar.frame.minX)")
        XCTAssertFalse(element("split-placeholder").exists, "the placeholder stayed")
        waitUntil(timeout: 10, { self.movingProbes.count == 0 }, "the moment never ended")
        shot("motion-34-split-opened")
    }

    /// Split screen, no row to fly to (the default place is below the fold): over the placeholder the terminal still
    /// opens in a circle, from the column's leading edge at its middle, never with the spring.
    func testNewSessionWithoutASparkOpensInACircleFromTheMiddle() {
        // Eight times slower: the circle opens for 5 s once the sheet has gone.
        launchSplitAtMain(scale: 8)
        startNewSession(inMain: false)
        let circle = element("motion-circle")
        let deadline = Date().addingTimeInterval(8)
        while !circle.exists, Date() < deadline {
            XCTAssertFalse(element("motion-elastic").exists, "the terminal sprang in")
            XCTAssertFalse(element("motion-spark").exists, "a dot flew to a row off screen")
        }
        XCTAssertTrue(circle.exists, "the column never opened in a circle")
        XCTAssertTrue(element("motion-signpost-new-session").exists, "the circle opening isn't signed")
        let center = circle.frame
        let window = app.windows.firstMatch.frame
        XCTAssertEqual(center.midY, window.midY, accuracy: 30, "the circle didn't open at the column's middle: \(center)")
        // Halfway through its 5 s (slow at first).
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))
        shot("motion-35-split-circle-middle")
        XCTAssertFalse(element("motion-elastic").exists, "the terminal sprang in")
        waitUntil(timeout: 12, { !circle.exists }, "the circle never finished opening")
        let bar = element("session-bar")
        waitFor(bar)
        XCTAssertEqual(center.midX, bar.frame.minX, accuracy: 6,
                       "the circle didn't open from the column's leading edge: \(center), column at \(bar.frame.minX)")
        waitUntil(timeout: 10, { self.movingProbes.count == 0 }, "the moment never ended")
    }

    /// Split screen: the terminal beside the list closed while a new session's dot flies; the new session's terminal
    /// still opens.
    func testClosingTheOpenTerminalMidFlightStillOpensTheNewOne() {
        // Forty times slower: the terminal opens 21 s into the flight, time to close the other one meanwhile.
        launchSplitAtMain(scale: 40)
        let polish = element("session-s-polish")
        polish.tap()
        waitFor(element("session-bar"), timeout: 10)
        startAtOnce(from: "plus-w-main")
        waitFor(element("motion-spark"), timeout: 10)
        polish.swipeLeft()
        waitFor(element("swipe-close-s-polish"))
        element("swipe-close-s-polish").tap()
        waitFor(element("close-confirm"))
        element("close-confirm").tap()
        let row = element("session-s-new-101")
        XCTAssertFalse(row.isSelected, "the new session's terminal opened before the other one closed")
        waitUntil(timeout: 40, { row.exists && row.isSelected }, "the new session's terminal never opened")
    }

    /// Reduce Motion beside the list: no dot; the new row (started at once from Main's "+" held) fades into its place
    /// as soon as a sheet would have gone, as the terminal fades into the column.
    func testNewSessionRowFadesInWhenReduced() {
        // Sixteen times slower: the fade lasts 3.8 s after the 0.35 s a sheet takes to go, longer than the wait for the
        // held menu to close after its item's tap (about 3 s before the first look).
        launchSplitAtMain(scale: 16, extra: ["-ReduceMotion", "YES"])
        startAtOnce(from: "plus-w-main")
        let arrive = element("motion-arrive")
        waitFor(arrive, timeout: 4)
        XCTAssertFalse(element("motion-spark").exists, "Reduce Motion showed the spark")
        waitUntil(timeout: 8, { !arrive.exists }, "the row never finished fading in")
        // On screen (not "hittable": lit beside its terminal, the row lies under its own `motion-lit` probe).
        let row = element("session-s-new-101")
        let window = app.windows.firstMatch.frame
        waitUntil(timeout: 4, { row.exists && window.contains(CGPoint(x: row.frame.midX, y: row.frame.midY)) },
                  "the new row isn't there after its fade")
        waitFor(element("session-bar"))
        waitUntil(timeout: 8, { self.movingProbes.count == 0 }, "the moment never ended")
    }

    /// Slow motion, eight times, on a phone: the dot mid-arc, the ring spreading on the new row as the push (not
    /// slowed) slides the terminal in, the terminal rising, then entered.
    func testNewSessionSlowMotionShots() {
        launch(paired: true, extra: ["-ExposeMotion", "YES", "-MotionScale", "8"])
        waitFor(element("session-s-polish"), timeout: 10)
        // Counted from the tap, the dot setting off about a second later: it flies 4.5 s, slow at both ends. Nothing
        // is queried meanwhile (a query waits for the animation), so the shots come on time.
        let tapped = startNewSession()
        RunLoop.current.run(until: tapped.addingTimeInterval(3.2))
        shot("motion-27-spark-mid-arc")
        // The ring spreads and the push starts 4.2 s into the flight; the push (not slowed) lasts half a second, so a
        // few shots in a row catch it.
        RunLoop.current.run(until: tapped.addingTimeInterval(5.0))
        for take in 1...4 { shot("motion-28-spark-ring-push-\(take)") }
        waitFor(element("terminal-title"), timeout: 8)
        // The terminal rises 1.6 s into the push, for 2.2 s.
        RunLoop.current.run(until: tapped.addingTimeInterval(7.6))
        shot("motion-29-spark-terminal-rising")
        waitUntil(timeout: 12, { self.movingProbes.count == 0 }, "the moment never ended")
        shot("motion-30-spark-entered")
    }

    // MARK: A session finishes or waits

    /// The Darwin notification that starts this launch's state script (`startScript`).
    private var scriptSignal = ""

    /// The list with the fake host's state script: "Snapshot tests for rows" (`s-tests`, near the top) finishes
    /// `delay` ms after the test calls `startScript()`, and "Rate limits per room" (`s-limits`, further down) starts
    /// waiting 2 s later. Counted from the test's call, not from the computer's first state: XCTest's launch takes
    /// anywhere from 2 to over 15 s, so a change timed from the first state could come before the test had the screen
    /// it watches.
    private func launchStates(scale: Int, delay: Int, extra: [String] = []) {
        scriptSignal = "dev.useatelier.ios.ui-tests.script.\(UUID().uuidString)"
        launchList(scale: scale, extra: ["-FakeHostScript", "states", "-FakeHostScriptDelay", "\(delay)",
                                         "-FakeHostScriptSignal", scriptSignal] + extra)
    }

    /// Starts the state script's countdown.
    private func startScript() {
        notify_post(scriptSignal)
    }

    /// The state cues' probes.
    private let stateCues = ["motion-wave", "motion-ring-draw", "motion-breath", "motion-state-dissolve"]

    /// The state cues' probes on screen.
    private var stateCueProbes: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", stateCues))
    }

    /// The state cues playing on the element `id`, from one snapshot. Another row's cue may be playing as well: a
    /// session that starts waiting on screen breathes for a good while in slowed motion.
    private func cuesPlaying(on id: String) -> Int {
        let seen = seenNow()
        let frame = element(id).frame
        return stateCues.reduce(0) { count, probe in
            count + (seen[probe] ?? []).filter { frame.intersects($0.frame) }.count
        }
    }

    /// The probe's middle lies on the element `id`: both read at the same instant, in the first snapshot (within a
    /// second or two) that has the probe.
    private func expect(_ probe: String, on id: String, file: StaticString = #filePath, line: UInt = #line) {
        var now: [String: [CGRect]] = [:]
        waitUntil(timeout: 2, { now = self.framesNow(); return now[probe] != nil }, "\(probe) went before it was read",
                  file: file, line: line)
        let at = now[probe]?.first ?? .null, frame = now[id]?.first ?? .null
        XCTAssertTrue(frame.contains(CGPoint(x: at.midX, y: at.midY)), "\(probe) at \(at), not on \(id) at \(frame)",
                      file: file, line: line)
    }

    /// Swipes until the row's middle is on screen. Unlike `scrollTo` it doesn't ask whether the row can be tapped: a
    /// row playing a cue lies under its probe, so it can't, though it is there.
    @discardableResult
    private func scrollOnScreen(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = element(id)
        let list = app.collectionViews.firstMatch
        let window = app.windows.firstMatch.frame
        let onScreen = {
            row.exists && !row.frame.isEmpty && window.insetBy(dx: 0, dy: 120)
                .contains(CGPoint(x: row.frame.midX, y: row.frame.midY))
        }
        var swipes = 0
        while !onScreen(), swipes < 14 {
            list.swipeUp(velocity: .slow)
            swipes += 1
        }
        XCTAssertTrue(onScreen(), "\(id) never came on screen", file: file, line: line)
        return row
    }

    /// No state cue shows up during the whole span.
    private func expectNoStateCues(for seconds: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            // One snapshot: a probe ending between counting and reading it can't fail the read.
            let now = framesNow(file: file, line: line)
            let shown = stateCues.filter { now[$0] != nil }
            if !shown.isEmpty {
                XCTFail("state cues played: \(shown)", file: file, line: line)
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }

    /// What a breath probe showed, from one snapshot to the next until it went: the highest breath its animation drew
    /// (the probe's value), and the snapshots read meanwhile. Nil if it never showed within `timeout`. `seen` runs
    /// with the first snapshot that has it.
    private func breaths(of probe: String, within timeout: TimeInterval, lastingAtMost limit: TimeInterval = 30,
                         seen: ([String: [Seen]]) -> Void = { _ in }) -> (highest: Int, looks: [[String: [Seen]]])? {
        let deadline = Date().addingTimeInterval(timeout)
        var now = seenNow()
        while now[probe] == nil {
            if Date() > deadline { return nil }
            now = seenNow()
        }
        seen(now)
        var looks: [[String: [Seen]]] = []
        let end = Date().addingTimeInterval(limit)
        while now[probe] != nil, Date() < end {
            looks.append(now)
            now = seenNow()
        }
        looks.append(now)
        let highest = looks.compactMap { $0[probe]?.compactMap { Int($0.value) }.max() }.max() ?? 0
        return (highest, looks)
    }

    /// A session finishing while its row is on screen: the wave crosses the row and the avatar's ring draws itself,
    /// then both go, once, and the row rests done.
    func testFinishedRowGetsTheWave() {
        // Four times slower: the wave sets off 1.2 s in and crosses for 3.3 s; the ring is gone 5.7 s in. The session
        // finishes a second after the script starts, once its row is on screen.
        launchStates(scale: 4, delay: 1000)
        let row = scrollTo("session-s-tests")
        XCTAssertTrue(row.label.contains("working"), "the session finished before its row was on screen: \(row.label)")
        startScript()
        let wave = element("motion-wave")
        waitFor(wave, timeout: 12)
        expect("motion-wave", on: "session-s-tests")
        XCTAssertTrue(element("motion-ring-draw").exists, "the avatar's ring didn't draw itself")
        waitUntil(timeout: 10, { self.cuesPlaying(on: "session-s-tests") == 0 }, "the cue never ended")
        XCTAssertTrue(row.label.contains("done"), "the row doesn't show the session done: \(row.label)")
        expectAbsent("motion-wave", for: 2)
    }

    /// A row whose session changes section on screen: the list puts it in its new place at once, and it fades in
    /// there.
    func testARowChangingSectionFadesInAtItsNewPlace() {
        // Twelve times slower: the fade lasts 3.8 s. The session finishes a second after the script starts, once its
        // row, at the screen's foot, is found there.
        launchStates(scale: 12, delay: 1000)
        let row = scrollTo("session-s-tests")
        XCTAssertTrue(row.label.contains("working"), "the session finished before its row was on screen: \(row.label)")
        startScript()
        let move = element("motion-move")
        waitFor(move, timeout: 12)
        expect("motion-move", on: "session-s-tests")
        waitUntil(timeout: 8, { !move.exists }, "the row never finished fading in")
    }

    /// A session finishing while a terminal covers the list (its own: its session bar gets the wave then): the row
    /// keeps its cue and plays it once the list is back, and never again.
    func testCueWaitsForTheRowToComeBack() {
        // Three times slower: a wave lasts 3.4 s. The session finishes a second after the script starts, once its
        // terminal is open.
        launchStates(scale: 3, delay: 1000)
        scrollTo("session-s-tests").tap()
        let bar = element("session-bar")
        waitFor(bar)
        startScript()
        let wave = element("motion-wave")
        waitFor(wave, timeout: 14)
        expect("motion-wave", on: "session-bar")
        // On a phone the bar shows no avatar: no ring to draw.
        XCTAssertFalse(element("motion-ring-draw").exists, "the bar drew a ring it has no avatar for")
        waitUntil(timeout: 8, { !wave.exists }, "the bar's wave never ended")
        // Back on the list about 5 s after the change.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        back()
        waitFor(wave, timeout: 6)
        expect("motion-wave", on: "session-s-tests")
        waitUntil(timeout: 10, { self.cuesPlaying(on: "session-s-tests") == 0 }, "the row's cue never ended")
        // Played: scrolled away and back, the row doesn't play it again.
        let list = app.collectionViews.firstMatch
        for _ in 0..<3 { list.swipeUp(velocity: .fast) }
        waitUntil({ !self.element("session-s-tests").exists }, "the row never left the screen")
        scrollToTop()
        scrollTo("session-s-tests")
        expectAbsent("motion-wave", for: 2)
    }

    /// A session starting to wait: its amber ring breathes twice, then rests, steady. The breaths are counted as the
    /// ring's own animation draws them (its probe's value), not timed.
    func testWaitingBreathesTwiceThenRests() {
        // Twice slower: each breath lasts 4.4 s. The session asks 2.5 s after the script starts, once its row,
        // further down, is on screen.
        launchStates(scale: 2, delay: 500)
        let row = scrollOnScreen("session-s-limits")
        XCTAssertTrue(row.label.contains("working"), "the session asked before its row was on screen: \(row.label)")
        startScript()
        let counted = breaths(of: "motion-ring-breath", within: 16)
        XCTAssertNotNil(counted, "the ring never breathed")
        XCTAssertEqual(counted?.highest, 2, "the ring didn't breathe twice")
        if let look = counted?.looks.first(where: { $0["motion-ring-breath"] != nil }) {
            let ring = look["motion-ring-breath"]?.first?.frame ?? .null
            let frame = look["session-s-limits"]?.first?.frame ?? .null
            XCTAssertTrue(frame.contains(CGPoint(x: ring.midX, y: ring.midY)), "breathed at \(ring), not on \(frame)")
        }
        XCTAssertTrue(row.label.contains("waiting for you"), "the row doesn't show the session waiting: \(row.label)")
        // At rest: no third breath, and the cue ends with the two.
        expectAbsent("motion-ring-breath", for: 3)
        waitUntil(timeout: 3, { self.stateCueProbes.count == 0 }, "the cue outlasted the breaths")
    }

    /// The list's first load: rows already done or waiting, on screen or scrolled to, play nothing.
    func testNoCuesAtLaunch() {
        launchList(scale: 1)
        expectNoStateCues(for: 2)
        let list = app.collectionViews.firstMatch
        for _ in 0..<4 {
            list.swipeUp(velocity: .slow)
            expectNoStateCues(for: 1)
        }
        // To each of the list's waiting and done rows in turn, from the top.
        scrollToTop()
        for id in ["session-s-refactor", "session-s-question", "session-s-flaky", "session-s-migrate"] {
            scrollTo(id)
            expectNoStateCues(for: 0.5)
        }
    }

    /// Reduce Motion: a session finishing on screen changes its colours with a short dissolve; no wave, no ring.
    func testReducedStateCuesOnlyDissolve() {
        // Eight times slower: the dissolve lasts 1.9 s. The session finishes a second after the script starts, once its
        // row is on screen.
        launchStates(scale: 8, delay: 1000, extra: ["-ReduceMotion", "YES"])
        let row = scrollTo("session-s-tests")
        XCTAssertTrue(row.label.contains("working"), "the session finished before its row was on screen: \(row.label)")
        startScript()
        let dissolve = element("motion-state-dissolve")
        let deadline = Date().addingTimeInterval(14)
        while !dissolve.exists, Date() < deadline {
            XCTAssertFalse(element("motion-wave").exists, "Reduce Motion showed the wave")
            XCTAssertFalse(element("motion-ring-draw").exists, "Reduce Motion drew the ring")
        }
        XCTAssertTrue(dissolve.exists, "the colours didn't dissolve")
        expect("motion-state-dissolve", on: "session-s-tests")
        waitUntil(timeout: 8, { !dissolve.exists }, "the dissolve never ended")
        XCTAssertTrue(row.label.contains("done"), "the row doesn't show the session done: \(row.label)")
        expectNoStateCues(for: 2)
    }

    /// A session finishing while the launch still covers the list: its row's cue stays owed, and plays once the launch
    /// has gone, never under it.
    func testACueUnderTheLaunchWaitsForItsEnd() {
        // Twenty times slower: the launch lasts about 33 s; the session finishes half a second after the script starts,
        // as soon as XCTest has the app.
        scriptSignal = "dev.useatelier.ios.ui-tests.script.\(UUID().uuidString)"
        launchAnimated(extra: ["-MotionScale", "20", "-FakeHostScript", "states", "-FakeHostScriptDelay", "500",
                               "-FakeHostScriptSignal", scriptSignal])
        waitFor(element("motion-launch"), timeout: 2)
        startScript()
        // Each look while the launch is up: no cue plays; and the row is seen done under it, so a cue was owed then.
        var doneUnder = false
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            let now = seenNow()
            guard now["motion-launch"] != nil else { break }
            let playing = stateCues.filter { now[$0] != nil }
            XCTAssertTrue(playing.isEmpty, "a cue played under the launch: \(playing)")
            if now["session-s-tests"]?.first?.label.contains("done") == true { doneUnder = true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(doneUnder, "the session finished only after the launch: no cue was owed under it")
        waitFor(element("motion-wave"), timeout: 10)
        expect("motion-wave", on: "session-s-tests")
    }

    /// A session finishing while the app is in the background: back in front, its row shows it done, silently.
    func testChangesWhileAwayStaySilent() {
        // Six times slower: a cue would last 8.5 s. The session finishes a second after the script starts, once the app
        // is away.
        launchStates(scale: 6, delay: 1000)
        let row = scrollTo("session-s-tests")
        XCTAssertTrue(row.label.contains("working"), "the session finished before the app went away: \(row.label)")
        XCUIDevice.shared.press(.home)
        startScript()
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        app.activate()
        expectNoStateCues(for: 4)
        XCTAssertTrue(row.label.contains("done"), "the row doesn't show the session done: \(row.label)")
    }

    /// A sheet over the list: the cue of a session that finishes meanwhile stays owed, and plays once the sheet has
    /// gone.
    func testCuesWaitWhileASheetCoversTheList() {
        // Three times slower: the cue lasts 4.3 s. The session finishes a second after the script starts, while
        // Settings is up, and Settings stays up well past the cue's length.
        launchStates(scale: 3, delay: 1000)
        let row = scrollTo("session-s-tests")
        XCTAssertTrue(row.label.contains("working"), "the session finished before the sheet was up: \(row.label)")
        element("open-settings").tap()
        waitFor(element("settings-done"))
        startScript()
        RunLoop.current.run(until: Date().addingTimeInterval(12))
        element("settings-done").tap()
        let wave = element("motion-wave")
        waitFor(wave, timeout: 6)
        expect("motion-wave", on: "session-s-tests")
        waitUntil(timeout: 10, { self.cuesPlaying(on: "session-s-tests") == 0 }, "the cue never ended")
    }

    /// A confirmation over the list (here Rename's alert): the cue of a session that finishes meanwhile stays owed,
    /// and plays once the alert has gone.
    func testCuesWaitWhileAnAlertCoversTheList() {
        // Three times slower: the cue lasts 4.3 s. The session finishes a second after the script starts, once the
        // alert is up, and the alert stays up past the change and the cue's length.
        launchStates(scale: 3, delay: 1000)
        let row = scrollTo("session-s-tests")
        XCTAssertTrue(row.label.contains("working"), "the session finished before the alert was up: \(row.label)")
        // Its own Rename: the row is on screen for sure, the alert covers the list all the same.
        row.swipeLeft()
        waitFor(element("swipe-rename-s-tests"))
        element("swipe-rename-s-tests").tap()
        // An alert's text field drops its identifier: the alert itself says it is up.
        waitFor(app.alerts.firstMatch)
        startScript()
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        app.alerts.buttons["Cancel"].tap()
        let wave = element("motion-wave")
        waitFor(wave, timeout: 6)
        expect("motion-wave", on: "session-s-tests")
        waitUntil(timeout: 10, { self.cuesPlaying(on: "session-s-tests") == 0 }, "the cue never ended")
    }

    /// On a phone, a session that has worked a long while with its terminal open (well past the working dot's eight
    /// pulses) starts to wait: the session bar's dot visibly breathes twice in amber. Its probe follows the dot's own
    /// animation, so the breaths counted are the ones really drawn.
    func testTheBarsDotBreathesAfterALongTurn() {
        // Twice slower: the working dot pulses 25.6 s from the terminal's opening; the session asks 30 s after the
        // script starts, with the terminal open, long after. Each breath takes 3.2 s.
        launchStates(scale: 2, delay: 28000)
        scrollOnScreen("session-s-limits").tap()
        waitFor(element("session-bar"))
        startScript()
        let counted = breaths(of: "motion-dot-breath", within: 45) { _ in
            for take in 1...3 {
                shot("motion-44-bar-dot-after-long-turn-\(take)")
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            }
        }
        XCTAssertNotNil(counted, "the bar's dot never breathed")
        XCTAssertEqual(counted?.highest, 2, "the bar's dot didn't breathe twice")
        expectAbsent("motion-dot-breath", for: 3)
        waitUntil({ self.element("terminal-detail").label.contains("Has a question") }, "the bar doesn't show the wait")
    }

    /// Beside the list, a session starting to wait while its terminal is open: the session bar shows no avatar there
    /// (its title is the navigation bar's), so its state dot breathes twice, as on a phone; no ring breathes in it.
    func testTheSplitSessionBarsDotBreathesTwice() {
        // Four times slower: each of the dot's pulses lasts 6.4 s. The session asks 3 s after the script starts, once
        // its terminal is open beside the list: opened upright (the landscape list is too short to scroll to it
        // surely), then turned on its side.
        launchStates(scale: 4, delay: 1000, extra: ["-ForceSplit", "YES"])
        scrollOnScreen("session-s-limits").tap()
        let bar = element("session-bar")
        waitFor(bar)
        XCUIDevice.shared.orientation = .landscapeLeft
        waitUntil(timeout: 10, { self.element("open-settings").isHittable && bar.exists }, "no split")
        waitUntil(timeout: 15, { self.movingProbes.count == 0 }, "the terminal never settled beside the list")
        startScript()
        let counted = breaths(of: "motion-dot-breath", within: 20) { _ in shot("motion-47-split-bar-dot-breath") }
        XCTAssertNotNil(counted, "the bar's dot never breathed beside the list")
        XCTAssertEqual(counted?.highest, 2, "the bar's dot didn't breathe twice")
        for look in counted?.looks ?? [] {
            guard let column = look["session-bar"]?.first?.frame else { continue }
            for dot in look["motion-dot-breath"] ?? [] {
                XCTAssertTrue(column.contains(CGPoint(x: dot.frame.midX, y: dot.frame.midY)),
                              "a dot breathed at \(dot.frame), outside the bar at \(column)")
            }
            for ring in look["motion-ring-breath"] ?? [] {
                XCTAssertFalse(column.contains(CGPoint(x: ring.frame.midX, y: ring.frame.midY)),
                               "a ring breathed in the bar, at \(ring.frame)")
            }
        }
    }

    /// On a phone, a session starting to wait while its terminal is open: the session bar's state dot breathes
    /// twice, and the bar's cue lasts as long as those two pulses, not the avatar's longer breaths.
    func testTheSessionBarsDotBreathesTwice() {
        // Four times slower: each of the dot's pulses lasts 6.4 s, the cue 12.8 s (the avatar's breaths would keep it
        // 4.8 s longer). The session asks 3 s after the script starts, once its terminal is open.
        launchStates(scale: 4, delay: 1000)
        scrollOnScreen("session-s-limits").tap()
        waitFor(element("session-bar"))
        startScript()
        // The working dot was still pulsing: the waiting breath takes over from it, drawn in amber. A few shots through
        // the first pulse: the bar's dot spreads its ring, the title's stays still.
        let counted = breaths(of: "motion-dot-breath", within: 20) { _ in
            for take in 1...3 {
                shot("motion-43-bar-dot-breath-\(take)")
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            }
        }
        let gone = Date()
        XCTAssertNotNil(counted, "the bar's dot never breathed")
        XCTAssertEqual(counted?.highest, 2, "the bar's dot didn't breathe twice")
        XCTAssertTrue(counted?.looks.contains { $0["motion-dot-breath"]?.first?.value == "2" && $0["motion-breath"] != nil }
                      ?? false, "the bar's cue ended before the dot's second pulse")
        // Gone with the dot's pulses: no read begun well after the dot was seen at rest still finds the cue.
        var lastPlaying: Date?
        while Date() < gone.addingTimeInterval(8) {
            let began = Date()
            guard framesNow()["motion-breath"] != nil else { break }
            lastPlaying = began
        }
        if let lastPlaying {
            let late = lastPlaying.timeIntervalSince(gone)
            XCTAssertLessThan(late, 2.4, "the bar's cue outlasted the dot's two pulses by \(late) s at least")
        }
        expectAbsent("motion-dot-breath", for: 2)
    }

    /// Drags the list so the row's middle comes to the window's middle, and holds it there until the list stops.
    private func centre(_ id: String) {
        let row = element(id)
        let lift = row.frame.midY - app.windows.firstMatch.frame.midY
        guard abs(lift) > 20 else { return }
        let grip = app.collectionViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: -lift)), withVelocity: .slow,
                   thenHoldForDuration: 0.4)
    }

    /// Shots one after another for `seconds`, named `name-01`, `name-02`… Nothing is queried meanwhile (a query waits
    /// for the animations to end), so they come on time.
    private func burst(_ name: String, for seconds: TimeInterval, every gap: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        var take = 1
        while Date() < end {
            shot("\(name)-\(String(format: "%02d", take))")
            take += 1
            RunLoop.current.run(until: Date().addingTimeInterval(gap))
        }
    }

    /// Slow motion, six times: a session finishing with its row in the middle of the screen, its section label
    /// changing, the wave crossing it, its avatar's ring drawing itself and fading. The burst spans the change (2 s
    /// after the script starts) and the cue's 8.5 s.
    func testStateDoneSlowMotionShots() {
        launchStates(scale: 6, delay: 2000)
        scrollTo("session-s-tests")
        centre("session-s-tests")
        shot("motion-37-state-before")
        startScript()
        burst("motion-38-state-done", for: 14, every: 0.3)
        // The other session, just below, breathes far longer at this pace.
        waitUntil(timeout: 12, { !self.element("motion-wave").exists && !self.element("motion-ring-draw").exists },
                  "the cue never ended")
        shot("motion-39-state-done-rest")
    }

    /// Slow motion, six times: a session starting to wait with its row in the middle of the screen, the row moving
    /// from Working to Needs you, then its ring breathing (6.6 s each way). The burst spans the change (3 s after the
    /// script starts) and the first breath.
    func testStateWaitingSlowMotionShots() {
        launchStates(scale: 6, delay: 1000)
        scrollOnScreen("session-s-limits")
        centre("session-s-limits")
        shot("motion-40-state-waiting-before")
        startScript()
        burst("motion-41-state-waiting", for: 20, every: 0.4)
        let breath = element("motion-breath")
        waitUntil(timeout: 30, { !breath.exists }, "the breaths never ended")
        shot("motion-42-state-waiting-rest")
    }
}
