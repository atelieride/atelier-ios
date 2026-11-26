import Foundation
import Observation

/// A prompt typed on this device and shown in the conversation before the transcript has it.
public struct PendingPrompt: Sendable, Hashable, Identifiable {
    public enum State: Sendable, Hashable {
        /// Handed to the computer, which hasn't answered yet.
        case sending
        /// The computer typed it into Claude's prompt; its transcript entry is awaited.
        case sent
    }

    public let id: UUID
    public let text: String
    public internal(set) var state: State
    /// A slash command: Claude may answer with a screen of its own rather than a reply.
    public let isCommand: Bool
    /// The last entry `n` shown when it was said: only a prompt entry after it can be this prompt's.
    var after: Int?

    init(text: String, isCommand: Bool, after: Int?) {
        self.id = UUID()
        self.text = text
        self.state = .sending
        self.isCommand = isCommand
        self.after = after
    }
}

/// Why a prompt wasn't sent, or didn't reach Claude.
public enum SayError: Error, Equatable, Sendable {
    /// Nothing but whitespace.
    case empty
    /// More than the computer takes.
    case tooLong
    /// The computer refused, with its words; the text stays with the user.
    case refused(String)
    /// The text waits unsent in Claude's prompt on the computer, with the computer's words about why.
    case leftInClaudesPrompt(String)
}

/// One Claude session's conversation as this device follows it (protocol §6.6): the newest page, older pages on
/// request and the entries added or changed since, kept one per `n` in ascending order, across reconnects.
@MainActor
@Observable
public final class ConversationStream: Identifiable {
    public enum Phase: Equatable, Sendable {
        /// Not followed: the computer isn't online.
        case waiting
        /// The newest page is asked for.
        case loading
        case live
        /// The computer's Atelier predates conversations: the session shows as its terminal.
        case unsupported
        /// The computer can't show this session as a conversation: its terminal shows, with this line.
        case terminal(String)
        /// Refused or unanswered, with the message to show beside Try Again.
        case failed(String)
    }

    public nonisolated let id: String
    public private(set) var phase: Phase = .waiting {
        didSet { dialog.conversationChanged(live: phase == .live, pending: awaitingTranscript) }
    }
    /// The dialog at the bottom of the session's screen, read and answered from the conversation.
    public let dialog: SessionDialog
    /// Ascending, one per `n`.
    public private(set) var entries: [Entry] = []
    /// The key of the conversation shown; nil until its first page.
    public private(set) var conversation: String?
    /// Entry 1 is loaded: nothing is older.
    public private(set) var reachedStart = false
    /// The session has no transcript yet (it is starting, or no prompt was sent): entries come under the same key.
    public private(set) var awaitingTranscript = false {
        didSet { dialog.conversationChanged(live: phase == .live, pending: awaitingTranscript) }
    }
    /// An older page is on its way.
    public private(set) var loadingOlder = false
    /// What is shown replaced another conversation shown here before (`/clear`, a resume in place, a rewind).
    public private(set) var startedOver = false

    /// Prompts said here and not yet in the transcript, oldest first.
    public private(set) var pendingPrompts: [PendingPrompt] = []
    /// The message of a `say` whose text waits unsent in Claude's prompt on the computer; the next `say` clears it.
    public private(set) var leftOnComputer: String?
    /// Entries that already confirmed a pending prompt: a change to one of them confirms no other.
    @ObservationIgnored private var confirming: Set<Int> = []

    static let leftMeanwhile = "Claude asked something meanwhile. Check the terminal."

    @ObservationIgnored private weak var connection: ComputerConnection?
    /// Whether the computer sent this stream a `chat` on the current link, so it follows the session there.
    @ObservationIgnored private(set) var hearsChats = false
    /// The `rid` of the stream's own follow for its newest page: once that page is in, the computer answers it again
    /// if it can no longer read the conversation.
    @ObservationIgnored private(set) var followRid: Int?

    static let noAnswer = "The computer didn't answer. Try again."
    static let unavailable = "This session isn't available."

    init(id: String, connection: ComputerConnection) {
        self.id = id
        self.connection = connection
        dialog = SessionDialog(id: id, connection: connection, timing: connection.dialogTiming)
    }

    public func entry(_ n: Int) -> Entry? {
        let index = Self.index(of: n, in: entries)
        return index < entries.count && entries[index].n == n ? entries[index] : nil
    }

    /// Asks for the page just older than the oldest entry shown, unless one is on its way or the start is shown.
    public func loadOlder() {
        guard phase == .live, !loadingOlder, !reachedStart, let first = entries.first?.n, let connection else { return }
        loadingOlder = connection.requestOlder(self, before: first)
    }

    /// Try Again, after a refusal or no answer.
    public func retry() {
        guard case .failed = phase else { return }
        phase = .waiting
        connection?.followIfPossible(self)
    }

    /// Sends a prompt. It shows at once as pending and is confirmed by its entry in the transcript.
    public func say(_ text: String) async throws {
        let text = DeviceMessage.sayText(text)
        guard !text.isEmpty else { throw SayError.empty }
        guard text.utf8.count <= DeviceMessage.sayLimitBytes else { throw SayError.tooLong }
        guard let connection else { throw RequestError.notConnected }
        leftOnComputer = nil
        let pending = PendingPrompt(text: text, isCommand: text.hasPrefix("/"), after: entries.last?.n)
        pendingPrompts.append(pending)
        do {
            try await connection.say(id, text: text)
        } catch let error as RequestError {
            pendingPrompts.removeAll { $0.id == pending.id }
            if case .host(let code, let message) = error, code == .busy || code == .failed {
                if message == Self.leftMeanwhile {
                    leftOnComputer = message
                    dialog.askedMeanwhile()
                    throw SayError.leftInClaudesPrompt(message)
                }
                throw SayError.refused(message)
            }
            throw error
        }
        // Its entry may have arrived before the answer, and confirmed it already.
        if let index = pendingPrompts.firstIndex(where: { $0.id == pending.id }) {
            pendingPrompts[index].state = .sent
        }
        // A slash command may open a screen of its own (a menu) rather than get a reply.
        if pending.isCommand { dialog.commandSent() }
    }

    /// Interrupts Claude while it works.
    public func stop() async throws {
        guard let connection else { throw RequestError.notConnected }
        try await connection.interrupt(id)
    }

    public func dismissLeftOnComputer() {
        leftOnComputer = nil
    }

    // MARK: From the connection

    func following(rid: Int) {
        followRid = rid
        phase = .loading
    }

    /// The computer answered a follow given up on (it timed out): it follows the session all the same.
    func heardChat() {
        hearsChats = true
    }

    /// The computer's Atelier is known not to understand `follow`.
    func olderAtelier() {
        phase = .unsupported
    }

    /// The computer runs another Atelier version than the one that didn't understand `follow`: it may now.
    func supportForgotten() {
        if phase == .unsupported { phase = .waiting }
    }

    /// The answer to a `follow`: the newest page (`olderAskedUnder` nil), or the page older than what was shown under
    /// that key.
    func receivePage(_ page: ChatUpdate, olderAskedUnder: String?) {
        hearsChats = true
        if let asked = olderAskedUnder {
            receiveOlder(page, askedUnder: asked)
            return
        }
        if conversation != nil, page.conversation != conversation {
            replace(with: page, newConversation: true)
        } else if continues(page.entries) {
            merge(page.entries)
            if page.start { reachedStart = true }
        } else {
            replace(with: page, newConversation: false)
        }
        awaitingTranscript = page.pending
        phase = .live
    }

    private func receiveOlder(_ page: ChatUpdate, askedUnder asked: String) {
        loadingOlder = false
        // Asked of a conversation no longer shown: its `before` counted that conversation's entries.
        guard asked == conversation else { return }
        guard page.conversation == conversation else {
            // The conversation changed before the computer answered: start over from the new one's newest page.
            if !entries.isEmpty { startedOver = true }
            forgetSentPrompts()
            entries = []
            conversation = page.conversation
            reachedStart = false
            awaitingTranscript = false
            phase = .waiting
            connection?.followIfPossible(self)
            return
        }
        merge(page.entries)
        if page.start { reachedStart = true }
    }

    /// Entries added or changed while followed. Before the newest page they are ignored: the page holds them.
    func receiveLive(_ update: ChatUpdate) {
        hearsChats = true
        guard phase == .live else { return }
        guard update.conversation == conversation else {
            // Another key carries the new conversation's newest page.
            replace(with: update, newConversation: true)
            awaitingTranscript = update.pending
            return
        }
        // A change older than the oldest loaded entry comes with its page, if it is ever loaded.
        let oldest = entries.first?.n
        merge(update.entries.filter { entry in reachedStart || oldest.map { entry.n >= $0 } ?? true })
        if !update.entries.isEmpty { awaitingTranscript = false }
        if update.start { reachedStart = true }
    }

    /// A refusal of, or no answer to, the stream's own follow while it waits for that page. An earlier follow's (a
    /// stream closed and opened again) never marks this one.
    func followFailed(_ error: RequestError, rid: Int) {
        guard phase == .loading, rid == followRid else { return }
        switch error {
        case .host(let code, let message):
            if error.needsNewerHost {
                phase = .unsupported
            } else if Self.leavesItToTheTerminal(code, message) {
                phase = .terminal(message)
            } else {
                phase = .failed(message.isEmpty ? Self.unavailable : message)
            }
        case .timedOut:
            phase = .failed(Self.noAnswer)
        case .notConnected, .connectionLost:
            phase = .waiting
        case .unexpectedReply:
            phase = .failed(Self.unavailable)
        }
    }

    func olderFailed() {
        loadingOlder = false
    }

    /// The computer can no longer read the conversation it follows (protocol §6.6): it says so once, under the follow
    /// whose page it answered last. The session shows its terminal with the computer's line; the computer still
    /// follows it, so closing the stream stops that.
    func stoppedReading(_ code: HostMessage.ErrorCode, _ message: String) {
        guard phase == .live, Self.leavesItToTheTerminal(code, message) else { return }
        phase = .terminal(message)
    }

    /// A refused, terminal or older-Atelier screen stays as it is: only a followed conversation waits to follow again.
    func connectionLost() {
        hearsChats = false
        loadingOlder = false
        if phase == .loading || phase == .live { phase = .waiting }
        dialog.connectionLost()
    }

    func closed() {
        connection = nil
        hearsChats = false
        loadingOlder = false
        dialog.closed()
    }

    // MARK: Entries by n

    /// Whether a newest page continues what is shown: it re-sends at least the last entry shown (with any change
    /// made to it meanwhile, an Esc mark), and no entry shown before it is still running (its change while away won't
    /// be sent again).
    private func continues(_ page: [Entry]) -> Bool {
        guard let first = page.map(\.n).min(), let last = entries.last?.n else { return false }
        return first <= last && !entries.contains { $0.n < first && $0.isUnfinished }
    }

    /// Prompts sent to a conversation that is replaced will never show in the new one. One still being sent may: it
    /// counts from the new conversation's first entry.
    private func forgetSentPrompts() {
        pendingPrompts.removeAll { $0.state == .sent }
        for index in pendingPrompts.indices { pendingPrompts[index].after = nil }
        confirming = []
    }

    private func replace(with update: ChatUpdate, newConversation: Bool) {
        // Marked only when something was shown.
        if newConversation, !entries.isEmpty { startedOver = true }
        if newConversation { forgetSentPrompts() }
        conversation = update.conversation
        entries = []
        merge(update.entries)
        reachedStart = update.start
    }

    private func merge(_ incoming: [Entry]) {
        guard !incoming.isEmpty else { return }
        var list = entries
        for entry in incoming {
            let index = Self.index(of: entry.n, in: list)
            if index < list.count, list[index].n == entry.n {
                list[index] = entry
            } else {
                list.insert(entry, at: index)
            }
        }
        entries = list
        confirmPending(by: incoming)
    }

    /// A prompt entry after the last one shown when a prompt was said, with the same words, is that prompt.
    private func confirmPending(by incoming: [Entry]) {
        guard !pendingPrompts.isEmpty else { return }
        for entry in incoming {
            guard case .prompt(let text) = entry.body, !confirming.contains(entry.n) else { continue }
            let words = Self.normalized(text)
            guard let index = pendingPrompts.firstIndex(where: {
                Self.normalized($0.text) == words && $0.after.map { entry.n > $0 } ?? true
            }) else { continue }
            pendingPrompts.remove(at: index)
            confirming.insert(entry.n)
        }
    }

    /// Trimmed, every run of whitespace one space.
    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Where entry `n` is in an ascending list, or where it would go.
    private static func index(of n: Int, in list: [Entry]) -> Int {
        var low = 0
        var high = list.count
        while low < high {
            let mid = (low + high) / 2
            if list[mid].n < n { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// The `follow` refusals that leave the session to its terminal (protocol §6.2).
    private static func leavesItToTheTerminal(_ code: HostMessage.ErrorCode, _ message: String) -> Bool {
        (code == .invalid && message == "This is not a Claude session.")
            || (code == .failed && message == "The conversation can't be read. Open the terminal.")
    }
}
