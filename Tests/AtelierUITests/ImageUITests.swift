import notify
import XCTest

/// Images from the phone: pasted into the composer (the system's Paste) or picked with "+", shown as thumbnails with
/// an × each, sent with the prompt (its bubble shows them while they go), then shown in its entry as chips; pasted
/// into the live terminal, whose computer types the image's path. The pasteboard and the Photos picker are stood in
/// for by Debug switches (`-FakeClipboardImages`, `-FakePhotoPicks`): a test never touches the real pasteboard, and
/// the picker runs out of the app's process.
@MainActor
final class ImageUITests: AtelierUITestCase {
    private var conversationList: XCUIElement { app.collectionViews["conversation-list"] }
    private var field: XCUIElement { element("composer-field") }

    private func openConversation(_ id: String, extra: [String] = []) {
        openSessions(extra: ["-SteadyCaret", "YES"] + extra)
        scrollTo("session-\(id)").tap()
        waitFor(conversationList, timeout: 10)
    }

    /// The fake host's prompt signal, this test's own: each post lets the prompt's next step go.
    private func promptSignal() -> String {
        "dev.useatelier.ios.uitests.prompt.\(UUID().uuidString)"
    }

    /// What the fake host received so far, by message type (`-FakeHostProbe YES`).
    private func probe() -> [String: Int] {
        let probe = element("fake-host-probe")
        guard probe.exists else { return [:] }
        var counts: [String: Int] = [:]
        for part in probe.label.components(separatedBy: " · ") {
            let pieces = part.split(separator: " ")
            if pieces.count == 2, let count = Int(pieces[1]) { counts[String(pieces[0])] = count }
        }
        return counts
    }

    /// The edit menu's Paste, as UIKit draws it (a menu item, or a button in the newer bar).
    private var pasteItem: XCUIElement {
        let item = app.menuItems["Paste"]
        return item.exists ? item : app.buttons["Paste"]
    }

    /// Puts the cursor in the composer, then asks the edit menu for Paste.
    private func pasteIntoComposer(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(field, file: file, line: line)
        field.tap()
        waitUntil({ self.app.keyboards.count > 0 }, "the keyboard didn't come", file: file, line: line)
        field.press(forDuration: 1.1)
        waitUntil({ self.pasteItem.exists }, "the edit menu offers no Paste", file: file, line: line)
        pasteItem.tap()
    }

    /// The composer's thumbnails, by their accessibility label.
    private func thumbnails() -> [String] {
        (1...6).compactMap { n in
            let tile = element("composer-image-\(n)")
            return tile.exists ? tile.label : nil
        }
    }

    /// Waits for Send to be enabled and still: the images are ready and the keyboard has settled.
    private func tapSend(file: StaticString = #filePath, line: UInt = #line) {
        let send = element("composer-send")
        var last = CGRect.null
        waitUntil(timeout: 10, {
            let now = send.frame
            defer { last = now }
            return send.isEnabled && send.isHittable && now == last
        }, "Send never became ready", file: file, line: line)
        send.tap()
    }

    // MARK: The composer

    /// A copied screenshot: Paste in the field's edit menu takes images when the clipboard holds no text. They show
    /// as thumbnails; sent with words, the prompt's bubble shows them small until its entry comes, where Claude Code's
    /// `[Image #N]` markers show as chips.
    func testPasteImagesIntoTheComposerAndSendThem() {
        let signal = promptSignal()
        openConversation("s-polish", extra: ["-FakeClipboardImages", "2", "-FakeHostPromptSignal", signal,
                                              "-FakeHostProbe", "YES"])
        waitFor(element("entry-4"), timeout: 10)
        pasteIntoComposer()
        waitUntil({ self.thumbnails() == ["Image 1", "Image 2"] }, "no thumbnails: \(thumbnails())")
        waitUntil({ self.element("composer-image-1").value as? String == "" }, "the images never got ready")
        field.typeText("What color is it?")
        shot("80-composer-images")
        XCTAssertEqual(thumbnails(), ["Image 1", "Image 2"], "the shot came after the thumbnails went")
        tapSend()
        // The composer is empty at once; the bubble holds the images while they go, then the prompt is typed.
        waitUntil({ self.thumbnails().isEmpty }, "the thumbnails stayed in the composer")
        let pending = element("pending-prompt")
        waitFor(pending, timeout: 5)
        XCTAssertTrue(pending.label.hasPrefix("You: 2 images, What color is it?"), pending.label)
        waitUntil(timeout: 10, { pending.label == "You: 2 images, What color is it?, sent" },
                  "the prompt never went: \(pending.label)")
        shot("81-pending-images")
        XCTAssertTrue(pending.exists, "the shot came after the pending bubble")
        XCTAssertEqual(probe()["image"], 2, "\(probe())")
        XCTAssertEqual(probe()["say"], 1, "\(probe())")
        // The transcript writes the prompt with Claude Code's markers: the entry takes the bubble's place.
        notify_post(signal)
        let entry = element("entry-5")
        waitFor(entry, timeout: 5)
        XCTAssertEqual(entry.label, "You: Image 1, Image 2, What color is it?")
        waitUntil({ !pending.exists }, "the pending bubble stayed beside its entry")
        shot("82-entry-image-chips")
        XCTAssertTrue(entry.exists && !pending.exists, "the shot came before the entry")
    }

    /// "+" adds photos (fixtures stand in for the picker): × takes one out, the others renumbered; never more than
    /// five, the rest left out, saying so; "+" goes dim at five.
    func testThePlusButtonAddsPhotosAndXRemovesThem() {
        openConversation("s-polish", extra: ["-FakePhotoPicks", "4"])
        waitFor(element("entry-4"), timeout: 10)
        let add = element("composer-add-image")
        waitFor(add)
        XCTAssertEqual(add.label, "Add photos")
        add.tap()
        waitUntil({ self.thumbnails() == ["Image 1", "Image 2", "Image 3", "Image 4"] }, "no thumbnails: \(thumbnails())")
        let remove = element("composer-image-2-remove")
        XCTAssertEqual(remove.label, "Image 2, remove")
        remove.tap()
        waitUntil({ self.thumbnails() == ["Image 1", "Image 2", "Image 3"] }, "× didn't take it out: \(thumbnails())")
        // Images alone can go.
        waitUntil({ self.element("composer-send").isEnabled }, "Send isn't on for images alone")
        add.tap()
        waitUntil({ self.thumbnails().count == 5 }, "not five: \(thumbnails())")
        let problem = element("composer-problem")
        waitFor(problem)
        XCTAssertEqual(problem.label, "Up to 5 images in a message.")
        XCTAssertFalse(add.isEnabled, "+ still takes more at five")
        shot("83-composer-five-images")
        XCTAssertEqual(thumbnails().count, 5, "the shot came after a change")
    }

    /// A thumbnail's × takes a finger's tap all around it, above the strip and past the last tile too.
    func testTheRemoveKeyTakesTapsAllAround() {
        openConversation("s-polish", extra: ["-FakePhotoPicks", "2"])
        waitFor(element("entry-4"), timeout: 10)
        element("composer-add-image").tap()
        waitUntil({ self.thumbnails() == ["Image 1", "Image 2"] }, "no thumbnails: \(thumbnails())")
        // 20 pt above the first ×'s middle, and 20 pt right of the last one's.
        element("composer-image-1-remove").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: -20)).tap()
        waitUntil({ self.thumbnails() == ["Image 1"] }, "a tap above the × missed it: \(thumbnails())")
        element("composer-image-1-remove").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 20, dy: 0)).tap()
        waitUntil({ self.thumbnails().isEmpty }, "a tap beside the last × missed it: \(thumbnails())")
    }

    /// Without the stand-in, "+" opens the system's Photos picker.
    func testThePlusButtonOpensThePhotosPicker() {
        openConversation("s-polish")
        waitFor(element("entry-4"), timeout: 10)
        let add = element("composer-add-image")
        waitFor(add)
        add.tap()
        // The picker covers the composer.
        waitUntil(timeout: 10, { !add.isHittable }, "the Photos picker didn't open")
        // The picker fills in from its own process.
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        shot("84-photos-picker")
        for name in ["Cancel", "Annulla"] where app.buttons[name].exists {
            app.buttons[name].tap()
            break
        }
        if !add.isHittable {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
                .press(forDuration: 0.1, thenDragTo: app.windows.firstMatch
                    .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        }
        waitUntil(timeout: 10, { add.isHittable }, "the picker didn't go")
        XCTAssertTrue(thumbnails().isEmpty, "the picker added images: \(thumbnails())")
    }

    /// An Atelier older than images: nothing is typed, and the words and the images come back with what to do.
    func testImagesNeedANewerAtelier() {
        openConversation("s-polish", extra: ["-FakeClipboardImages", "1", "-FakeHostPredatesImages", "YES",
                                              "-FakeHostProbe", "YES"])
        waitFor(element("entry-4"), timeout: 10)
        pasteIntoComposer()
        waitUntil({ self.thumbnails() == ["Image 1"] }, "no thumbnail: \(thumbnails())")
        field.typeText("What color is it?")
        tapSend()
        let problem = element("composer-problem")
        waitFor(problem, timeout: 10)
        XCTAssertEqual(problem.label, "Images need a newer Atelier on the computer.")
        XCTAssertEqual(thumbnails(), ["Image 1"], "the image didn't come back")
        XCTAssertEqual(field.value as? String, "What color is it?", "the words didn't come back")
        XCTAssertFalse(element("pending-prompt").exists, "the prompt shows as sent")
        XCTAssertEqual(probe()["say"] ?? 0, 0, "something was typed: \(probe())")
        shot("85-images-need-a-newer-atelier")
        XCTAssertTrue(problem.exists, "the shot came after the problem went")
        // Taking the image out leaves the words to send alone.
        element("composer-image-1-remove").tap()
        waitUntil({ !problem.exists }, "the problem stayed once the image went")
    }

    /// An option of the card takes words only: no "+", and Paste isn't offered for a clipboard of images.
    func testNoImagesWhileAnsweringTheCard() {
        openConversation("s-refactor", extra: ["-FakeClipboardImages", "1"])
        let amend = element("dialog-amend")
        waitFor(amend, timeout: 10)
        amend.tap()
        waitFor(field)
        XCTAssertEqual(field.placeholderValue, "No, and tell Claude what to do differently")
        XCTAssertFalse(element("composer-add-image").exists, "+ shows while the text answers the card")
        waitUntil({ self.app.keyboards.count > 0 }, "the keyboard didn't come")
        field.press(forDuration: 1.1)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(pasteItem.exists, "Paste is offered for images while the text answers the card")
        XCTAssertTrue(thumbnails().isEmpty, "an image came in: \(thumbnails())")
    }

    // MARK: The terminal

    /// A shell's terminal: the edit menu's Paste of an image sends it, and the computer types its file's path.
    func testTerminalPastesAnImage() {
        openSessions(extra: ["-FakeClipboardImages", "1", "-SteadyCaret", "YES", "-FakeHostProbe", "YES"])
        scrollTo("session-s-zsh").tap()
        let terminal = element("terminal")
        waitFor(terminal)
        waitUntil({ (terminal.value as? String)?.contains("~/mobile") == true }, "no prompt on screen")
        terminal.press(forDuration: 1.1)
        waitUntil({ self.pasteItem.exists }, "the terminal's menu offers no Paste")
        pasteItem.tap()
        waitUntil(timeout: 10, { (terminal.value as? String)?.contains("/tmp/atelier/pasted-1.") == true },
                  "the image's path wasn't typed: \(String(describing: terminal.value))")
        waitUntil({ !self.element("terminal-image-paste").exists }, "the paste's pill stayed")
        XCTAssertEqual(probe()["image"], 1, "\(probe())")
        XCTAssertEqual(probe()["paste"], 1, "\(probe())")
        shot("86-terminal-image-paste")
    }

    /// Open Terminal at the computer's size only looks until the phone types: an image pasted is typing, so it takes
    /// the size, as a text paste does.
    func testTerminalPasteWhileOnlyLookingTakesTheSize() {
        openConversation("s-polish", extra: ["-FakeClipboardImages", "1", "-FakeHostProbe", "YES"])
        waitFor(element("entry-4"), timeout: 10)
        element("conversation-more").tap()
        let openTerminal = app.buttons["Open Terminal"]
        waitFor(openTerminal)
        openTerminal.tap()
        let fit = element("fit-to-device")
        waitFor(fit, timeout: 10)
        let terminal = element("terminal")
        terminal.press(forDuration: 1.1)
        waitUntil({ self.pasteItem.exists }, "the terminal's menu offers no Paste")
        pasteItem.tap()
        waitUntil(timeout: 10, { (terminal.value as? String)?.contains("/tmp/atelier/pasted-1.") == true },
                  "the image's path wasn't typed: \(String(describing: terminal.value))")
        waitUntil({ !fit.exists }, "the paste didn't take the size")
        XCTAssertGreaterThanOrEqual(probe()["resize"] ?? 0, 1, "the computer wasn't told the phone's size: \(probe())")
    }

    /// An Atelier older than images: the pill over the terminal says what to do, then goes.
    func testTerminalPasteNeedsANewerAtelier() {
        openSessions(extra: ["-FakeClipboardImages", "1", "-FakeHostPredatesImages", "YES", "-SteadyCaret", "YES"])
        scrollTo("session-s-zsh").tap()
        let terminal = element("terminal")
        waitFor(terminal)
        waitUntil({ (terminal.value as? String)?.contains("~/mobile") == true }, "no prompt on screen")
        terminal.press(forDuration: 1.1)
        waitUntil({ self.pasteItem.exists }, "the terminal's menu offers no Paste")
        pasteItem.tap()
        let pill = element("terminal-image-paste")
        waitUntil(timeout: 10, { pill.exists && pill.label.contains("Images need a newer Atelier on the computer.") },
                  "no word of the older Atelier: \(pill.exists ? pill.label : "no pill")")
        shot("87-terminal-paste-needs-a-newer-atelier")
        waitUntil(timeout: 8, { !pill.exists }, "the pill stayed")
    }
}
