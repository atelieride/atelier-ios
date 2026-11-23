import Foundation
import os

/// One device connection through the relay (protocol §4.2): the WebSocket, the relay's `status` and `ping` frames,
/// and the Noise channel (§5) inside its binary frames. Device channels survive the host leaving and coming back
/// (a fresh handshake on the same socket); anything unreadable closes the link.
public actor RelayHostLink: HostLink {
    public struct Timing: Sendable {
        /// How often to ping the relay; the relay answers `pong` without waking anything.
        public var pingInterval: Duration
        /// How long to wait for any frame after a ping.
        public var pongTimeout: Duration
        /// How long the host may take to answer message 1.
        public var handshakeTimeout: Duration

        public init(pingInterval: Duration = .seconds(25), pongTimeout: Duration = .seconds(10),
                    handshakeTimeout: Duration = .seconds(20)) {
            self.pingInterval = pingInterval
            self.pongTimeout = pongTimeout
            self.handshakeTimeout = handshakeTimeout
        }
    }

    public nonisolated let events: AsyncStream<LinkEvent>
    private let continuation: AsyncStream<LinkEvent>.Continuation
    private let request: HostLinkRequest
    private let connector: any WebSocketConnecting
    private let timing: Timing
    private let log = Logger(subsystem: "dev.useatelier.ios", category: "relay")

    private var socket: (any WebSocketConnection)?
    private var outbound: AsyncStream<WebSocketMessage>.Continuation?
    private var channel: SecureChannel?
    /// Counts handshakes, so a timeout armed for an earlier one doesn't fire on a later one.
    private var handshakeGeneration = 0
    private var tasks: [Task<Void, Never>] = []
    private var started = false
    private var finished = false
    private var lastInbound = ContinuousClock.now

    public init(request: HostLinkRequest, connector: any WebSocketConnecting, timing: Timing = Timing()) {
        self.request = request
        self.connector = connector
        self.timing = timing
        (events, continuation) = AsyncStream<LinkEvent>.makeStream()
    }

    public func start() {
        guard !started, !finished else { return }
        started = true
        let socket = connector.connect(to: request.url)
        self.socket = socket
        let (stream, outbound) = AsyncStream<WebSocketMessage>.makeStream()
        self.outbound = outbound
        lastInbound = .now
        log.debug("connecting (\(self.request.channel.kind.name, privacy: .public))")
        tasks.append(Task { await self.receive(from: socket) })
        tasks.append(Task { await self.drain(stream, into: socket) })
        tasks.append(Task { await self.keepAlive() })
    }

    public func send(_ message: DeviceMessage) {
        guard !finished, let channel, channel.isEstablished else { return }
        do {
            for frame in try channel.seal(try message.encoded()) { outbound?.yield(.binary(frame)) }
        } catch SecureChannelError.framing {
            // Larger than a message may be: the caller's mistake, dropped without closing the channel.
            log.error("dropped an oversized \(message.type, privacy: .public) message")
        } catch {
            finish(.protocolError("couldn't seal a message"))
        }
    }

    public func close() {
        finish(.cancelled)
    }

    // MARK: Inbound

    private func receive(from socket: any WebSocketConnection) async {
        while !finished {
            do {
                let message = try await socket.receive()
                lastInbound = .now
                switch message {
                case .text(let text): handleRelayFrame(text)
                case .binary(let data): handleChannelFrame(data)
                }
            } catch let closure as WebSocketClosure {
                finish(LinkClosure(closure))
            } catch {
                finish(.network(error.localizedDescription))
            }
        }
    }

    private struct RelayFrame: Decodable {
        let t: String
        let host: String?
    }

    /// The relay's own frames: `status` and `pong`; anything else is ignored (a newer relay may say more).
    private func handleRelayFrame(_ text: String) {
        guard let frame = try? JSONDecoder().decode(RelayFrame.self, from: Data(text.utf8)), frame.t == "status" else {
            return
        }
        let online = frame.host == "online"
        if online {
            continuation.yield(.hostPresence(online: true))
            if channel == nil { startHandshake() }
        } else {
            if channel != nil {
                // The host's Noise state for this channel is gone with it.
                if case .pair = request.channel.kind {
                    finish(.hostWentAway)
                    return
                }
                channel = nil
                handshakeGeneration += 1
            }
            continuation.yield(.hostPresence(online: false))
        }
    }

    private func startHandshake() {
        do {
            let channel = try SecureChannel(configuration: request.channel)
            let message1 = try channel.start()
            self.channel = channel
            handshakeGeneration += 1
            outbound?.yield(.binary(message1))
            let generation = handshakeGeneration
            let timeout = timing.handshakeTimeout
            tasks.append(Task {
                try? await Task.sleep(for: timeout)
                // The task runs on this actor: no hop needed.
                self.handshakeDeadline(generation)
            })
        } catch {
            finish(.protocolError("couldn't start the handshake"))
        }
    }

    private func handshakeDeadline(_ generation: Int) {
        guard !finished, generation == handshakeGeneration, let channel, !channel.isEstablished else { return }
        finish(.timedOut)
    }

    private func handleChannelFrame(_ frame: Data) {
        guard let channel else {
            finish(.protocolError("a frame before the handshake"))
            return
        }
        do {
            for output in try channel.receive(frame) {
                switch output {
                case .send(let reply):
                    outbound?.yield(.binary(reply))
                case .established(let hello, let hostKey):
                    log.debug("secured")
                    continuation.yield(.secured(hello, hostKey: hostKey))
                case .message(let json):
                    guard let message = try? HostMessage.decode(json) else {
                        finish(.protocolError("an unreadable message"))
                        return
                    }
                    continuation.yield(.message(message))
                }
            }
        } catch SecureChannelError.hostKeyMismatch {
            finish(.hostKeyMismatch)
        } catch {
            finish(.protocolError("\(error)"))
        }
    }

    // MARK: Outbound

    /// One writer, so frames leave in the order they were sealed (Noise nonces must arrive in order).
    private nonisolated func drain(_ stream: AsyncStream<WebSocketMessage>, into socket: any WebSocketConnection) async {
        for await message in stream {
            do {
                try await socket.send(message)
            } catch let closure as WebSocketClosure {
                await finish(LinkClosure(closure))
                return
            } catch {
                await finish(.network(error.localizedDescription))
                return
            }
        }
    }

    private func keepAlive() async {
        while !finished {
            try? await Task.sleep(for: timing.pingInterval)
            guard !finished, !Task.isCancelled else { return }
            let sentAt = ContinuousClock.now
            outbound?.yield(.text(#"{"t":"ping"}"#))
            try? await Task.sleep(for: timing.pongTimeout)
            guard !finished, !Task.isCancelled else { return }
            if lastInbound < sentAt {
                finish(.timedOut)
                return
            }
        }
    }

    private func finish(_ closure: LinkClosure) {
        guard !finished else { return }
        finished = true
        log.debug("closed: \(String(describing: closure), privacy: .public)")
        channel = nil
        outbound?.finish()
        socket?.close(code: 1000)
        tasks.forEach { $0.cancel() }
        tasks = []
        continuation.yield(.closed(closure))
        continuation.finish()
    }
}
