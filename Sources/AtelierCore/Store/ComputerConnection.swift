import Foundation
import Observation

public enum RequestError: Error, Equatable, Sendable {
    case notConnected
    case connectionLost
    case timedOut
    case host(code: HostMessage.ErrorCode, message: String)
    case unexpectedReply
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
    public private(set) var status: Status = .idle
    public private(set) var projects: [Project] = []
    public private(set) var sessions: [Session] = []
    /// Whether a `state` arrived since pairing; the last one stays shown while reconnecting.
    public private(set) var hasState = false
    /// A short description of why the last attempt failed, while retrying.
    public private(set) var lastFailure: String?

    public var waitingCount: Int { sessions.filter { $0.state == .waiting }.count }

    @ObservationIgnored private let deviceKey: Data
    @ObservationIgnored private let factory: any HostLinkFactory
    @ObservationIgnored private let deviceHello: DeviceHello
    @ObservationIgnored private let backoff: Backoff
    @ObservationIgnored private let requestTimeout: Duration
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
                onComputerChanged: @escaping @MainActor (PairedComputer) -> Void) {
        id = record.computer.id
        computer = record.computer
        deviceKey = record.deviceKey
        self.factory = factory
        self.deviceHello = deviceHello
        self.backoff = backoff
        self.requestTimeout = requestTimeout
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
        case .state(let projects, let sessions):
            self.projects = projects
            self.sessions = sessions
            hasState = true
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
        case .unknown:
            break
        }
    }

    private func welcomed(_ host: HostInfo) {
        status = .online
        attempt = 0
        lastFailure = nil
        var updated = computer
        updated.name = host.name.isEmpty ? computer.name : host.name
        updated.platform = host.platform ?? computer.platform
        updated.lastConnectedAt = Date()
        computer = updated
        onComputerChanged(updated)
        terminals.values.forEach { attachIfPossible($0) }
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
    public func create(project: String, kind: SessionKind) async throws -> String {
        let reply = try await request { .create(rid: $0, project: project, kind: kind) }
        guard case .created(let id) = reply else { throw RequestError.unexpectedReply }
        return id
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
