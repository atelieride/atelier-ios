#if DEBUG
import CryptoKit
import Foundation

/// An Atelier that lives inside the app (Debug builds only): it speaks the protocol's application layer (§6) so
/// UI tests, previews and demos run without a relay or a computer. Messages still go through the JSON coding of
/// the real ones. The world is fictional.
///
/// Pairing codes steer the outcome: `DENY…` is declined, `EXPD…` expired, `0000…` unknown to the relay, `PEND…`
/// waits for a computer that never comes; any other code is allowed.
@MainActor
public final class FakeHost {
    public struct Options: Sendable {
        /// Delay before the "relay" answers.
        public var latency: Duration = .milliseconds(250)
        /// How long the "person at the computer" takes to allow or deny a pairing.
        public var approvalDelay: Duration = .milliseconds(1600)
        /// After attaching to "dev server", the "Mac window" takes the size back, to show "Fit to iPhone".
        public var windowTakesSize = true
        public init() {}
    }

    public static let roomId = "FakeRoom_FakeRoom_FakeRoom_FakeRoom_Atelier"
    public let name: String
    public let hostKey = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
    public var options: Options

    private(set) var projects: [Project]
    private(set) var sessions: [Session]
    private var terminals: [String: FakeTerminal] = [:]
    private var links: [WeakLink] = []
    private var nextSession = 100

    private struct WeakLink { weak var link: FakeHostLink? }

    public init(name: String = "Studio Mac", options: Options = Options()) {
        self.name = name
        self.options = options
        let now = Date().timeIntervalSince1970 * 1000
        projects = [
            Project(id: "p-aurora", name: "aurora-web", color: 1, open: true),
            Project(id: "p-relay", name: "relay", color: 2, open: true),
            Project(id: "p-mobile", name: "mobile", color: 7, open: false),
            Project(id: "p-design", name: "design-system", color: 4, open: false),
            Project(id: "p-notes", name: "notes", color: nil, open: false),
        ]
        sessions = [
            Session(id: "s-refactor", project: "p-aurora", title: "Refactor the sidebar", claude: true, state: .waiting,
                    waitingFor: .permission, createdAt: now - 3_600_000),
            Session(id: "s-dev", project: "p-aurora", title: "dev server", claude: false, state: .running,
                    createdAt: now - 7_200_000),
            Session(id: "s-limits", project: "p-relay", title: "Rate limits per room", claude: true, state: .running,
                    createdAt: now - 1_800_000),
            Session(id: "s-flaky", project: "p-relay", title: "Fix the flaky reconnect test", claude: true,
                    state: .done, createdAt: now - 5_400_000),
            Session(id: "s-pairing", project: "p-mobile", title: "Pairing screen polish", claude: true, state: .error,
                    createdAt: now - 900_000),
            Session(id: "s-zsh", project: "p-mobile", title: "zsh", claude: false, state: .idle,
                    createdAt: now - 600_000),
        ]
        for session in sessions {
            terminals[session.id] = FakeTerminal(session: session, projectName: projectName(session.project))
        }
    }

    private func projectName(_ id: String) -> String {
        projects.first { $0.id == id }?.name ?? "project"
    }

    var hello: HostHello { HostHello(name: name, app: "2.4.0", platform: "darwin") }

    func register(_ link: FakeHostLink) {
        links.removeAll { $0.link == nil }
        links.append(WeakLink(link: link))
    }

    var stateJSON: String {
        let payload: [String: Any] = [
            "t": "state",
            "projects": projects.map { project -> [String: Any] in
                ["id": project.id, "name": project.name, "color": project.color as Any? ?? NSNull(), "open": project.open]
            },
            "sessions": sessions.map { session -> [String: Any] in
                var object: [String: Any] = ["id": session.id, "project": session.project, "title": session.title,
                                             "claude": session.claude, "state": session.state.rawValue,
                                             "createdAt": session.createdAt]
                switch session.waitingFor {
                case .permission: object["waitingFor"] = "permission"
                case .question: object["waitingFor"] = "question"
                case .other(let value): object["waitingFor"] = value
                case nil: break
                }
                return object
            },
        ]
        return Self.json(payload)
    }

    static func json(_ object: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    private func broadcastState() {
        let state = stateJSON
        for entry in links { entry.link?.deliver(state) }
    }

    private func setState(_ id: String, _ state: SessionState, waitingFor: WaitingFor? = nil) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].state = state
        sessions[index].waitingFor = waitingFor
        broadcastState()
    }

    // MARK: Device messages

    func receive(_ data: Data, from link: FakeHostLink) {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = message["t"] as? String else { return }
        let id = message["id"] as? String ?? ""
        let rid = message["rid"] as? Int
        switch type {
        case "attach":
            guard let rid, let cols = message["cols"] as? Int, let rows = message["rows"] as? Int else { return }
            guard let terminal = terminals[id] else {
                link.deliver(Self.json(["t": "error", "rid": rid, "code": "not-found", "message": "This session has ended."]))
                return
            }
            terminal.size = TerminalSize(cols: cols, rows: rows)
            link.attached.insert(id)
            link.deliver(Self.json(["t": "snapshot", "id": id, "cols": cols, "rows": rows, "data": terminal.screen()]))
            link.deliver(Self.json(["t": "ok", "rid": rid]))
            if id == "s-dev", options.windowTakesSize {
                Task { [weak self, weak link] in
                    try? await Task.sleep(for: .milliseconds(1200))
                    guard let self, let link, link.attached.contains(id), let terminal = self.terminals[id] else { return }
                    // Someone types in the Mac window: it takes its size back.
                    terminal.size = TerminalSize(cols: 118, rows: 34)
                    link.deliver(Self.json(["t": "size", "id": id, "cols": 118, "rows": 34]))
                    link.deliver(Self.json(["t": "out", "id": id, "data": terminal.screen()]))
                }
            }
        case "detach":
            link.attached.remove(id)
        case "input":
            guard link.attached.contains(id), let terminal = terminals[id], let text = message["data"] as? String else {
                link.deliver(Self.json(["t": "error", "code": "invalid", "message": "Not attached."]))
                return
            }
            let output = terminal.type(text)
            if !output.isEmpty { link.deliver(Self.json(["t": "out", "id": id, "data": output])) }
            if terminal.claude, text.contains("\r"), let session = sessions.first(where: { $0.id == id }),
               session.state != .running {
                setState(id, .running)
            }
        case "resize":
            guard let terminal = terminals[id], let cols = message["cols"] as? Int, let rows = message["rows"] as? Int
            else { return }
            terminal.size = TerminalSize(cols: cols, rows: rows)
            // Programs redraw on SIGWINCH.
            if link.attached.contains(id) { link.deliver(Self.json(["t": "out", "id": id, "data": terminal.screen()])) }
        case "create":
            guard let rid, let project = message["project"] as? String, let kind = message["kind"] as? String else {
                return
            }
            guard projects.contains(where: { $0.id == project }) else {
                link.deliver(Self.json(["t": "error", "rid": rid, "code": "not-found", "message": "No such project."]))
                return
            }
            nextSession += 1
            let claude = kind == "claude"
            let session = Session(id: "s-new-\(nextSession)", project: project,
                                  title: claude ? "New session" : "zsh", claude: claude, state: .idle,
                                  createdAt: Date().timeIntervalSince1970 * 1000)
            sessions.append(session)
            terminals[session.id] = FakeTerminal(session: session, projectName: projectName(project))
            if let index = projects.firstIndex(where: { $0.id == project }) { projects[index].open = true }
            link.deliver(Self.json(["t": "created", "rid": rid, "id": session.id]))
            broadcastState()
        default:
            break
        }
    }
}

/// A link to the fake host. It reports the same events a relay link would, with a little latency.
@MainActor
public final class FakeHostLink: HostLink {
    public nonisolated let events: AsyncStream<LinkEvent>
    private nonisolated let continuation: AsyncStream<LinkEvent>.Continuation
    private let host: FakeHost
    private let request: HostLinkRequest
    private var finished = false
    private var secured = false
    var attached: Set<String> = []

    public nonisolated init(request: HostLinkRequest, host: FakeHost) {
        self.request = request
        self.host = host
        (events, continuation) = AsyncStream<LinkEvent>.makeStream()
    }

    public func start() async {
        host.register(self)
        let options = host.options
        Task { [weak self] in
            try? await Task.sleep(for: options.latency)
            guard let self, !self.finished else { return }
            if let code = self.request.pairingCode?.symbols {
                await self.pair(code: code, options: options)
            } else {
                self.continuation.yield(.hostPresence(online: true))
                self.secure()
                self.deliver(FakeHost.json(["t": "welcome", "host": ["name": self.host.name, "platform": "darwin"]]))
                self.deliver(self.host.stateJSON)
            }
        }
    }

    private func pair(code: String, options: FakeHost.Options) async {
        if code.hasPrefix("0000") {
            finish(.http(status: 404))
            return
        }
        if code.hasPrefix("PEND") {
            continuation.yield(.hostPresence(online: false))
            return
        }
        continuation.yield(.hostPresence(online: true))
        secure()
        try? await Task.sleep(for: options.approvalDelay)
        guard !finished else { return }
        if code.hasPrefix("DENY") || code.hasPrefix("EXPD") {
            deliver(FakeHost.json(["t": "denied", "reason": code.hasPrefix("DENY") ? "declined" : "expired"]))
            finish(.relay(code: 4410))
            return
        }
        deliver(FakeHost.json(["t": "welcome", "host": ["name": host.name, "platform": "darwin"], "room": FakeHost.roomId]))
        deliver(host.stateJSON)
    }

    private func secure() {
        secured = true
        continuation.yield(.secured(host.hello, hostKey: request.channel.pinnedHostKey ?? host.hostKey))
    }

    public func send(_ message: DeviceMessage) async {
        guard !finished, secured, let data = try? message.encoded() else { return }
        host.receive(data, from: self)
    }

    public func close() async {
        finish(.cancelled)
    }

    /// One host message, through the same decoding as a real one.
    func deliver(_ json: String) {
        guard !finished else { return }
        guard let message = try? HostMessage.decode(Data(json.utf8)) else {
            finish(.protocolError("fake host sent an unreadable message"))
            return
        }
        continuation.yield(.message(message))
    }

    private func finish(_ closure: LinkClosure) {
        guard !finished else { return }
        finished = true
        continuation.yield(.closed(closure))
        continuation.finish()
    }
}

/// Fake links, sharing one fake host so sessions created on one connection are there on the next.
public struct FakeHostLinkFactory: HostLinkFactory {
    public let host: FakeHost

    public init(host: FakeHost) {
        self.host = host
    }

    public func makeLink(_ request: HostLinkRequest) -> any HostLink {
        FakeHostLink(request: request, host: host)
    }
}
#endif
