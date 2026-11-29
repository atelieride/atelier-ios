import XCTest

/// "What's new": after an update the app shows the builds since the one last opened, the newest open, and marks a
/// change the computer's Atelier is too old for; Settings › About › What's New shows the notes again.
@MainActor
final class WhatsNewUITests: AtelierUITestCase {
    func testAnUpdateShowsWhatsNewAndSettingsShowsItAgain() {
        // Updated from 214 to 222, on a computer whose Atelier is the last release without the newest changes.
        launch(paired: true, extra: ["-WhatsNewBuild", "222", "-WhatsNewLastSeen", "214",
                                     "-FakeHostAtelierVersion", "0.2.0-beta.36"])
        let sheet = element("whats-new-sheet")
        waitFor(sheet, timeout: 12)
        XCTAssertEqual(element("whats-new-from").label, "Updated from build 214")
        XCTAssertEqual(element("whats-new-build-222").value as? String, "Open")
        XCTAssertEqual(element("whats-new-build-217").value as? String, "Folded")
        XCTAssertFalse(element("whats-new-build-214").exists, "the build the phone had is shown again")
        waitFor(element("whats-new-update-atelier"))
        shot("whats-new-after-update")

        // An older build opens on a tap.
        element("whats-new-build-217").tap()
        waitUntil({ self.element("whats-new-build-217").value as? String == "Open" }, "build 217 didn't open")

        element("whats-new-done").tap()
        waitUntil({ !sheet.exists }, "Got it didn't close What's new")
        waitFor(element("session-s-polish"))

        // Settings › About › What's New: the recent builds, the newest open.
        element("open-settings").tap()
        let list = app.collectionViews["settings-list"]
        waitFor(list)
        // About is the last section: the lazy list lays its rows out only once they come near.
        scrollTo("settings-whats-new", in: list).tap()
        waitFor(element("whats-new-page"))
        // The page shows the six newest builds of the shipped notes, whichever they are: the newest first and open,
        // the others folded under it. (Pinning a build here broke once newer notes pushed it out of the six.)
        let builds = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "whats-new-build-"))
        XCTAssertEqual(builds.firstMatch.value as? String, "Open")
        waitUntil({ builds.count == 6 }, "the page shows \(builds.count) builds, not the six newest")
        XCTAssertEqual(builds.element(boundBy: 5).value as? String, "Folded")
        shot("whats-new-settings")
    }
}
