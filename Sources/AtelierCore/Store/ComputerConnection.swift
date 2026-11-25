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

/// One paired computer, live: the connection's status, the projects and sessions it lists, its open terminals, and
/// requests. Reconnects by itself with backoff, except when the computer removed this device or its identity
/// changed.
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

    public var waitingCount: Int { sessions.filter { $0.state == .waiting }.count }

    /// Told every time the computer welcomes this device (the app registers for push notifications then).
    @ObservationIgnored public var onOnline: (@MainActor (ComputerConnection) -> Void)?
    /// A new look arrived, to keep for the next launch.
    @ObservationIgnored public var onLook: (@MainActor (ComputerLook) -> Void)?

    @ObservationIgnored private let deviceKey: Data
    @ObservationIgnored private let factory: any HostLinkFactory
    @ObservationIgnored private let deviceHello: DeviceHello
    @ObservationIgnored private let backoff: Backoff
    @ObservationIgnored private let requestTimeout: Duration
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
    /// What `bye` or `denied` said before the channel closed.
    @ObservationIgnored private var announcedProblem: Problem?

    enum Reply: Sendable {
        case ok
        case created(String)
    }

    public init(record: VaultRecord, factory: any HostLinkFactory, deviceHello: DeviceHello,
                backoff: Backoff = Backoff(), requestTimeout: Duration = .seconds(20),
                now: @escaping @MainActor () -> Double = { Date().timeIntervalSince1970 * 1000 },
                onComputerChanged: @escaping @MainActor (PairedComputer) -> Void) {
        id = record.computer.id
        computer = record.computer
        deviceKey = record.deviceKey
        self.factory = factory
        self.deviceHello = deviceHello
        self.backoff = backoff
        self.requestTimeout = requestTimeout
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
        case .ok(let rid):
            if let terminal = pendingAttach.removeValue(forKey: rid) {
                terminals[terminal]?.attached()
            } else {
                resolve(rid, with: .success(.ok))
            }
        case .created(let rid, let id):
            resolve(rid, with: .success(.created(id)))
        case .error(let rid, let code, let text):
            guard let rid else { return }
            if let terminal = pendingAttach.removeValue(forKey: rid) {
                terminals[terminal]?.failed(text.isEmpty ? "This session isn't available." : text)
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
        case .chat, .dialog:
            // Nothing consumes a conversation on this link yet.
            break
        case .unknown:
            break
        }
    }

    private func welcomed(_ host: HostInfo) {
        status = .online
        onlinePeriod += 1
        attempt = 0
        lastFailure = nil
        var updated = computer
        updated.name = host.name.isEmpty ? computer.name : host.name
        updated.platform = host.platform ?? computer.platform
        updated.lastConnectedAt = Date()
        computer = updated
        onComputerChanged(updated)
        terminals.values.forEach { attachIfPossible($0) }
        onOnline?(self)
    }

    private func closed(_ closure: LinkClosure) {
        dropLink(close: false)
        if let problem = announcedProblem {
            status = .stopped(problem)
            return
        }
        switch closure {
        case .relay(code: 4401):
            status = .stopped(.removed)
        case .hostKeyMismatch:
            status = .stopped(.identityChanged)
        default:
            lastFailure = Self.describe(closure)
            scheduleRetry()
        }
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

    private func request(_ build: (Int) -> DeviceMessage) async throws -> Reply {
        guard status == .online, outbound != nil else { throw RequestError.notConnected }
        let rid = nextRequestID
        nextRequestID += 1
        let timeout = requestTimeout
        return try await withCheckedThrowingContinuation { continuation in
            pending[rid] = continuation
            post(build(rid))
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

    private func expectOK(_ build: (Int) -> DeviceMessage) async throws {
        guard case .ok = try await request(build) else { throw RequestError.unexpectedReply }
    }

    // MARK: Arrangement

    /// Atelier's switches for what this device may use; nil until a state names them (or from an older computer).
    public private(set) var features: HostFeatures?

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

    /// The account a session or resumable runs as: its own when named and known, else the default one.
    public func account(_ id: String?) -> Account? {
        if let id, let account = accounts.first(where: { $0.id == id }) { return account }
        return accounts.first(where: \.isDefault)
    }

    // MARK: Terminals

    /// The stream for a session's terminal; it attaches once the view reports its size and the computer is online.
    public func openTerminal(_ id: String) -> TerminalStream {
        if let open = terminals[id] { return open }
        let stream = TerminalStream(id: id, connection: self)
        terminals[id] = stream
        return stream
    }

    public func closeTerminal(_ stream: TerminalStream) {
        guard terminals[stream.id] === stream else { return }
        terminals[stream.id] = nil
        if stream.everAttached, status == .online { post(.detach(id: stream.id)) }
        stream.closed()
    }

    func attachIfPossible(_ stream: TerminalStream) {
        guard status == .online, outbound != nil, let size = stream.viewSize, stream.phase == .waiting,
              terminals[stream.id] === stream else { return }
        let rid = nextRequestID
        nextRequestID += 1
        pendingAttach[rid] = stream.id
        stream.attaching(size: size)
        post(.attach(rid: rid, id: stream.id, cols: size.cols, rows: size.rows))
    }

    func send(_ message: DeviceMessage) {
        guard status == .online else { return }
        post(message)
    }
}
