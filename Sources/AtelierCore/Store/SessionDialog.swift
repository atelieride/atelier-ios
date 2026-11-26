import Foundation
import Observation

/// How the phone paces what it waits for in a conversation: the reads of a session's dialog, and a prompt's entry.
public struct DialogTiming: Sendable, Equatable {
    /// The wait between two reads after an answer, while the computer still shows the page answered.
    public var reread: Duration = .milliseconds(500)
    /// How many reads an answer gets in all, `reread` apart; the last one's page is shown whatever its `ask`.
    public var rereadTries = 6
    /// The wait after a slash command went, for the screen it opens to be drawn.
    public var afterCommand: Duration = .milliseconds(800)
    /// How long Claude is done before a prompt sent from here whose entry hasn't come is said not to be in the
    /// conversation: Claude Code takes a prompt queued meanwhile as a turn ends, within this.
    public var missingAfter: Duration = .seconds(3)

    public init(reread: Duration = .milliseconds(500), rereadTries: Int = 6,
                afterCommand: Duration = .milliseconds(800), missingAfter: Duration = .seconds(3)) {
        self.reread = reread
        self.rereadTries = rereadTries
        self.afterCommand = afterCommand
        self.missingAfter = missingAfter
    }

    /// The wait before a read the computer was too busy for, or didn't answer, goes again: as long as an answer's
    /// whole re-read, so a computer that limits requests isn't asked many times a minute.
    var retry: Duration { reread * max(1, rereadTries) }
}

/// The dialog at the bottom of a Claude session's screen, as its conversation shows it (protocol §6.6). It is read from
/// the computer when the session starts waiting or its request changes, after an answer while the session still
/// waits, once after a slash command, after a prompt that found a dialog on its way, and when a conversation with no
/// transcript yet shows; it is answered with the dialog's own options, each answer checked by the computer against
/// the dialog it was chosen on.
@MainActor
@Observable
public final class SessionDialog {
    public enum Card: Sendable, Hashable {
        case none
        /// A dialog the phone answers with its options.
        case answer(DialogScreen)
        /// A dialog only the terminal can answer.
        case terminal(TerminalOnly)
    }

    public enum TerminalOnly: Sendable, Hashable {
        /// A menu a slash command opened; it can be closed from here.
        case menu
        /// The folder trust dialog.
        case trust
        /// A question that takes several choices.
        case several
        /// A dialog the computer can't read or refused an answer to, with its words.
        case refused(String)
    }

    public enum Busy: Sendable, Hashable {
        /// Option `n` is on its way to the computer.
        case choosing(Int)
        case closingMenu
    }

    /// An option the composer's text answers: a field typed into, or an option sent with feedback (Tab to amend).
    public struct Field: Sendable, Hashable {
        public let option: DialogScreen.Option
        /// The option is chosen with the text as feedback, rather than the text typed into it.
        public let amends: Bool
        public let placeholder: String
    }

    /// Why `send` sent nothing; the composer keeps its text.
    public enum SendError: Error, Equatable, Sendable {
        /// No option of the card takes text now: it was disarmed, or the card changed.
        case notArmed
        /// Another answer is on its way.
        case answering
    }

    public nonisolated let id: String
    public private(set) var card: Card = .none
    public private(set) var busy: Busy?
    /// Why the last answer or Close the menu didn't go through.
    public private(set) var problem: RequestError?
    public private(set) var field: Field?
    /// The `ask` of the page answered from here last, until another page shows, the wait changes or the re-reads
    /// are spent.
    private var answeredAsk: String?

    /// The card shows the page just answered, while the next one is read: its options take no tap, so a second tap
    /// never goes out as another answer.
    public var isAnswered: Bool { answeredAsk != nil && shownScreen?.ask == answeredAsk }

    /// The card's options that can carry feedback.
    public var amendOptions: [DialogScreen.Option] { shownScreen?.amendOptions ?? [] }

    /// What an amend option reads as once armed, as Claude Code words it after Tab.
    public static func amendText(_ option: DialogScreen.Option) -> String {
        "\(option.label), and tell Claude what to do differently"
    }

    static let answerInTheTerminal = "Answer in the terminal"
    static let requestChanged = "The request changed"
    static let beingAnswered = "This request is being answered"
    static let answeredAlready = "This request was answered already"
    static let noMenu = "No menu to close."

    /// A read of the dialog. After an answer it carries the `ask` answered: a page that still has it is read again,
    /// `tries` more times, before it is shown as it is.
    private struct Read {
        var answered: String?
        var tries = 0
    }

    @ObservationIgnored private weak var connection: ComputerConnection?
    @ObservationIgnored private let timing: DialogTiming
    /// The conversation is followed on the current link: reads go out only then.
    @ObservationIgnored private var live = false
    /// The conversation has no transcript yet.
    @ObservationIgnored private var pending = false
    /// The last session heard: its `waitKey`, and whether it was still starting.
    @ObservationIgnored private var heardKey: String?
    @ObservationIgnored private var starting = false
    /// The `waitKey` the last read on this link was asked under.
    @ObservationIgnored private var readFor: String?
    /// The computer said the wait heard last was answered already from a device (its permission or plan has no dialog
    /// on screen any more, and its `ask` stays until the next request): nothing is read until the wait changes.
    @ObservationIgnored private var settled = false
    @ObservationIgnored private var reading = false
    /// A read asked for while another was on its way, or before the conversation was followed.
    @ObservationIgnored private var wanted: Read?
    /// A read asked for after a wait.
    @ObservationIgnored private var later: Task<Void, Never>?
    /// Bumped per read and per answer, and when the link drops or the wait changes: what comes back for an earlier
    /// one changes nothing.
    @ObservationIgnored private var readToken = 0
    @ObservationIgnored private var actionToken = 0

    init(id: String, connection: ComputerConnection, timing: DialogTiming) {
        self.id = id
        self.connection = connection
        self.timing = timing
    }

    // MARK: Answering

    /// Chooses an option of the card. A field option arms instead (its text comes from the composer); an amend option
    /// is chosen as it is, without feedback.
    public func choose(_ option: DialogScreen.Option) {
        // One answer per page: a second tap, before the computer answered or before the next page shows, could land
        // on what the dialog shows next.
        guard busy == nil, !isAnswered, let screen = shownScreen, let ask = screen.ask,
              screen.options.contains(option) else {
            return
        }
        if option.field {
            arm(option)
            return
        }
        guard let connection else { return }
        let token = begin(.choosing(option.n))
        let id = id
        Task { [weak self] in
            let result = await Self.outcome { try await connection.choose(id, ask: ask, option: option) }
            self?.answered(result, ask: ask, token: token)
        }
    }

    /// Arms a field option: the composer's text answers it.
    public func arm(_ option: DialogScreen.Option) {
        guard option.field, offers(option) else { return }
        field = Field(option: option, amends: false, placeholder: option.label)
    }

    /// Arms an amend option: the composer's text goes with it as feedback.
    public func armAmend(_ option: DialogScreen.Option) {
        guard option.amend, offers(option) else { return }
        field = Field(option: option, amends: true, placeholder: Self.amendText(option))
    }

    public func disarm() {
        field = nil
    }

    /// Answers the armed option with `text`, as one line. Throws before anything is sent: `SayError.empty` or
    /// `.tooLong`, `SendError` when nothing takes the text now; and the computer's refusal once it is also on the card.
    public func send(_ text: String) async throws {
        guard let field, offers(field.option), let ask = shownScreen?.ask else { throw SendError.notArmed }
        let line = DeviceMessage.fieldText(text)
        guard !line.isEmpty else { throw SayError.empty }
        guard line.utf8.count <= DeviceMessage.fieldLimitBytes else { throw SayError.tooLong }
        // A second Send while an answer is on its way sends nothing.
        guard busy == nil else { throw SendError.answering }
        guard let connection else { throw RequestError.notConnected }
        let token = begin(.choosing(field.option.n))
        let id = id
        let result = await Self.outcome { try await connection.choose(id, ask: ask, option: field.option, text: line) }
        answered(result, ask: ask, token: token)
        try result.get()
    }

    /// Closes the menu on the computer (Esc).
    public func closeMenu() {
        guard busy == nil, card == .terminal(.menu), let connection else { return }
        let token = begin(.closingMenu)
        let id = id
        Task { [weak self] in
            let result = await Self.outcome { try await connection.closeMenu(id) }
            self?.menuClosed(result, token: token)
        }
    }

    private func begin(_ action: Busy) -> Int {
        actionToken += 1
        busy = action
        problem = nil
        return actionToken
    }

    private func answered(_ result: Result<Void, any Error>, ask: String, token: Int) {
        guard token == actionToken else { return }
        busy = nil
        switch result {
        case .success:
            field = nil
            answeredAsk = ask
            // While the session still waits, its dialog shows the next page or the next request.
            if heardKey != nil { want(Read(answered: ask, tries: max(0, timing.rereadTries - 1))) }
        case .failure(let error):
            let refusal = error as? RequestError ?? .unexpectedReply
            switch refusal {
            case .host(.busy, Self.requestChanged):
                problem = refusal
                want(Read())
            case .host(.busy, Self.beingAnswered):
                problem = refusal
                again(Read(), after: timing.reread)
            case .host(.busy, Self.answeredAlready):
                setCard(.none)
                want(Read())
            case .host(.invalid, let message) where message == Self.answerInTheTerminal, .host(.failed, let message):
                setCard(.terminal(.refused(Self.terminalWords(message))))
            default:
                // Text the option needs or doesn't take, a limit, a lost link: said on the card, which stays.
                problem = refusal
            }
        }
    }

    private func menuClosed(_ result: Result<Void, any Error>, token: Int) {
        guard token == actionToken else { return }
        busy = nil
        switch result {
        case .success:
            setCard(.none)
        case .failure(let error):
            let refusal = error as? RequestError ?? .unexpectedReply
            switch refusal {
            case .host(.invalid, Self.noMenu):
                // It was closed on the computer already.
                setCard(.none)
            case .host(.invalid, let message), .host(.failed, let message):
                setCard(.terminal(.refused(Self.terminalWords(message))))
            default:
                problem = refusal
            }
        }
    }

    // MARK: From the conversation and the connection

    /// The session as the computer's latest `state` lists it; nil once it isn't listed.
    func sessionChanged(_ session: Session?) {
        let wasStarting = starting
        starting = session?.starting ?? false
        let key = session?.waitKey
        if key != heardKey {
            heardKey = key
            readFor = nil
            settled = false
            later?.cancel()
            later = nil
            // The card was for the request before, or no request is left: so is an answer still on its way, whose
            // refusal must not land on the next request's card.
            actionToken += 1
            busy = nil
            problem = nil
            setCard(.none)
        }
        // A session that has just started may show what it asks first: the folder trust dialog.
        if wasStarting, !starting, live, pending {
            want(Read())
        } else {
            pump()
        }
    }

    /// Whether the conversation is followed on the current link, and whether it has no transcript yet.
    func conversationChanged(live: Bool, pending: Bool) {
        let opened = live && !self.live
        self.live = live
        self.pending = pending
        // A conversation with no transcript yet can sit behind a dialog (the folder trust dialog, a sign-in).
        if opened, pending {
            want(Read())
        } else {
            pump()
        }
    }

    /// A slash command went: the screen it opens is read once it is drawn.
    func commandSent() {
        again(Read(), after: timing.afterCommand)
    }

    /// A prompt found a dialog on its way and waits unsent in Claude's prompt.
    func askedMeanwhile() {
        want(Read())
    }

    /// The link dropped: nothing is on its way any more, and once followed again the wait is read again, its card
    /// taking taps (the answer may not have gone).
    func connectionLost() {
        live = false
        reading = false
        readToken += 1
        actionToken += 1
        readFor = nil
        wanted = nil
        later?.cancel()
        later = nil
        busy = nil
        answeredAsk = nil
    }

    func closed() {
        connectionLost()
        connection = nil
    }

    // MARK: Reading

    private func want(_ read: Read) {
        if let wanted {
            self.wanted = Read(answered: read.answered ?? wanted.answered, tries: max(read.tries, wanted.tries))
        } else {
            wanted = read
        }
        pump()
    }

    private func again(_ read: Read, after delay: Duration) {
        later?.cancel()
        later = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.later = nil
            self.want(read)
        }
    }

    /// Sends the next read, one at a time: one asked for, or the wait's own when it hasn't been read on this link.
    private func pump() {
        guard live, !reading, !settled, let connection else { return }
        let read: Read
        if let wanted {
            read = wanted
            self.wanted = nil
        } else if let key = heardKey, readFor != key {
            read = Read()
        } else {
            return
        }
        let key = heardKey
        readFor = key
        reading = true
        readToken += 1
        let token = readToken
        let id = id
        Task { [weak self] in
            let result = await Self.outcome { try await connection.readDialog(id) }
            self?.finish(read, askedUnder: key, token: token, result)
        }
    }

    private func finish(_ read: Read, askedUnder key: String?, token: Int, _ result: Result<DialogScreen, any Error>) {
        guard token == readToken else { return }
        reading = false
        defer { pump() }
        // The wait changed or ended while the read was on its way: what it found was another request's.
        guard key == heardKey else { return }
        switch result {
        case .success(let screen):
            if let answered = read.answered, screen.ask == answered, read.tries > 0 {
                again(Read(answered: answered, tries: read.tries - 1), after: timing.reread)
            } else {
                // The re-reads after an answer are spent: the page shown takes taps again, whatever its ask.
                if read.answered != nil { answeredAsk = nil }
                show(screen, waiting: key != nil)
            }
        case .failure(let error):
            switch error as? RequestError {
            case .host(.invalid, let message)?, .host(.failed, let message)?:
                if key == nil {
                    setCard(.none)
                } else if let answered = read.answered, read.tries > 0 {
                    // Between two pages, or the wait ended and the state doesn't say so yet.
                    again(Read(answered: answered, tries: read.tries - 1), after: timing.reread)
                } else if let answered = read.answered, isAnswered, shownScreen?.kind == .question {
                    // Between a question's pages, whose `ask` stays the Session's: the next page can take longer
                    // than the re-reads. The page answered stays, dimmed, and is read again at the retry's pace
                    // until the next page reads or the wait changes.
                    again(Read(answered: answered, tries: 0), after: timing.retry)
                } else {
                    setCard(.terminal(.refused(Self.terminalWords(message))))
                }
            case .host(.busy, Self.answeredAlready)?:
                // Answered from a device, its tool running or turned down: no card, and no read again until the
                // session waits for something else.
                settled = true
                wanted = nil
                later?.cancel()
                later = nil
                setCard(.none)
            case .host(.busy, _)?, .timedOut?:
                // Limited or unanswered: the card stays, and the read goes again.
                again(read, after: timing.retry)
            default:
                // A lost link reads again once followed again; a session no longer listed goes with the next state.
                break
            }
        }
    }

    private func show(_ screen: DialogScreen, waiting: Bool) {
        if screen.kind == .menu {
            setCard(.terminal(screen.trust ? .trust : .menu))
        } else if !waiting {
            // Only a menu shows while the session waits for nothing: any other dialog gets its card once the
            // session's state says it waits.
            setCard(.none)
        } else if case .other = screen.kind {
            setCard(.terminal(.refused(Self.answerInTheTerminal)))
        } else if screen.several {
            setCard(.terminal(.several))
        } else if screen.isAnswerable {
            setCard(.answer(screen))
        } else {
            setCard(.terminal(.refused(Self.answerInTheTerminal)))
        }
    }

    private func setCard(_ new: Card) {
        let before = shownScreen?.ask
        card = new
        let shown = shownScreen?.ask
        // Another page: the one answered from here is gone.
        if shown != answeredAsk { answeredAsk = nil }
        // An armed field goes with its option, and with its page: text typed for one question never answers the
        // next, even where the next has the same option.
        if let field, shown != before || !offers(field.option) { self.field = nil }
    }

    private var shownScreen: DialogScreen? {
        if case .answer(let screen) = card { screen } else { nil }
    }

    /// The card offers `option` now: not on the page just answered.
    private func offers(_ option: DialogScreen.Option) -> Bool {
        !isAnswered && shownScreen?.options.contains(option) ?? false
    }

    private static func terminalWords(_ message: String) -> String {
        message.isEmpty ? answerInTheTerminal : message
    }

    private static func outcome<T>(_ body: () async throws -> T) async -> Result<T, any Error> {
        do {
            return .success(try await body())
        } catch {
            return .failure(error)
        }
    }
}

extension Session {
    /// A key of the request this session waits for, any kind: a new key is a new request; nil while it waits for
    /// nothing.
    public var waitKey: String? {
        guard state == .waiting, let waitingFor else { return nil }
        return "\(ask ?? wait ?? "")|\(waitingFor)"
    }
}
