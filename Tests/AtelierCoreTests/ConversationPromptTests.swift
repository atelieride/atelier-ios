import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("Conversation prompts and Stop")
struct ConversationPromptTests {
    typealias Shown = ConversationStreamTests.Shown

    static let meanwhile = "Claude asked something meanwhile. Check the terminal."

    static func shown() async throws -> Shown {
        try await ConversationStreamTests.shown(ConversationStreamTests.replies(1...2))
    }

    /// The `say` messages sent so far.
    static func says(_ link: ScriptedLink) -> [(rid: Int, text: String)] {
        link.sent.compactMap { message in
            guard case .say(let rid, "t1", let text, _) = message else { return nil }
            return (rid: rid, text: text)
        }
    }

    /// Starts a `say` and waits for it to reach the link; returns its task and request id.
    static func startSay(_ shown: Shown, _ text: String, number: Int = 1) async throws
        -> (task: Task<Void, any Error>, rid: Int) {
        let stream = shown.stream
        let task = Task { try await stream.say(text) }
        #expect(await eventually { says(shown.link).count >= number })
        return (task, says(shown.link)[number - 1].rid)
    }

    static func prompt(_ n: Int, _ text: String) -> ChatUpdate {
        ChatUpdate(id: "t1", conversation: "c1", entries: [Entry(n: n, .prompt(text))])
    }

    @Test("say shows a pending prompt at once, sent once the computer says ok")
    func sayShowsAPendingPromptAtOnce() async throws {
        let shown = try await Self.shown()
        let (task, rid) = try await Self.startSay(shown, "Run the tests")
        #expect(Self.says(shown.link).first?.text == "Run the tests")
        #expect(shown.stream.pendingPrompts.map(\.text) == ["Run the tests"])
        #expect(shown.stream.pendingPrompts.first?.state == .sending)
        #expect(shown.stream.pendingPrompts.first?.isCommand == false)
        shown.link.host(.ok(rid: rid))
        try await task.value
        #expect(shown.stream.pendingPrompts.first?.state == .sent)
    }

    @Test("its entry confirms it; an entry at or before the last one shown does not")
    func itsEntryConfirmsIt() async throws {
        let shown = try await Self.shown()
        let (task, rid) = try await Self.startSay(shown, "Run the tests")
        shown.link.host(.ok(rid: rid))
        try await task.value
        // The entry of an earlier turn with the same text (n 2 was shown when the prompt was sent).
        shown.link.host(.chat(Self.prompt(2, "Run the tests")))
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        #expect(shown.stream.pendingPrompts.count == 1)
        shown.link.host(.chat(Self.prompt(3, "Run  the tests\n")))
        #expect(await eventually { shown.stream.pendingPrompts.isEmpty })
    }

    @Test("twin prompts are confirmed one entry each")
    func twinPromptsConfirmOneEach() async throws {
        let shown = try await Self.shown()
        for number in 1...2 {
            let (task, rid) = try await Self.startSay(shown, "yes", number: number)
            shown.link.host(.ok(rid: rid))
            try await task.value
        }
        #expect(shown.stream.pendingPrompts.count == 2)
        shown.link.host(.chat(Self.prompt(3, "yes")))
        #expect(await eventually { shown.stream.pendingPrompts.count == 1 })
        // The same entry sent again doesn't confirm the other twin.
        shown.link.host(.chat(Self.prompt(3, "yes")))
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        #expect(shown.stream.pendingPrompts.count == 1)
        shown.link.host(.chat(Self.prompt(4, "yes")))
        #expect(await eventually { shown.stream.pendingPrompts.isEmpty })
    }

    /// Says `text` and lets the computer take it.
    static func said(_ shown: Shown, _ text: String, number: Int) async throws {
        let (task, rid) = try await startSay(shown, text, number: number)
        shown.link.host(.ok(rid: rid))
        try await task.value
    }

    @Test("an entry with other words is the oldest prompt's, as when the computer redacts a secret; same words first")
    func anEntryWithOtherWords() async throws {
        let shown = try await Self.shown()
        try await Self.said(shown, "Use the key sk-ant-api03-abcdef", number: 1)
        try await Self.said(shown, "Then run the tests", number: 2)
        // The entry with a prompt's own words is that prompt's, even when an older one waits.
        shown.link.host(.chat(Self.prompt(3, "Then run the tests")))
        #expect(await eventually { shown.stream.pendingPrompts.map(\.text) == ["Use the key sk-ant-api03-abcdef"] })
        // The secret redacted: no prompt has those words, so the entry is the oldest one's.
        shown.link.host(.chat(Self.prompt(4, "Use the key [REDACTED]")))
        #expect(await eventually { shown.stream.pendingPrompts.isEmpty })
    }

    @Test("prompts Claude Code joins into one entry are all in it")
    func joinedPrompts() async throws {
        let shown = try await Self.shown()
        try await Self.said(shown, "Add a test", number: 1)
        try await Self.said(shown, "Then  run it", number: 2)
        try await Self.said(shown, "And commit", number: 3)
        shown.link.host(.chat(Self.prompt(3, "Add a test\nThen run it")))
        #expect(await eventually { shown.stream.pendingPrompts.map(\.text) == ["And commit"] })
    }

    @Test("once Claude has finished, a prompt whose entry never came says so in its place, until dismissed")
    func aPromptWhoseEntryNeverCame() async throws {
        let shown = try await SessionDialogTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        link.host(SessionDialogTests.state(Self.session(.idle)))
        try await ConversationStreamTests.settle(shown.connection, link)
        try await Self.said(shown, "Add a test", number: 1)
        link.host(SessionDialogTests.state(Self.session(.running)))
        // Working, Claude may take it any time: it waits as sent, past the time a finished turn gives it.
        try await Task.sleep(for: SessionDialogTests.timing.missingAfter * 3)
        #expect(stream.pendingPrompts.map(\.state) == [.sent])
        // Between two turns (Claude takes a prompt queued meanwhile) the session is done a moment: still sent.
        link.host(SessionDialogTests.state(Self.session(.done)))
        link.host(SessionDialogTests.state(Self.session(.running)))
        try await Task.sleep(for: SessionDialogTests.timing.missingAfter * 3)
        #expect(stream.pendingPrompts.map(\.state) == [.sent])

        // Done for good, without its entry: no longer shown as sent, but as a notice, however often states come
        // meanwhile (any session's change sends one).
        var states = 0
        while stream.pendingPrompts.first?.state != .missing, states < 40 {
            link.host(SessionDialogTests.state(Self.session(.done)))
            states += 1
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(stream.pendingPrompts.map(\.state) == [.missing])
        #expect(stream.waitingPrompts.isEmpty)
        #expect(stream.missingPrompts.map(\.text) == ["Add a test"])
        let missing = try #require(stream.missingPrompts.first)
        stream.dismissMissing(missing.id)
        #expect(stream.pendingPrompts.isEmpty)

        // One whose entry comes after all goes too; and a prompt said once Claude is done is given the same time.
        try await Self.said(shown, "Run it", number: 2)
        #expect(await eventually { stream.missingPrompts.map(\.text) == ["Run it"] })
        link.host(.chat(Self.prompt(3, "Run it")))
        #expect(await eventually { stream.pendingPrompts.isEmpty })
    }

    @Test("while Claude compacts, a prompt said here stays sent, however long the compaction takes")
    func aPromptStaysSentWhileClaudeCompacts() async throws {
        let shown = try await SessionDialogTests.shown()
        let (link, stream) = (shown.link, shown.stream)
        link.host(SessionDialogTests.state(Self.session(.idle)))
        try await ConversationStreamTests.settle(shown.connection, link)
        // A /compact said while Claude waited: the session stays idle, only its detail says it compacts.
        try await Self.said(shown, "/compact", number: 1)
        link.host(SessionDialogTests.state(Self.session(.idle, detail: Session.compactingDetail)))
        try await Task.sleep(for: SessionDialogTests.timing.missingAfter * 3)
        #expect(stream.pendingPrompts.map(\.state) == [.sent])
        // A prompt said during the compaction waits for it too.
        try await Self.said(shown, "Then run the tests", number: 2)
        try await Task.sleep(for: SessionDialogTests.timing.missingAfter * 3)
        #expect(stream.pendingPrompts.map(\.state) == [.sent, .sent])
        // Done: Claude Code writes the compaction's boundary, then the command, which confirms its prompt.
        link.host(.chat(ChatUpdate(id: "t1", conversation: "c1",
                                   entries: [Entry(n: 3, .compact), Entry(n: 4, .prompt("/compact"))])))
        #expect(await eventually { stream.pendingPrompts.map(\.text) == ["Then run the tests"] })
    }

    @Test("while a prompt said here starts Claude's work, the working line counts from when it was said")
    func theWorkingLineCountsFromThePromptSaidHere() async throws {
        let earlier = Entry(n: 1, at: 1_000, .prompt("Earlier"))
        let shown = try await ConversationStreamTests.shown([earlier, Entry(n: 2, .reply("r2"))])
        let (link, stream) = (shown.link, shown.stream)
        link.host(SessionDialogTests.state(Self.session(.idle)))
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(stream.workingSince == 1_000)
        let before = Date().timeIntervalSince1970 * 1000
        try await Self.said(shown, "Add a test", number: 1)
        link.host(SessionDialogTests.state(Self.session(.running)))
        let after = Date().timeIntervalSince1970 * 1000
        let since = try #require(stream.workingSince)
        #expect(since >= before && since <= after, "\(since) not between \(before) and \(after)")
        // The connection must have taken in "running" first, or the next prompt counts as the one that started it.
        try await ConversationStreamTests.settle(shown.connection, link)
        // A prompt said while Claude works waits its turn: the line still counts from the one that started it.
        try await Self.said(shown, "Then commit", number: 2)
        #expect(stream.workingSince == since)
        // Its entry in, the line counts from the transcript's time.
        link.host(.chat(ChatUpdate(id: "t1", conversation: "c1", entries: [Entry(n: 3, at: 5_000, .prompt("Add a test"))])))
        #expect(await eventually { stream.pendingPrompts.map(\.text) == ["Then commit"] })
        #expect(stream.workingSince == 5_000)
    }

    static func session(_ state: SessionState, detail: String? = nil) -> Session {
        Session(id: "t1", project: "p1", title: "Refactor", claude: true, state: state, createdAt: 1, detail: detail)
    }

    @Test("a slash command is a prompt too")
    func aSlashCommandIsAPromptToo() async throws {
        let shown = try await Self.shown()
        let (task, rid) = try await Self.startSay(shown, "/model")
        #expect(shown.stream.pendingPrompts.first?.isCommand == true)
        shown.link.host(.ok(rid: rid))
        try await task.value
        shown.link.host(.chat(Self.prompt(3, "/model")))
        #expect(await eventually { shown.stream.pendingPrompts.isEmpty })
    }

    @Test("a prompt entry that arrives before the ok confirms it too")
    func entryBeforeTheOk() async throws {
        let shown = try await Self.shown()
        let (task, rid) = try await Self.startSay(shown, "Go")
        shown.link.host(.chat(Self.prompt(3, "Go")))
        #expect(await eventually { shown.stream.pendingPrompts.isEmpty })
        shown.link.host(.ok(rid: rid))
        try await task.value
        #expect(shown.stream.pendingPrompts.isEmpty)
    }

    @Test("refusals give the text back and leave no pending prompt")
    func refusalsGiveTheTextBack() async throws {
        let refusals: [(HostMessage.ErrorCode, String)] = [
            (.busy, "Text is typed in Claude's prompt on the computer."),
            (.busy, "Answer Claude's request first."),
            (.busy, "Claude's prompt isn't on screen."),
            (.failed, "The text didn't reach Claude's prompt."),
        ]
        for (code, message) in refusals {
            let shown = try await Self.shown()
            let (task, rid) = try await Self.startSay(shown, "hello")
            shown.link.host(.error(rid: rid, code: code, message: message))
            await #expect(throws: SayError.refused(message)) { try await task.value }
            #expect(shown.stream.pendingPrompts.isEmpty)
            #expect(shown.stream.leftOnComputer == nil)
        }
    }

    @Test("a dialog midway leaves the text on the computer until the next say")
    func aDialogMidwayLeavesTheTextOnTheComputer() async throws {
        let shown = try await Self.shown()
        let (task, rid) = try await Self.startSay(shown, "hello")
        shown.link.host(.error(rid: rid, code: .busy, message: Self.meanwhile))
        await #expect(throws: SayError.leftInClaudesPrompt(Self.meanwhile)) { try await task.value }
        #expect(shown.stream.pendingPrompts.isEmpty)
        #expect(shown.stream.leftOnComputer == Self.meanwhile)

        let (again, rid2) = try await Self.startSay(shown, "hello", number: 2)
        #expect(shown.stream.leftOnComputer == nil)
        shown.link.host(.ok(rid: rid2))
        try await again.value

        shown.stream.dismissLeftOnComputer()
        #expect(shown.stream.leftOnComputer == nil)
    }

    @Test("the limits are checked before anything is sent")
    func limitsAreChecked() async throws {
        let shown = try await Self.shown()
        await #expect(throws: SayError.empty) { try await shown.stream.say("   ") }
        await #expect(throws: SayError.tooLong) { try await shown.stream.say(String(repeating: "é", count: 8193)) }
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        #expect(Self.says(shown.link).isEmpty)
        #expect(shown.stream.pendingPrompts.isEmpty)

        let (full, rid) = try await Self.startSay(shown, String(repeating: "a", count: 16384))
        shown.link.host(.ok(rid: rid))
        try await full.value
        let (lines, rid2) = try await Self.startSay(shown, "a\r\nb", number: 2)
        #expect(Self.says(shown.link)[1].text == "a\nb")
        shown.link.host(.ok(rid: rid2))
        try await lines.value
    }

    @Test("stop sends stop; the computer's refusal passes through")
    func stopSendsStop() async throws {
        let shown = try await Self.shown()
        let stream = shown.stream
        let task = Task { try await stream.stop() }
        #expect(await eventually { shown.link.sent.contains { if case .stop = $0 { true } else { false } } })
        guard case .stop(let rid, "t1")? = shown.link.sent.last else {
            Issue.record("expected stop, got \(shown.link.sent)")
            return
        }
        shown.link.host(.error(rid: rid, code: .invalid, message: "Claude isn't working."))
        await #expect(throws: RequestError.host(code: .invalid, message: "Claude isn't working.")) {
            try await task.value
        }
    }

    @Test("saying while the computer is not online throws and leaves nothing pending")
    func offlineSayThrows() async throws {
        let factory = ScriptedLinkFactory()
        let connection = ComputerConnectionTests.connection(factory)
        let stream = connection.openConversation("t1")
        await #expect(throws: RequestError.notConnected) { try await stream.say("hello") }
        #expect(stream.pendingPrompts.isEmpty)
    }

    @Test("a new conversation drops the prompts already sent")
    func aNewConversationDropsSentPrompts() async throws {
        let shown = try await Self.shown()
        let (task, rid) = try await Self.startSay(shown, "hello")
        shown.link.host(.ok(rid: rid))
        try await task.value
        #expect(shown.stream.pendingPrompts.count == 1)
        shown.link.host(.chat(ChatUpdate(id: "t1", conversation: "c2", entries: ConversationStreamTests.replies(1...1))))
        #expect(await eventually { shown.stream.conversation == "c2" })
        #expect(shown.stream.pendingPrompts.isEmpty)
    }

    @Test("a prompt still being sent when the conversation changes is confirmed by the new conversation's entries")
    func aSendingPromptSurvivesANewConversation() async throws {
        let shown = try await Self.shown()
        let (task, rid) = try await Self.startSay(shown, "hello")
        // `/clear`: the new conversation counts from 1, below the last entry shown before.
        shown.link.host(.chat(ChatUpdate(id: "t1", conversation: "c2", entries: ConversationStreamTests.replies(1...1))))
        #expect(await eventually { shown.stream.conversation == "c2" })
        #expect(shown.stream.pendingPrompts.count == 1)
        shown.link.host(.ok(rid: rid))
        try await task.value
        shown.link.host(.chat(ChatUpdate(id: "t1", conversation: "c2", entries: [Entry(n: 2, .prompt("hello"))])))
        #expect(await eventually { shown.stream.pendingPrompts.isEmpty })
    }

    @Test("an older page of another conversation drops the sent prompts too")
    func anOlderPageOfANewConversationDropsSentPrompts() async throws {
        let shown = try await ConversationStreamTests.shown(ConversationStreamTests.replies(10...12))
        let (task, rid) = try await Self.startSay(shown, "hello")
        shown.link.host(.ok(rid: rid))
        try await task.value
        #expect(shown.stream.pendingPrompts.count == 1)
        shown.stream.loadOlder()
        let older = try await ConversationStreamTests.follow(2, on: shown.link)
        shown.link.host(.chat(ChatUpdate(id: "t1", rid: older.rid, conversation: "c2",
                                         entries: ConversationStreamTests.replies(4...9))))
        #expect(await eventually { shown.stream.phase == .loading })
        #expect(shown.stream.pendingPrompts.isEmpty)
    }

    // MARK: Leaving the session

    @Test("a prompt on its way keeps its stream following once its screen goes: back on the session, it is still there")
    func aPromptOnItsWayOutlivesItsScreen() async throws {
        let shown = try await Self.shown()
        let (connection, link, stream) = (shown.connection, shown.link, shown.stream)
        try await Self.said(shown, "Run the tests", number: 1)
        connection.closeConversation(stream)
        try await ConversationStreamTests.settle(connection, link)
        #expect(!link.sent.contains(.unfollow(id: "t1")))
        let again = connection.openConversation("t1")
        #expect(again === stream)
        #expect(again.waitingPrompts.map(\.text) == ["Run the tests"])
        #expect(again.waitingPrompts.map(\.state) == [.sent])
        // Its entry comes; shown again, the stream follows on as any open one, never asked again.
        link.host(.chat(Self.prompt(3, "Run the tests")))
        #expect(await eventually { again.pendingPrompts.isEmpty })
        try await ConversationStreamTests.settle(connection, link)
        #expect(!link.sent.contains(.unfollow(id: "t1")))
        #expect(ConversationStreamTests.follows(link).count == 1)
    }

    @Test("a prompt still being sent when its screen goes keeps the stream too")
    func aSendingPromptOutlivesItsScreen() async throws {
        let shown = try await Self.shown()
        let (task, rid) = try await Self.startSay(shown, "Run the tests")
        shown.connection.closeConversation(shown.stream)
        shown.link.host(.ok(rid: rid))
        try await task.value
        #expect(shown.connection.openConversation("t1") === shown.stream)
        #expect(shown.stream.waitingPrompts.map(\.state) == [.sent])
    }

    @Test("once the prompt left behind is in the transcript, its stream stops following")
    func aLeftStreamStopsOnceItsPromptIsIn() async throws {
        let shown = try await Self.shown()
        let (connection, link, stream) = (shown.connection, shown.link, shown.stream)
        try await Self.said(shown, "Run the tests", number: 1)
        connection.closeConversation(stream)
        link.host(.chat(Self.prompt(3, "Run the tests")))
        #expect(await eventually { link.sent.last == .unfollow(id: "t1") })
        #expect(stream.pendingPrompts.isEmpty)
        let next = connection.openConversation("t1")
        #expect(next !== stream)
        #expect(next.pendingPrompts.isEmpty)
    }

    @Test("a prompt left behind that the computer refuses lets its stream go")
    func aRefusedPromptLetsItsStreamGo() async throws {
        let shown = try await Self.shown()
        let (task, rid) = try await Self.startSay(shown, "Run the tests")
        shown.connection.closeConversation(shown.stream)
        shown.link.host(.error(rid: rid, code: .busy, message: "Claude's prompt isn't on screen."))
        await #expect(throws: SayError.refused("Claude's prompt isn't on screen.")) { try await task.value }
        #expect(await eventually { shown.link.sent.last == .unfollow(id: "t1") })
        #expect(shown.connection.openConversation("t1") !== shown.stream)
    }

    @Test("a prompt Claude finished without while its session was left says so when the session is opened again")
    func aMissingPromptIsSaidOnReturn() async throws {
        let shown = try await SessionDialogTests.shown()
        let (connection, link, stream) = (shown.connection, shown.link, shown.stream)
        link.host(SessionDialogTests.state(Self.session(.running)))
        try await Self.said(shown, "Add a test", number: 1)
        connection.closeConversation(stream)
        // Done, and the transcript never had it: the stream goes, and its notice waits for the session's next visit.
        link.host(SessionDialogTests.state(Self.session(.done)))
        #expect(await eventually { link.sent.last == .unfollow(id: "t1") })
        let next = connection.openConversation("t1")
        #expect(next !== stream)
        #expect(next.missingPrompts.map(\.text) == ["Add a test"])
        let follow = try await ConversationStreamTests.follow(2, on: link)
        link.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1",
                                   entries: ConversationStreamTests.replies(1...4))))
        #expect(await eventually { next.phase == .live })
        #expect(next.missingPrompts.map(\.text) == ["Add a test"])
        // Left again without dismissing it: it is there the visit after.
        connection.closeConversation(next)
        let third = connection.openConversation("t1")
        #expect(third.missingPrompts.map(\.text) == ["Add a test"])
        third.dismissMissing(try #require(third.missingPrompts.first).id)
        #expect(third.pendingPrompts.isEmpty)
        connection.closeConversation(third)
        #expect(connection.openConversation("t1").pendingPrompts.isEmpty)
    }

    @Test("a notice carried to the session's next visit goes when its entry comes after all")
    func aCarriedNoticeGoesWithItsEntry() async throws {
        let shown = try await SessionDialogTests.shown()
        let (connection, link, stream) = (shown.connection, shown.link, shown.stream)
        link.host(SessionDialogTests.state(Self.session(.running)))
        try await Self.said(shown, "Add a test", number: 1)
        connection.closeConversation(stream)
        link.host(SessionDialogTests.state(Self.session(.done)))
        #expect(await eventually { link.sent.last == .unfollow(id: "t1") })
        let next = connection.openConversation("t1")
        let follow = try await ConversationStreamTests.follow(2, on: link)
        link.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1",
                                   entries: ConversationStreamTests.replies(1...2) + [Entry(n: 3, .prompt("Add a test"))])))
        #expect(await eventually { next.phase == .live })
        #expect(next.pendingPrompts.isEmpty)
    }

    @Test("a carried notice counts from where it was said in the same conversation; in another, its words alone tell",
          arguments: [("c1", true), ("c2", false)])
    func aCarriedNoticeCountsFromWhereItWasSaid(conversation: String, stays: Bool) async throws {
        let shown = try await SessionDialogTests.shown()
        let (connection, link, stream) = (shown.connection, shown.link, shown.stream)
        link.host(SessionDialogTests.state(Self.session(.running)))
        try await Self.said(shown, "Add a test", number: 1)
        connection.closeConversation(stream)
        link.host(SessionDialogTests.state(Self.session(.done)))
        #expect(await eventually { link.sent.last == .unfollow(id: "t1") })
        let next = connection.openConversation("t1")
        let follow = try await ConversationStreamTests.follow(2, on: link)
        // An entry with its words, but from before it was said (entry 2 was the last shown then).
        link.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: conversation,
                                   entries: [Entry(n: 1, .prompt("Add a test")), Entry(n: 2, .reply("Done."))])))
        #expect(await eventually { next.phase == .live })
        #expect(next.missingPrompts.map(\.text) == (stays ? ["Add a test"] : []))
    }

    @Test("a stream left with a prompt on its way goes once its session ends")
    func aLeftStreamGoesWithItsSession() async throws {
        let shown = try await SessionDialogTests.shown()
        let (connection, link, stream) = (shown.connection, shown.link, shown.stream)
        link.host(SessionDialogTests.state(Self.session(.running)))
        try await Self.said(shown, "Add a test", number: 1)
        connection.closeConversation(stream)
        link.host(.state(projects: ComputerConnectionTests.projects, sessions: [], resumables: []))
        #expect(await eventually { link.sent.last == .unfollow(id: "t1") })
        #expect(connection.openConversation("t1") !== stream)
    }
}
