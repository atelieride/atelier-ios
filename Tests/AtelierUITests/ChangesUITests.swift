import notify
import XCTest

/// A session's changes: the Changes sheet (its files, narrowed to a scope) and the file screen (one file's changed
/// lines), against the fake computer's aurora-web (`FakeChanges`): "Refactor the sidebar" changed session.ts,
/// refresh.ts (new) and logo.png (binary); "Snapshot tests for rows" rebuilt bundle.min.js (too large); README.md and
/// the worktree's TODO.md were edited by hand. The sheet opens at launch through `-OpenChangesAtLaunch <session id>`
/// (Debug only).
@MainActor
final class ChangesUITests: AtelierUITestCase {
    private let logoPNG = "k_assets_logo_png_cccc"
    private let refreshTS = "k_auth_refresh_ts_bbbb"
    private let sessionTS = "k_auth_session_ts_aaaa"
    private let bundleJS = "k_dist_bundle_min_js_d"
    private let guideMD = "k_docs_guide_md_ffffff"
    private let readme = "k_readme_md_eeeeeeeeee"
    private let todoMD = "k_sidebar_todo_md_gggg"

    /// A Darwin notification name for `-FakeHostAwaySignal`, this test's own.
    private let awaySignal = "dev.useatelier.ios.uitests.away.\(UUID().uuidString)"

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

    /// The line numbers the rows on screen read, top to bottom: removed rows have none.
    private func shownNumbers() -> [Int] {
        let rows = ["context", "added", "removed"].flatMap { lines($0).allElementsBoundByIndex }
            .map { (top: $0.frame.minY, label: $0.label) }
            .sorted { $0.top < $1.top }
        return rows.compactMap { row in
            guard let range = row.label.range(of: ", line ") else { return nil }
            return Int(row.label[range.upperBound...].prefix { $0.isNumber })
        }
    }

    /// What the fake host received so far, by message type (`-FakeHostProbe YES`), read field by field.
    private func probe() -> [String: Int] {
        let probe = element("fake-host-probe")
        guard probe.exists else { return [:] }
        var counts: [String: Int] = [:]
        for field in probe.label.components(separatedBy: " · ") {
            let parts = field.split(separator: " ")
            if parts.count == 2, let count = Int(parts[1]) { counts[String(parts[0])] = count }
        }
        return counts
    }

    /// A swipe up through what the sheet shows, from the window's middle (below the bar). A `.fast` swipe scrolls
    /// about 40 lines and waits about 3 s for the scroll to stop; a faster one would go further in the same time, but
    /// past some speed a swipe scrolls nothing at all (12000 did not, nor a drag of a few hundredths of a second).
    private func flickUp(_ velocity: XCUIGestureVelocity) {
        app.windows.firstMatch.swipeUp(velocity: velocity)
    }

    /// Whether an element is on screen, inside the window.
    private func onScreen(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        return !frame.isEmpty && app.windows.firstMatch.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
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

    /// The scope menu offers the session's workspace and the whole project; the whole project lists all seven files in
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
        waitUntil({ self.fileRows.count == 7 }, "the whole project doesn't list its 7 files: \(rowLabels)")
        XCTAssertTrue(row(readme).exists, "the hand edit isn't listed")
        XCTAssertTrue(row(todoMD).exists, "the worktree's hand edit isn't listed")
        XCTAssertTrue(row(bundleJS).label.contains("changed by Snapshot tests for rows"), row(bundleJS).label)
        XCTAssertTrue(element("changes-repo-r_aurora_sidebar").exists, "the worktree's files have no head")
        XCTAssertTrue(element("changes-repo-r_aurora_main_ck").exists, "the main checkout's files have no head")
        XCTAssertTrue(element("changes-branch").label.contains("2 repositories"), element("changes-branch").label)
        XCTAssertTrue(row(guideMD).label.contains("changed by Docs pass"), row(guideMD).label)
        XCTAssertEqual(element("changes-totals").label, "65 lines added, 8 removed")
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
        // A removed row has no number: the column reads the new file's lines, upward.
        let removed = lines("removed").firstMatch.label
        XCTAssertEqual(removed, "Removed: if (token.expiresAt < Date.now()) {")
        XCTAssertTrue(lines("added").firstMatch.label.hasPrefix("Added, line 24:"), lines("added").firstMatch.label)
        let numbers = shownNumbers()
        XCTAssertEqual(numbers, Array(Set(numbers)).sorted(), "the numbers don't read upward: \(numbers)")
        XCTAssertTrue(numbers.starts(with: [21, 22, 23, 24, 25]), "\(numbers)")
        // A short line takes one line, its number included: lower than the hunk's head.
        let short = lines("context").matching(NSPredicate(format: "label BEGINSWITH 'Unchanged, line 22:'")).firstMatch
        XCTAssertLessThan(short.frame.height, hunkHead("Line 21").frame.height,
                          "a short line takes more than one line: its number wraps")
        XCTAssertFalse(element("change-file-next").isEnabled, "next goes past the last file")
        XCTAssertTrue(element("change-file-title").label.contains("session.ts"), element("change-file-title").label)
        for id in ["change-file-previous", "change-file-next"] {
            let frame = element(id).frame
            XCTAssertTrue(frame.width.rounded() >= 44 && frame.height.rounded() >= 44,
                          "\(id) is smaller than a finger: \(frame)")
        }
        // The second hunk's lines show under its head, where the screen has room for them: none left undrawn.
        let second = hunkHead("Line 49")
        waitFor(second)
        if second.frame.maxY + 44 < app.windows.firstMatch.frame.maxY {
            let under = lines("context").matching(NSPredicate(format: "label BEGINSWITH 'Unchanged, line 49:'"))
            waitUntil(timeout: 3, { under.firstMatch.exists }, "the second hunk's head shows without its lines")
            // 49, 50, then the removed line without a number, then 51.
            let tail = shownNumbers().filter { $0 >= 49 }
            XCTAssertTrue(tail.starts(with: [49, 50, 51]) || tail.count < 3, "the second hunk reads \(tail)")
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

    /// With two repositories, previous and next follow the list as it shows them, section by section: after the
    /// worktree's last file (a hand edit, which the computer sends after every authored file) comes the main
    /// checkout's first.
    func testNextFollowsTheListAcrossRepositories() {
        launchChanges()
        waitUntil({ self.fileRows.count == 3 }, "This session doesn't list its 3 files: \(rowLabels)")
        pickScope("Whole project")
        waitUntil({ self.fileRows.count == 7 }, "the whole project doesn't list its 7 files: \(rowLabels)")
        row(sessionTS).tap()
        let position = element("change-file-position")
        let title = element("change-file-title")
        waitFor(position)
        XCTAssertEqual(position.label, "3 of 7")
        element("change-file-next").tap()
        waitUntil({ position.label == "4 of 7" }, "next didn't go to the fourth file: \(position.label)")
        waitUntil({ title.label.contains("TODO.md") }, "next didn't go to the worktree's last file: \(title.label)")
        shot("94p-changes-next-in-the-same-repository")
        element("change-file-next").tap()
        waitUntil({ position.label == "5 of 7" }, "next didn't go to the fifth file: \(position.label)")
        waitUntil({ title.label.contains("bundle.min.js") },
                  "next didn't go to the main checkout's first file: \(title.label)")
        element("change-file-previous").tap()
        waitUntil({ title.label.contains("TODO.md") },
                  "previous didn't go back to the worktree's last file: \(title.label)")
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
        launchChanges(extra: ["-FakeHostChangesClosed", "YES", "-FakeHostProbe", "YES"])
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
        let reads = probe()["changes"] ?? 0
        open.tap()
        // The computer was asked to open the window, then the changes again.
        waitUntil({ self.probe()["openWindow"] == 1 }, "the computer wasn't asked to open the window: \(probe())")
        waitUntil({ (self.probe()["changes"] ?? 0) > reads }, "the changes weren't read again: \(probe())")
        waitUntil({ self.element("changes-open-window").isEnabled }, "Open Window stayed busy")
        XCTAssertTrue(element("changes-closed").exists, "the closed window's state went")
        XCTAssertFalse(element("changes-open-window-failed").exists, "opening the window failed")
    }

    /// Open Window from the phone: the computer opens the project's window, then reads its repositories before it can
    /// list the changes. Meanwhile the sheet says it is reading them (never "No changes"), and asks again until the
    /// session's files come.
    func testOpenWindowWaitsForTheComputerToReadTheChanges() {
        launchChanges(extra: ["-FakeHostChangesOpening", "3", "-FakeHostProbe", "YES"])
        waitFor(element("changes-closed"))
        let open = element("changes-open-window")
        waitFor(open)
        let reads = probe()["changes"] ?? 0
        open.tap()
        waitFor(element("changes-loading"), timeout: 5)
        XCTAssertFalse(element("changes-closed").exists, "the closed window's notice stayed while the computer read")
        shot("94q-changes-reading-after-open-window")
        waitUntil(timeout: 20, {
            XCTAssertFalse(self.element("changes-empty").exists,
                           "the sheet said \"No changes\" while the computer read")
            XCTAssertFalse(self.element("changes-failed").exists, "the sheet failed while the computer read")
            return self.fileRows.count == 3
        }, "the session's files never came after Open Window: \(rowLabels)")
        XCTAssertGreaterThanOrEqual((probe()["changes"] ?? 0) - reads, 4,
                                    "the computer wasn't asked again while it read: \(probe())")
        shot("94r-changes-after-open-window")
    }

    /// A file read again (a pull) that fails keeps its lines on screen; a notice says the refresh failed, until
    /// dismissed.
    func testAFailedReReadOfAFileKeepsItsLines() {
        launchChanges(extra: ["-FakeHostChangesDiffFailAfter", "1"])
        waitUntil({ self.fileRows.count == 3 }, "This session doesn't list its 3 files: \(rowLabels)")
        row(sessionTS).tap()
        waitUntil({ self.lines("added").count > 0 }, "no added rows")
        let head = hunkHead("Line 21")
        waitFor(head)
        let start = head.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 380)))
        let notice = element("change-file-refresh-failed")
        waitFor(notice, timeout: 8)
        XCTAssertTrue(app.staticTexts["Couldn't refresh. The file couldn't be read."].exists,
                      "the notice doesn't say why")
        XCTAssertGreaterThan(lines("added").count, 0, "the lines went with the failed read")
        XCTAssertFalse(element("change-file-failed").exists, "the failure took the lines' place")
        shot("94s-changes-file-reread-failed")
        element("change-file-refresh-failed-dismiss").tap()
        waitUntil({ !notice.exists }, "the notice stayed after its ×")
    }

    /// The computer goes away while a file is open, then comes back: the file's lines are read again.
    func testAFileIsReadAgainWhenTheComputerComesBack() {
        launchChanges(extra: ["-FakeHostAwaySignal", awaySignal, "-FakeHostProbe", "YES"])
        waitUntil({ self.fileRows.count == 3 }, "This session doesn't list its 3 files: \(rowLabels)")
        row(sessionTS).tap()
        waitUntil({ self.lines("added").count > 0 }, "no added rows")
        let reads = probe()["diff"] ?? 0
        let lists = probe()["changes"] ?? 0
        let status = element("connection-status")
        notify_post(awaySignal)
        waitUntil({ status.label.contains("offline") }, "the computer didn't go away: \(status.label)")
        XCTAssertEqual(probe()["diff"] ?? 0, reads, "the file was read while the computer was away")
        notify_post(awaySignal)
        waitUntil(timeout: 10, { (self.probe()["diff"] ?? 0) > reads },
                  "the file wasn't read again once the computer came back: \(probe())")
        waitUntil({ (self.probe()["changes"] ?? 0) > lists }, "the list wasn't read again either: \(probe())")
        XCTAssertGreaterThan(lines("added").count, 0, "the lines went")
    }

    /// A file committed between the list and the tap: its screen says it is no longer changed, and Back leads to the
    /// list read again, without it.
    func testAFileCommittedMeanwhileIsNoLongerChanged() {
        launchChanges(extra: ["-FakeHostChangesGone", sessionTS, "-FakeHostProbe", "YES"])
        waitUntil({ self.fileRows.count == 3 }, "This session doesn't list its 3 files: \(rowLabels)")
        let reads = probe()["changes"] ?? 0
        row(sessionTS).tap()
        let gone = element("change-file-gone")
        waitFor(gone)
        XCTAssertTrue(app.staticTexts["No longer changed"].exists, "the file isn't said to be no longer changed")
        XCTAssertEqual(lines("added").count + lines("removed").count, 0, "a file no longer changed shows lines")
        shot("94l-changes-no-longer-changed")
        element("change-file-back").tap()
        waitUntil({ !self.element("change-file-position").exists }, "Back left the file screen up")
        waitUntil({ (self.probe()["changes"] ?? 0) > reads }, "the list wasn't read again: \(probe())")
        waitUntil({ self.fileRows.count == 2 }, "the list still has the committed file: \(rowLabels)")
        XCTAssertFalse(row(sessionTS).exists, "the committed file is still listed")
        shot("94m-changes-list-after-commit")
    }

    /// A file over the computer's line cap: its 2000 lines show, and at their end the screen says the rest isn't
    /// shown on the phone.
    func testACutFileShowsItsLinesToTheCut() {
        launchChanges(extra: ["-FakeHostChangesCut", "YES"])
        waitUntil({ self.fileRows.count == 3 }, "This session doesn't list its 3 files: \(rowLabels)")
        row(refreshTS).tap()
        waitUntil({ self.lines("added").count > 0 }, "no added rows")
        let first = lines("added").firstMatch.label
        XCTAssertEqual(first, "Added, line 1: const r1 = 1")
        let cut = element("change-file-cut")
        // Faster swipes while they move the lines; `.fast` ones (about 40 lines each) once one doesn't.
        var velocity = XCUIGestureVelocity(5000)
        var flicks = 0
        while !onScreen(cut), flicks < 70 {
            let top = lines("added").firstMatch.label
            flickUp(velocity)
            flicks += 1
            if velocity != .fast, lines("added").firstMatch.label == top { velocity = .fast }
        }
        XCTAssertTrue(onScreen(cut), "the end of the cut file never came into view after \(flicks) flicks")
        let last = lines("added").matching(NSPredicate(format: "label BEGINSWITH 'Added, line 2000: '")).firstMatch
        XCTAssertTrue(last.exists, "the last line sent isn't shown")
        shot("94n-changes-cut")
    }

    /// A pull that fails while the list is shown says so in a notice, and the list stays; the notice goes when
    /// dismissed.
    func testAFailedPullSaysSo() {
        launchChanges(extra: ["-FakeHostChangesFailAfter", "1"])
        waitUntil({ self.fileRows.count == 3 }, "This session doesn't list its 3 files: \(rowLabels)")
        let start = row(logoPNG).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 380)))
        let notice = element("changes-refresh-failed")
        waitFor(notice, timeout: 8)
        XCTAssertTrue(app.staticTexts["Couldn't refresh. The changes couldn't be read."].exists,
                      "the notice doesn't say why")
        XCTAssertEqual(fileRows.count, 3, "the list went with the failed pull")
        shot("94o-changes-pull-failed")
        element("changes-refresh-failed-dismiss").tap()
        waitUntil({ !notice.exists }, "the notice stayed after its ×")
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

    // MARK: The ways in

    /// A session's conversation, opened from the sessions list.
    private func openConversation(_ id: String, extra: [String] = []) {
        openSessions(extra: extra)
        scrollTo("session-\(id)").tap()
        waitFor(app.collectionViews["conversation-list"], timeout: 10)
    }

    private var pill: XCUIElement { element("conversation-changes") }

    /// The files pill above the composer opens Changes on This session, and each opening starts there again: Whole
    /// project picked, Done, the pill again, and the sheet reads This session.
    func testThePillOpensChanges() {
        openConversation("s-refactor")
        waitFor(pill)
        XCTAssertEqual(pill.label, "3 files changed, 52 lines added, 6 removed. Opens the changes.")
        XCTAssertTrue(app.staticTexts["3 files"].exists, "the pill doesn't say \"3 files\"")
        XCTAssertTrue(app.staticTexts["+52"].exists && app.staticTexts["\u{2212}6"].exists, "the pill has no counts")
        shot("95a-changes-pill")
        pill.tap()
        waitFor(element("changes-sheet"))
        XCTAssertEqual(element("changes-scope").value as? String, "This session")
        waitUntil({ self.fileRows.count == 3 }, "the sheet doesn't list the session's 3 files: \(rowLabels)")
        pickScope("Whole project")
        element("changes-done").tap()
        waitUntil({ !self.element("changes-sheet").exists }, "the sheet stayed up")
        waitFor(pill)
        pill.tap()
        waitFor(element("changes-sheet"))
        waitFor(element("changes-scope"))
        XCTAssertEqual(element("changes-scope").value as? String, "This session", "the last choice was remembered")
    }

    /// The pill shares the row of the background pill: side by side, and the composer stays where it was.
    func testThePillSharesTheRowOfTheBackgroundPill() {
        openConversation("s-tests")
        waitFor(pill)
        let background = element("conversation-background")
        waitFor(background)
        XCTAssertEqual(pill.label, "1 file changed, 1 line added, 1 removed. Opens the changes.")
        XCTAssertLessThan(abs(pill.frame.midY - background.frame.midY), 4,
                          "the pills aren't on one row: \(pill.frame) \(background.frame)")
        XCTAssertLessThanOrEqual(background.frame.maxX, pill.frame.minX + 1, "the pills overlap")
        shot("95b-changes-pill-and-background")
    }

    /// Terminal style shows it too, and at the largest text size it stays inside the screen.
    func testThePillInTerminalStyleAtTheLargestText() {
        openConversation("s-tests", extra: ["-ClaudeSessionStyle", "terminal", "-UIPreferredContentSizeCategoryName",
                                           "UICTContentSizeCategoryAccessibilityXXXL"])
        waitFor(pill)
        let screen = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(pill.frame.maxX, screen.maxX, "the pill runs off the screen: \(pill.frame)")
        XCTAssertGreaterThanOrEqual(pill.frame.minX, screen.minX)
        shot("95c-changes-pill-terminal-large-text")
    }

    /// ··· › Changes in a Claude session opens the sheet.
    func testTheMenuOpensChanges() {
        openConversation("s-refactor")
        element("conversation-more").tap()
        let item = app.buttons["Changes"]
        waitFor(item)
        shot("95d-changes-menu")
        item.tap()
        waitFor(element("changes-sheet"))
        XCTAssertEqual(element("changes-scope").value as? String, "This session")
        waitUntil({ self.fileRows.count == 3 }, "the sheet doesn't list the session's 3 files: \(rowLabels)")
    }

    /// To review: a files button on each row with changes, apart from the row. It closes the popup and opens Changes
    /// over the home; the row still opens the conversation.
    func testToReviewOffersEachSessionsFiles() {
        openSessions()
        element("counter-review").tap()
        waitFor(element("glance-review"))
        let files = element("glance-changes-s-docs")
        waitFor(files)
        XCTAssertEqual(files.label, "1 file changed, 9 lines added. Opens the changes.")
        XCTAssertTrue(app.staticTexts["1 file"].exists, "the button doesn't say \"1 file\"")
        XCTAssertFalse(element("glance-changes-s-polish").exists, "a session without changes has a button")
        let row = element("glance-row-s-docs")
        XCTAssertLessThanOrEqual(row.frame.maxX, files.frame.minX + 1, "the button sits inside the row: \(row.frame)")
        shot("95e-to-review-files-button")
        files.tap()
        waitFor(element("changes-sheet"))
        XCTAssertFalse(element("glance-review").exists, "the popup stayed up")
        XCTAssertFalse(app.collectionViews["conversation-list"].exists, "the conversation opened")
        XCTAssertTrue(element("changes-title").label.contains("Docs pass"), element("changes-title").label)
        // The sheet lists the file the button counted.
        waitFor(element("changes-file-\(guideMD)"))
        XCTAssertEqual(fileRows.count, 1, "Docs pass lists more than its guide: \(rowLabels)")
        element("changes-done").tap()
        waitUntil({ !self.element("changes-sheet").exists }, "the sheet stayed up")
        element("counter-review").tap()
        waitFor(element("glance-row-s-docs"))
        element("glance-row-s-docs").tap()
        waitFor(app.collectionViews["conversation-list"], timeout: 10)
    }

    /// The files button is To review's alone: Working's popup lists a session with changes as a plain row, as tall as
    /// one without.
    func testToReviewAloneHasFilesButtons() {
        openSessions()
        element("counter-working").tap()
        waitFor(element("glance-working"))
        let withChanges = element("glance-row-s-tests")
        let without = element("glance-row-s-limits")
        waitFor(withChanges)
        waitFor(without)
        XCTAssertFalse(element("glance-changes-s-tests").exists, "Working's popup has a files button")
        XCTAssertEqual(withChanges.frame.height, without.frame.height, accuracy: 1,
                       "a session with changes takes another layout in Working's popup")
        shot("95g-working-without-files-buttons")
    }

    /// While the computer is away, To review's rows offer no files button (the counts may be stale); back, they do.
    func testToReviewHidesTheFilesButtonWhileTheComputerIsAway() {
        openSessions(extra: ["-FakeHostAwaySignal", awaySignal])
        element("counter-review").tap()
        let files = element("glance-changes-s-docs")
        waitFor(files)
        notify_post(awaySignal)
        waitUntil({ !files.exists }, "the files button stayed while the computer was away")
        XCTAssertTrue(element("glance-row-s-docs").exists, "the row went with the button")
        shot("95h-to-review-away")
        notify_post(awaySignal)
        waitFor(files, timeout: 10)
    }

    /// An Atelier older than the changes view: no pill, no button; ··· › Changes still opens the sheet, which says
    /// to update Atelier.
    func testNoPillWithAnOlderAtelier() {
        openSessions(extra: ["-FakeHostChangesOlderAtelier", "YES"])
        element("counter-review").tap()
        waitFor(element("glance-row-s-docs"))
        XCTAssertFalse(element("glance-changes-s-docs").exists, "the popup has a files button")
        element("glance-row-s-docs").tap()
        waitFor(app.collectionViews["conversation-list"], timeout: 10)
        XCTAssertFalse(pill.exists, "the pill shows")
        element("conversation-more").tap()
        let item = app.buttons["Changes"]
        waitFor(item)
        item.tap()
        waitFor(element("changes-update"))
        XCTAssertFalse(pill.exists)
    }

    /// The counts change while the conversation is open (a file is committed): the pill says so in place, and
    /// nothing around it moves, the list above the composer included.
    func testTheCountsChangeInPlace() {
        openConversation("s-refactor", extra: ["-FakeHostChangesGone", sessionTS])
        waitFor(pill)
        let before = (pill: pill.frame, list: app.collectionViews["conversation-list"].frame)
        XCTAssertTrue(pill.label.hasPrefix("3 files changed"), pill.label)
        pill.tap()
        waitFor(element("changes-sheet"))
        waitFor(row(sessionTS))
        row(sessionTS).tap()
        waitFor(element("change-file-gone"), timeout: 10)
        element("change-file-back").tap()
        waitUntil({ !self.element("change-file-position").exists }, "Back left the file screen up")
        element("changes-done").tap()
        waitUntil({ !self.element("changes-sheet").exists }, "the sheet stayed up")
        waitUntil({ self.pill.label.hasPrefix("2 files changed") }, "the pill kept its count: \(pill.label)")
        XCTAssertEqual(pill.label, "2 files changed, 38 lines added. Opens the changes.")
        XCTAssertEqual(pill.frame.minY, before.pill.minY, accuracy: 0.5, "the pill moved")
        XCTAssertEqual(pill.frame.height, before.pill.height, accuracy: 0.5, "the pill's row changed height")
        XCTAssertEqual(app.collectionViews["conversation-list"].frame.height, before.list.height, accuracy: 0.5,
                       "the conversation was pushed")
        shot("95f-changes-pill-count-changed")
    }
}
