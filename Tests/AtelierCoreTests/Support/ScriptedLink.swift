import Foundation
import Synchronization
@testable import AtelierCore

/// A `HostLink` the test drives: it records what the device sends and emits the events the test pushes.
final class ScriptedLink: HostLink, Sendable {
    let request: HostLinkRequest
    nonisolated let events: AsyncStream<LinkEvent>
    private let continuation: AsyncStream<LinkEvent>.Continuation
    private let state = Mutex<(sent: [DeviceMessage], started: Bool, closed: Bool)>(([], false, false))

    init(request: HostLinkRequest) {
        self.request = request
        (events, continuation) = AsyncStream<LinkEvent>.makeStream()
    }

    func start() async { state.withLock { $0.started = true } }

    func send(_ message: DeviceMessage) async { state.withLock { $0.sent.append(message) } }

    func close() async {
        let first = state.withLock { s -> Bool in
            defer { s.closed = true }
            return !s.closed
        }
        if first { emit(.closed(.cancelled)) }
    }

    func emit(_ event: LinkEvent) {
        continuation.yield(event)
        if case .closed = event { continuation.finish() }
    }

    func host(_ message: HostMessage) { emit(.message(message)) }

    /// What a healthy device channel says first.
    func comeOnline(name: String = "Studio") {
        emit(.hostPresence(online: true))
        // As Atelier does: the handshake names nothing, welcome names the computer.
        emit(.secured(HostHello(name: ""), hostKey: Data(repeating: 9, count: 32)))
        host(.welcome(host: HostInfo(name: name, platform: "darwin", app: "2.4.0"), room: nil))
    }

    var sent: [DeviceMessage] { state.withLock { $0.sent } }
    var started: Bool { state.withLock { $0.started } }
    var closed: Bool { state.withLock { $0.closed } }
}

/// Hands out a `ScriptedLink` per connection attempt.
final class ScriptedLinkFactory: HostLinkFactory, Sendable {
    private let made = Mutex<[ScriptedLink]>([])

    func makeLink(_ request: HostLinkRequest) -> any HostLink {
        let link = ScriptedLink(request: request)
        made.withLock { $0.append(link) }
        return link
    }

    var links: [ScriptedLink] { made.withLock { $0 } }
    var last: ScriptedLink? { links.last }

    /// Waits for the n-th link (1-based) the code under test makes.
    func link(_ number: Int) async -> ScriptedLink? {
        await eventually { self.links.count >= number }
        let all = links
        return all.count >= number ? all[number - 1] : nil
    }
}
