import XCTest

/// The motion's hitches, moment by moment: each test plays one moment five times against the fake host and records its
/// animation signpost (`dev.useatelier.ios`, category `motion`): hitch time ratio, frame rate, hitches. Only a phone's
/// numbers count (scripts/motion-perf.sh `--device`); a simulator's show that the tests run.
///
/// Skipped unless `ATELIER_PERF` is 1 (the script passes `TEST_RUNNER_ATELIER_PERF`), so the usual runs stay fast. The
/// file stands alone, with no shared helpers: the script drops it into an older checkout to measure the same flows
/// there. `ATELIER_PERF_SIGNPOSTS` names the moments that build signs, comma-separated, or `none` (all of them when
/// unset); a moment it doesn't sign is skipped, except entering a session, which every build also measures through the
/// system's navigation transition (the push), so the two compare. The list's scroll at rest, what every row costs
/// once nothing animates, is measured through the system's scroll signposts in every build, and so is the
/// conversation's, over its richest entries.
@MainActor
final class MotionPerformanceTests: XCTestCase {
    private var app: XCUIApplication!

    /// With the fake host's state script, the first change comes this long after the computer's first state: time
    /// for the launch to hand the app over and the measure to start before it.
    private static let scriptDelay = 4.0

    override func setUp() async throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["ATELIER_PERF"] == "1" else {
            throw XCTSkip("Measured only by scripts/motion-perf.sh (ATELIER_PERF=1).")
        }
    }

    /// The split screen's test turns the device to landscape: the tests after it expect it upright.
    override func tearDown() async throws {
        if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
        try await super.tearDown()
    }

    // MARK: The moments

    func testLaunchHitches() throws {
        try requireSignpost("launch")
        measure(metrics: [signpost("launch")], options: fiveRuns) {
            app?.terminate()
            startMeasuring()
            // The overlay plays from the first frame; XCTest hands the app over once it idles, about when it is over.
            launch(animation: true)
            play(1)
            stopMeasuring()
        }
    }

    func testEnterHitches() {
        let metrics: [any XCTMetric] = (signs("enter") ? [signpost("enter")] : [])
            + [XCTOSSignpostMetric.navigationTransitionMetric]
        launch()
        waitFor(element("session-s-polish"))
        measure(metrics: metrics, options: fiveRuns) {
            let row = scrollTo("session-s-polish")
            startMeasuring()
            row.tap()
            play(1.5)
            stopMeasuring()
            back()
            // The row lets go of its box on the list: over before the next run.
            play(1.5)
        }
    }

    func testNewSessionHitches() throws {
        try requireSignpost("newSession")
        measure(metrics: [signpost("newSession")], options: fiveRuns) {
            // A fresh fake host each run: every new session is the first, its row in the same place.
            app?.terminate()
            launch()
            waitFor(element("session-s-polish"))
            openNewSession()
            // In Main, the new row lands on screen under "Polish empty states": the dot has somewhere to fly.
            chooseMain()
            let start = element("new-session-start")
            startMeasuring()
            start.tap()
            // The sheet goes, the dot flies, the ring spreads and the terminal opens.
            play(2.5)
            stopMeasuring()
        }
    }

    func testStateHitches() throws {
        try requireSignpost("state")
        // A first run, unmeasured: the cues play only with the fake host's state script, which a build may lack.
        launchStates()
        guard moving.firstMatch.waitForExistence(timeout: Self.scriptDelay + 6) else {
            throw XCTSkip("No state cue played: this build's fake host has no `-FakeHostScript states` to drive them.")
        }
        measure(metrics: [signpost("state")], options: fiveRuns) {
            app.terminate()
            launchStates()
            let launched = Date()
            startMeasuring()
            // A working session finishes, then 2 s later another starts waiting, whose cue breathes for 4.4 s.
            RunLoop.current.run(until: launched.addingTimeInterval(Self.scriptDelay + 2 + 4.4 + 0.6))
            play(0)
            stopMeasuring()
        }
    }

    func testSheetHitches() throws {
        try requireSignpost("sheet")
        launch()
        waitFor(element("session-s-polish"))
        measure(metrics: [signpost("sheet")], options: fiveRuns) {
            let plus = barsPlus()
            startMeasuring()
            // The arrival is signed (presentation, recede, rows rising) until its last row is in, not the sheet at
            // rest; it is closed after, each run opening it anew. A build whose "+" opens a menu first is measured
            // the same: the menu comes before the signed interval.
            openSheet(from: plus)
            play(0.7, until: "motion-signpost-sheet")
            app.buttons["Cancel"].tap()
            play(0.5)
            waitUntil({ !self.element("new-session-start").exists }, "the sheet never went")
            stopMeasuring()
        }
    }

    func testSplitHitches() throws {
        try requireSignpost("split")
        measure(metrics: [signpost("split")], options: fiveRuns) {
            // A fresh fake host each run: the session closed last time is back.
            app?.terminate()
            let polish = launchSplit()
            startMeasuring()
            // From the placeholder the terminal springs in beside the list.
            polish.tap()
            play(1.2)
            // Closed, it dissolves back to the placeholder.
            polish.swipeLeft()
            let close = element("swipe-close-s-polish")
            waitFor(close)
            close.tap()
            let confirm = element("close-confirm")
            waitFor(confirm)
            confirm.tap()
            play(0.8)
            waitFor(element("split-placeholder"))
            stopMeasuring()
        }
    }

    /// The sessions list scrolled at rest, dragged then gliding, down and back up each run: what every row costs while
    /// nothing animates (the launch over, no moment under way).
    func testListScrollHitches() {
        launch()
        waitFor(element("session-s-polish"))
        let list = app.collectionViews.firstMatch
        measure(metrics: [XCTOSSignpostMetric.scrollDraggingMetric, XCTOSSignpostMetric.scrollDecelerationMetric],
                options: fiveRuns) {
            startMeasuring()
            list.swipeUp(velocity: .fast)
            play(1.5)
            list.swipeDown(velocity: .fast)
            play(1.5)
            stopMeasuring()
        }
    }

    /// s-refactor's conversation scrolled at rest, dragged then gliding, from its start (the overview's table, the
    /// rich reply, the plan, the diff) toward newer entries and back, each run from the start: what the conversation's
    /// rows cost. The app's CPU use is recorded too, the one cost a simulator reports. Skipped in a build whose fake
    /// host has no conversation for s-refactor or no rich reply in it: both sides of a comparison scroll the same
    /// entries, or neither is measured.
    func testConversationScrollHitches() throws {
        launch(oldAtelier: false, extra: ["-FakeHostRichReply", "YES", "-SteadyCaret", "YES"])
        waitFor(element("session-s-polish"))
        scrollTo("session-s-refactor").tap()
        let list = app.collectionViews["conversation-list"]
        // A build older than conversations opens s-refactor's terminal: no list comes, however long it is waited for.
        guard list.waitForExistence(timeout: 20) else {
            throw XCTSkip("No conversation: this build's fake host opens s-refactor as a terminal (older than "
                          + "conversations).")
        }
        // A conversation that comes must load: a slow one fails here rather than skipping for a wrong reason.
        waitFor(element("entry-160"), timeout: 20)
        toTheConversationsStart()
        // Where the flicks go, read before measuring: a query made while measuring (the list, to place a flick on it)
        // has the app answer XCTest's snapshot of every row's accessibility, which would count as the scroll's cost.
        let frame = list.frame
        // The rich reply follows the overview (entry 4) as entry 5; without it, entry 5 is Claude's question. Entry 5
        // can stand past the screen's edge under a tall overview, where it isn't laid out: it is brought on screen
        // first, then the conversation goes back to its start.
        let fifth = bringOnScreen("entry-5", in: frame)
        guard fifth.label.hasPrefix("Claude: Selection sample") else {
            throw XCTSkip("No rich reply: this build's fake host has no -FakeHostRichReply, so entry 5 is "
                          + "\"\(fifth.label.prefix(40))\", and s-refactor's start differs from a build's that has it.")
        }
        toTheConversationsStart()
        measure(metrics: [XCTOSSignpostMetric.scrollDraggingMetric, XCTOSSignpostMetric.scrollDecelerationMetric,
                          XCTCPUMetric(application: app)],
                options: fiveRuns) {
            startMeasuring()
            flick(frame, older: false)
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            flick(frame, older: true)
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            stopMeasuring()
            // Back to the start, unmeasured: the two flicks needn't cancel out.
            tapStatusBar()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        }
    }

    func testSelectorHitches() throws {
        try requireSignpost("selector")
        launch()
        waitFor(element("session-s-polish"))
        openNewSession()
        // Every run moves the highlight to the other half: Terminal, then Claude, and so on.
        var toTerminal = true
        measure(metrics: [signpost("selector")], options: fiveRuns) {
            let kind = element(toTerminal ? "kind-terminal" : "kind-claude")
            toTerminal.toggle()
            startMeasuring()
            kind.tap()
            play(0.8, until: "motion-stretch")
            stopMeasuring()
            XCTAssertTrue(kind.isSelected, "\(kind.identifier) wasn't chosen")
        }
    }

    // MARK: Measuring

    /// Whether the build under test signs `moment` (`ATELIER_PERF_SIGNPOSTS`; every moment when unset).
    private func signs(_ moment: String) -> Bool {
        guard let list = ProcessInfo.processInfo.environment["ATELIER_PERF_SIGNPOSTS"] else { return true }
        return list.split(separator: ",").contains { $0 == moment }
    }

    private func requireSignpost(_ moment: String) throws {
        guard signs(moment) else { throw XCTSkip("No \(moment) signpost in this build.") }
    }

    /// The moment's animation interval: XCTest reads its hitches and frame rate.
    private func signpost(_ moment: String) -> XCTOSSignpostMetric {
        XCTOSSignpostMetric(subsystem: "dev.useatelier.ios", category: "motion", name: moment)
    }

    /// Five measured runs (XCTest discards a first one), each measured from `startMeasuring` to `stopMeasuring`:
    /// launching, setting up and going back stay out.
    private var fiveRuns: XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        return options
    }

    /// The probes of moments under way (`-ExposeMotion`): all but the ones that mark something at rest, `motion-lit`
    /// (a lit row) and `motion-surface-…` (a surface a launch plate landed on, there until the app quits).
    private var moving: XCUIElementQuery {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'motion-' AND identifier != 'motion-lit'"
                + " AND NOT (identifier BEGINSWITH 'motion-surface-')"))
    }

    /// Lets the moment play `seconds` untouched (answering a query mid-animation costs the app frames), then waits
    /// for its probe `id` to go, or every moving probe. A build without probes goes on at once.
    private func play(_ seconds: TimeInterval, until id: String? = nil, file: StaticString = #filePath,
                      line: UInt = #line) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
        let over = { id.map { !self.element($0).exists } ?? (self.moving.count == 0) }
        waitUntil(timeout: 10, over, "the moment never ended", file: file, line: line)
    }

    // MARK: Driving the app

    /// The fake host, paired, silent; the launch animation only when asked; the moments' probes in sight. Claude
    /// sessions open as their terminal (an Atelier older than conversations) unless `oldAtelier` is false: entering a
    /// session is the terminal's moment, measured against main's.
    private func launch(animation: Bool = false, oldAtelier: Bool = true, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-UseFakeHost", "YES", "-FakeHostFast", "YES", "-FakeHostPaired", "YES",
                               "-DisableNotifications", "YES", "-LaunchAnimation", animation ? "YES" : "NO",
                               "-ExposeMotion", "YES"] + (oldAtelier ? ["-FakeHostOldAtelier", "YES"] : []) + extra
        app.launch()
    }

    /// The status bar's tap: the conversation goes to the top of the entries it has.
    private func tapStatusBar() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0)).withOffset(CGVector(dx: 0, dy: 25)).tap()
    }

    /// The conversation at its first entry, every page loaded: each status bar tap goes to the top of the entries
    /// loaded, and the next older page comes in.
    private func toTheConversationsStart() {
        let first = element("entry-1")
        for _ in 0..<12 where !first.exists {
            tapStatusBar()
            RunLoop.current.run(until: Date().addingTimeInterval(2))
        }
        waitFor(first)
        tapStatusBar()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }

    /// The entry `id` near the conversation's start, laid out: the conversation dragged toward newer entries (held,
    /// so it doesn't glide past) until it is. Fails the test if it never comes.
    private func bringOnScreen(_ id: String, in frame: CGRect) -> XCUIElement {
        let entry = element(id)
        let corner = app.coordinate(withNormalizedOffset: .zero)
        let at = { (y: CGFloat) in corner.withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * y)) }
        for _ in 0..<6 where !entry.waitForExistence(timeout: 2) {
            at(0.8).press(forDuration: 0.05, thenDragTo: at(0.45), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        waitFor(entry)
        return entry
    }

    /// A fast flick on the conversation whose list stands at `frame` (in the app's coordinates), from below the
    /// navigation bar it runs under (a swipe can start on the bar, which takes the touch): `older`, toward its start.
    /// Placed from the app's corner, so no query of the list is made.
    private func flick(_ frame: CGRect, older: Bool) {
        let (from, to): (CGFloat, CGFloat) = older ? (0.35, 0.9) : (0.9, 0.35)
        let corner = app.coordinate(withNormalizedOffset: .zero)
        let at = { (y: CGFloat) in corner.withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * y)) }
        at(from).press(forDuration: 0.01, thenDragTo: at(to), withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// The list, with the fake host's state script on.
    private func launchStates() {
        launch(extra: ["-FakeHostScript", "states", "-FakeHostScriptDelay", "\(Int(Self.scriptDelay * 1000))"])
        waitFor(element("session-s-polish"))
    }

    /// The bar's "+", ready for a tap.
    private func barsPlus() -> XCUIElement {
        let plus = element("new-session")
        waitFor(plus)
        waitUntil({ plus.isEnabled }, "+ stayed disabled")
        return plus
    }

    /// The New session sheet from the bar's "+": a tap opens it, or, in a build from before the sheet came filled,
    /// opens a menu whose New Session does.
    private func openSheet(from plus: XCUIElement) {
        plus.tap()
        let start = element("new-session-start"), item = app.buttons["New Session"]
        waitUntil({ start.exists || item.exists }, "neither the sheet nor the menu came up")
        if !start.exists { item.tap() }
    }

    /// New Session from the bar's "+", a half-height sheet, its rows settled.
    private func openNewSession() {
        openSheet(from: barsPlus())
        // The rows rise from about 0.3 s to 0.6 s after the sheet appears; the app behind stays receded meanwhile.
        play(1, until: "motion-cascade")
        waitFor(element("new-session-start"))
    }

    /// Main chosen in the sheet: in its place picker, or among the sheet's own rows in a build from before the picker.
    private func chooseMain() {
        let row = element("new-session-place")
        if row.exists {
            row.tap()
            scrollTo("place-w-main", in: app.scrollViews.firstMatch).tap()
            waitUntil({ row.exists && row.label.contains("Main") }, "Main wasn't chosen")
        } else {
            let main = scrollTo("place-w-main", in: app.scrollViews.firstMatch)
            main.tap()
            waitUntil({ main.isSelected }, "Main wasn't chosen")
        }
    }

    /// The list beside the placeholder (landscape, the split forced), scrolled so "Polish empty states" is just under
    /// the toolbar: the list shows only a few rows there.
    private func launchSplit() -> XCUIElement {
        XCUIDevice.shared.orientation = .landscapeLeft
        launch(extra: ["-ForceSplit", "YES"])
        waitFor(element("split-placeholder"))
        let polish = element("session-s-polish")
        waitFor(polish)
        let list = app.collectionViews.firstMatch
        // From near the list's bottom, so the drag ends inside it; held at the end, so the list stops there.
        let grip = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
        let lift = element("open-settings").frame.maxY + 16 - polish.frame.minY
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: lift)), withVelocity: .slow,
                   thenHoldForDuration: 0.4)
        waitUntil({ polish.isHittable }, "Polish empty states isn't on screen")
        return polish
    }

    /// Back to the list: the navigation bar's button, or the rail's on a folded Duo.
    private func back() {
        let rail = element("rail-back")
        let bar = app.navigationBars.buttons.element(boundBy: 0)
        waitUntil({ rail.exists || bar.exists }, "no way back to the list")
        if rail.exists { rail.tap() } else { bar.tap() }
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func waitFor(_ element: XCUIElement, timeout: TimeInterval = 10, file: StaticString = #filePath,
                         line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(element) didn't appear", file: file, line: line)
    }

    private func waitUntil(timeout: TimeInterval = 8, _ condition: () -> Bool, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(condition(), message, file: file, line: line)
    }

    /// Lists are lazy: swipes until the element is on screen and can be tapped, then waits for the list to stop.
    @discardableResult
    private func scrollTo(_ id: String, in container: XCUIElement? = nil, file: StaticString = #filePath,
                          line: UInt = #line) -> XCUIElement {
        let target = element(id)
        let list = container ?? app.collectionViews.firstMatch
        let window = app.windows.firstMatch.frame
        let inView = {
            guard target.exists else { return false }
            let frame = target.frame
            return !frame.isEmpty && window.contains(CGPoint(x: frame.midX, y: frame.midY)) && target.isHittable
        }
        var swipes = 0
        while !inView(), swipes < 14 {
            list.swipeUp(velocity: .slow)
            swipes += 1
        }
        XCTAssertTrue(inView(), "\(id) never came into view", file: file, line: line)
        var frame = target.frame
        for _ in 0..<20 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            let now = target.frame
            if now == frame { break }
            frame = now
        }
        return target
    }
}
