import XCTest

/// The real app, a real relay and a real Atelier on the Mac: pairs with the code Atelier shows (or its QR link), opens
/// the terminal Atelier opened, types in it and sees the output. Skipped unless `ATELIER_LIVE_HANDOFF` names the JSON
/// file Atelier's side keeps up to date: `{code, link, project, terminal, host, text}`. scripts/live-e2e.sh starts
/// everything and passes it (as `TEST_RUNNER_ATELIER_LIVE_HANDOFF`); `ATELIER_LIVE_PAIR=link` pairs by the QR link.
@MainActor
final class AtelierLiveTests: XCTestCase {
    private struct Handoff: Decodable {
        let code: String
        let link: String
        let project: String
        let terminal: String
        let host: String
        let text: String
    }

    /// Live mode without a hand-off is a failure, never a skip.
    private struct NoHandoff: Error, CustomStringConvertible {
        let description: String
    }

    private var app: XCUIApplication!

    func testPairsOpensTheTerminalAndTypes() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["ATELIER_LIVE_HANDOFF"], !path.isEmpty else {
            throw XCTSkip("Live only: ATELIER_LIVE_HANDOFF names Atelier's hand-off file (scripts/live-e2e.sh).")
        }
        continueAfterFailure = false
        _ = try handoff(at: path, timeout: 600)

        app = XCUIApplication()
        // The real app (Keychain, relay, no fake host); no Face ID prompt in the way.
        app.launchArguments = ["-DisableAppLock", "YES", "-DisableNotifications", "YES"]
        app.launch()
        waitFor(element("welcome-enter-code"), timeout: 60)

        // Read again right before using it: the code renews every five minutes.
        let current = try handoff(at: path, timeout: 10)
        if environment["ATELIER_LIVE_PAIR"] == "link" {
            app.open(try XCTUnwrap(URL(string: current.link)))
        } else {
            element("welcome-enter-code").tap()
            let field = app.textFields["code-field"]
            waitFor(field)
            field.typeText(current.code)
            let pair = element("code-pair")
            XCTAssertTrue(pair.isEnabled, "Pair stayed disabled for \(current.code)")
            shot("phone-1-code")
            pair.tap()
        }
        // Atelier's side waits for this before choosing Allow, so both sides show the question.
        waitFor(app.staticTexts["Confirm on your computer"], timeout: 60)
        shot("phone-2-confirm")
        FileManager.default.createFile(
            atPath: URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("phone-confirming").path,
            contents: Data())

        // Allow; then the sessions of that computer.
        let computer = element("computer-name")
        waitFor(computer, timeout: 180)
        XCTAssertEqual(computer.label, current.host)
        let session = element("session-\(current.terminal)")
        waitFor(session, timeout: 60)
        XCTAssertTrue(app.staticTexts[current.project].exists, "the project \(current.project) isn't listed")
        waitUntil(timeout: 30, { self.element("connection-status").label.contains("Online") }, "not online")
        shot("phone-3-sessions")

        // The terminal: its prompt, then what the phone types and the shell's answer.
        session.tap()
        let terminal = element("terminal")
        waitFor(terminal, timeout: 30)
        waitUntil(timeout: 60, { !((terminal.value as? String) ?? "").isEmpty }, "the terminal stayed empty")
        terminal.tap()
        waitFor(element("key-esc"), timeout: 20)
        terminal.typeText("echo \(current.text)\n")
        waitUntil(timeout: 60, { ((terminal.value as? String) ?? "").contains("\n\(current.text)") },
                  "no output on screen: \((terminal.value as? String) ?? "")")
        shot("phone-4-terminal")

        // Stay in the terminal until Atelier's side has seen the output and the phone's marks: leaving earlier would
        // take the marks away before its screenshot.
        let macTyped = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("mac-typed").path
        waitUntil(timeout: 120, { FileManager.default.fileExists(atPath: macTyped) },
                  "Atelier's side never saw the output and the marks")
    }

    // MARK: Helpers

    /// The hand-off file, once Atelier's side has written it.
    private func handoff(at path: String, timeout: TimeInterval) throws -> Handoff {
        let deadline = Date().addingTimeInterval(timeout)
        var lastError: Error?
        repeat {
            do {
                return try JSONDecoder().decode(Handoff.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            } catch {
                lastError = error
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        } while Date() < deadline
        throw NoHandoff(description: "No hand-off at \(path) after \(Int(timeout)) s: \(String(describing: lastError))")
    }

    /// Keeps a screenshot in the result bundle (the live script exports them).
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func waitFor(_ element: XCUIElement, timeout: TimeInterval = 10, file: StaticString = #filePath,
                         line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(element) didn't appear", file: file, line: line)
    }

    private func waitUntil(timeout: TimeInterval, _ condition: @escaping () -> Bool, _ message: @autoclosure () -> String,
                           file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(condition(), message(), file: file, line: line)
    }
}
