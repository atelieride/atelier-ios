import XCTest

/// The phone dresses like the computer it shows (the fake "Mac"'s `-FakeHostTheme`), or as Settings › Appearance
/// says when customized here. The terminal's look is s-polish's terminal: Claude sessions open as their terminal
/// here, as with an Atelier older than conversations (`-FakeHostOldAtelier`).
@MainActor
final class LookUITests: AtelierUITestCase {
    /// The average of a screenshot's red, green and blue at a point of the screen, 0–255.
    private func brightness(at point: CGPoint) -> Int {
        let shot = XCUIScreen.main.screenshot()
        let cg = shot.image.cgImage!
        let scale = shot.image.scale
        let x = Int(point.x * scale), y = Int(point.y * scale)
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: -x, y: y - cg.height + 1, width: cg.width, height: cg.height))
        return (Int(rgba[0]) + Int(rgba[1]) + Int(rgba[2])) / 3
    }

    /// The darkest point in a rect: where text is drawn.
    private func darkest(in rect: CGRect) -> Int {
        ScreenPixels.levels(in: rect).min() ?? 255
    }

    func testDressesLikeTheComputer() {
        openSessions(extra: ["-FakeHostTheme", "daylight", "-SteadyCaret", "YES", "-FakeHostOldAtelier", "YES"])
        waitUntil({ self.app.backgroundLevel() > 200 }, "the list isn't in Daylight")
        shot("look-01-daylight-sessions")

        element("session-s-polish").tap()
        waitFor(element("terminal"), timeout: 10)
        shot("look-02-daylight-terminal")
        back()

        element("open-settings").tap()
        waitFor(element("look-customize"))
        XCTAssertTrue(element("look-footer").label.contains("Daylight"), "the footer doesn't say what the computer wears")
        shot("look-03-daylight-settings")
    }

    func testAlwaysDarkTerminals() {
        openSessions(extra: ["-FakeHostTheme", "daylight", "-FakeHostTerminalsDark", "YES", "-SteadyCaret", "YES",
                             "-FakeHostOldAtelier", "YES"])
        element("session-s-polish").tap()
        let terminal = element("terminal")
        waitFor(terminal, timeout: 10)
        let frame = terminal.frame
        // The terminal's own background, below its last line and clear of the keys.
        waitUntil({ self.brightness(at: CGPoint(x: frame.midX, y: frame.maxY - 8)) < 60 },
                  "the terminal isn't dark under a light theme")
        shot("look-04-daylight-terminal-dark")
    }

    func testCustomizeOnThisPhone() {
        openSessions(extra: ["-FakeHostTheme", "aurora", "-SteadyCaret", "YES", "-FakeHostOldAtelier", "YES"])
        XCTAssertLessThan(app.backgroundLevel(), 60, "Aurora isn't dark")
        element("open-settings").tap()
        let customize = element("look-customize")
        waitFor(customize)
        XCTAssertFalse(element("look-theme").exists, "the phone's choices show while it follows the computer")
        appearanceAtTheTop(customize)
        flip(customize)
        waitFor(element("look-theme"))
        element("look-theme").tap()
        waitFor(element("theme-paper"))
        shot("look-05-theme-picker")
        element("theme-paper").tap()
        // Minimal · Paper is light: the whole app turns, at once.
        waitUntil({ self.app.backgroundLevel() > 200 }, "the app didn't turn light")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        waitFor(element("look-terminal-colors"))
        // The open sheet turned light with the rest: its labels are dark ink, not the dark scheme's white.
        let label = customize.frame
        waitUntil({ self.darkest(in: CGRect(x: label.minX + 16, y: label.minY + 8, width: label.width * 0.5,
                                            height: label.height - 16)) < 100 },
                  "the sheet's labels didn't turn dark on the light theme")
        // Claude Code's colors were picked for the computer's dark terminals: here they stay dark too.
        XCTAssertTrue(element("look-footer").label.contains("stay dark"), "terminals weren't kept dark")
        shot("look-06-customized-settings")

        // Turned off, the phone follows the computer again; on again, it finds its own choices.
        flip(customize)
        waitUntil({ self.app.backgroundLevel() < 60 }, "the app didn't go back to the computer's Aurora")
        XCTAssertFalse(element("look-theme").exists)
        flip(customize)
        waitUntil({ self.app.backgroundLevel() > 200 }, "the phone's own Paper didn't come back")
        element("settings-done").tap()

        element("session-s-polish").tap()
        let terminal = element("terminal")
        waitFor(terminal, timeout: 10)
        let frame = terminal.frame
        waitUntil({ self.brightness(at: CGPoint(x: frame.midX, y: frame.maxY - 8)) < 60 }, "the terminal isn't dark")
        shot("look-07-customized-terminal")
    }

    /// A screenshot's red, green and blue at a point of the screen, 0–255.
    private func color(at point: CGPoint) -> [Int] {
        let shot = XCUIScreen.main.screenshot()
        let cg = shot.image.cgImage!
        let scale = shot.image.scale
        let x = Int(point.x * scale), y = Int(point.y * scale)
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: -x, y: y - cg.height + 1, width: cg.width, height: cg.height))
        return rgba.prefix(3).map(Int.init)
    }

    func testBrandFillIsTheComputers() {
        // Ember fills with its orange alone, as the computer's window does: no orange-to-rose gradient.
        openSessions(extra: ["-FakeHostTheme", "ember"])
        let plus = element("new-session")
        waitUntil({ plus.isEnabled }, "the + never enabled")
        let center = CGPoint(x: plus.frame.midX, y: plus.frame.midY)
        // Both ends of the diagonal a gradient runs along, clear of the "+" glyph.
        let ends = [CGPoint(x: center.x - 8, y: center.y - 8), CGPoint(x: center.x + 8, y: center.y + 8)]
        // Exactly the computer's orange: a plain color in the bar would come out lighter.
        let isOrange = { (rgb: [Int]) in zip(rgb, [0xDC, 0x62, 0x28]).allSatisfy { abs($0 - $1) <= 14 } }
        // Read again until it is orange or time is up, so a failure says what the two ends were.
        var read: [[Int]] = []
        let deadline = Date().addingTimeInterval(8)
        repeat {
            read = ends.map { color(at: $0) }
            if read.allSatisfy(isOrange) { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        XCTAssertTrue(read.allSatisfy(isOrange), "the + isn't Ember's orange end to end: \(read)")
        shot("look-09-ember-brand")
    }

    func testWidgetsWearTheTheme() {
        app = XCUIApplication()
        app.launchArguments = ["-UseFakeHost", "YES", "-DisableNotifications", "YES", "-WidgetGallery", "YES",
                               "-WidgetGallerySection", "needs-you", "-LaunchAnimation", "NO",
                               "-FakeHostTheme", "daylight"]
        app.launch()
        let widget = element("gallery-needs-you-medium-sample")
        waitFor(widget)
        let frame = widget.frame
        // Inside the widget, clear of its text: Daylight's light background.
        XCTAssertGreaterThan(brightness(at: CGPoint(x: frame.maxX - 10, y: frame.maxY - 10)), 200,
                             "the widget isn't in Daylight")
        shot("look-08-daylight-widgets")
    }
}

/// Settings › Appearance's helpers, for the look's tests and the app icon's.
extension AtelierUITestCase {
    /// Flips a switch row once its sheet has settled (a tap while it still rises lands elsewhere), and waits for the
    /// switch to say so. The row's middle is its label, the switch sits at the trailing end.
    func flip(_ toggle: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        var last = CGRect.null
        waitUntil({
            let frame = toggle.frame
            defer { last = frame }
            return frame == last && toggle.isHittable
        }, "the switch never settled", file: file, line: line)
        let before = toggle.value as? String
        XCTAssertNotNil(before, "the switch has no value", file: file, line: line)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        waitUntil({ toggle.value as? String != before }, "the switch didn't flip", file: file, line: line)
    }

    /// Drags Settings › Appearance up near the sheet's top, past the sections above it: the rows its switch unfolds
    /// stay in view under it. Held at the end, so the list stops there.
    func appearanceAtTheTop(_ customize: XCUIElement) {
        let list = app.collectionViews["settings-list"]
        let from = customize.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
    }
}
