import Foundation
import Observation

/// A prompt typed on this device and shown in the conversation before the transcript has it.
public struct PendingPrompt: Sendable, Hashable, Identifiable {
    public enum State: Sendable, Hashable {
        /// Handed to the computer, which hasn't answered yet.
        case sending
        /// The computer typed it into Claude's prompt; its transcript entry is awaited.
        case sent
        /// Claude finished and no entry of the transcript was this prompt: a notice says so, until dismissed.
        case missing
    }

    public let id: UUID
    public let text: String
    /// The images sent with it, in order, pasted before its words: their thumbnails only (the bytes stay with the
    /// `say` that sends them).
    public let images: [OutgoingImage]
    /// How many of them the computer has so far: they go one at a time before the prompt is typed.
    public internal(set) var uploaded = 0
    public internal(set) var state: State
    /// A slash command: Claude may answer with a screen of its own rather than a reply.
    public let isCommand: Bool
    /// When it was said, in milliseconds since 1970.
    public let saidAt: Double
    /// Claude wasn't working when it was said: this prompt starts its work.
    public let startsWork: Bool
    /// Its `say` is on its way (its images went first): only then can an entry be its.
    var posted = false
    /// The last entry `n` shown when it was said (0: none): only a prompt entry after it can be this prompt's. Nil
    /// for one still on its way when another conversation replaced the one shown: only its own words confirm it.
    var after: Int?

    init(text: String, images: [OutgoingImage] = [], isCommand: Bool, after: Int?,
         saidAt: Double = Date().timeIntervalSince1970 * 1000, startsWork: Bool = false) {
        self.id = UUID()
        self.text = text
        self.images = images
        self.state = .sending
        self.isCommand = isCommand
        self.saidAt = saidAt
        self.startsWork = startsWork
        self.after = after
    }

    /// Entry `n` came after this prompt was said; with `anyWords`, only where that is known.
    func precedes(_ n: Int, anyWords: Bool) -> Bool {
        after.map { n > $0 } ?? !anyWords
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
    /// More images than a message carries (`ImagePreparation.perMessage`).
    case tooManyImages
    /// An image didn't reach the computer, with what to say about it: nothing was typed, and the text and the images
    /// stay with the user.
    case imagesNotSent(String)
    /// The computer no longer has images whose last prompt went unanswered (timed out, the link lost): that prompt
    /// went, so this one isn't typed again.
    case mayHaveReached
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
        didSet { dialogFollows() }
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
        didSet { dialogFollows() }
    }
    /// An older page is on its way.
    public private(set) var loadingOlder = false
    /// What is shown replaced another conversation shown here before (`/clear`, a resume in place, a rewind).
    public private(set) var startedOver = false

    /// Prompts said here and not yet in the transcript, oldest first; those Claude finished without among them.
    public private(set) var pendingPrompts: [PendingPrompt] = [] {
        didSet { if leftBehind, !hasPromptsOnTheirWay { connection?.promptsSettled(self) } }
    }
    /// The prompts still on their way into the transcript, shown in the conversation.
    public var waitingPrompts: [PendingPrompt] { pendingPrompts.filter { $0.state != .missing } }
    /// A prompt said here is still on its way into the transcript: being sent, or sent and its entry awaited.
    var hasPromptsOnTheirWay: Bool { pendingPrompts.contains { $0.state != .missing } }
    /// Its screen has gone while a prompt said here was on its way: it follows on, unseen, until none is, so the
    /// session opened again meanwhile shows that prompt as it was.
    @ObservationIgnored var leftBehind = false {
        didSet { if leftBehind != oldValue { dialogFollows() } }
    }
    /// The conversation shown when the carried notices were (`carry`), until the first page.
    @ObservationIgnored private var carriedUnder: String??
    /// The prompts Claude finished without: each says so above the composer.
    public var missingPrompts: [PendingPrompt] { pendingPrompts.filter { $0.state == .missing } }
    /// The message of a `say` whose text waits unsent in Claude's prompt on the computer; the next `say` clears it.
    public private(set) var leftOnComputer: String?
    /// Entries that already confirmed a pending prompt: a change to one of them confirms no other.
    @ObservationIgnored private var confirming: Set<Int> = []
    /// The prompts said here whose `say` isn't on its way yet, in the order they were sent: each goes once the one
    /// before it has (images upload side by side; the prompts are typed in order).
    @ObservationIgnored private var sayQueue: [UUID] = []
    @ObservationIgnored private var turnWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    /// Images whose last prompt went unanswered (timed out, the link lost): it may have been typed.
    @ObservationIgnored private(set) var unsureImages: Set<UUID> = []

    static let leftMeanwhile = "Claude asked something meanwhile. Check the terminal."

    @ObservationIgnored private weak var connection: ComputerConnection?
    /// Whether the computer sent this stream a `chat` on the current link, so it follows the session there.
    @ObservationIgnored private(set) var hearsChats = false
    /// Claude works on the session (it runs, waits for an answer, is starting or compacts): a prompt sent may still
    /// come.
    @ObservationIgnored private var claudeWorks = false
    /// The session is listed and Claude doesn't work: done, idle, stopped.
    @ObservationIgnored private var claudeDone = false
    /// Counts down to the prompts still sent becoming missing, while Claude is done.
    @ObservationIgnored private var missingCheck: Task<Void, Never>?
    @ObservationIgnored private let missingAfter: Duration

    /// The `rid` of the stream's own follow for its newest page: once that page is in, the computer answers it again
    /// if it can no longer read the conversation.
    @ObservationIgnored private(set) var followRid: Int?

    static let noAnswer = "The computer didn't answer. Try again."
    static let unavailable = "This session isn't available."

    init(id: String, connection: ComputerConnection) {
        self.id = id
        self.connection = connection
        dialog = SessionDialog(id: id, connection: connection, timing: connection.dialogTiming)
        missingAfter = connection.dialogTiming.missingAfter
    }

    /// The dialog is read while the conversation is live and shown: never for a stream left behind, which nobody
    /// sees; once shown again, the session's wait is read again.
    private func dialogFollows() {
        dialog.conversationChanged(live: phase == .live && !leftBehind, pending: awaitingTranscript)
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

    /// Sends a prompt, with `images` pasted before its words (they alone make a prompt too). It shows at once as
    /// pending and is confirmed by its entry in the transcript. The images go to the computer first, one at a time;
    /// one that doesn't get there stops the prompt before anything is typed.
    public func say(_ text: String, images: [OutgoingImage] = []) async throws {
        let text = DeviceMessage.sayText(text)
        guard !text.isEmpty || !images.isEmpty else { throw SayError.empty }
        guard text.utf8.count <= DeviceMessage.sayLimitBytes else { throw SayError.tooLong }
        guard images.count <= ImagePreparation.perMessage else { throw SayError.tooManyImages }
        guard let connection else { throw RequestError.notConnected }
        leftOnComputer = nil
        // Pasted images come first: Claude Code reads no slash command after them.
        let pending = PendingPrompt(text: text, images: images.map(\.thumbnailOnly),
                                    isCommand: images.isEmpty && text.hasPrefix("/"),
                                    after: entries.last?.n ?? 0, startsWork: !claudeWorks)
        pendingPrompts.append(pending)
        sayQueue.append(pending.id)
        defer { leaveTurn(pending.id) }
        // A prompt with images keeps its turn until it is answered: it may have to send them again first.
        let posted = { [weak self] () -> Void in self?.posted(pending.id, leavesTurn: images.isEmpty) }
        do {
            do {
                let references = try await upload(images, for: pending.id, on: connection)
                await takeTurn(pending.id)
                try await connection.say(id, text: text, images: references, posted: posted)
            } catch RequestError.host(.invalid, let message) where !images.isEmpty && message == Self.imageGone {
                if images.contains(where: { unsureImages.contains($0.id) }) {
                    // The prompt that last named them went unanswered, and the computer has used them up since: it
                    // was typed. Not again without the person seeing it; a Send after this uploads them afresh.
                    connection.releaseImages(images, in: id)
                    images.forEach { unsureImages.remove($0.id) }
                    throw SayError.mayHaveReached
                }
                // The computer let them go (their ten minutes passed, it started again): sent again once, quietly. Not
                // on its way meanwhile: no entry is this prompt's yet.
                connection.releaseImages(images, in: id)
                setPosted(false, pending.id)
                let references = try await upload(images, for: pending.id, on: connection)
                try await connection.say(id, text: text, images: references, posted: posted)
            }
            // A prompt that went uses its images up.
            connection.releaseImages(images, in: id)
            images.forEach { unsureImages.remove($0.id) }
        } catch let error as SayError {
            pendingPrompts.removeAll { $0.id == pending.id }
            throw error
        } catch let error as RequestError {
            pendingPrompts.removeAll { $0.id == pending.id }
            // Unanswered on a link still up: its references live on, and the computer's word on them tells. A link
            // lost takes them along, and the composer's line says the prompt may have gone.
            if error == .timedOut { unsureImages.formUnion(images.map(\.id)) }
            // With images, a reference the computer no longer has is the prompt's to say too.
            if case .host(let code, let message) = error,
               code == .busy || code == .failed || (code == .invalid && !images.isEmpty) {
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
            checkMissing()
        }
        // A slash command may open a screen of its own (a menu) rather than get a reply.
        if pending.isCommand { dialog.commandSent() }
    }

    static let imageGone = "The image isn't on the computer any more. Send it again."

    /// Waits until every prompt sent before this one has its `say` on its way.
    private func takeTurn(_ pending: UUID) async {
        while let first = sayQueue.first, first != pending {
            await withCheckedContinuation { turnWaiters[pending] = $0 }
        }
    }

    /// This prompt's `say` is on its way, or it won't be: the next one may go. On the main actor the next resumes
    /// only once this one suspends, after its message was posted.
    private func leaveTurn(_ pending: UUID) {
        guard let index = sayQueue.firstIndex(of: pending) else { return }
        sayQueue.remove(at: index)
        if let next = sayQueue.first, let waiter = turnWaiters.removeValue(forKey: next) { waiter.resume() }
    }

    private func posted(_ pending: UUID, leavesTurn: Bool) {
        setPosted(true, pending)
        if leavesTurn { leaveTurn(pending) }
    }

    private func setPosted(_ posted: Bool, _ pending: UUID) {
        if let index = pendingPrompts.firstIndex(where: { $0.id == pending }) { pendingPrompts[index].posted = posted }
    }

    /// A prompt's images to the computer, one at a time, its bubble counting them; one that doesn't get there stops
    /// the prompt before anything is typed. References this channel has already, unused, are taken again.
    private func upload(_ images: [OutgoingImage], for pending: UUID, on connection: ComputerConnection) async throws
        -> [String] {
        setUploaded(0, of: pending)
        do {
            return try await connection.uploadImages(images, for: id) { [weak self] count in
                self?.setUploaded(count, of: pending)
            }
        } catch {
            throw SayError.imagesNotSent(ImageUpload.problem(error))
        }
    }

    private func setUploaded(_ count: Int, of pending: UUID) {
        guard let index = pendingPrompts.firstIndex(where: { $0.id == pending }),
              pendingPrompts[index].uploaded != count else { return }
        pendingPrompts[index].uploaded = count
    }

    /// Interrupts Claude while it works.
    public func stop() async throws {
        guard let connection else { throw RequestError.notConnected }
        try await connection.interrupt(id)
    }

    public func dismissLeftOnComputer() {
        leftOnComputer = nil
    }

    /// Closes the notice of a prompt Claude finished without.
    public func dismissMissing(_ id: UUID) {
        pendingPrompts.removeAll { $0.id == id && $0.state == .missing }
    }

    /// The notices of prompts Claude finished without, from the stream that showed this session before, which showed
    /// conversation `key` (nil: none yet). They count from where they were said while the first page is that
    /// conversation's.
    func carry(_ missing: [PendingPrompt], under key: String?) {
        pendingPrompts = missing
        carriedUnder = .some(key)
    }

    /// Another conversation than the carried notices were said in: their entries won't come by number, only by their
    /// words, as for prompts said before a conversation was replaced.
    private func checkCarried(against key: String) {
        guard let carried = carriedUnder else { return }
        carriedUnder = nil
        guard carried != key else { return }
        for index in pendingPrompts.indices where pendingPrompts[index].state == .missing {
            pendingPrompts[index].after = nil
        }
    }

    /// When Claude's work began, for the working line: the prompt said here that started it while its entry is on
    /// its way, else the last prompt in the transcript.
    public var workingSince: Double? {
        if let prompt = pendingPrompts.first(where: { $0.startsWork && $0.state != .missing }) { return prompt.saidAt }
        return entries.last { if case .prompt = $0.body { true } else { false } }?.at
    }

    // MARK: From the connection

    /// The session as the computer's latest `state` lists it; nil when it isn't listed. A `state` comes whenever any
    /// session changes: the countdown to missing prompts starts again only when Claude starts or stops working.
    func sessionChanged(_ session: Session?) {
        dialog.sessionChanged(session)
        // Compacting counts: the session may stay idle meanwhile (a /compact typed while Claude waited), and what was
        // said here comes into the transcript only once the compaction is over.
        claudeWorks = session.map { $0.state == .running || $0.state == .waiting || $0.starting || $0.compacting }
            ?? false
        let done = session != nil && !claudeWorks
        guard done != claudeDone else { return }
        claudeDone = done
        checkMissing()
    }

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
        checkCarried(against: page.conversation)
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
        // What Claude does is known again with the next state.
        claudeDone = false
        missingCheck?.cancel()
        missingCheck = nil
        if phase == .loading || phase == .live { phase = .waiting }
        // The channel's references are gone with it.
        unsureImages = []
        dialog.connectionLost()
    }

    func closed() {
        connection = nil
        unsureImages = []
        hearsChats = false
        loadingOlder = false
        missingCheck?.cancel()
        missingCheck = nil
        dialog.closed()
    }

    /// While Claude is done, the prompts sent whose entry hasn't come become missing after a moment, unless Claude
    /// starts working meanwhile (it takes a prompt queued while it worked as soon as a turn ends). Begun again at
    /// each change.
    private func checkMissing() {
        missingCheck?.cancel()
        missingCheck = nil
        guard claudeDone, pendingPrompts.contains(where: { $0.state == .sent }) else { return }
        let wait = missingAfter
        missingCheck = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self, self.claudeDone else { return }
            self.missingCheck = nil
            for index in self.pendingPrompts.indices where self.pendingPrompts[index].state == .sent {
                self.pendingPrompts[index].state = .missing
            }
        }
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

    /// A prompt entry newer than the last entry shown when a prompt was said is that prompt's: the one with its words
    /// and as many images (Claude Code's `[Image #N]` markers, left out of the words) first (one Claude finished
    /// without too, its entry late); else the oldest still on its way, whatever its words (the computer redacted a
    /// secret, or cut a long prompt short), with every other whose words are in the entry (Claude Code joined prompts
    /// queued while it worked; never one with images, which the computer sends on its own).
    private func confirmPending(by incoming: [Entry]) {
        guard !pendingPrompts.isEmpty else { return }
        for entry in incoming {
            guard case .prompt(let text) = entry.body, !confirming.contains(entry.n) else { continue }
            let (words, images) = PromptText.withoutImages(text)
            // A prompt whose `say` hasn't gone (its images still uploading) has no entry yet.
            if let index = pendingPrompts.firstIndex(where: {
                $0.posted && Self.normalized($0.text) == words && $0.images.count == images
                    && $0.precedes(entry.n, anyWords: false)
            }) {
                pendingPrompts.remove(at: index)
            } else {
                let waiting = pendingPrompts.filter {
                    $0.posted && $0.state != .missing && $0.precedes(entry.n, anyWords: true)
                }
                guard let oldest = waiting.first else { continue }
                let joined = waiting.dropFirst()
                    .filter { $0.images.isEmpty && words.contains(Self.normalized($0.text)) }.map(\.id)
                pendingPrompts.removeAll { $0.id == oldest.id || joined.contains($0.id) }
            }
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
