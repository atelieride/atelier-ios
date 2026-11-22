import Foundation
import Synchronization
@testable import AtelierCore

/// A connected pair of in-memory WebSocket ends: the link under test holds `client`, the test plays the relay (and
/// the host behind it) on `server`.
final class InMemoryWebSocketPair: Sendable {
    let client: End
    let server: End

    /// What both ends share: how the socket ended, and who ended it.
    final class Shared: Sendable {
        let closure = Mutex<WebSocketClosure?>(nil)
        let closedByClient = Mutex(false)
        let sentByClient = Mutex<[WebSocketMessage]>([])
    }

    /// Everything the client end sent so far, in order.
    var sentByClient: [WebSocketMessage] { client.shared.sentByClient.withLock { $0 } }

    init() {
        let (toServer, toServerInput) = AsyncStream<WebSocketMessage>.makeStream()
        let (toClient, toClientInput) = AsyncStream<WebSocketMessage>.makeStream()
        let shared = Shared()
        client = End(inbox: toClient, outbox: toServerInput, ownInbox: toClientInput, shared: shared, isClient: true)
        server = End(inbox: toServer, outbox: toClientInput, ownInbox: toServerInput, shared: shared, isClient: false)
    }

    /// One end. A single task reads it, as with a real socket, so the iterator needs no lock.
    final class End: WebSocketConnection, @unchecked Sendable {
        private var iterator: AsyncStream<WebSocketMessage>.AsyncIterator
        private let outbox: AsyncStream<WebSocketMessage>.Continuation
        private let ownInbox: AsyncStream<WebSocketMessage>.Continuation
        let shared: Shared
        private let isClient: Bool

        init(inbox: AsyncStream<WebSocketMessage>, outbox: AsyncStream<WebSocketMessage>.Continuation,
             ownInbox: AsyncStream<WebSocketMessage>.Continuation, shared: Shared, isClient: Bool) {
            iterator = inbox.makeAsyncIterator()
            self.outbox = outbox
            self.ownInbox = ownInbox
            self.shared = shared
            self.isClient = isClient
        }

        func send(_ message: WebSocketMessage) async throws {
            if let closure = shared.closure.withLock({ $0 }) { throw closure }
            if isClient { shared.sentByClient.withLock { $0.append(message) } }
            outbox.yield(message)
        }

        func receive() async throws -> WebSocketMessage {
            if let next = await iterator.next() { return next }
            throw shared.closure.withLock { $0 } ?? WebSocketClosure(closeCode: 1006)
        }

        func close(code: Int) {
            if isClient { shared.closedByClient.withLock { $0 = true } }
            end(WebSocketClosure(closeCode: code))
        }

        /// Ends both directions with the given closure, as a relay closing the socket or refusing the upgrade.
        func end(_ closure: WebSocketClosure) {
            shared.closure.withLock { if $0 == nil { $0 = closure } }
            outbox.finish()
            ownInbox.finish()
        }

        var wasClosedByClient: Bool { shared.closedByClient.withLock { $0 } }
    }
}

/// Hands out one prepared pair per connection the link opens, recording the URLs.
final class InMemoryConnector: WebSocketConnecting, Sendable {
    private let pairs = Mutex<[InMemoryWebSocketPair]>([])
    private let opened = Mutex<[(URL, InMemoryWebSocketPair)]>([])
    private let waiters = Mutex<[CheckedContinuation<InMemoryWebSocketPair, Never>]>([])

    func connect(to url: URL) -> any WebSocketConnection {
        let pair = InMemoryWebSocketPair()
        opened.withLock { $0.append((url, pair)) }
        let waiter = waiters.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        if let waiter { waiter.resume(returning: pair) } else { pairs.withLock { $0.append(pair) } }
        return pair.client
    }

    var urls: [URL] { opened.withLock { $0.map(\.0) } }

    /// The next connection the link opens (or the one it already opened and nobody took yet).
    func nextConnection() async -> InMemoryWebSocketPair {
        if let ready = pairs.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { return ready }
        return await withCheckedContinuation { continuation in
            let ready = pairs.withLock { $0.isEmpty ? nil : $0.removeFirst() }
            if let ready { continuation.resume(returning: ready) } else { waiters.withLock { $0.append(continuation) } }
        }
    }
}

extension InMemoryWebSocketPair.End {
    func sendText(_ json: String) async throws { try await send(.text(json)) }
    func status(_ online: Bool) async throws {
        try await sendText(#"{"t":"status","host":"\#(online ? "online" : "offline")"}"#)
    }

    /// The next binary frame, skipping text frames (pings) and remembering them.
    func nextBinary() async throws -> Data {
        while true {
            if case .binary(let data) = try await receive() { return data }
        }
    }

    func nextText() async throws -> String {
        while true {
            if case .text(let text) = try await receive() { return text }
        }
    }
}

/// Waits, without a fixed sleep, until `condition` holds (or fails the wait after `timeout`).
@discardableResult
func eventually(timeout: Duration = .seconds(3), _ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

/// Collects a link's events in order.
actor EventLog {
    private(set) var events: [LinkEvent] = []
    private var task: Task<Void, Never>?

    init(_ stream: AsyncStream<LinkEvent>) {
        task = nil
        Task { await self.consume(stream) }
    }

    private func consume(_ stream: AsyncStream<LinkEvent>) async {
        for await event in stream { events.append(event) }
    }

    func waitFor(timeout: Duration = .seconds(3), _ match: @Sendable (LinkEvent) -> Bool) async -> LinkEvent? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let hit = events.first(where: match) { return hit }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return events.first(where: match)
    }

    var closure: LinkClosure? {
        for case .closed(let closure) in events { return closure }
        return nil
    }
}
