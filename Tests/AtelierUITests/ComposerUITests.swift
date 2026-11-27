import XCTest

/// The composer's field itself: its placeholder (seen through the Debug probe `composer-placeholder`, there with
/// `-ExposeMotion YES`: the placeholder is no accessibility element of its own) over an empty field only, whole at
/// the largest text sizes.
@MainActor
final class ComposerUITests: AtelierUITestCase {
    private var field: XCUIElement { element("composer-field") }
    private var placeholder: XCUIElement { element("composer-placeholder") }

    private func openConversation(_ id: String, extra: [String] = []) {
        openSessions(extra: ["-ExposeMotion", "YES", "-SteadyCaret", "YES"] + extra)
        scrollTo("session-\(id)").tap()
        waitFor(app.collectionViews["conversation-list"], timeout: 10)
    }

    /// Drags the conversation toward its end until `id` (in the card, its last row) can be tapped.
    private func reach(_ id: String) -> XCUIElement {
        let target = element(id)
        waitFor(target, timeout: 10)
        let list = app.collectionViews["conversation-list"]
        for _ in 0..<10 where !target.isHittable {
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        return target
    }

    /// A draft brought back with the conversation (after the live terminal) shows alone, the placeholder away.
    func testADraftBroughtBackHidesThePlaceholder() {
        openConversation("s-polish")
        waitFor(field, timeout: 10)
        waitFor(placeholder)
        field.tap()
        field.typeText("a half-written thought")
        waitUntil({ !self.placeholder.exists }, "the placeholder stayed over the text")
        element("conversation-more").tap()
        let openTerminal = app.buttons["Open Terminal"]
        waitFor(openTerminal)
        openTerminal.tap()
        waitFor(element("terminal"), timeout: 10)
        element("terminal-more").tap()
        app.buttons["Back to Chat"].tap()
        waitFor(field, timeout: 10)
        XCTAssertEqual(field.value as? String, "a half-written thought")
        XCTAssertFalse(placeholder.exists, "the placeholder draws over the draft brought back")
        shot("88-draft-brought-back")
        XCTAssertTrue(field.exists && !placeholder.exists, "the shot came after a change")
    }

    /// At accessibility text sizes "+" goes above the field: beside it, with Send, it would leave the field too narrow
    /// for a word.
    func testThePlusGoesAboveTheFieldAtLargeText() {
        openConversation("s-polish", extra: ["-UIPreferredContentSizeCategoryName",
                                             "UICTContentSizeCategoryAccessibilityXXXL"])
        waitFor(field, timeout: 10)
        let add = element("composer-add-image")
        waitFor(add)
        waitUntil({ add.frame.maxY <= self.field.frame.minY + 1 },
                  "+ shares the field's row: \(add.frame) beside \(field.frame)")
        shot("90-composer-large-text")
        XCTAssertGreaterThan(field.frame.width, app.windows.firstMatch.frame.width * 0.4, "\(field.frame)")
    }

    /// At the largest text size an option's long placeholder wraps inside the field, as the field grows for it.
    func testTheCardsLongPlaceholderWrapsAtLargeText() {
        openConversation("s-refactor", extra: ["-UIPreferredContentSizeCategoryName",
                                               "UICTContentSizeCategoryAccessibilityXXXL"])
        reach("dialog-amend").tap()
        waitFor(field)
        waitFor(placeholder)
        XCTAssertEqual(field.placeholderValue, "No, and tell Claude what to do differently")
        // The field grows for it as the composer comes in its place.
        waitUntil({ self.placeholder.frame.maxY <= self.field.frame.maxY + 1 },
                  "the placeholder runs out of the field: \(placeholder.frame) in \(field.frame)")
        let wrapped = placeholder.frame
        shot("89-long-placeholder-large-text")
        field.typeText("x")
        waitUntil({ !self.placeholder.exists }, "the placeholder stayed over the text")
        let oneLine = field.frame.height
        XCTAssertGreaterThan(wrapped.height, oneLine * 1.5, "the placeholder didn't wrap: \(wrapped) vs \(oneLine)")
    }
}
