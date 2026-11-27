import XCTest

/// The real app, a real relay and a real Atelier on the Mac. Pairs with the code Atelier shows (or its QR link) and
/// turns notifications on as a person does after the first pairing, so the app registers for pushes with the Mac.
/// Then, on the project Atelier prepared (a workspace with an activity, a Claude session waiting for a permission and
/// a plain terminal): sees the sidebar's arrangement, allows the permission from the row, renames the session, follows
/// it as a conversation (a reply its transcript holds already), sends it a prompt and sees Claude's reply, answers the
/// permission Claude asks next from its card, opens the session's terminal fitted from the conversation's ··· menu
/// (never Fit to iPhone: the computer keeps its size), starts a terminal in the activity, types in the plain terminal,
/// then closes the activity from its head's swipe, its rows moved to the workspace. Skipped unless
/// `ATELIER_LIVE_HANDOFF` names the JSON file Atelier's side keeps up to date: `{code, link, project, terminal, claude,
/// workspace, activity, rename, said, prompt, reply, host, text}`, every field required: a hand-off without one comes
/// from an older Atelier side, and the test fails at once saying which. scripts/live-e2e.sh starts everything and
/// passes it (as `TEST_RUNNER_ATELIER_LIVE_HANDOFF`); `ATELIER_LIVE_PAIR=link` pairs by the QR link.
///
/// The two sides take turns through empty files next to the hand-off: this side writes `phone-<step>` once it has done
/// a step (`phone-created` holds the new terminal's id) and waits for Atelier's `mac-<step>`, which says Atelier saw
/// its effect (`mac-failed`: Atelier's side failed). The steps, in order: `confirming` (Atelier waits for it to choose
/// Allow), `sidebar`, `allowed`, `renamed`, `conversation`, `said` (Atelier then makes Claude ask for the permission),
/// `chose`, `terminal`, `created`, Atelier's `typed` alone, `closedPlace`.
@MainActor
final class AtelierLiveTests: XCTestCase {
    private struct Handoff: Decodable {
        let code: String
        let link: String
        let project: String
        /// The plain terminal.
        let terminal: String
        /// The Claude session waiting for a permission.
        let claude: String
        let workspace: String
        let activity: String
        /// The session's new name.
        let rename: String
        /// A reply already in the Claude session's transcript, its conversation's first sight.
        let said: String
        /// What the phone sends from that conversation's composer, and the reply Claude then gives.
        let prompt: String
        let reply: String
        let host: String
        let text: String
    }

    /// Live mode without a hand-off is a failure, never a skip.
    private struct NoHandoff: Error, CustomStringConvertible {
        let description: String
    }

    private var app: XCUIApplication!
    /// The folder both sides share.
    private var live: URL!

    func testPairsMirrorsTheSidebarActsOnRowsAndTypes() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["ATELIER_LIVE_HANDOFF"], !path.isEmpty else {
            throw XCTSkip("Live only: ATELIER_LIVE_HANDOFF names Atelier's hand-off file (scripts/live-e2e.sh).")
        }
        continueAfterFailure = false
        live = URL(fileURLWithPath: path).deletingLastPathComponent()
        _ = try handoff(at: path, timeout: 600)

        app = XCUIApplication()
        // The real app (Keychain, relay, no fake host, notifications as shipped); no Face ID prompt in the way.
        // Atelier's terminals blink by default: a blinking caret never lets XCTest find the app idle.
        app.launchArguments = ["-DisableAppLock", "YES", "-LaunchAnimation", "NO", "-SteadyCaret", "YES"]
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
        mark("phone-confirming")

        // Allowed: the explanation, then the system's question, answered Allow (in the simulator's language its
        // second button). The app then registers for pushes with the Mac.
        let turnOn = element("notifications-allow")
        waitFor(turnOn, timeout: 180)
        shot("phone-3-notifications")
        turnOn.tap()
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        waitFor(question, timeout: 20)
        question.buttons.element(boundBy: 1).tap()
        waitUntil(timeout: 20, { !turnOn.exists }, "the explanation stayed")

        // The sessions of that computer, arranged as its sidebar: the workspace, its activity, the session waiting
        // for a permission under Needs you with Deny and Allow, the plain terminal, the account's limits.
        let computer = element("computer-name")
        waitFor(computer, timeout: 60)
        XCTAssertEqual(computer.label, current.host)
        waitUntil(timeout: 30, { self.element("connection-status").label.contains("Online") }, "not online")
        XCTAssertTrue(app.staticTexts[current.project].exists, "the project \(current.project) isn't listed")
        let workspace = matching("identifier BEGINSWITH 'workspace-' AND label CONTAINS %@", current.workspace)
        waitFor(workspace, timeout: 30)
        let activity = matching("identifier BEGINSWITH 'activity-' AND label CONTAINS %@", current.activity)
        waitFor(activity, timeout: 30)
        let claudeRow = element("session-\(current.claude)")
        waitFor(claudeRow, timeout: 30)
        XCTAssertTrue(matching("label BEGINSWITH[c] %@", "Needs you").exists, "no Needs you section")
        XCTAssertTrue(claudeRow.label.contains("Needs permission: Bash npm test"), claudeRow.label)
        // As on the desktop, the row leaves the model and its context to the session's own screen.
        XCTAssertFalse(claudeRow.label.contains("Opus 5.5"), claudeRow.label)
        let allow = element("allow-\(current.claude)")
        XCTAssertTrue(allow.exists, "no Allow on the waiting row")
        XCTAssertTrue(element("deny-\(current.claude)").exists, "no Deny on the waiting row")
        XCTAssertTrue(scrollTo("session-\(current.terminal)").label.hasPrefix("Terminal "))
        scrollToTop()
        waitUntil(timeout: 30, { self.element("usage-summary").exists && self.element("usage-summary").label.contains("42 percent") },
                  "no usage: \(element("usage-summary").exists ? element("usage-summary").label : "none")")
        // Atelier wears Daylight there: the phone dresses like it.
        waitUntil(timeout: 30, { self.app.backgroundLevel() > 200 }, "the phone isn't in the computer's Daylight")
        shot("phone-4-sidebar")
        mark("phone-sidebar")
        waitForMac("sidebar")

        // Allow, from the row: the Mac's dialog chooses its own "Yes" and the session goes on.
        scrollTo("allow-\(current.claude)").tap()
        let toast = element("toast")
        waitFor(toast, timeout: 20)
        XCTAssertTrue(toast.label.contains("Allowed"), toast.label)
        shot("phone-5-allowed")
        waitUntil(timeout: 30, { !allow.exists && !claudeRow.label.contains("Needs permission") },
                  "the row didn't move on: \(claudeRow.label)")
        mark("phone-allowed")
        waitForMac("allowed")

        // Renamed from the row's swipe actions.
        scrollTo("session-\(current.claude)").swipeLeft()
        let rename = element("swipe-rename-\(current.claude)")
        waitFor(rename)
        rename.tap()
        let field = app.alerts.textFields.firstMatch
        waitFor(field)
        field.tap()
        field.clearAndType(current.rename)
        // The alert lists its buttons more than once; the one on screen is the hittable one. A tap while the keyboard
        // still moves the alert can miss: tapped again until the alert goes.
        for _ in 0..<3 where app.alerts.firstMatch.exists {
            app.alerts.buttons.matching(NSPredicate(format: "label == 'Rename'")).allElementsBoundByIndex
                .first(where: \.isHittable)?.tap()
            _ = app.alerts.firstMatch.waitForNonExistence(timeout: 2)
        }
        XCTAssertFalse(app.alerts.firstMatch.exists, "the rename alert stayed")
        waitUntil(timeout: 30, { claudeRow.label.hasPrefix(current.rename) }, "not renamed: \(claudeRow.label)")
        shot("phone-6-renamed")
        mark("phone-renamed")
        waitForMac("renamed")

        // The Claude session opens as its conversation, with the reply its transcript already holds. Atelier sees the
        // phone's badge on the row, and the session keeps the size it has in front there.
        scrollTo("session-\(current.claude)").tap()
        let conversation = element("conversation-list")
        waitFor(conversation, timeout: 30)
        waitFor(matching("identifier BEGINSWITH 'entry-' AND label CONTAINS %@", current.said), timeout: 30)
        shot("phone-12-conversation")
        mark("phone-conversation")
        waitForMac("conversation")

        // A prompt from the composer: its own entry, then Claude's reply. The reply quotes the prompt, so the prompt's
        // entry is the one that starts "You: ".
        let composer = element("composer-field")
        waitFor(composer, timeout: 30)
        composer.tap()
        composer.typeText(current.prompt)
        element("composer-send").tap()
        waitFor(app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'entry-' AND label BEGINSWITH 'You: ' AND label CONTAINS %@", current.prompt
        )).firstMatch, timeout: 30)
        waitFor(matching("identifier BEGINSWITH 'entry-' AND label CONTAINS %@", current.reply), timeout: 30)
        shot("phone-13-said")
        mark("phone-said")
        waitForMac("said")

        // Claude asks for a permission: its card takes the composer's place with Claude Code's own options, and Yes
        // answers it on the computer.
        let card = element("dialog-card")
        waitUntil(timeout: 30, { card.exists && card.value as? String == "permission" },
                  "no permission card: \(card.exists ? "\(card.label), \(card.value ?? "")" : "none")")
        for (n, label) in [(1, "Yes"), (2, "Yes, and don't ask again for npm run build commands"), (3, "No")] {
            let option = element("dialog-option-\(n)")
            waitFor(option)
            XCTAssertTrue(option.label.contains(label), "option \(n) is \(option.label)")
        }
        shot("phone-14-permission")
        element("dialog-option-1").tap()
        waitUntil(timeout: 30, { !card.exists }, "the card stayed after Yes")
        mark("phone-chose")
        waitForMac("chose")

        // The session's terminal from the ··· menu, fitted: Fit to iPhone shows, never tapped (it would take the
        // computer's size), and nothing is typed there.
        element("conversation-more").tap()
        let openTerminal = app.buttons["Open Terminal"]
        waitFor(openTerminal)
        openTerminal.tap()
        let fit = element("fit-to-device")
        waitFor(fit, timeout: 30)
        shot("phone-15-terminal-fitted")
        mark("phone-terminal")
        waitForMac("terminal")
        // Back to the conversation from the terminal's ···, then to the list.
        element("terminal-more").tap()
        let backToConversation = app.buttons["Back to Conversation"]
        waitFor(backToConversation)
        backToConversation.tap()
        waitUntil(timeout: 10, { !fit.exists && conversation.exists }, "the terminal didn't go back to the conversation")
        backToList()

        // A terminal started from the activity's "+": the sheet has that activity chosen.
        scrollToTop()
        let activityID = String(activity.identifier.dropFirst("activity-".count))
        if activity.value as? String == "folded" {
            activity.tap()
            waitUntil(timeout: 10, { activity.value as? String == "open" }, "\(current.activity) didn't open")
        }
        let before = rowIDs()
        // The head's "+" is a menu (a pop-up button to XCUITest): found by its identifier, whatever its type.
        element("plus-\(activityID)").tap()
        waitFor(app.buttons["New Terminal"])
        app.buttons["New Terminal"].tap()
        waitFor(element("new-session-start"))
        let place = element("place-\(activityID)")
        waitFor(place)
        XCTAssertTrue(place.isSelected, "\(current.activity) isn't the chosen place")
        XCTAssertTrue(element("kind-terminal").isSelected, "the menu didn't choose a terminal")
        shot("phone-7-new-terminal")
        element("new-session-start").tap()
        let opened = element("terminal")
        waitFor(opened, timeout: 30)
        waitUntil(timeout: 60, { !((opened.value as? String) ?? "").isEmpty }, "the new terminal stayed empty")
        backToList()
        waitFor(activity, timeout: 10)
        var created: [String] = []
        waitUntil(timeout: 30, {
            created = self.rowIDs().filter { !before.contains($0) }.sorted()
            return created.count == 1
        }, "not one new row: \(created)")
        let createdRow = element("session-\(created[0])")
        XCTAssertGreaterThan(createdRow.frame.minY, activity.frame.maxY, "the new row isn't under \(current.activity)")
        shot("phone-8-in-activity")
        mark("phone-created", created[0])
        waitForMac("created")

        // The plain terminal: its prompt, then what the phone types and the shell's answer.
        scrollTo("session-\(current.terminal)").tap()
        let terminal = element("terminal")
        waitFor(terminal, timeout: 30)
        waitUntil(timeout: 60, { !((terminal.value as? String) ?? "").isEmpty }, "the terminal stayed empty")
        terminal.tap()
        // The keys above the keyboard, or in the action rail on a folded iPhone Duo.
        waitUntil(timeout: 20, { self.element("key-esc").exists || self.element("rail-esc").exists }, "no terminal keys")
        terminal.typeText("echo \(current.text)\n")
        waitUntil(timeout: 60, { ((terminal.value as? String) ?? "").contains("\n\(current.text)") },
                  "no output on screen: \((terminal.value as? String) ?? "")")
        shot("phone-9-terminal")

        // Stay in the terminal until Atelier's side has seen the output and the phone's marks: leaving earlier would
        // take the marks away before its screenshot.
        waitForMac("typed")

        // The activity closed from its head's swipe, its rows moved: the terminal started there is in the workspace now.
        backToList()
        let head = scrollTo("activity-\(activityID)")
        let close = element("swipe-close-place-\(activityID)")
        for _ in 0..<3 where !close.exists {
            head.swipeLeft()
            _ = close.waitForExistence(timeout: 2)
        }
        waitFor(close)
        close.tap()
        let move = element("close-place-move")
        waitFor(move)
        XCTAssertTrue(move.label.contains(current.workspace), move.label)
        shot("phone-10-close-activity")
        move.tap()
        waitUntil(timeout: 30, { !self.element("activity-\(activityID)").exists }, "\(current.activity) stayed")
        XCTAssertTrue(scrollTo("session-\(created[0])").exists)
        shot("phone-11-activity-closed")
        mark("phone-closedPlace")
        waitForMac("closedPlace")
    }

    // MARK: Helpers

    /// The hand-off file, once Atelier's side has written it.
    private func handoff(at path: String, timeout: TimeInterval) throws -> Handoff {
        let deadline = Date().addingTimeInterval(timeout)
        var lastError: Error?
        repeat {
            do {
                return try JSONDecoder().decode(Handoff.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            } catch DecodingError.keyNotFound(let key, _) {
                // JSONDecoder reads the whole file before any field (a file cut short is `dataCorrupted`, read again):
                // a whole hand-off without a field comes from an older Atelier side, and waiting won't bring it.
                throw NoHandoff(description: "Atelier's side is older: the hand-off has no `\(key.stringValue)`.")
            } catch {
                lastError = error
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        } while Date() < deadline
        throw NoHandoff(description: "No hand-off at \(path) after \(Int(timeout)) s: \(String(describing: lastError))")
    }

    /// A step done on this side, for Atelier's.
    private func mark(_ name: String, _ content: String = "") {
        FileManager.default.createFile(atPath: live.appendingPathComponent(name).path, contents: Data(content.utf8))
    }

    /// Atelier's side saw the step's effect (or failed: then this side stops too).
    private func waitForMac(_ step: String, timeout: TimeInterval = 180, file: StaticString = #filePath,
                            line: UInt = #line) {
        let saw = live.appendingPathComponent("mac-\(step)").path
        let failed = live.appendingPathComponent("mac-failed").path
        waitUntil(timeout: timeout, {
            FileManager.default.fileExists(atPath: saw) || FileManager.default.fileExists(atPath: failed)
        }, "Atelier's side never saw \(step)", file: file, line: line)
        if FileManager.default.fileExists(atPath: failed) {
            let why = (try? String(contentsOfFile: failed, encoding: .utf8)) ?? ""
            XCTFail("Atelier's side failed after \(step): \(why)", file: file, line: line)
        }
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

    private func matching(_ format: String, _ argument: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: format, argument)).firstMatch
    }

    /// The ids of the session and terminal rows the list shows now.
    private func rowIDs() -> Set<String> {
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'session-'"))
        return Set(rows.allElementsBoundByIndex.map { String($0.identifier.dropFirst("session-".count)) })
    }

    /// One screen back from a terminal: the action rail's button on a folded Duo, the navigation bar's elsewhere.
    private func back() {
        let rail = element("rail-back")
        let bar = app.navigationBars.buttons.element(boundBy: 0)
        // The terminal can be on screen a moment before its rail is laid out.
        waitUntil(timeout: 10, { rail.exists || bar.exists }, "no way back")
        if rail.exists { rail.tap() } else { bar.tap() }
    }

    /// Back from a terminal, or a conversation, to the list: the action rail's button on a folded Duo, the navigation
    /// bar's elsewhere; nothing where the list stays beside it.
    private func backToList() {
        if element("rail-back").exists {
            element("rail-back").tap()
        } else if !element("computer-name").isHittable {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        waitFor(element("computer-name"), timeout: 10)
    }

    /// The list is lazy: scrolls until the row is on screen.
    @discardableResult
    private func scrollTo(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(id)
        let list = app.collectionViews.firstMatch
        var swipes = 0
        while !(target.exists && target.isHittable), swipes < 10 {
            list.swipeUp(velocity: .slow)
            swipes += 1
        }
        XCTAssertTrue(target.exists && target.isHittable, "\(id) never came into view", file: file, line: line)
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

    private func scrollToTop() {
        let list = app.collectionViews.firstMatch
        for _ in 0..<4 { list.swipeDown(velocity: .fast) }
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
