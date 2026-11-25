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
            guard case .say(let rid, "t1", let text) = message else { return nil }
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
}
