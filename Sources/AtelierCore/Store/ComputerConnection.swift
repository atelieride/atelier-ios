import Foundation
import Observation

public enum RequestError: Error, Equatable, Sendable {
    case notConnected
    case connectionLost
    case timedOut
    case host(code: HostMessage.ErrorCode, message: String)
    case unexpectedReply

    /// The computer's Atelier predates the request (protocol §6.2): it needs an update for it.
    public var needsNewerHost: Bool {
        if case .host(.invalid, let message) = self { return message == "This message is not one Atelier understands." }
        return false
    }
}

/// One paired computer, live: the connection's status, the projects and sessions it lists, its open terminals and
/// conversations, and requests. Reconnects by itself with backoff, except when the computer removed this device or
/// its identity changed.
@MainActor
@Observable
public final class ComputerConnection: Identifiable {
    public enum Status: Equatable, Sendable {
        case idle
        /// Dialing the relay, or securing the channel.
        case connecting
        /// The relay is reached; the computer isn't connected to it (asleep, Atelier quit, remote access off).
        case waitingForComputer
        case online
        /// The next attempt is scheduled.
        case retrying(at: Date)
        /// The app is in the background.
        case paused
        /// Won't reconnect on its own.
        case stopped(Problem)
    }

    public enum Problem: Equatable, Sendable {
        /// The computer removed this device (`bye: revoked`, or 4401 on the device channel).
        case removed
        /// The computer presented another static key than the one paired.
        case identityChanged
        /// Remote access was turned off on the computer.
        case remoteAccessOff
    }

    public nonisolated let id: UUID
    public private(set) var computer: PairedComputer
    public private(set) var status: Status = .idle {
        didSet {
            if oldValue == .online, status != .online { leftOnlineAt = Date(timeIntervalSince1970: now() / 1000) }
        }
    }
    /// When the connection last stopped being online (the computer went away, the app paused it, the link dropped);
    /// nil until it has been online. The computer sends a `state` at every change, so the lists are current while
    /// online, and as of this moment once it isn't.
    @ObservationIgnored public private(set) var leftOnlineAt: Date?
    public private(set) var projects: [Project] = []
    public private(set) var sessions: [Session] = []
    /// The sessions Atelier offers to resume, newest first.
    public private(set) var resumables: [Resumable] = []
    /// Each project's sidebar arrangement; a project without one (never sent, or null) shows as one group.
    public private(set) var layouts: [String: Layout] = [:]
    /// The default Claude account and the others configured in Atelier, with their limits.
    public private(set) var accounts: [Account] = []
    /// How Atelier looks on this computer, as it last said: kept while it is away (`onLook` stores it).
    public internal(set) var look: ComputerLook?
    /// When each session entered its section, for the order inside a section (protocol §6.5).
    public private(set) var sectionEntries: [String: SectionTracker.Entry] = [:]
    /// Whether a `state` arrived since pairing; the last one stays shown while reconnecting.
    public private(set) var hasState = false
    /// Whether a `state` arrived since the current connection attempt began. Until then, after a resume or a retry,
    /// the lists are the ones kept from before, possibly older than what a notice said meanwhile.
    public private(set) var hasFreshState = false
    /// The online period the last `state` came in; nil before any. A period starts each time the computer comes
    /// online (its welcome), on a new link or the same one: the states of one period follow each other as things
    /// happen, while the first state of a new one may hold what changed while the computer was out of reach.
    public private(set) var statePeriod: Int?
    /// Counts the computer's comings online.
    @ObservationIgnored private var onlinePeriod = 0
    /// A short description of why the last attempt failed, while retrying.
    public private(set) var lastFailure: String?
    /// Whether the computer's Atelier shows Claude sessions as conversations, learned from its answers to `follow`
    /// and kept while it runs the same version (`welcome.host.app`).
    public private(set) var conversationSupport: ConversationSupport = .unknown

    public var waitingCount: Int { sessions.filter { $0.state == .waiting }.count }

    /// Told every time the computer welcomes this device (the app registers for push notifications then).
    @ObservationIgnored public var onOnline: (@MainActor (ComputerConnection) -> Void)?
    /// A new look arrived, to keep for the next launch.
    @ObservationIgnored public var onLook: (@MainActor (ComputerLook) -> Void)?
    /// Told when the connection stops for good, and why (an unpairing's farewell learns there is no one left to tell).
    @ObservationIgnored public var onStopped: (@MainActor (ComputerConnection, Problem) -> Void)?

    @ObservationIgnored private let deviceKey: Data
    @ObservationIgnored private let factory: any HostLinkFactory
    @ObservationIgnored private let deviceHello: DeviceHello
    @ObservationIgnored private let backoff: Backoff
    @ObservationIgnored private let requestTimeout: Duration
    /// How each conversation's dialog paces its reads.
    @ObservationIgnored let dialogTiming: DialogTiming
    /// Milliseconds since 1970.
    @ObservationIgnored private let now: @MainActor () -> Double
    @ObservationIgnored private var tracker = SectionTracker()
    @ObservationIgnored private let onComputerChanged: @MainActor (PairedComputer) -> Void

    @ObservationIgnored private var link: (any HostLink)?
    /// Bumped whenever the current link is dropped: events from an older link are ignored.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var outbound: AsyncStream<DeviceMessage>.Continuation?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var nextRequestID = 1
    @ObservationIgnored private var pending: [Int: CheckedContinuation<Reply, any Error>] = [:]
    @ObservationIgnored private var pendingAttach: [Int: String] = [:]
    @ObservationIgnored private var terminals: [String: TerminalStream] = [:]
    /// How many screens hold each open terminal (Open Terminal's live one and the session screen's own overlap while
    /// one replaces the other): it is detached only when the last one lets it go.
    @ObservationIgnored private var terminalHolds: [String: Int] = [:]
    @ObservationIgnored private var conversations: [String: ConversationStream] = [:]
    /// The notices of prompts Claude finished without, by session, from a stream that has gone: the session's next
    /// stream shows them, until dismissed.
    @ObservationIgnored private var missingPrompts: [String: (prompts: [PendingPrompt], conversation: String?)] = [:]
    /// The `follow` requests waiting for their `chat`: the stream's id, and for an older page the conversation key
    /// it was asked under (nil for the newest page).
    @ObservationIgnored private var pendingFollow: [Int: (id: String, olderUnder: String?)] = [:]
    /// Each `analyzeContext` on its way: who hears its steps.
    @ObservationIgnored private var contextSteps: [Int: @MainActor (ContextStep) -> Void] = [:]
    /// Each session's context analysis, kept while the app runs so its last report shows again at once.
    @ObservationIgnored private var contextAnalyses: [String: ContextAnalysis] = [:]
    /// The `follow`s sent only to learn whether this Atelier version knows conversations, by the session they name: a
    /// terminal that asks to keep the computer's size waits for that, and no conversation's follow was on its way.
    @ObservationIgnored private var supportAsks: [Int: String] = [:]
    /// The Atelier version the current link's `welcome` named (observed: "What's new" says what a change needs).
    private var hostApp: String?
    /// The Atelier version the last `welcome` named.
    public var hostVersion: String? { hostApp }
    @ObservationIgnored private var supportLearnedFrom: String?
    /// What `bye` or `denied` said before the channel closed.
    @ObservationIgnored private var announcedProblem: Problem?
    /// Paces the images sent to this computer within the relay's budget (protocol §6.4).
    @ObservationIgnored private var pacer = UploadPacer()
    /// An image is on its way: the next waits its turn (`imageQueue`).
    @ObservationIgnored private var sendingImage = false
    @ObservationIgnored private var imageQueue: [CheckedContinuation<Void, Never>] = []
    /// The references this channel got for images, by image and terminal, and when (ms): a send refused keeps them
    /// for its retry, a send that went uses them up (`releaseImages`), and a new channel starts with none.
    @ObservationIgnored private var imageReferences: [ImageKey: (reference: String, at: Double)] = [:]

    private struct ImageKey: Hashable {
        let image: UUID
        let terminal: String
    }

    /// How long a reference is reused: a minute short of the computer's ten (protocol §6.2 `image`).
    static let referenceLife: Double = 9 * 60 * 1000

    enum Reply: Sendable {
        case ok
        case created(String)
        case dialog(DialogScreen)
        /// An `ok` naming the image the computer keeps.
        case image(String)
        case context(ContextReport)
        case changes(ChangeList)
        case diff(FileDiff)
    }

    public init(record: VaultRecord, factory: any HostLinkFactory, deviceHello: DeviceHello,
                backoff: Backoff = Backoff(), requestTimeout: Duration = .seconds(20),
                dialogTiming: DialogTiming = DialogTiming(),
                now: @escaping @MainActor () -> Double = { Date().timeIntervalSince1970 * 1000 },
                onComputerChanged: @escaping @MainActor (PairedComputer) -> Void) {
        id = record.computer.id
        computer = record.computer
        deviceKey = record.deviceKey
        self.factory = factory
        self.deviceHello = deviceHello
        self.backoff = backoff
        self.requestTimeout = requestTimeout
        self.dialogTiming = dialogTiming
        self.now = now
        self.onComputerChanged = onComputerChanged
    }

    // MARK: Lifecycle

    /// Connects unless already connected or connecting.
    public func start() {
        switch status {
        case .idle, .paused, .retrying: connect()
        default: break
        }
    }

    /// Back in the foreground: reconnect now, including after "remote access off" (it may be on again).
    public func resume() {
        inBackground = false
        switch status {
        case .idle, .paused, .retrying, .stopped(.remoteAccessOff):
            attempt = 0
            connect()
        default:
            break
        }
    }

    /// The user asked to try again.
    public func retry() {
        attempt = 0
        connect()
    }

    /// Voice mode holds the connection open while the app is in the background: its audio keeps the app running with
    /// the phone locked, and the voice needs the computer. Let go there, the connection pauses as the others did.
    @ObservationIgnored public var heldOpen = false {
        didSet { if oldValue, !heldOpen, inBackground { pause() } }
    }
    @ObservationIgnored private var inBackground = false

    /// The app went to the background, or shows another computer: the connection pauses, unless voice mode holds it
    /// open (then once it lets go).
    public func background() {
        inBackground = true
        if !heldOpen { pause() }
    }

    /// Into the background: close the socket (iOS would suspend it anyway) without scheduling a retry.
    public func pause() {
        retryTask?.cancel()
        retryTask = nil
        switch status {
        case .stopped, .paused, .idle: return
        default: break
        }
        dropLink(close: true)
        status = .paused
    }

    /// Unpaired or replaced: close everything for good.
    public func stop() {
        retryTask?.cancel()
        retryTask = nil
        dropLink(close: true)
        status = .idle
    }

    private func connect() {
        retryTask?.cancel()
        retryTask = nil
        dropLink(close: true)
        announcedProblem = nil
        status = .connecting
        let channel = SecureChannelConfiguration(
            kind: .device(roomId: computer.roomId), deviceStaticKey: deviceKey, pinnedHostKey: computer.hostKey,
            deviceHello: deviceHello)
        run(factory.makeLink(HostLinkRequest(relay: computer.relay, channel: channel)), start: true)
    }

    /// Takes over the live channel a pairing just completed on (its `welcome` already read).
    public func adopt(_ link: any HostLink, host: HostInfo) {
        retryTask?.cancel()
        dropLink(close: true)
        announcedProblem = nil
        run(link, start: false)
        welcomed(host)
    }

    private func run(_ link: any HostLink, start: Bool) {
        generation += 1
        let current = generation
        self.link = link
        hasFreshState = false
        let (messages, outbound) = AsyncStream<DeviceMessage>.makeStream()
        self.outbound = outbound
        // One writer per link keeps device messages in the order they were posted.
        Task {
            for await message in messages { await link.send(message) }
        }
        Task { [weak self] in
            if start { await link.start() }
            for await event in link.events {
                guard let self, self.generation == current else { return }
                self.handle(event)
            }
        }
    }

    private func dropLink(close: Bool) {
        generation += 1
        if let link, close { Task { await link.close() } }
        link = nil
        outbound?.finish()
        outbound = nil
        failPending(.connectionLost)
        terminals.values.forEach { $0.connectionLost() }
        conversations.values.forEach { $0.connectionLost() }
    }

    private func scheduleRetry() {
        let delay = backoff.delay(attempt: attempt)
        attempt += 1
        status = .retrying(at: Date().addingTimeInterval(delay))
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, case .retrying = self.status else { return }
            self.connect()
        }
    }

    // MARK: Events

    private func handle(_ event: LinkEvent) {
        switch event {
        case .hostPresence(let online):
            if online {
                if status != .online { status = .connecting }
            } else {
                failPending(.connectionLost)
                terminals.values.forEach { $0.connectionLost() }
                conversations.values.forEach { $0.connectionLost() }
                status = .waitingForComputer
            }
        case .secured:
            break
        case .message(let message):
            handle(message)
        case .closed(let closure):
            closed(closure)
        }
    }

    private func handle(_ message: HostMessage) {
        switch message {
        case .welcome(let host, _):
            welcomed(host)
        case .state(let projects, let sessions, let resumables, let features):
            tracker.update(sessions, now: now())
            sectionEntries = tracker.entries
            self.projects = projects
            self.sessions = sessions
            self.resumables = resumables
            self.features = features
            hasState = true
            hasFreshState = true
            if statePeriod != onlinePeriod { statePeriod = onlinePeriod }
            // Each conversation follows its session: its dialog the waits, its prompts whether Claude is done. A
            // session that ended takes along a stream left behind for it, and its notices.
            for stream in conversations.values {
                let session = sessions.first { $0.id == stream.id }
                if session == nil, stream.leftBehind {
                    stopFollowing(stream)
                } else {
                    stream.sessionChanged(session)
                }
            }
            missingPrompts = missingPrompts.filter { id, _ in sessions.contains { $0.id == id } }
        case .layout(let project, let layout):
            layouts[project] = layout
        case .usage(let accounts):
            self.accounts = accounts
        case .look(let look):
            guard look != self.look else { return }
            self.look = look
            onLook?(look)
        case .snapshot(let id, let cols, let rows, let data):
            terminals[id]?.receiveSnapshot(TerminalSize(cols: cols, rows: rows), data: data)
        case .output(let id, let data):
            terminals[id]?.receiveOutput(data)
        case .size(let id, let cols, let rows):
            terminals[id]?.receiveSize(TerminalSize(cols: cols, rows: rows))
        case .exit(let id):
            terminals[id]?.receiveExit()
        case .ok(let rid, let image):
            if let terminal = pendingAttach.removeValue(forKey: rid) {
                terminals[terminal]?.attached()
            } else {
                resolve(rid, with: .success(image.map(Reply.image) ?? .ok))
            }
        case .created(let rid, let id):
            resolve(rid, with: .success(.created(id)))
        case .error(let rid, let code, let text):
            guard let rid else { return }
            if let terminal = pendingAttach.removeValue(forKey: rid) {
                terminals[terminal]?.failed(text.isEmpty ? "This session isn't available." : text)
            } else if let asked = pendingFollow.removeValue(forKey: rid) {
                followRefused(rid, asked, RequestError.host(code: code, message: text))
            } else if supportAsks.removeValue(forKey: rid) != nil {
                // Any answer but "not understood" says the computer knows `follow`.
                learnSupport(RequestError.host(code: code, message: text).needsNewerHost ? .unsupported : .supported)
            } else if let stream = conversations.values.first(where: { $0.followRid == rid }) {
                // A followed conversation the computer can no longer read: told under the follow its page answered.
                stream.stoppedReading(code, text)
            } else {
                resolve(rid, with: .failure(RequestError.host(code: code, message: text)))
            }
        case .bye(let reason):
            switch reason {
            case .revoked: announcedProblem = .removed
            case .disabled: announcedProblem = .remoteAccessOff
            case .quitting, .other: break
            }
        case .denied(let reason):
            announcedProblem = reason == .disabled ? .remoteAccessOff : .removed
        case .chat(let update):
            receive(update)
        case .dialog(let rid, let screen):
            resolve(rid, with: .success(.dialog(screen)))
        case .contextStep(let rid, _, let step):
            contextSteps[rid]?(step)
        case .context(let rid, _, let report):
            resolve(rid, with: .success(.context(report)))
        case .voice(let view):
            voice = view
        case .speech(let command):
            onSpeech?(command)
        case .changes(let rid, let list):
            resolve(rid, with: .success(.changes(list)))
        case .diff(let rid, let diff):
            resolve(rid, with: .success(.diff(diff)))
        case .unknown:
            break
        }
    }

    private func welcomed(_ host: HostInfo) {
        status = .online
        // A new channel: the computer sends the voice view again when a voice is on.
        voice = nil
        onlinePeriod += 1
        attempt = 0
        lastFailure = nil
        var updated = computer
        updated.name = host.name.isEmpty ? computer.name : host.name
        updated.platform = host.platform ?? computer.platform
        updated.lastConnectedAt = Date()
        computer = updated
        onComputerChanged(updated)
        hostApp = host.app
        // What `follow` answered holds for that Atelier version only: an update may know conversations.
        if conversationSupport != .unknown, host.app != supportLearnedFrom {
            conversationSupport = .unknown
            conversations.values.forEach { $0.supportForgotten() }
        }
        conversations.values.forEach { followIfPossible($0) }
        terminals.values.forEach { attachIfPossible($0) }
        onOnline?(self)
    }

    private func closed(_ closure: LinkClosure) {
        dropLink(close: false)
        if let problem = announcedProblem {
            return stopped(problem)
        }
        switch closure {
        case .relay(code: 4401):
            stopped(.removed)
        case .hostKeyMismatch:
            stopped(.identityChanged)
        default:
            lastFailure = Self.describe(closure)
            scheduleRetry()
        }
    }

    /// Stops for good, then says why: whoever hears it may stop this connection in turn.
    private func stopped(_ problem: Problem) {
        status = .stopped(problem)
        onStopped?(self, problem)
    }

    static func describe(_ closure: LinkClosure) -> String {
        switch closure {
        case .cancelled: "Closed"
        case .relay(code: 4408): "The computer didn't come online"
        case .relay(code: 4429), .http(status: 429): "The relay is busy"
        case .relay(let code): "The relay closed the connection (\(code))"
        case .http(let status): "The relay refused the connection (\(status))"
        case .network: "Can't reach the relay"
        case .hostKeyMismatch: "The computer's identity changed"
        case .protocolError: "The connection was garbled"
        case .hostWentAway: "The computer went away"
        case .timedOut: "The connection timed out"
        }
    }

    // MARK: Requests

    private func post(_ message: DeviceMessage) {
        outbound?.yield(message)
    }

    /// `timeout`: how long the answer may take, the connection's own when nil. `posted` runs as soon as the message is
    /// on its way, before its answer.
    private func request(timeout: Duration? = nil, posted: (() -> Void)? = nil,
                         _ build: (Int) -> DeviceMessage) async throws -> Reply {
        guard status == .online, outbound != nil else { throw RequestError.notConnected }
        let rid = nextRequestID
        nextRequestID += 1
        let timeout = timeout ?? requestTimeout
        return try await withCheckedThrowingContinuation { continuation in
            pending[rid] = continuation
            post(build(rid))
            posted?()
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.resolve(rid, with: .failure(RequestError.timedOut))
            }
        }
    }

    private func resolve(_ rid: Int, with result: Result<Reply, any Error>) {
        pending.removeValue(forKey: rid)?.resume(with: result)
    }

    private func failPending(_ error: RequestError) {
        let waiting = pending
        pending = [:]
        waiting.values.forEach { $0.resume(throwing: error) }
        for (_, terminal) in pendingAttach { terminals[terminal]?.connectionLost() }
        pendingAttach = [:]
        // The streams these were for hear of the lost link through `connectionLost()`, as every stream does.
        pendingFollow = [:]
        supportAsks = [:]
        // The channel's references end with it.
        imageReferences = [:]
    }

    /// Starts a Claude session or a terminal in a listed project, as Atelier's own New Session would; returns its id.
    /// `place`: a workspace or activity of the project's layout for the new row; `account`: an `Account` id.
    public func create(project: String, kind: SessionKind, place: String? = nil, account: String? = nil)
        async throws -> String {
        let reply = try await request {
            .create(rid: $0, project: project, kind: kind, place: place, account: account)
        }
        guard case .created(let id) = reply else { throw RequestError.unexpectedReply }
        return id
    }

    /// Allow once or deny the permission a session waits for. The host acts only while that same request is still
    /// pending; otherwise it answers `busy` ("The request changed").
    public func answer(_ session: Session, _ choice: PermissionChoice) async throws {
        guard let wait = session.answerableWait else { throw RequestError.unexpectedReply }
        try await expectOK { .answer(rid: $0, id: session.id, wait: wait, choice: choice) }
    }

    /// Types a prompt into the session's Claude, as the computer's own Return would send it; `images` (references
    /// from `uploadImage`) are pasted before the text. The computer may take a while typing images (each path, then
    /// waiting for Claude Code to show it): such a prompt waits three times as long for its answer. `posted` runs once
    /// the message is on its way.
    public func say(_ id: String, text: String, images: [String] = [], posted: (() -> Void)? = nil) async throws {
        try await expectOK(timeout: images.isEmpty ? nil : requestTimeout * 3, posted: posted) {
            .say(rid: $0, id: id, text: text, images: images)
        }
    }

    // MARK: Images

    /// Hands the computer an image for a terminal (a Claude session's, or one attached) and returns the reference
    /// that names it in a `say` or `paste` of that terminal on this channel; one this channel has already, unused,
    /// comes back without sending anything. One image at a time, each waiting while the one before would put the
    /// relay's budget at risk; given longer than other requests to come through.
    public func uploadImage(_ image: OutgoingImage, for id: String) async throws -> String {
        let references = try await uploadImages([image], for: id)
        guard let reference = references.first else { throw RequestError.unexpectedReply }
        return reference
    }

    /// A prompt's images, in one turn: another prompt's (or a paste's) wait for all of them, so neither waits twice
    /// as long nor do the two hold more than the computer keeps. `progress` hears how many are on the computer.
    public func uploadImages(_ images: [OutgoingImage], for id: String,
                             progress: (Int) -> Void = { _ in }) async throws -> [String] {
        // References this channel has already, unused, need no turn.
        let kept = images.compactMap { keptReference($0, for: id) }
        if kept.count == images.count {
            progress(kept.count)
            return kept
        }
        await takeImageTurn()
        defer { endImageTurn() }
        var references: [String] = []
        for image in images {
            references.append(try await sendImage(image, for: id))
            progress(references.count)
        }
        return references
    }

    private func keptReference(_ image: OutgoingImage, for id: String) -> String? {
        guard let kept = imageReferences[ImageKey(image: image.id, terminal: id)],
              now() - kept.at < Self.referenceLife else { return nil }
        return kept.reference
    }

    /// One image to the computer, paced, during the caller's turn.
    private func sendImage(_ image: OutgoingImage, for id: String) async throws -> String {
        if let kept = keptReference(image, for: id) { return kept }
        let key = ImageKey(image: image.id, terminal: id)
        // Megabytes of base64: spelled away from the main thread.
        let data = await Task.detached(priority: .userInitiated) { image.wireData }.value
        guard status == .online, outbound != nil else { throw RequestError.notConnected }
        let wait = pacer.reserve(data.utf8.count, decoded: image.data.count, now: now())
        if wait > 0 { try? await Task.sleep(for: .milliseconds(wait)) }
        let reply = try await request(timeout: requestTimeout * 3) {
            .image(rid: $0, id: id, kind: image.kind, data: data)
        }
        pacer.delivered(at: now())
        guard case .image(let reference) = reply else { throw RequestError.unexpectedReply }
        imageReferences[key] = (reference, now())
        return reference
    }

    /// The images' references are used up (their `say` or `paste` went) or gone from the computer: the next send
    /// uploads them again.
    public func releaseImages(_ images: [OutgoingImage], in id: String) {
        for image in images { imageReferences[ImageKey(image: image.id, terminal: id)] = nil }
    }

    /// Pastes an image the computer keeps into an attached terminal, as Atelier's own Paste does.
    public func paste(_ image: String, into id: String) async throws {
        try await expectOK { .paste(rid: $0, id: id, image: image) }
    }

    private func takeImageTurn() async {
        guard sendingImage else {
            sendingImage = true
            return
        }
        await withCheckedContinuation { imageQueue.append($0) }
    }

    private func endImageTurn() {
        if imageQueue.isEmpty { sendingImage = false } else { imageQueue.removeFirst().resume() }
    }

    /// Interrupts Claude (Esc) while it works. The wire message is `stop`; the name differs from `stop()`, which
    /// closes this link for good.
    public func interrupt(_ id: String) async throws {
        try await expectOK { .stop(rid: $0, id: id) }
    }

    /// What fills a Claude session's context, analysed by the computer from a private copy of the session (nothing sent
    /// to Claude): `step` hears how far it has gone. Up to 90 s: its MCP servers may take long to connect.
    public func analyzeContext(_ id: String, step: @escaping @MainActor (ContextStep) -> Void) async throws
        -> ContextReport {
        var asked: Int?
        defer { if let asked { contextSteps[asked] = nil } }
        let reply = try await request(timeout: .seconds(90)) { rid in
            asked = rid
            contextSteps[rid] = step
            return .analyzeContext(rid: rid, id: id)
        }
        guard case .context(let report) = reply else { throw RequestError.unexpectedReply }
        return report
    }

    /// A project's changed files, as its open window's Atelier lists them. Refused `invalid` while the project has no
    /// open window on the computer.
    public func changes(in project: String) async throws -> ChangeList {
        let reply = try await request { .listChanges(rid: $0, project: project) }
        guard case .changes(let list) = reply else { throw RequestError.unexpectedReply }
        return list
    }

    /// One changed file's diff against the last commit, named by the `key` of a `changes` answer. Refused `not-found`
    /// once the file is no longer changed.
    public func diff(in project: String, key: String) async throws -> FileDiff {
        let reply = try await request { .readDiff(rid: $0, project: project, key: key) }
        guard case .diff(let diff) = reply else { throw RequestError.unexpectedReply }
        return diff
    }

    /// The last Atelier that has no changes view; any later one sends `changes` counts in its `state`.
    public static let lastWithoutChanges = "0.2.0-beta.37"

    /// Whether the computer's Atelier is too old to show changes: its `state` carries no `changes` anywhere (none
    /// while nothing changed) and its version is no newer than the last one without them. An unknown version isn't
    /// judged old: the request's refusal says so.
    public var predatesChanges: Bool {
        guard let hostVersion, hasState,
              AtelierVersion.compare(hostVersion, Self.lastWithoutChanges) != .orderedDescending else { return false }
        return !projects.contains { $0.changes != nil } && !sessions.contains { $0.changes != nil }
    }

    /// A session's context analysis: the same one each time for that session, its last report kept.
    public func contextAnalysis(_ id: String) -> ContextAnalysis {
        if let analysis = contextAnalyses[id] { return analysis }
        let analysis = ContextAnalysis(id: id, connection: self)
        contextAnalyses[id] = analysis
        return analysis
    }

    /// Reads the dialog at the bottom of the session's screen; refused `invalid` "Answer in the terminal" when there is
    /// none the computer can read.
    public func readDialog(_ id: String) async throws -> DialogScreen {
        let reply = try await request { .readDialog(rid: $0, id: id) }
        guard case .dialog(let screen) = reply else { throw RequestError.unexpectedReply }
        return screen
    }

    /// Chooses an option of the dialog a read showed under `ask`, with `text` for a field or as an amend's feedback.
    /// The computer types only if the same dialog still shows that option with that label.
    public func choose(_ id: String, ask: String, option: DialogScreen.Option, text: String? = nil) async throws {
        try await expectOK { .choose(rid: $0, id: id, ask: ask, n: option.n, label: option.label, text: text) }
    }

    /// Closes the menu at the bottom of the session's screen (Esc on the computer).
    public func closeMenu(_ id: String) async throws {
        try await expectOK { .escape(rid: $0, id: id) }
    }

    /// Renames a session or terminal as Atelier's Rename does; `""` gives back the automatic name.
    public func rename(_ id: String, to name: String) async throws {
        try await expectOK { .rename(rid: $0, id: id, name: name) }
    }

    /// Closes a session or terminal as closing its tab in Atelier does. The caller asks its user first.
    public func close(_ id: String) async throws {
        try await expectOK { .close(rid: $0, id: id) }
    }

    /// Resumes a listed resumable; returns the new terminal's id.
    public func resume(_ id: String) async throws -> String {
        let reply = try await request { .resume(rid: $0, id: id) }
        guard case .created(let terminal) = reply else { throw RequestError.unexpectedReply }
        return terminal
    }

    public func dismiss(_ id: String) async throws {
        try await expectOK { .dismiss(rid: $0, id: id) }
    }

    /// Registers this device for push notifications from this computer (nil unregisters).
    public func registerPush(_ registration: PushRegistration?) async throws {
        try await expectOK { .push(rid: $0, registration: registration) }
    }

    /// Tells the computer this device forgot it: it removes the device too, then ends the channel (`bye revoked`).
    public func unpair() async throws {
        try await expectOK { .unpair(rid: $0) }
    }

    // MARK: Workspaces and activities

    /// A new workspace in a project, as Atelier's New Workspace does there (refused where workspaces are off: only the
    /// computer turns them on); returns its id. A blank name takes Atelier's default. The project's next `layout` shows it.
    public func createWorkspace(in project: String, name: String? = nil) async throws -> String {
        let reply = try await request { .workspace(rid: $0, project: project, name: name) }
        guard case .created(let id) = reply else { throw RequestError.unexpectedReply }
        return id
    }

    /// A new activity in a workspace, as Atelier's New Activity does (refused while activities are off: only the
    /// computer turns them on); returns its id. A blank name takes "New activity".
    public func createActivity(in project: String, workspace: String, name: String? = nil) async throws -> String {
        let reply = try await request { .activity(rid: $0, project: project, workspace: workspace, name: name) }
        guard case .created(let id) = reply else { throw RequestError.unexpectedReply }
        return id
    }

    /// Renames a workspace or an activity of a project.
    public func renamePlace(_ place: String, in project: String, to name: String) async throws {
        try await expectOK { .renamePlace(rid: $0, project: project, place: place, name: name) }
    }

    /// Moves a session, terminal or resumable into a workspace or activity of its own project, as dragging its row
    /// there in Atelier does.
    public func move(_ id: String, to place: String) async throws {
        try await expectOK { .move(rid: $0, id: id, place: place) }
    }

    /// Closes a workspace or an activity as its Close… does on the computer: what is in it moves to the workspace above
    /// (an activity's: to its workspace) or stops. The project's next `layout` no longer has it.
    public func closePlace(_ place: String, in project: String, sessions: PlaceClosing = .move) async throws {
        try await expectOK { .closePlace(rid: $0, project: project, place: place, sessions: sessions) }
    }

    // MARK: Windows

    /// Opens a listed project's window on the computer, as opening a recent project there does.
    public func openWindow(_ project: String) async throws {
        try await expectOK { .openWindow(rid: $0, project: project) }
    }

    /// Closes a project's window on the computer. `sessions` is the user's answer about what is still busy in it; nil
    /// lets the computer do what its setting says.
    public func closeWindow(_ project: String, sessions: WindowClosing? = nil) async throws {
        try await expectOK { .closeWindow(rid: $0, project: project, sessions: sessions) }
    }

    private func expectOK(timeout: Duration? = nil, posted: (() -> Void)? = nil,
                          _ build: (Int) -> DeviceMessage) async throws {
        switch try await request(timeout: timeout, posted: posted, build) {
        case .ok, .image: return
        case .created, .dialog, .context, .changes, .diff: throw RequestError.unexpectedReply
        }
    }

    // MARK: Arrangement

    /// Atelier's switches for what this device may use; nil until a state names them (or from an older computer).
    public private(set) var features: HostFeatures?

    // MARK: Voice

    /// Voice mode as the computer shows it, wherever it runs; nil while it is off, or before the computer said.
    public private(set) var voice: VoiceView?
    /// Where the computer's speech commands go: the voice session this phone runs, while it has the voice.
    @ObservationIgnored public var onSpeech: ((SpeechCommand) -> Void)?

    /// Whether this phone may offer voice mode: the computer can do it and has it on.
    public var offersVoice: Bool { features?.voice ?? false }

    /// Takes the voice to Claude session `id`, with this phone as its ears and mouth; `resume`: the voice this phone
    /// had, back after its connection dropped. Answered once the phone listens: the computer first has it prepare
    /// (the speech model may download, which can take minutes) and start.
    public func startVoice(_ id: String, resume: Bool = false) async throws {
        try await expectOK(timeout: .seconds(240)) { .voiceStart(rid: $0, id: id, resume: resume) }
    }

    /// Whether to offer New Workspace in a project: only where Atelier has workspaces on.
    public func offersWorkspace(in project: Project) -> Bool {
        NewPlace.offersWorkspace(layouts[project.id], features: features)
    }

    /// Whether to offer New Activity in a project's workspaces: only while Atelier has activities on.
    public func offersActivity(in project: Project) -> Bool {
        NewPlace.offersActivity(layouts[project.id], features: features)
    }

    /// A project's rows as Atelier's sidebar arranges them.
    public func arrangement(for project: Project) -> ProjectArrangement {
        SidebarArrangement.arrange(project: project, layout: layouts[project.id], sessions: sessions,
                                   resumables: resumables, entered: sectionEntries, features: features)
    }

    /// The account a session or resumable runs as: the one it names, else the default one. Nil while the computer
    /// hasn't listed it: a named account is never stood in for by another's limits.
    public func account(_ id: String?) -> Account? {
        if let id { return accounts.first { $0.id == id } }
        return accounts.first(where: \.isDefault)
    }

    // MARK: Terminals

    /// The stream for a session's terminal; it attaches once the view reports its size and the computer is online.
    /// `fit` asks for the computer's own size (the phone scales it) when the computer can do that for a Claude session.
    /// Every open is one holder, which `closeTerminal` lets go.
    public func openTerminal(_ id: String, fit: Bool = false) -> TerminalStream {
        terminalHolds[id, default: 0] += 1
        if let open = terminals[id] {
            adopt(fit, on: open)
            return open
        }
        let stream = TerminalStream(id: id, fit: fit, connection: self)
        terminals[id] = stream
        return stream
    }

    /// An open stream gets the newest request's `fit`. Attached plain and now asked fitted, it attaches again, so the
    /// computer gets its size back; attached fitted and now asked plain, it stays fitted (the computer's size is the
    /// one thing not to disturb).
    private func adopt(_ fit: Bool, on stream: TerminalStream) {
        switch stream.phase {
        case .waiting, .ended, .failed:
            stream.fit = fit
        case .attaching, .live:
            guard fit, !stream.attachedFit else { return }
            stream.fit = true
            guard canFit(stream) else { return }
            reattach(stream)
        }
    }

    /// Detaches an attached stream and attaches it again: the computer sends a fresh snapshot, under the fit allowed
    /// now.
    func reattach(_ stream: TerminalStream) {
        guard terminals[stream.id] === stream else { return }
        // The earlier attach's answer must not reach the new one.
        pendingAttach = pendingAttach.filter { $0.value != stream.id }
        post(.detach(id: stream.id))
        stream.detachedForReattach()
        attachIfPossible(stream)
    }

    /// One holder lets the terminal go; the last one detaches it.
    public func closeTerminal(_ stream: TerminalStream) {
        guard terminals[stream.id] === stream else { return }
        let holds = (terminalHolds[stream.id] ?? 1) - 1
        guard holds <= 0 else {
            terminalHolds[stream.id] = holds
            return
        }
        terminalHolds[stream.id] = nil
        terminals[stream.id] = nil
        if stream.everAttached, status == .online { post(.detach(id: stream.id)) }
        stream.closed()
    }

    // MARK: Conversations

    public enum ConversationSupport: Equatable, Sendable {
        /// No `follow` answered yet by the computer's Atelier version.
        case unknown
        /// The computer answered a `follow`: it knows conversations.
        case supported
        /// The computer's Atelier doesn't understand `follow`.
        case unsupported
    }

    /// The stream for a Claude session's conversation; it follows once the computer is online. One left behind with a
    /// prompt on its way is the session's again.
    public func openConversation(_ id: String) -> ConversationStream {
        if let open = conversations[id] {
            open.leftBehind = false
            return open
        }
        let stream = ConversationStream(id: id, connection: self)
        conversations[id] = stream
        if let missing = missingPrompts.removeValue(forKey: id) {
            stream.carry(missing.prompts, under: missing.conversation)
        }
        // The session may wait already: its dialog is read once the conversation shows.
        stream.sessionChanged(sessions.first { $0.id == id })
        followIfPossible(stream)
        return stream
    }

    /// The screen showing `stream` has gone. A prompt said there and still on its way keeps it following, unseen,
    /// until none is: back on the session meanwhile, the prompt shows as it was, and its entry takes its place.
    public func closeConversation(_ stream: ConversationStream) {
        guard conversations[stream.id] === stream else { return }
        if stream.hasPromptsOnTheirWay {
            stream.leftBehind = true
            return
        }
        stopFollowing(stream)
    }

    /// A stream left behind has no prompt on its way any more: in the transcript, refused, or finished without.
    func promptsSettled(_ stream: ConversationStream) {
        guard stream.leftBehind, conversations[stream.id] === stream else { return }
        stopFollowing(stream)
    }

    private func stopFollowing(_ stream: ConversationStream) {
        conversations[stream.id] = nil
        // Notices not dismissed wait for the session's next visit.
        let missing = stream.missingPrompts
        missingPrompts[stream.id] = missing.isEmpty ? nil : (missing, stream.conversation)
        // The computer follows only a stream it sent a chat on this link: a refused follow has nothing to stop.
        if stream.hearsChats, status == .online { post(.unfollow(id: stream.id)) }
        stream.closed()
    }

    /// Asks for a waiting stream's newest page once the computer is online.
    func followIfPossible(_ stream: ConversationStream) {
        guard status == .online, outbound != nil, stream.phase == .waiting,
              conversations[stream.id] === stream else { return }
        // This Atelier version refused `follow` as unknown: it would again.
        if conversationSupport == .unsupported {
            stream.olderAtelier()
            return
        }
        let rid = nextRequestID
        nextRequestID += 1
        pendingFollow[rid] = (id: stream.id, olderUnder: nil)
        stream.following(rid: rid)
        post(.follow(rid: rid, id: stream.id))
        expireFollow(rid)
    }

    /// Asks for the page just older than entry `n` of what the stream shows; false when it can't go out now.
    func requestOlder(_ stream: ConversationStream, before n: Int) -> Bool {
        guard status == .online, outbound != nil, let key = stream.conversation,
              conversations[stream.id] === stream else { return false }
        let rid = nextRequestID
        nextRequestID += 1
        pendingFollow[rid] = (id: stream.id, olderUnder: key)
        post(.follow(rid: rid, id: stream.id, before: n))
        expireFollow(rid)
        return true
    }

    /// A `follow` unanswered within the request timeout fails: the newest page with Try Again, an older one quietly.
    private func expireFollow(_ rid: Int) {
        let timeout = requestTimeout
        Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard let self, let asked = self.pendingFollow.removeValue(forKey: rid) else { return }
            let stream = self.conversations[asked.id]
            if asked.olderUnder == nil { stream?.followFailed(.timedOut, rid: rid) } else { stream?.olderFailed() }
            // A terminal may have waited for this answer: the computer is asked again.
            self.terminals.values.forEach { self.attachIfPossible($0) }
        }
    }

    /// Hands a `chat` to its stream as the link delivers it, never through a continuation, so a live `chat` can't
    /// overtake the page it follows.
    private func receive(_ update: ChatUpdate) {
        if let rid = update.rid, supportAsks[rid] == update.id {
            supportAsks[rid] = nil
            learnSupport(.supported)
            // Asked only to learn that: the computer follows the session now, which nothing here wants unless a
            // conversation follows it on this link, or its own follow is on the way.
            let followed = conversations[update.id]?.hearsChats == true
                || pendingFollow.values.contains { $0.id == update.id }
            if !followed { post(.unfollow(id: update.id)) }
            return
        }
        var asked: (id: String, olderUnder: String?)?
        if let rid = update.rid, let waiting = pendingFollow[rid], waiting.id == update.id {
            pendingFollow[rid] = nil
            learnSupport(.supported)
            asked = waiting
        }
        guard let stream = conversations[update.id] else {
            // The computer follows a session no stream shows (closed while a page was on the way, or after its follow
            // timed out): stop that. A chat proves it knows `unfollow`.
            post(.unfollow(id: update.id))
            return
        }
        if let asked {
            stream.receivePage(update, olderAskedUnder: asked.olderUnder)
        } else if update.rid == nil {
            stream.receiveLive(update)
        } else {
            stream.heardChat()
        }
    }

    private func followRefused(_ rid: Int, _ asked: (id: String, olderUnder: String?), _ error: RequestError) {
        // Any answer but "not understood" says the computer knows `follow`.
        learnSupport(error.needsNewerHost ? .unsupported : .supported)
        guard let stream = conversations[asked.id] else { return }
        if asked.olderUnder == nil { stream.followFailed(error, rid: rid) } else { stream.olderFailed() }
    }

    private func learnSupport(_ support: ConversationSupport) {
        conversationSupport = support
        supportLearnedFrom = hostApp
        // The terminals that waited for this attach now: fitted where the computer can keep its size.
        terminals.values.forEach { attachIfPossible($0) }
    }

    /// Only a computer that answered `follow` knows `fit`, and only a Claude session keeps its size parallel.
    private func canFit(_ stream: TerminalStream) -> Bool {
        stream.fit && conversationSupport == .supported && mayBeClaude(stream)
    }

    /// A session not listed yet may be a Claude session (just started): asked to fit anyway, as a computer that knows
    /// `fit` ignores it for a plain terminal.
    private func mayBeClaude(_ stream: TerminalStream) -> Bool {
        sessions.first { $0.id == stream.id }?.claude != false
    }

    /// Asks the computer's Atelier whether it knows conversations, and so `fit`: a `follow` of the session, unless a
    /// follow on its way will tell. Unanswered, it is asked again while a terminal still waits.
    private func askSupport(about id: String) {
        guard pendingFollow.isEmpty, supportAsks.isEmpty else { return }
        let rid = nextRequestID
        nextRequestID += 1
        supportAsks[rid] = id
        post(.follow(rid: rid, id: id))
        let timeout = requestTimeout
        Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard let self, self.supportAsks.removeValue(forKey: rid) != nil else { return }
            self.terminals.values.forEach { self.attachIfPossible($0) }
        }
    }

    func attachIfPossible(_ stream: TerminalStream) {
        guard status == .online, outbound != nil, let size = stream.viewSize, stream.phase == .waiting,
              terminals[stream.id] === stream else { return }
        // Asked to keep the computer's size, it waits to know whether this Atelier version can (after an update, or
        // before any follow was answered): attached plain, it would resize the computer's window.
        if stream.fit, conversationSupport == .unknown, mayBeClaude(stream) {
            askSupport(about: stream.id)
            return
        }
        let rid = nextRequestID
        nextRequestID += 1
        pendingAttach[rid] = stream.id
        let fit = canFit(stream)
        stream.attaching(size: size, fit: fit)
        post(.attach(rid: rid, id: stream.id, cols: size.cols, rows: size.rows, fit: fit))
    }

    func send(_ message: DeviceMessage) {
        guard status == .online else { return }
        post(message)
    }
}
