import CryptoKit
import Foundation
@testable import AtelierCore

/// The host's side of one device channel (protocol §5), for tests: a Noise responder with the same prologue,
/// hellos and transport framing the Mac uses.
final class TestHostChannel {
    let hostStatic: Curve25519.KeyAgreement.PrivateKey
    let hello: HostHello
    private let handshake: NoiseHandshakeState
    private var transport: NoiseTransport?
    private var reassembler = TransportReassembler()
    private(set) var deviceHello: DeviceHello?
    private(set) var deviceKey: Data?

    init(kind: SecureChannelKind, hostStatic: Curve25519.KeyAgreement.PrivateKey = .init(),
         hello: HostHello = HostHello(name: "Studio Mac", app: "2.4.0", platform: "darwin"),
         prologueID: String? = nil) throws {
        self.hostStatic = hostStatic
        self.hello = hello
        let prologue = SecureChannelKind.prologue(kind: kind.name, id: prologueID ?? kind.id)
        handshake = try NoiseHandshakeState(pattern: kind.pattern, role: .responder, prologue: prologue,
                                            staticKey: hostStatic, psk: kind.psk)
    }

    var isEstablished: Bool { transport != nil }

    /// Message 1 in, message 2 out.
    func answer(_ message1: Data) throws -> Data {
        _ = try handshake.readMessage(message1)
        return try handshake.writeMessage(payload: try JSONEncoder().encode(hello))
    }

    /// Message 3 in: the device hello, then transport.
    func finish(_ message3: Data) throws {
        let payload = try handshake.readMessage(message3)
        deviceHello = try JSONDecoder().decode(DeviceHello.self, from: payload)
        deviceKey = handshake.remoteStaticKey
        transport = try handshake.split()
    }

    func seal(_ message: Data) throws -> [Data] {
        try TransportFraming.fragments(of: message).map { try transport!.encrypt($0) }
    }

    func seal(json: String) throws -> [Data] { try seal(Data(json.utf8)) }

    /// One frame in; a whole application message once its last fragment arrives.
    func open(_ frame: Data) throws -> Data? {
        try reassembler.append(try transport!.decrypt(frame))
    }
}
