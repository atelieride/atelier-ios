import notify
import XCTest

/// Voice mode against the fake computer, with a silent stand-in for the microphone and the speakers (`-FakeSpeech`):
/// Talk in the ··· menu only where the computer offers it, a spoken exchange, Mute and End, a permission answered by
/// a tap, the voice taken by the person at the computer, a dropped connection, a refused microphone, the Debug voice
/// check, the app lock over the voice, and a confirmation from outside over it.
@MainActor
final class VoiceUITests: AtelierUITestCase {
    private static let reply = "Done. I read the sidebar first, and nothing else needed a change."

    /// Talk, in the conversation's ··· menu once it is open.
    private var talk: XCUIElement { app.buttons["Talk"] }
    private var screen: XCUIElement { element("voice-screen") }
    private var chip: XCUIElement { element("voice-chip") }

    /// "Polish empty states"'s conversation, with the fake computer offering voice (`voice`) and the person saying
    /// `lines` in turn.
    private func openConversation(voice: Bool = true, lines: [String] = [], extra: [String] = []) {
        var arguments = ["-FakeSpeech", lines.joined(separator: "|")]
        if voice { arguments += ["-FakeHostVoice", "YES", "-FakeHostClaudeLag", "600"] }
        openSessions(extra: arguments + extra)
        scrollTo("session-s-polish").tap()
        waitFor(app.collectionViews["conversation-list"], timeout: 10)
    }

    private func openMore() {
        let more = element("conversation-more")
        let openTerminal = app.buttons["Open Terminal"]
        waitFor(more)
        // A tap while the conversation is still coming in can be lost (the menu never opens): it is asked for again,
        // only while it isn't open, so a tap never closes it.
        for _ in 0..<3 where !openTerminal.exists {
            more.tap()
            if openTerminal.waitForExistence(timeout: 3) { break }
        }
        waitFor(openTerminal)
    }

    private func startTalking() {
        openMore()
        waitFor(talk)
        talk.tap()
        waitFor(screen)
    }

    func testTalkIsInTheMoreMenuOnlyWhileTheComputerOffersVoice() {
        openConversation(voice: false)
        waitFor(element("conversation-title"))
        openMore()
        XCTAssertFalse(talk.exists, "the computer doesn't offer voice: no Talk")
        app.terminate()
        openConversation()
        waitFor(element("conversation-title"))
        XCTAssertFalse(element("conversation-talk").exists, "Talk leaves the bar to the session's name")
        shot("voice-bar-without-talk")
        openMore()
        waitFor(talk)
        shot("voice-talk-in-more")
    }

    func testASentenceGetsTheReplyAndTheVoiceListensAgain() {
        openConversation(lines: ["Check the empty states."])
        startTalking()
        XCTAssertEqual(element("voice-title").label, "Polish empty states")
        waitUntil({ self.element("voice-you").label.contains("Check the empty states.") }, "the person's words")
        waitUntil({ self.element("voice-reply").label == Self.reply }, "the reply")
        shot("voice-reply")
        waitUntil({ self.chip.label.contains("Claude · idle") }, "Claude idle again: \(chip.label)")
    }

    func testMuteThenEnd() {
        openConversation()
        startTalking()
        let mute = element("voice-mute")
        waitUntil({ self.chip.label.contains("Claude · idle") }, "live: \(chip.label)")
        mute.tap()
        waitUntil({ mute.label == "Unmute" }, "muted: \(mute.label)")
        waitUntil({ self.element("voice-hint").label == "Muted · hold Mute to talk" }, "the muted hint")
        shot("voice-muted")
        mute.tap()
        waitUntil({ mute.label == "Mute" }, "unmuted: \(mute.label)")
        element("voice-end").tap()
        waitUntil({ !self.screen.exists }, "the voice screen closes")
        XCTAssertTrue(app.collectionViews["conversation-list"].exists, "back on the conversation")
        XCTAssertFalse(element("toast").exists, "ended by the person: nothing to say")
    }

    func testAPermissionTheVoiceAsksIsAnsweredWithATap() {
        openConversation(lines: ["Run the tests."], extra: ["-FakeHostVoiceAsks", "YES"])
        startTalking()
        let dialog = element("voice-dialog")
        waitFor(dialog, timeout: 10)
        waitUntil({ self.chip.label.contains("waiting for you") }, "waiting: \(chip.label)")
        shot("voice-permission")
        element("voice-option-1").tap()
        waitUntil({ self.element("voice-reply").label == "Done. npm test passed: 214 tests." }, "the answer's reply")
        XCTAssertFalse(dialog.exists)
    }

    func testThePersonAtTheComputerTakesTheVoice() {
        openConversation(extra: ["-FakeHostVoiceTakeover", "2500"])
        startTalking()
        waitUntil(timeout: 10, { !self.screen.exists }, "the voice moved away from the phone")
        waitFor(element("toast"))
        XCTAssertEqual(element("toast").label, "Voice moved to this Mac.")
    }

    func testADroppedConnectionReconnectsTheSameVoice() {
        let signal = "voice-ui-drop-\(UUID().uuidString)"
        openConversation(extra: ["-FakeHostDropSignal", signal, "-FakeHostConnectDelay", "2500"])
        startTalking()
        waitUntil(timeout: 10, { self.chip.label.contains("Claude · idle") }, "live: \(chip.label)")
        notify_post(signal)
        waitUntil({ self.chip.label.contains("Reconnecting…") }, "reconnecting: \(chip.label)")
        shot("voice-reconnecting")
        waitUntil(timeout: 12, { self.chip.label.contains("Claude · idle") }, "back: \(chip.label)")
        XCTAssertTrue(screen.exists, "the same voice goes on")
    }

    func testTheVoiceCheckSaysBackWhatItHeardAndTimesIt() {
        openSessions(extra: ["-FakeSpeech", "Check the tests."])
        element("open-settings").tap()
        scrollTo("settings-voice-check").tap()
        waitFor(element("voice-check-screen"))
        let start = element("voice-check-start")
        XCTAssertEqual(start.label, "Start")
        start.tap()
        let turn = element("voice-check-turn-1")
        waitFor(turn, timeout: 10)
        XCTAssertTrue(turn.label.contains("Check the tests."), turn.label)
        waitUntil({ turn.label.contains("voice after") }, "the reply's time: \(turn.label)")
        XCTAssertTrue(element("voice-check-microphone").label.contains("iPhone Microphone"))
        XCTAssertTrue(element("voice-check-processing").label.contains("On"))
        shot("voice-check")
        XCTAssertEqual(start.label, "Stop")
        start.tap()
        waitUntil({ self.element("voice-check-status").label.contains("Ended") }, "stopped")
    }

    func testARefusedMicrophoneSaysWhereToAllowIt() {
        openConversation(extra: ["-FakeMicrophoneDenied", "YES"])
        startTalking()
        waitFor(element("voice-open-settings"))
        XCTAssertTrue(app.staticTexts["Atelier can't use the microphone"].exists)
        shot("voice-microphone-denied")
        element("voice-close").tap()
        waitUntil({ !self.screen.exists }, "closed")
    }

    /// The lock screen's button: its label names the method ("Unlock with Face ID", "… with Passcode").
    private var unlockButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch
    }

    /// The app lock covers voice mode too: the voice screen is presented over the app, above the lock drawn there,
    /// and would show the session and both captions over it. The voice goes on behind the lock.
    func testTheLockCoversTheVoice() {
        launch(paired: true, appLock: true, extra: ["-FakeSpeech", "", "-FakeHostVoice", "YES",
                                                    "-FakeHostClaudeLag", "600"])
        waitFor(unlockButton, timeout: 10)
        unlockButton.tap()
        waitUntil({ !self.element("lock-screen").exists }, "still locked")
        scrollTo("session-s-polish").tap()
        waitFor(app.collectionViews["conversation-list"], timeout: 10)
        startTalking()
        waitUntil({ self.chip.label.contains("Claude · idle") }, "live: \(chip.label)")
        // Away for longer than the lock waits (a second with `appLock`), and back.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        waitFor(unlockButton, timeout: 10)
        XCTAssertTrue(unlockButton.isHittable, "the lock is under the voice screen")
        shot("voice-locked")
        unlockButton.tap()
        waitUntil({ !self.element("lock-screen").exists }, "still locked")
        waitUntil({ self.chip.label.contains("Claude · idle") }, "the voice went on behind the lock: \(chip.label)")
    }

    /// Allow on a notification (followed as a widget's answer link is) while voice mode shows. The confirmation is a
    /// sheet of the sessions, beneath the voice screen presented over the app: SwiftUI takes the voice screen down for
    /// it and puts it back once it has gone, the voice going on meanwhile. Nothing in the app does that, so this
    /// test catches a SwiftUI that leaves the confirmation unseen instead.
    func testAnAnswerFromOutsideComesOverTheVoice() throws {
        let computer = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        openConversation(extra: ["-FakeHostComputerID", computer, "-FakeAuthentication", "YES"])
        startTalking()
        waitUntil({ self.chip.label.contains("Claude · idle") }, "live: \(chip.label)")
        let link = "atelier://answer?c=\(computer)&s=s-refactor&w=w-refactor-1&choice=allow"
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
        let sheet = element("answer-sheet")
        waitFor(sheet, timeout: 10)
        XCTAssertTrue(sheet.label.contains("Refactor the sidebar"), sheet.label)
        shot("voice-answer-over-the-voice")
        let allow = element("answer-allow")
        waitUntil({ allow.isEnabled }, "Allow stayed busy")
        allow.tap()
        waitUntil({ !sheet.exists }, "the sheet stayed")
        waitFor(screen, timeout: 10)
        waitUntil({ self.chip.label.contains("Claude · idle") }, "the voice went on: \(chip.label)")
        shot("voice-back-after-the-answer")
    }
}
