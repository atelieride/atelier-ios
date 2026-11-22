import Foundation

/// What a link to the host reports, in order.
public enum LinkEvent: Sendable, Equatable {
    /// The relay's `status`: whether the host is connected to it.
    case hostPresence(online: Bool)
    /// The handshake completed with this host. On a device channel it may happen again after the host comes back.
    case secured(HostHello, hostKey: Data)
    case message(HostMessage)
    /// The last event.
    case closed(LinkClosure)
}

/// Why a link ended.
public enum LinkClosure: Sendable, Equatable {
    /// Closed on purpose by this device.
    case cancelled
    /// A close code from the relay, or the host's own passed through (protocol §4.3).
    case relay(code: Int)
    /// The relay refused the upgrade (404: no live offer for that lookup; 429: rate limited).
    case http(status: Int)
    /// The relay couldn't be reached, or the connection dropped.
    case network(String)
    /// The host's static key isn't the pinned one.
    case hostKeyMismatch
    /// A frame or message that couldn't be read, decrypted or parsed.
    case protocolError(String)
    /// The host left a pairing channel before it finished.
    case hostWentAway
    /// No answer in time: keep-alive or handshake.
    case timedOut

    init(_ closure: WebSocketClosure) {
        if let status = closure.httpStatus {
            self = .http(status: status)
        } else if let code = closure.closeCode, (4000...4999).contains(code) {
            self = .relay(code: code)
        } else if let failure = closure.failure {
            self = .network(failure)
        } else {
            self = .network(closure.description)
        }
    }
}

/// One connection to the host: today a relay WebSocket carrying a Noise channel; in Debug builds, also the in-app
/// fake host.
public protocol HostLink: AnyObject, Sendable {
    /// Events until (and including) `.closed`. One consumer at a time.
    var events: AsyncStream<LinkEvent> { get }
    func start() async
    /// Sent once the channel is secured; dropped otherwise.
    func send(_ message: DeviceMessage) async
    func close() async
}

/// What a link connects to.
public struct HostLinkRequest: Sendable {
    public var relay: RelayEndpoint
    public var channel: SecureChannelConfiguration
    /// The code being paired; only the fake host reads it (it decides the pairing outcome from it).
    public var pairingCode: PairingCode?

    public init(relay: RelayEndpoint, channel: SecureChannelConfiguration, pairingCode: PairingCode? = nil) {
        self.relay = relay
        self.channel = channel
        self.pairingCode = pairingCode
    }

    public var url: URL {
        switch channel.kind {
        case .pair(let lookup, _): relay.pairURL(lookup: lookup)
        case .device(let roomId): relay.deviceURL(roomId: roomId)
        }
    }
}

public protocol HostLinkFactory: Sendable {
    func makeLink(_ request: HostLinkRequest) -> any HostLink
}

/// Links through the relay over real sockets.
public struct RelayLinkFactory: HostLinkFactory {
    public var connector: any WebSocketConnecting
    public var timing: RelayHostLink.Timing

    public init(connector: any WebSocketConnecting = URLSessionWebSocketConnector(),
                timing: RelayHostLink.Timing = .init()) {
        self.connector = connector
        self.timing = timing
    }

    public func makeLink(_ request: HostLinkRequest) -> any HostLink {
        RelayHostLink(request: request, connector: connector, timing: timing)
    }
}
