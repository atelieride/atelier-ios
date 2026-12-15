import Foundation
import Testing
@testable import AtelierCore

@MainActor
@Suite("The session's dialog")
struct SessionDialogTests {
    typealias Shown = ConversationStreamTests.Shown

    static let timing = DialogTiming(reread: .milliseconds(10), rereadTries: 2, afterCommand: .milliseconds(10),
                                     missingAfter: .milliseconds(150))

    /// Claude Code's Bash permission as the computer reads it: option 3 takes text, option 4 can be amended.
    static let bash = DialogScreen(
        id: "t1", ask: "a1.Pg3x_9Qz", kind: .permission, rows: ["Bash command", "touch x"],
        options: [.init(n: 1, label: "Yes"), .init(n: 2, label: "Yes, and don't ask again"),
                  .init(n: 3, label: "Type here", field: true), .init(n: 4, label: "No", amend: true)],
        entry: 5)

    /// One of Claude's questions, whose option 3 takes text.
    static let question = DialogScreen(
        id: "t1", ask: "a1.Pg3x_9Qz", kind: .question, rows: ["Which fruit?"],
        options: [.init(n: 1, label: "Apple"), .init(n: 2, label: "Pear"),
                  .init(n: 3, label: "Type something.", field: true)])

    static let menu = DialogScreen(id: "t1", kind: .menu, rows: ["Agents", "Create new agent"])
    static let trust = DialogScreen(id: "t1", kind: .menu, rows: ["Do you trust the files in this folder?"], trust: true)
    static let answerInTheTerminal = "Answer in the terminal"

    static func waiting(ask: String = "a1", for kind: WaitingFor = .permission) -> Session {
        Session(id: "t1", project: "p1", title: "Refactor", claude: true, state: .waiting, waitingFor: kind, createdAt: 1,
                ask: ask)
    }

    static func running() -> Session {
        Session(id: "t1", project: "p1", title: "Refactor", claude: true, state: .running, createdAt: 1)
    }

    static func starting(_ starting: Bool) -> Session {
        Session(id: "t1", project: "p1", title: "Notes", claude: true, state: .idle, createdAt: 1, starting: starting)
    }

    static func state(_ session: Session) -> HostMessage {
        .state(projects: ComputerConnectionTests.projects, sessions: [session], resumables: [])
    }

    static func connection(_ factory: ScriptedLinkFactory) -> ComputerConnection {
        ComputerConnection(
            record: VaultRecord(computer: ComputerConnectionTests.computer, deviceKey: Data(repeating: 1, count: 32)),
            factory: factory, deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"),
            backoff: Backoff(base: 0.02, cap: 0.05), requestTimeout: .seconds(2), dialogTiming: timing,
            onComputerChanged: { _ in })
    }

    static func online() async throws -> (ComputerConnection, ScriptedLink, ScriptedLinkFactory) {
        let factory = ScriptedLinkFactory()
        let connection = Self.connection(factory)
        connection.start()
        let link = try #require(await factory.link(1))
        link.comeOnline()
        #expect(await eventually { connection.status == .online })
        return (connection, link, factory)
    }

    /// t1 followed and live with the fast timing; `first` arrives before the conversation opens.
    static func shown(pending: Bool = false, first: HostMessage? = nil) async throws -> Shown {
        let (connection, link, factory) = try await online()
        if let first {
            link.host(first)
            try await ConversationStreamTests.settle(connection, link)
        }
        let stream = connection.openConversation("t1")
        let follow = try await ConversationStreamTests.follow(1, on: link)
        link.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1",
                                   entries: pending ? [] : ConversationStreamTests.replies(1...2), start: pending,
                                   pending: pending)))
        #expect(await eventually { stream.phase == .live })
        return Shown(connection: connection, link: link, factory: factory, stream: stream)
    }

    /// t1 waits, and its card shows `screen`, read once.
    static func card(_ screen: DialogScreen = bash, waiting session: Session = waiting()) async throws -> Shown {
        let shown = try await shown()
        shown.link.host(state(session))
        let rid = try await read(1, on: shown.link)
        shown.link.host(.dialog(rid: rid, screen: screen))
        #expect(await eventually { shown.stream.dialog.card == .answer(screen) })
        return shown
    }

    /// The request ids of the dialog reads sent so far.
    static func reads(_ link: ScriptedLink) -> [Int] {
        link.sent.compactMap { if case .readDialog(let rid, "t1") = $0 { rid } else { nil } }
    }

    /// Waits for the link's `number`-th dialog read (from 1); returns its request id.
    static func read(_ number: Int, on link: ScriptedLink) async throws -> Int {
        #expect(await eventually { reads(link).count >= number })
        let all = reads(link)
        try #require(all.count >= number)
        return all[number - 1]
    }

    static func chooses(_ link: ScriptedLink) -> [(rid: Int, message: DeviceMessage)] {
        link.sent.compactMap { message in
            guard case .choose(let rid, _, _, _, _, _) = message else { return nil }
            return (rid: rid, message: message)
        }
    }

    /// Waits for the link's `number`-th choose (from 1).
    static func choice(_ number: Int, on link: ScriptedLink) async throws -> (rid: Int, message: DeviceMessage) {
        #expect(await eventually { chooses(link).count >= number })
        let all = chooses(link)
        try #require(all.count >= number)
        return all[number - 1]
    }

    static func escapes(_ link: ScriptedLink) -> [Int] {
        link.sent.compactMap { if case .escape(let rid, "t1") = $0 { rid } else { nil } }
    }

    static func escape(_ number: Int, on link: ScriptedLink) async throws -> Int {
        #expect(await eventually { escapes(link).count >= number })
        let all = escapes(link)
        try #require(all.count >= number)
        return all[number - 1]
    }

    /// Says `text` and lets the computer take it.
    static func say(_ text: String, on shown: Shown) async throws {
        let before = ConversationPromptTests.says(shown.link).count
        let stream = shown.stream
        let task = Task { try await stream.say(text) }
        #expect(await eventually { ConversationPromptTests.says(shown.link).count > before })
        let says = ConversationPromptTests.says(shown.link)
        try #require(says.count > before)
        shown.link.host(.ok(rid: says[before].rid))
        try await task.value
    }

    /// `/agents` opens its menu: the `number`-th read finds it.
    static func openMenu(_ shown: Shown, read number: Int) async throws {
        try await say("/agents", on: shown)
        let rid = try await read(number, on: shown.link)
        shown.link.host(.dialog(rid: rid, screen: menu))
        #expect(await eventually { shown.stream.dialog.card == .terminal(.menu) })
    }

    @Test("a wait is read once, and again for a new request")
    func aWaitIsReadOnce() async throws {
        let shown = try await Self.shown()
        let dialog = shown.stream.dialog
        shown.link.host(Self.state(Self.waiting()))
        let rid = try await Self.read(1, on: shown.link)
        #expect(dialog.card == .none)
        shown.link.host(.dialog(rid: rid, screen: Self.bash))
        #expect(await eventually { dialog.card == .answer(Self.bash) })

        shown.link.host(Self.state(Self.waiting()))
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        #expect(Self.reads(shown.link).count == 1)
        #expect(dialog.card == .answer(Self.bash))

        // Another request: the card answered the one before, so it goes until the new one is read.
        shown.link.host(Self.state(Self.waiting(ask: "a2")))
        _ = try await Self.read(2, on: shown.link)
        #expect(dialog.card == .none)
    }

    @Test("a session already waiting when its conversation opens is read once the conversation shows")
    func aWaitBeforeTheConversationOpens() async throws {
        let (connection, link, _) = try await Self.online()
        link.host(Self.state(Self.waiting()))
        try await ConversationStreamTests.settle(connection, link)
        let stream = connection.openConversation("t1")
        let follow = try await ConversationStreamTests.follow(1, on: link)
        try await ConversationStreamTests.settle(connection, link)
        #expect(Self.reads(link).isEmpty)

        link.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1",
                                   entries: ConversationStreamTests.replies(1...2))))
        let rid = try await Self.read(1, on: link)
        link.host(.dialog(rid: rid, screen: Self.bash))
        #expect(await eventually { stream.dialog.card == .answer(Self.bash) })
        try await ConversationStreamTests.settle(connection, link)
        #expect(Self.reads(link).count == 1)
    }

    @Test("choosing repeats the dialog's ask, the option's number and its label")
    func choosingRepeatsAskNumberAndLabel() async throws {
        let shown = try await Self.card()
        let dialog = shown.stream.dialog
        dialog.choose(Self.bash.options[0])
        #expect(dialog.busy == .choosing(1))
        let choice = try await Self.choice(1, on: shown.link)
        #expect(choice.message == .choose(rid: choice.rid, id: "t1", ask: "a1.Pg3x_9Qz", n: 1, label: "Yes"))
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        #expect(dialog.busy == .choosing(1))
        #expect(Self.reads(shown.link).count == 1)

        shown.link.host(.ok(rid: choice.rid))
        #expect(await eventually { dialog.busy == nil })
        // The session still waits: its dialog is read again for what comes next.
        _ = try await Self.read(2, on: shown.link)
    }

    @Test("a double tap chooses once")
    func doubleTapChoosesOnce() async throws {
        let shown = try await Self.card()
        let dialog = shown.stream.dialog
        dialog.choose(Self.bash.options[0])
        dialog.choose(Self.bash.options[0])
        dialog.choose(Self.bash.options[1])
        let choice = try await Self.choice(1, on: shown.link)
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        #expect(Self.chooses(shown.link).count == 1)
        #expect(dialog.busy == .choosing(1))
        shown.link.host(.ok(rid: choice.rid))
        #expect(await eventually { dialog.busy == nil })
    }

    @Test("after an answer the dialog is read until its ask changes, or shown as it is after the tries")
    func theNextPageHasANewAsk() async throws {
        let shown = try await Self.card()
        let (link, dialog) = (shown.link, shown.stream.dialog)
        dialog.choose(Self.bash.options[0])
        let first = try await Self.choice(1, on: link)
        link.host(.ok(rid: first.rid))

        // The page answered is still drawn: read again.
        let second = try await Self.read(2, on: link)
        link.host(.dialog(rid: second, screen: Self.bash))
        let third = try await Self.read(3, on: link)
        #expect(dialog.card == .answer(Self.bash))
        var next = Self.bash
        next.ask = "a1.Nx7pQ2aB"
        next.rows = ["Second question"]
        link.host(.dialog(rid: third, screen: next))
        #expect(await eventually { dialog.card == .answer(next) })

        // Only the answered page, every time: shown once the tries are spent.
        dialog.choose(next.options[0])
        let again = try await Self.choice(2, on: link)
        link.host(.ok(rid: again.rid))
        let fourth = try await Self.read(4, on: link)
        var redrawn = next
        redrawn.rows = ["Second question", "redrawn"]
        link.host(.dialog(rid: fourth, screen: redrawn))
        let fifth = try await Self.read(5, on: link)
        #expect(dialog.card == .answer(next))
        var last = next
        last.rows = ["Second question", "drawn again"]
        link.host(.dialog(rid: fifth, screen: last))
        #expect(await eventually { dialog.card == .answer(last) })
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.reads(link).count == 5)
    }

    @Test("the computer's refusals of a choice")
    func refusalsOfAChoice() async throws {
        let shown = try await Self.card()
        let (link, dialog) = (shown.link, shown.stream.dialog)

        // Another dialog than the card's: said, and read again.
        dialog.choose(Self.bash.options[0])
        let changed = try await Self.choice(1, on: link)
        link.host(.error(rid: changed.rid, code: .busy, message: "The request changed"))
        #expect(await eventually { dialog.problem == .host(code: .busy, message: "The request changed") })
        let second = try await Self.read(2, on: link)
        #expect(dialog.card == .answer(Self.bash))
        link.host(.dialog(rid: second, screen: Self.bash))
        try await ConversationStreamTests.settle(shown.connection, link)

        // Answered elsewhere at this moment: said, read again after a moment.
        dialog.choose(Self.bash.options[0])
        #expect(dialog.problem == nil)
        let answering = try await Self.choice(2, on: link)
        link.host(.error(rid: answering.rid, code: .busy, message: "This request is being answered"))
        #expect(await eventually { dialog.problem == .host(code: .busy, message: "This request is being answered") })
        let third = try await Self.read(3, on: link)
        link.host(.dialog(rid: third, screen: Self.bash))
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.reads(link).count == 3)

        // Answered already: the card goes, and the dialog is read again.
        dialog.choose(Self.bash.options[0])
        let answered = try await Self.choice(3, on: link)
        link.host(.error(rid: answered.rid, code: .busy, message: "This request was answered already"))
        #expect(await eventually { dialog.card == .none })
        #expect(dialog.problem == nil)
        let fourth = try await Self.read(4, on: link)
        link.host(.dialog(rid: fourth, screen: Self.bash))
        #expect(await eventually { dialog.card == .answer(Self.bash) })

        // Only the terminal can answer it.
        dialog.choose(Self.bash.options[0])
        let terminal = try await Self.choice(4, on: link)
        link.host(.error(rid: terminal.rid, code: .invalid, message: Self.answerInTheTerminal))
        #expect(await eventually { dialog.card == .terminal(.refused(Self.answerInTheTerminal)) })
        #expect(dialog.busy == nil)

        // Keys that stopped midway.
        let failed = "The answer didn't go through. Open the terminal."
        var second2 = Self.bash
        second2.ask = "a2.Pg3x_9Qz"
        link.host(Self.state(Self.waiting(ask: "a2")))
        let fifth = try await Self.read(5, on: link)
        link.host(.dialog(rid: fifth, screen: second2))
        #expect(await eventually { dialog.card == .answer(second2) })
        dialog.choose(second2.options[0])
        let stopped = try await Self.choice(5, on: link)
        link.host(.error(rid: stopped.rid, code: .failed, message: failed))
        #expect(await eventually { dialog.card == .terminal(.refused(failed)) })

        // An option that needs text: said on the card, which stays.
        var third3 = Self.bash
        third3.ask = "a3.Pg3x_9Qz"
        link.host(Self.state(Self.waiting(ask: "a3")))
        let sixth = try await Self.read(6, on: link)
        link.host(.dialog(rid: sixth, screen: third3))
        #expect(await eventually { dialog.card == .answer(third3) })
        dialog.choose(third3.options[1])
        let needsText = try await Self.choice(6, on: link)
        link.host(.error(rid: needsText.rid, code: .invalid, message: "This option needs text."))
        #expect(await eventually { dialog.problem == .host(code: .invalid, message: "This option needs text.") })
        #expect(dialog.card == .answer(third3))
        #expect(dialog.busy == nil)
    }

    @Test("a field takes the composer's text, as one line")
    func aFieldTakesTheComposersText() async throws {
        let shown = try await Self.card(Self.question, waiting: Self.waiting(for: .question))
        let (link, dialog) = (shown.link, shown.stream.dialog)
        let typeSomething = Self.question.options[2]
        dialog.arm(typeSomething)
        #expect(dialog.field == SessionDialog.Field(option: typeSomething, amends: false, placeholder: "Type something."))
        let mango = Task { try await dialog.send("Mango") }
        let first = try await Self.choice(1, on: link)
        #expect(first.message == .choose(rid: first.rid, id: "t1", ask: "a1.Pg3x_9Qz", n: 3, label: "Type something.",
                                         text: "Mango"))
        #expect(dialog.busy == .choosing(3))
        link.host(.ok(rid: first.rid))
        try await mango.value
        #expect(dialog.field == nil)

        var next = Self.question
        next.ask = "a1.Nx7pQ2aB"
        let rid = try await Self.read(2, on: link)
        link.host(.dialog(rid: rid, screen: next))
        #expect(await eventually { dialog.card == .answer(next) })

        // Choosing a field arms it: nothing goes until its text.
        dialog.choose(next.options[2])
        #expect(dialog.field?.option == next.options[2])
        await #expect(throws: SayError.empty) { try await dialog.send("  \n ") }
        await #expect(throws: SayError.tooLong) { try await dialog.send(String(repeating: "a", count: 4097)) }
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.chooses(link).count == 1)

        let lines = Task { try await dialog.send("two\nlines") }
        let second = try await Self.choice(2, on: link)
        #expect(second.message == .choose(rid: second.rid, id: "t1", ask: "a1.Nx7pQ2aB", n: 3, label: "Type something.",
                                          text: "two lines"))
        link.host(.ok(rid: second.rid))
        try await lines.value
    }

    @Test("No can be amended with what Claude should do differently, or chosen as it is")
    func amendTheNo() async throws {
        let shown = try await Self.card()
        let (link, dialog) = (shown.link, shown.stream.dialog)
        #expect(dialog.amendOptions.map(\.n) == [4])
        let no = Self.bash.options[3]
        dialog.armAmend(no)
        #expect(dialog.field == SessionDialog.Field(option: no, amends: true,
                                                    placeholder: "No, and tell Claude what to do differently"))
        let amending = Task { try await dialog.send("Use the staging database") }
        let first = try await Self.choice(1, on: link)
        #expect(first.message == .choose(rid: first.rid, id: "t1", ask: "a1.Pg3x_9Qz", n: 4, label: "No",
                                         text: "Use the staging database"))
        link.host(.ok(rid: first.rid))
        try await amending.value

        var next = Self.bash
        next.ask = "a1.Nx7pQ2aB"
        let rid = try await Self.read(2, on: link)
        link.host(.dialog(rid: rid, screen: next))
        #expect(await eventually { dialog.card == .answer(next) })
        dialog.choose(next.options[3])
        let plain = try await Self.choice(2, on: link)
        #expect(plain.message == .choose(rid: plain.rid, id: "t1", ask: "a1.Nx7pQ2aB", n: 4, label: "No"))
        #expect(dialog.field == nil)
        link.host(.ok(rid: plain.rid))

        let asked = try await Self.card(Self.question, waiting: Self.waiting(for: .question))
        #expect(asked.stream.dialog.amendOptions.isEmpty)
    }

    @Test("what only the terminal can answer")
    func theTerminalAnswers() async throws {
        let shown = try await Self.shown()
        let (link, dialog) = (shown.link, shown.stream.dialog)
        var several = Self.question
        several.ask = "a3.x"
        several.several = true
        var noAsk = Self.question
        noAsk.ask = nil
        let other = DialogScreen(id: "t1", ask: "a5.x", kind: .other("wizard"), options: [.init(n: 1, label: "Next")])
        let refused = SessionDialog.Card.terminal(.refused(Self.answerInTheTerminal))
        // nil: the computer can't read a dialog.
        let cases: [(DialogScreen?, SessionDialog.Card)] = [
            (Self.menu, .terminal(.menu)), (Self.trust, .terminal(.trust)), (several, .terminal(.several)),
            (noAsk, refused), (other, refused), (nil, refused),
        ]
        for (index, (screen, card)) in cases.enumerated() {
            link.host(Self.state(Self.waiting(ask: "a\(index + 1)", for: .question)))
            let rid = try await Self.read(index + 1, on: link)
            if let screen {
                link.host(.dialog(rid: rid, screen: screen))
            } else {
                link.host(.error(rid: rid, code: .invalid, message: Self.answerInTheTerminal))
            }
            #expect(await eventually { dialog.card == card }, "case \(index + 1)")
        }
    }

    @Test("a menu closes from here")
    func closeTheMenu() async throws {
        let shown = try await Self.shown()
        let (link, dialog) = (shown.link, shown.stream.dialog)
        try await Self.openMenu(shown, read: 1)
        dialog.closeMenu()
        #expect(dialog.busy == .closingMenu)
        let first = try await Self.escape(1, on: link)
        link.host(.ok(rid: first))
        #expect(await eventually { dialog.card == .none })
        #expect(dialog.busy == nil)

        // Closed on the computer already.
        try await Self.openMenu(shown, read: 2)
        dialog.closeMenu()
        let second = try await Self.escape(2, on: link)
        link.host(.error(rid: second, code: .invalid, message: "No menu to close."))
        #expect(await eventually { dialog.card == .none })
        #expect(dialog.problem == nil)

        try await Self.openMenu(shown, read: 3)
        dialog.closeMenu()
        let third = try await Self.escape(3, on: link)
        link.host(.error(rid: third, code: .invalid, message: Self.answerInTheTerminal))
        #expect(await eventually { dialog.card == .terminal(.refused(Self.answerInTheTerminal)) })
        #expect(dialog.busy == nil)
    }

    @Test("a slash command's screen is read once, a prompt's not at all")
    func aSlashCommandReadsOnce() async throws {
        let shown = try await Self.shown()
        let (link, dialog) = (shown.link, shown.stream.dialog)
        try await Self.say("hello", on: shown)
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.reads(link).isEmpty)

        try await Self.openMenu(shown, read: 1)
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.reads(link).count == 1)

        // A command that opens nothing the computer can read: no card.
        try await Self.say("/model", on: shown)
        let rid = try await Self.read(2, on: link)
        link.host(.error(rid: rid, code: .invalid, message: Self.answerInTheTerminal))
        #expect(await eventually { dialog.card == .none })
    }

    @Test("a conversation with no transcript yet reads the dialog once, and again once its session has started")
    func aPendingConversationReadsOnce() async throws {
        let shown = try await Self.shown(pending: true, first: Self.state(Self.starting(true)))
        let (link, dialog) = (shown.link, shown.stream.dialog)
        let first = try await Self.read(1, on: link)
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.reads(link).count == 1)
        link.host(.dialog(rid: first, screen: Self.trust))
        #expect(await eventually { dialog.card == .terminal(.trust) })

        link.host(Self.state(Self.starting(false)))
        let second = try await Self.read(2, on: link)
        link.host(.error(rid: second, code: .invalid, message: Self.answerInTheTerminal))
        #expect(await eventually { dialog.card == .none })
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.reads(link).count == 2)
    }

    @Test("a prompt that found a dialog on its way reads the dialog")
    func aTextLeftOnTheComputerReadsTheDialog() async throws {
        let shown = try await Self.shown()
        shown.link.host(Self.state(Self.running()))
        let (task, rid) = try await ConversationPromptTests.startSay(shown, "hello")
        shown.link.host(.error(rid: rid, code: .busy, message: ConversationPromptTests.meanwhile))
        await #expect(throws: SayError.leftInClaudesPrompt(ConversationPromptTests.meanwhile)) { try await task.value }
        _ = try await Self.read(1, on: shown.link)
    }

    @Test("a read answered after the wait ended shows nothing")
    func lateReadAfterTheWaitShowsNothing() async throws {
        let shown = try await Self.shown()
        shown.link.host(Self.state(Self.waiting()))
        let rid = try await Self.read(1, on: shown.link)
        shown.link.host(Self.state(Self.running()))
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        shown.link.host(.dialog(rid: rid, screen: Self.bash))
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        #expect(shown.stream.dialog.card == .none)
        #expect(Self.reads(shown.link).count == 1)
    }

    @Test("the card goes when the wait ends, with an armed field")
    func theWaitEnds() async throws {
        let shown = try await Self.card()
        let dialog = shown.stream.dialog
        dialog.armAmend(Self.bash.options[3])
        #expect(dialog.field != nil)
        shown.link.host(Self.state(Self.running()))
        #expect(await eventually { dialog.card == .none })
        #expect(dialog.field == nil)
    }

    @Test("a link lost during a choice leaves nothing busy; online again the wait is read")
    func offlineTapLeavesNothingStuck() async throws {
        let shown = try await Self.card()
        let dialog = shown.stream.dialog
        dialog.choose(Self.bash.options[0])
        _ = try await Self.choice(1, on: shown.link)
        shown.link.emit(.closed(.network("lost")))
        #expect(await eventually { dialog.busy == nil })

        let next = try #require(await shown.factory.link(2))
        next.comeOnline()
        let follow = try await ConversationStreamTests.follow(1, on: next)
        next.host(Self.state(Self.waiting()))
        next.host(.chat(ChatUpdate(id: "t1", rid: follow.rid, conversation: "c1",
                                   entries: ConversationStreamTests.replies(1...2))))
        let rid = try await Self.read(1, on: next)
        next.host(.dialog(rid: rid, screen: Self.bash))
        #expect(await eventually { dialog.card == .answer(Self.bash) })
        // The answer lost with the link says nothing on the card read again: it can be tapped again.
        #expect(dialog.problem == nil)
        dialog.choose(Self.bash.options[0])
        _ = try await Self.choice(1, on: next)
    }

    @Test("the page just answered takes no tap until the next one shows")
    func anAnsweredPageTakesNoTap() async throws {
        let shown = try await Self.card()
        let (link, dialog) = (shown.link, shown.stream.dialog)
        dialog.choose(Self.bash.options[0])
        let first = try await Self.choice(1, on: link)
        #expect(!dialog.isAnswered)
        link.host(.ok(rid: first.rid))
        let second = try await Self.read(2, on: link)
        #expect(dialog.isAnswered)

        // The second touch of a double tap, after a fast ok: nothing goes, nothing is said.
        dialog.choose(Self.bash.options[0])
        dialog.choose(Self.bash.options[1])
        dialog.choose(Self.bash.options[2])
        dialog.armAmend(Self.bash.options[3])
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.chooses(link).count == 1)
        #expect(dialog.field == nil)
        #expect(dialog.problem == nil)
        #expect(dialog.busy == nil)

        // Drawn again, the page answered still takes no tap; the next page does.
        link.host(.dialog(rid: second, screen: Self.bash))
        let third = try await Self.read(3, on: link)
        #expect(dialog.isAnswered)
        var next = Self.bash
        next.ask = "a1.Nx7pQ2aB"
        link.host(.dialog(rid: third, screen: next))
        #expect(await eventually { dialog.card == .answer(next) })
        #expect(!dialog.isAnswered)
        dialog.choose(next.options[0])
        let again = try await Self.choice(2, on: link)
        link.host(.ok(rid: again.rid))
        let fourth = try await Self.read(4, on: link)
        #expect(dialog.isAnswered)

        // The wait ends; a new one's card takes taps.
        link.host(Self.state(Self.running()))
        #expect(await eventually { dialog.card == .none })
        #expect(!dialog.isAnswered)
        link.host(.dialog(rid: fourth, screen: next))
        link.host(Self.state(Self.waiting(ask: "a2")))
        let fifth = try await Self.read(5, on: link)
        var other = Self.bash
        other.ask = "a2.Pg3x_9Qz"
        link.host(.dialog(rid: fifth, screen: other))
        #expect(await eventually { dialog.card == .answer(other) })
        dialog.choose(other.options[0])
        _ = try await Self.choice(3, on: link)
    }

    @Test("an answer to the request before, refused late, changes nothing on the next request's card")
    func aLateRefusalOfTheRequestBefore() async throws {
        let shown = try await Self.card()
        let (link, dialog) = (shown.link, shown.stream.dialog)
        dialog.choose(Self.bash.options[0])
        let first = try await Self.choice(1, on: link)
        // Answered on the computer meanwhile: the next request is listed before the phone's answer comes back.
        link.host(Self.state(Self.waiting(ask: "a2")))
        let second = try await Self.read(2, on: link)
        #expect(dialog.busy == nil)
        var next = Self.bash
        next.ask = "a2.Pg3x_9Qz"
        link.host(.dialog(rid: second, screen: next))
        #expect(await eventually { dialog.card == .answer(next) })

        link.host(.error(rid: first.rid, code: .busy, message: "This request was answered already"))
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(dialog.card == .answer(next))
        #expect(dialog.problem == nil)
        #expect(Self.reads(link).count == 2)
    }

    @Test("a text that can't go is refused before anything is sent, so the composer keeps it")
    func aTextThatCantGoIsRefused() async throws {
        let shown = try await Self.card(Self.question, waiting: Self.waiting(for: .question))
        let (link, dialog) = (shown.link, shown.stream.dialog)
        await #expect(throws: SessionDialog.SendError.notArmed) { try await dialog.send("Mango") }
        dialog.arm(Self.question.options[2])
        dialog.choose(Self.question.options[0])
        await #expect(throws: SessionDialog.SendError.answering) { try await dialog.send("Mango") }
        let first = try await Self.choice(1, on: link)
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.chooses(link).count == 1)
        #expect(first.message == .choose(rid: first.rid, id: "t1", ask: "a1.Pg3x_9Qz", n: 1, label: "Apple"))
    }

    @Test("an armed field goes with its page, even where the next page has the same option")
    func aFieldGoesWithItsPage() async throws {
        let shown = try await Self.card(Self.question, waiting: Self.waiting(for: .question))
        let (link, dialog) = (shown.link, shown.stream.dialog)
        let typeSomething = Self.question.options[2]
        dialog.arm(typeSomething)
        let sending = Task { try await dialog.send("Mango") }
        let first = try await Self.choice(1, on: link)
        link.host(.error(rid: first.rid, code: .busy, message: "The request changed"))
        await #expect(throws: RequestError.host(code: .busy, message: "The request changed")) {
            try await sending.value
        }
        #expect(dialog.field?.option == typeSomething)

        // The next question ends with the same "Type something." field.
        var next = Self.question
        next.ask = "a1.Nx7pQ2aB"
        next.rows = ["Which drink?"]
        let rid = try await Self.read(2, on: link)
        link.host(.dialog(rid: rid, screen: next))
        #expect(await eventually { dialog.card == .answer(next) })
        #expect(next.options.contains(typeSomething))
        #expect(dialog.field == nil)
    }

    @Test("a read the computer is too busy for keeps the card and is tried again")
    func aBusyReadTriesAgain() async throws {
        let shown = try await Self.shown()
        let dialog = shown.stream.dialog
        shown.link.host(Self.state(Self.waiting()))
        let first = try await Self.read(1, on: shown.link)
        shown.link.host(.error(rid: first, code: .busy, message: "Too many requests; try again in a minute."))
        let second = try await Self.read(2, on: shown.link)
        #expect(dialog.card == .none)
        shown.link.host(.dialog(rid: second, screen: Self.bash))
        #expect(await eventually { dialog.card == .answer(Self.bash) })
    }

    @Test("a read refused as answered already shows no card and reads nothing more until the wait changes")
    func aReadAnsweredAlreadyStops() async throws {
        let shown = try await Self.card()
        let (link, dialog) = (shown.link, shown.stream.dialog)
        dialog.choose(Self.bash.options[0])
        let choice = try await Self.choice(1, on: link)
        link.host(.ok(rid: choice.rid))
        // A phone answered the permission and its tool runs: no dialog on screen, and the session's ask stays.
        let second = try await Self.read(2, on: link)
        link.host(.error(rid: second, code: .busy, message: "This request was answered already"))
        #expect(await eventually { dialog.card == .none })
        #expect(dialog.problem == nil)

        // Not the retry of a computer too busy, nor a read for a slash command, a prompt or the same wait heard again.
        dialog.commandSent()
        dialog.askedMeanwhile()
        link.host(Self.state(Self.waiting()))
        try await Task.sleep(for: Self.timing.retry * 3)
        try await ConversationStreamTests.settle(shown.connection, link)
        #expect(Self.reads(link).count == 2)
        #expect(dialog.card == .none)

        // The next request is read.
        link.host(Self.state(Self.waiting(ask: "a2")))
        let third = try await Self.read(3, on: link)
        var next = Self.bash
        next.ask = "a2.Pg3x_9Qz"
        link.host(.dialog(rid: third, screen: next))
        #expect(await eventually { dialog.card == .answer(next) })
    }

    @Test("after an answer, a dialog gone from the screen is read again before the terminal is offered")
    func anAnsweredDialogThatGoesIsReadAgain() async throws {
        let shown = try await Self.card()
        let (link, dialog) = (shown.link, shown.stream.dialog)
        dialog.choose(Self.bash.options[0])
        let choice = try await Self.choice(1, on: link)
        link.host(.ok(rid: choice.rid))
        // Claude moved on and the state doesn't say so yet: no card flashes "Answer in the terminal".
        let second = try await Self.read(2, on: link)
        link.host(.error(rid: second, code: .invalid, message: Self.answerInTheTerminal))
        let third = try await Self.read(3, on: link)
        #expect(dialog.card == .answer(Self.bash))
        // Still waiting with nothing to read once the tries are spent: the terminal answers it.
        link.host(.error(rid: third, code: .invalid, message: Self.answerInTheTerminal))
        #expect(await eventually { dialog.card == .terminal(.refused(Self.answerInTheTerminal)) })
    }

    @Test("between a question's pages the page answered stays dimmed past the re-reads, until the next page reads")
    func aSlowNextQuestionKeepsTheAnsweredPage() async throws {
        let shown = try await Self.card(Self.question, waiting: Self.waiting(for: .question))
        let (link, dialog) = (shown.link, shown.stream.dialog)
        dialog.choose(Self.question.options[0])
        let choice = try await Self.choice(1, on: link)
        link.host(.ok(rid: choice.rid))
        // The next page isn't drawn yet, for longer than the re-reads: every read finds no dialog.
        for number in 2...5 {
            let rid = try await Self.read(number, on: link)
            link.host(.error(rid: rid, code: .invalid, message: Self.answerInTheTerminal))
            try await ConversationStreamTests.settle(shown.connection, link)
            #expect(dialog.card == .answer(Self.question), "read \(number): \(dialog.card)")
            #expect(dialog.isAnswered)
        }
        var next = Self.question
        next.ask = "a1.Nx7pQ2aB"
        next.rows = ["Which colour?"]
        let rid = try await Self.read(6, on: link)
        link.host(.dialog(rid: rid, screen: next))
        #expect(await eventually { dialog.card == .answer(next) })
        #expect(!dialog.isAnswered)
    }

    @Test("a closed conversation's dialog reads nothing more")
    func aClosedConversationReadsNothingMore() async throws {
        let shown = try await Self.shown()
        try await Self.say("/agents", on: shown)
        shown.connection.closeConversation(shown.stream)
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        #expect(Self.reads(shown.link).isEmpty)
    }

    @Test("a conversation left with a command on its way reads its dialog once the session shows it again")
    func aLeftConversationReadsItsDialogOnReturn() async throws {
        let shown = try await Self.shown()
        try await Self.say("/agents", on: shown)
        shown.connection.closeConversation(shown.stream)
        try await ConversationStreamTests.settle(shown.connection, shown.link)
        #expect(Self.reads(shown.link).isEmpty)
        #expect(shown.connection.openConversation("t1") === shown.stream)
        #expect(await eventually { Self.reads(shown.link).count == 1 })
    }

    @Test("the app's environment sets every connection's dialog timing")
    func theEnvironmentSetsTheTiming() {
        let record = VaultRecord(computer: ComputerConnectionTests.computer, deviceKey: Data(repeating: 1, count: 32))
        let model = AppModel(environment: AppEnvironment(
            vault: InMemoryVault([record]), linkFactory: ScriptedLinkFactory(),
            deviceHello: DeviceHello(name: "iPhone", model: "iPhone17,1", app: "1.0.0"),
            defaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!, relayPolicy: .debug,
            dialogTiming: Self.timing))
        #expect(model.connections[ComputerConnectionTests.computer.id]?.dialogTiming == Self.timing)
    }
}
