import CryptoKit
import Foundation

/// The two kinds of device channel (protocol §4.2, §5) and what each handshake needs.
public enum SecureChannelKind: Sendable, Hashable, CustomStringConvertible {
    /// `/v1/pair/{lookup}`: XXpsk3 with the pairing code's psk.
    case pair(lookup: String, psk: Data)
    /// `/v1/device/{roomId}`: XX, for a device the host already knows.
    case device(roomId: String)

    public var name: String {
        switch self {
        case .pair: "pair"
        case .device: "device"
        }
    }

    /// The lookup or the roomId of the URL the device opened.
    public var id: String {
        switch self {
        case .pair(let lookup, _): lookup
        case .device(let roomId): roomId
        }
    }

    public var psk: Data? {
        if case .pair(_, let psk) = self { return psk }
        return nil
    }

    public var pattern: NoisePattern {
        switch self {
        case .pair: .xxpsk3
        case .device: .xx
        }
    }

    /// `"atelier-remote-v1" ‖ 0x00 ‖ kind ‖ 0x00 ‖ id`.
    public var prologue: Data { Self.prologue(kind: name, id: id) }

    public static func prologue(kind: String, id: String) -> Data {
        Data("atelier-remote-v1".utf8) + Data([0]) + Data(kind.utf8) + Data([0]) + Data(id.utf8)
    }

    // Never print the psk.
    public var description: String { "\(name)(\(id.prefix(6))…)" }
}

public struct SecureChannelConfiguration: Sendable {
    public var kind: SecureChannelKind
    /// The device's static X25519 private key, raw.
    public var deviceStaticKey: Data
    /// The host's static public key the device expects (QR `k`, or the one from pairing); nil only when pairing by
    /// typed code.
    public var pinnedHostKey: Data?
    public var deviceHello: DeviceHello
    public var messageLimit: UInt64
    /// Tests only: replays a fixed ephemeral key.
    public var ephemeralKey: Data?

    public init(kind: SecureChannelKind, deviceStaticKey: Data, pinnedHostKey: Data?, deviceHello: DeviceHello,
                messageLimit: UInt64 = SecureChannel.messageLimit, ephemeralKey: Data? = nil) {
        self.kind = kind
        self.deviceStaticKey = deviceStaticKey
        self.pinnedHostKey = pinnedHostKey
        self.deviceHello = deviceHello
        self.messageLimit = messageLimit
        self.ephemeralKey = ephemeralKey
    }
}

public enum SecureChannelError: Error, Equatable, Sendable {
    /// A frame arrived when none was expected (before the handshake started, or a second start).
    case unexpectedFrame
    /// The host's static key isn't the pinned one.
    case hostKeyMismatch
    case invalidHostHello
    case noise(NoiseError)
    case framing(FramingError)
    /// 2^32 transport messages in one direction: the device reconnects.
    case messageLimitReached
    case notEstablished
    /// The channel failed earlier and stays closed.
    case closed
}

/// The device's end of one channel (protocol §5): the Noise handshake as initiator, pinning, then transport framing.
/// Network-free: frames go in and out as `Data`, so it runs the same in tests and over the relay. Any failure closes
/// it for good.
public final class SecureChannel {
    public static let messageLimit: UInt64 = 1 << 32

    public enum Output: Equatable {
        /// A frame to send to the host.
        case send(Data)
        /// The handshake completed: the host's hello and static public key.
        case established(HostHello, hostKey: Data)
        /// One whole application message (UTF-8 JSON).
        case message(Data)
    }

    private enum Phase {
        case idle, awaitingMessage2, established, failed
    }

    private let configuration: SecureChannelConfiguration
    private let handshake: NoiseHandshakeState
    private var transport: NoiseTransport?
    private var reassembler = TransportReassembler()
    private var phase = Phase.idle

    public init(configuration: SecureChannelConfiguration) throws {
        self.configuration = configuration
        do {
            handshake = try NoiseHandshakeState(
                pattern: configuration.kind.pattern, role: .initiator, prologue: configuration.kind.prologue,
                staticKey: .init(rawRepresentation: configuration.deviceStaticKey), psk: configuration.kind.psk,
                ephemeralKey: try configuration.ephemeralKey.map { try .init(rawRepresentation: $0) })
        } catch let error as NoiseError {
            throw SecureChannelError.noise(error)
        } catch {
            throw SecureChannelError.noise(.invalidKey)
        }
    }

    public var isEstablished: Bool { phase == .established }

    /// Handshake message 1 (`e`, empty payload).
    public func start() throws -> Data {
        // A second start is the caller's mistake; it leaves the handshake in progress alone.
        guard phase == .idle else { throw SecureChannelError.unexpectedFrame }
        do {
            let message = try handshake.writeMessage(payload: Data())
            phase = .awaitingMessage2
            return message
        } catch let error as NoiseError {
            throw fail(.noise(error))
        }
    }

    /// One frame from the host.
    public func receive(_ frame: Data) throws -> [Output] {
        switch phase {
        case .idle: throw fail(.unexpectedFrame)
        case .failed: throw SecureChannelError.closed
        case .awaitingMessage2: return try finishHandshake(frame)
        case .established: return try openTransport(frame)
        }
    }

    /// One application message to the host, as the frames to send.
    public func seal(_ message: Data) throws -> [Data] {
        switch phase {
        case .failed: throw SecureChannelError.closed
        case .idle, .awaitingMessage2: throw SecureChannelError.notEstablished
        case .established: break
        }
        do {
            let fragments = try TransportFraming.fragments(of: message)
            guard transport!.sentCount + UInt64(fragments.count) <= configuration.messageLimit else {
                throw fail(.messageLimitReached)
            }
            return try fragments.map { try transport!.encrypt($0) }
        } catch let error as FramingError {
            // Too large to send: the caller's mistake, the channel stays usable.
            throw SecureChannelError.framing(error)
        } catch let error as NoiseError {
            throw fail(.noise(error))
        }
    }

    private func finishHandshake(_ message2: Data) throws -> [Output] {
        do {
            let payload = try handshake.readMessage(message2)
            guard let hostKey = handshake.remoteStaticKey else { throw fail(.noise(.invalidKey)) }
            // Pinning before message 3: a host that isn't the expected one never learns this device's key.
            if let pin = configuration.pinnedHostKey, pin != hostKey { throw fail(.hostKeyMismatch) }
            // Message 2 names nothing now (protocol §5): no payload at all is as good as `{"v":1,"name":""}`.
            let hello = payload.isEmpty ? HostHello(v: nil) : try? JSONDecoder().decode(HostHello.self, from: payload)
            guard let hello else { throw fail(.invalidHostHello) }
            let message3 = try handshake.writeMessage(payload: configuration.deviceHello.payload())
            transport = try handshake.split()
            phase = .established
            return [.send(message3), .established(hello, hostKey: hostKey)]
        } catch let error as NoiseError {
            throw fail(.noise(error))
        }
    }

    private func openTransport(_ frame: Data) throws -> [Output] {
        guard transport!.receivedCount < configuration.messageLimit else { throw fail(.messageLimitReached) }
        do {
            let plaintext = try transport!.decrypt(frame)
            guard let message = try reassembler.append(plaintext) else { return [] }
            return [.message(message)]
        } catch let error as NoiseError {
            throw fail(.noise(error))
        } catch let error as FramingError {
            throw fail(.framing(error))
        }
    }

    private func fail(_ error: SecureChannelError) -> SecureChannelError {
        phase = .failed
        transport = nil
        return error
    }
}
