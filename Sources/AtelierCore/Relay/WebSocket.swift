import Foundation

public enum WebSocketMessage: Sendable, Equatable {
    case text(String)
    case binary(Data)
}

/// How a socket ended: a close frame (`closeCode`, e.g. 4401), an upgrade the relay refused (`httpStatus`, e.g.
/// 404 when no offer has that lookup), or a network failure.
public struct WebSocketClosure: Error, Sendable, Equatable, CustomStringConvertible {
    public var closeCode: Int?
    public var reason: String?
    public var httpStatus: Int?
    public var failure: String?

    public init(closeCode: Int? = nil, reason: String? = nil, httpStatus: Int? = nil, failure: String? = nil) {
        self.closeCode = closeCode
        self.reason = reason
        self.httpStatus = httpStatus
        self.failure = failure
    }

    public var description: String {
        if let httpStatus { return "HTTP \(httpStatus)" }
        if let closeCode { return "closed \(closeCode)" }
        return failure ?? "closed"
    }
}

/// One WebSocket, as the relay link uses it. One task reads, one task writes.
public protocol WebSocketConnection: AnyObject, Sendable {
    func send(_ message: WebSocketMessage) async throws
    /// The next message; throws `WebSocketClosure` once the socket has ended.
    func receive() async throws -> WebSocketMessage
    func close(code: Int)
}

public protocol WebSocketConnecting: Sendable {
    func connect(to url: URL) -> any WebSocketConnection
}

/// The real sockets, on `URLSessionWebSocketTask`.
public struct URLSessionWebSocketConnector: WebSocketConnecting {
    public init() {}

    public func connect(to url: URL) -> any WebSocketConnection {
        URLSessionWebSocketConnection(url: url)
    }
}

final class URLSessionWebSocketConnection: WebSocketConnection, @unchecked Sendable {
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private let events: SessionEvents

    init(url: URL) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        // The upgrade; once open, the link's own keep-alive watches the socket.
        configuration.timeoutIntervalForRequest = 20
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        events = SessionEvents()
        session = URLSession(configuration: configuration, delegate: events, delegateQueue: nil)
        task = session.webSocketTask(with: url)
        task.resume()
    }

    func send(_ message: WebSocketMessage) async throws {
        do {
            switch message {
            case .text(let text): try await task.send(.string(text))
            case .binary(let data): try await task.send(.data(data))
            }
        } catch {
            throw await closure(after: error)
        }
    }

    func receive() async throws -> WebSocketMessage {
        do {
            switch try await task.receive() {
            case .string(let text): return .text(text)
            case .data(let data): return .binary(data)
            @unknown default: throw WebSocketClosure(failure: "unsupported message")
            }
        } catch let closure as WebSocketClosure {
            throw closure
        } catch {
            throw await closure(after: error)
        }
    }

    func close(code: Int) {
        task.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure, reason: nil)
        // Ends the session's strong reference to its delegate.
        session.finishTasksAndInvalidate()
    }

    /// What ended the socket. URLSession fails `receive()` before it reports the close frame or the HTTP response,
    /// so wait (briefly) for the task to complete first.
    private func closure(after error: Error) async -> WebSocketClosure {
        await events.waitForCompletion(timeout: .seconds(1))
        let recorded = events.closeFrame
        var closure = WebSocketClosure()
        if let recorded {
            closure.closeCode = recorded.code
            closure.reason = recorded.reason
        } else if task.closeCode != .invalid {
            closure.closeCode = task.closeCode.rawValue
            closure.reason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) }
        }
        if let response = task.response as? HTTPURLResponse, response.statusCode != 101 {
            closure.httpStatus = response.statusCode
        }
        if closure.closeCode == nil, closure.httpStatus == nil {
            let nsError = error as NSError
            closure.failure = nsError.localizedDescription
        }
        session.finishTasksAndInvalidate()
        return closure
    }
}

/// The session delegate: records the close frame and the task's completion.
private final class SessionEvents: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var close: (code: Int, reason: String?)?
    private var completed = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var closeFrame: (code: Int, reason: String?)? { lock.withLock { close } }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        lock.withLock { close = (closeCode.rawValue, reason.flatMap { String(data: $0, encoding: .utf8) }) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let waiting = lock.withLock {
            completed = true
            defer { waiters = [] }
            return waiters
        }
        waiting.forEach { $0.resume() }
    }

    func waitForCompletion(timeout: Duration) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await withCheckedContinuation { continuation in
                    let done = self.lock.withLock {
                        if !self.completed { self.waiters.append(continuation) }
                        return self.completed
                    }
                    if done { continuation.resume() }
                }
            }
            group.addTask { try? await Task.sleep(for: timeout) }
            await group.next()
            group.cancelAll()
            // The completion waiter isn't cancellable: release it if the timeout won.
            let waiting = self.lock.withLock {
                defer { self.waiters = [] }
                return self.waiters
            }
            waiting.forEach { $0.resume() }
        }
    }
}
