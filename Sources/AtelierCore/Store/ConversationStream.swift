import Foundation
import Observation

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
    public private(set) var phase: Phase = .waiting
    /// Ascending, one per `n`.
    public private(set) var entries: [Entry] = []
    /// The key of the conversation shown; nil until its first page.
    public private(set) var conversation: String?
    /// Entry 1 is loaded: nothing is older.
    public private(set) var reachedStart = false
    /// The session has no transcript yet (it is starting, or no prompt was sent): entries come under the same key.
    public private(set) var awaitingTranscript = false
    /// An older page is on its way.
    public private(set) var loadingOlder = false
    /// What is shown replaced another conversation shown here before (`/clear`, a resume in place, a rewind).
    public private(set) var startedOver = false

    @ObservationIgnored private weak var connection: ComputerConnection?
    /// Whether the computer sent this stream a `chat` on the current link, so it follows the session there.
    @ObservationIgnored private(set) var hearsChats = false
    /// The `rid` of the stream's own follow for its newest page.
    @ObservationIgnored private var followRid: Int?

    static let noAnswer = "The computer didn't answer. Try again."
    static let unavailable = "This session isn't available."

    init(id: String, connection: ComputerConnection) {
        self.id = id
        self.connection = connection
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

    /// A refused, terminal or older-Atelier screen stays as it is: only a followed conversation waits to follow again.
    func connectionLost() {
        hearsChats = false
        loadingOlder = false
        if phase == .loading || phase == .live { phase = .waiting }
    }

    func closed() {
        connection = nil
        hearsChats = false
        loadingOlder = false
    }

    // MARK: Entries by n

    /// Whether a newest page continues what is shown: it re-sends at least the last entry shown (with any change
    /// made to it meanwhile, an Esc mark), and no entry shown before it is still running (its change while away won't
    /// be sent again).
    private func continues(_ page: [Entry]) -> Bool {
        guard let first = page.map(\.n).min(), let last = entries.last?.n else { return false }
        return first <= last && !entries.contains { $0.n < first && $0.isUnfinished }
    }

    private func replace(with update: ChatUpdate, newConversation: Bool) {
        // Marked only when something was shown.
        if newConversation, !entries.isEmpty { startedOver = true }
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
