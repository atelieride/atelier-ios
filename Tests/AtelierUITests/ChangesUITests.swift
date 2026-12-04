import XCTest

/// A session's changes: the Changes sheet (its files, narrowed to a scope) and the file screen (one file's changed
/// lines), against the fake computer's aurora-web (`FakeChanges`): "Refactor the sidebar" changed session.ts,
/// refresh.ts (new) and logo.png (binary); "Snapshot tests for rows" rebuilt bundle.min.js (too large); README.md was
/// edited by hand. The sheet opens at launch through `-OpenChangesAtLaunch <session id>` (Debug only).
@MainActor
final class ChangesUITests: AtelierUITestCase {
    private let logoPNG = "k_assets_logo_png_cccc"
    private let refreshTS = "k_auth_refresh_ts_bbbb"
    private let sessionTS = "k_auth_session_ts_aaaa"
    private let bundleJS = "k_dist_bundle_min_js_d"
    private let readme = "k_readme_md_eeeeeeeeee"

    /// The Changes sheet of s-refactor, open over the sessions list once the fake computer's state has come.
    private func launchChanges(extra: [String] = []) {
        launch(paired: true, extra: ["-OpenChangesAtLaunch", "s-refactor"] + extra)
        waitFor(element("changes-sheet"), timeout: 15)
    }

    /// The file rows the sheet shows.
    private var fileRows: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'changes-file-'"))
    }

    private func row(_ key: String) -> XCUIElement { element("changes-file-\(key)") }

    private var rowLabels: String { fileRows.allElementsBoundByIndex.map(\.label).joined(separator: " | ") }

    /// The scope menu's pick, by its title.
    private func pickScope(_ title: String) {
        element("changes-scope").tap()
        let item = app.buttons[title]
        waitFor(item)
        item.tap()
        waitUntil({ (self.element("changes-scope").value as? String) == title }, "the scope didn't change to \(title)")
    }

    /// Back from the file screen to the list: the back button of that screen's own bar.
    private func backToList(from name: String) {
        app.navigationBars[name].buttons.element(boundBy: 0).tap()
        waitUntil({ !self.element("change-file-position").exists }, "the file screen stayed")
    }

    private func lines(_ kind: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "diff-\(kind)")
    }

    /// A hunk's head, by what it says.
    private func hunkHead(_ words: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'diff-hunk' AND label == %@", words))
            .firstMatch
    }

    /// Whether the open scope menu offers `title`: an item that can be tapped (the list under the sheet may have a
    /// button of that name too, out of reach).
    private func menuOffers(_ title: String) -> Bool {
        app.buttons.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex
            .contains(where: \.isHittable)
    }

    /// Opened on a session, the sheet shows that session's own files, whatever was chosen before: its three, each
    /// read aloud with its folder, lines and who changed it; the branch and the shown files' totals above them.
    func testChangesOpenOnThisSession() {
        launchChanges()
        let scope = element("changes-scope")
        waitFor(scope)
        XCTAssertEqual(scope.value as? String, "This session")
        waitUntil({ self.fileRows.count == 3 }, "This session doesn't list its 3 files: \(rowLabels)")
        XCTAssertEqual(row(sessionTS).label,
                       "session.ts, src/auth, 14 lines added, 6 removed, changed by Refactor the sidebar")
        XCTAssertTrue(row(refreshTS).label.contains("new file"), row(refreshTS).label)
        XCTAssertTrue(row(logoPNG).exists, "the binary file isn't listed")
        XCTAssertFalse(row(readme).exists, "a hand edit shows among the session's files")
        XCTAssertFalse(row(bundleJS).exists, "another session's file shows among this one's")
        let title = element("changes-title")
        XCTAssertTrue(title.label.contains("Refactor the sidebar") && title.label.contains("aurora-web"), title.label)
        XCTAssertTrue(element("changes-branch").label.contains("feat/sidebar-v2"), element("changes-branch").label)
        XCTAssertTrue(app.staticTexts["Not committed"].exists, "the line doesn't say the changes aren't committed")
        XCTAssertEqual(element("changes-totals").label, "52 lines added, 6 removed")
        shot("94a-changes-this-session")
    }

    /// The scope menu offers the session's workspace and the whole project; the whole project lists all five files in
    /// their two repositories. Closed and opened again, the sheet starts on the session once more.
    func testChangesScopeShowsTheWholeProject() {
        launchChanges()
        waitUntil({ self.fileRows.count == 3 }, "This session doesn't list its 3 files: \(rowLabels)")
        element("changes-scope").tap()
        waitFor(app.buttons["Whole project"])
        XCTAssertTrue(menuOffers("Sidebar v2"), "the session's workspace isn't offered")
        XCTAssertTrue(menuOffers("This session"), "the session itself isn't offered")
        shot("94b-changes-scope-menu")
        app.buttons["Whole project"].tap()
        waitUntil({ (self.element("changes-scope").value as? String) == "Whole project" }, "the scope didn't change")
        waitUntil({ self.fileRows.count == 5 }, "the whole project doesn't list its 5 files: \(rowLabels)")
        XCTAssertTrue(row(readme).exists, "the hand edit isn't listed")
        XCTAssertTrue(row(bundleJS).label.contains("changed by Snapshot tests for rows"), row(bundleJS).label)
        XCTAssertTrue(element("changes-repo-r_aurora_sidebar").exists, "the worktree's files have no head")
        XCTAssertTrue(element("changes-repo-r_aurora_main_ck").exists, "the main checkout's files have no head")
        XCTAssertTrue(element("changes-branch").label.contains("2 repositories"), element("changes-branch").label)
        XCTAssertEqual(element("changes-totals").label, "56 lines added, 8 removed")
        shot("94c-changes-whole-project")
        element("changes-done").tap()
        waitUntil({ !self.element("changes-sheet").exists }, "the sheet stayed up")

        // Opened again: the session's own files, not the last choice.
        app.terminate()
        launchChanges()
        waitFor(element("changes-scope"))
        XCTAssertEqual(element("changes-scope").value as? String, "This session")
        waitUntil({ self.fileRows.count == 3 }, "reopened, the sheet doesn't list the session's 3 files: \(rowLabels)")
    }

    /// A file's changed lines: its hunks under "Line <n>", removed rows and added rows with their numbers; previous
    /// and next go through the shown files, "<n> of 3".
    func testFileShowsItsHunksAndNext() {
        launchChanges()
        waitUntil({ self.fileRows.count == 3 }, "This session doesn't list its 3 files: \(rowLabels)")
        row(sessionTS).tap()
        let position = element("change-file-position")
        waitFor(position)
        XCTAssertEqual(position.label, "3 of 3")
        waitUntil({ self.lines("added").count > 0 }, "no added rows")
        XCTAssertGreaterThan(lines("removed").count, 0, "no removed rows")
        XCTAssertGreaterThan(lines("context").count, 0, "no lines around the change")
        XCTAssertTrue(hunkHead("Line 21").exists, "the first hunk has no head")
        let removed = lines("removed").firstMatch.label
        XCTAssertTrue(removed.hasPrefix("Removed, line 24: if (token.expiresAt < Date.now())"), removed)
        XCTAssertTrue(lines("added").firstMatch.label.hasPrefix("Added, line 24:"), lines("added").firstMatch.label)
        // A short line takes one line, its number included: lower than the hunk's head.
        let short = lines("context").matching(NSPredicate(format: "label BEGINSWITH 'Unchanged, line 22:'")).firstMatch
        XCTAssertLessThan(short.frame.height, hunkHead("Line 21").frame.height,
                          "a short line takes more than one line: its number wraps")
        XCTAssertFalse(element("change-file-next").isEnabled, "next goes past the last file")
        XCTAssertTrue(element("change-file-title").label.contains("session.ts"), element("change-file-title").label)
        // The second hunk's lines show under its head, where the screen has room for them: none left undrawn.
        let second = hunkHead("Line 49")
        waitFor(second)
        if second.frame.maxY + 44 < app.windows.firstMatch.frame.maxY {
            let under = lines("context").matching(NSPredicate(format: "label BEGINSWITH 'Unchanged, line 49:'"))
            waitUntil(timeout: 3, { under.firstMatch.exists }, "the second hunk's head shows without its lines")
        }
        shot("94d-changes-file")

        element("change-file-previous").tap()
        waitUntil({ position.label == "2 of 3" }, "previous didn't go to the second file: \(position.label)")
        waitUntil({ self.element("change-file-title").label.contains("refresh.ts") }, "the title kept the last file")
        element("change-file-previous").tap()
        waitUntil({ position.label == "1 of 3" }, "previous didn't go to the first file: \(position.label)")
        XCTAssertFalse(element("change-file-previous").isEnabled, "previous goes before the first file")
        element("change-file-next").tap()
        waitUntil({ position.label == "2 of 3" }, "next didn't go to the second file: \(position.label)")
        waitUntil({ self.lines("added").count > 0 }, "the new file shows no added rows")
        XCTAssertEqual(lines("removed").count, 0, "a new file shows removed rows")
        XCTAssertTrue(hunkHead("Line 1").exists, "the new file's hunk has no head")
        shot("94e-changes-file-next")
    }

    /// An image says it is a binary file; a minified bundle of one huge line says it is too large to show, at once.
    func testBinaryAndLargeFiles() {
        launchChanges()
        waitUntil({ self.fileRows.count == 3 }, "This session doesn't list its 3 files: \(rowLabels)")
        row(logoPNG).tap()
        waitFor(element("change-file-binary"))
        XCTAssertTrue(app.staticTexts["Binary file"].exists, "the binary file isn't said to be one")
        XCTAssertEqual(lines("added").count + lines("removed").count, 0, "a binary file shows lines")
        shot("94f-changes-binary")
        backToList(from: "logo.png")

        pickScope("Whole project")
        waitFor(row(bundleJS))
        row(bundleJS).tap()
        waitFor(element("change-file-large"), timeout: 5)
        XCTAssertTrue(app.staticTexts["Too large to show here"].exists, "the large file isn't said to be too large")
        shot("94g-changes-large")
    }

    /// An Atelier older than the changes view: the sheet says to update it, and lists nothing.
    func testOlderAtelierSaysUpdate() {
        launchChanges(extra: ["-FakeHostChangesOlderAtelier", "YES"])
        waitFor(element("changes-update"))
        XCTAssertTrue(app.staticTexts["Update Atelier on the computer to see changes here."].exists,
                      "the sheet doesn't say to update Atelier")
        XCTAssertEqual(fileRows.count, 0, "files listed by an Atelier without changes")
        XCTAssertFalse(element("changes-empty").exists, "an older Atelier reads as no changes")
        shot("94h-changes-older-atelier")
    }

    /// The project's window closed on the computer: the sheet says to open it and offers Open Window, never an empty
    /// list that would read as "no changes".
    func testClosedWindowOffersOpenWindow() {
        launchChanges(extra: ["-FakeHostChangesClosed", "YES"])
        waitFor(element("changes-closed"))
        XCTAssertTrue(app.staticTexts["Open this project's window on the computer to see its changes."].exists,
                      "the sheet doesn't say to open the window")
        let open = element("changes-open-window")
        waitFor(open)
        XCTAssertTrue(open.isEnabled)
        XCTAssertFalse(element("changes-empty").exists, "a closed window reads as no changes")
        XCTAssertEqual(fileRows.count, 0)
        shot("94i-changes-closed-window")
        // The fake computer opens the window but keeps refusing the changes: the sheet reads again and still says so.
        open.tap()
        waitUntil({ self.element("changes-open-window").isEnabled }, "Open Window stayed busy")
        XCTAssertTrue(element("changes-closed").exists, "the closed window's state went")
        XCTAssertFalse(element("changes-open-window-failed").exists, "opening the window failed")
    }

    /// The largest text: rows keep their names and numbers on screen, and a file's lines wrap within it.
    func testChangesAtTheLargestText() {
        launchChanges(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        waitFor(row(sessionTS), timeout: 10)
        let screen = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(row(sessionTS).frame.maxX, screen.maxX, "a row runs off the screen")
        shot("94j-changes-large-text")
        row(sessionTS).tap()
        waitUntil({ self.lines("added").count > 0 }, "no added rows")
        let line = lines("added").firstMatch
        XCTAssertLessThanOrEqual(line.frame.maxX, screen.maxX, "a line runs off the screen")
        shot("94k-changes-file-large-text")
    }
}
