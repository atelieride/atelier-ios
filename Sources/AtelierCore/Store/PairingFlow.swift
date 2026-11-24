import CryptoKit
import Foundation
import Observation

/// What to pair with: a typed code (relay from the app's settings) or a scanned QR code (relay, pinned key and
/// name from the code).
public struct PairingRequest: Sendable, Equatable {
    public var code: PairingCode
    public var relay: RelayEndpoint
    /// QR `k`: the handshake aborts unless the host presents this key.
    public var pinnedHostKey: Data?
    /// QR `n`, shown until `welcome` names the computer.
    public var hostName: String?

    public init(code: PairingCode, relay: RelayEndpoint, pinnedHostKey: Data? = nil, hostName: String? = nil) {
        self.code = code
        self.relay = relay
        self.pinnedHostKey = pinnedHostKey
        self.hostName = hostName
    }

    public init(invite: PairingInvite) {
        self.init(code: invite.code, relay: invite.relay, pinnedHostKey: invite.hostKey, hostName: invite.hostName)
    }
}

/// One pairing attempt (protocol §2, §5): derive the code's secrets, open `/v1/pair/{lookup}` with a fresh device
/// key, run XXpsk3, then wait for the person at the computer to allow it. On `welcome` the live channel is handed
/// over to the new computer's connection.
@MainActor
@Observable
public final class PairingFlow: Identifiable {
    public enum Phase: Equatable, Sendable {
        /// Deriving the code's secrets.
        case preparing
        case connecting
        /// The relay knows the code, but the computer isn't connected right now.
        case waitingForComputer
        /// Secured: the computer is asking its user.
        case confirming(computerName: String?)
        case paired(PairedComputer)
        case failed(Failure)
        case cancelled
    }

    public enum Failure: Error, Equatable, Sendable {
        case declined
        case expired
        case remoteAccessOff
        /// No live offer for this code: mistyped, already used, or expired.
        case codeNotFound
        case tooManyAttempts
        case unreachable
        /// The computer's key isn't the one in the QR code.
        case identityMismatch
        case timedOut
        /// The computer went away before deciding.
        case interrupted
        /// The computer speaks a protocol this app doesn't.
        case incompatible
    }

    public nonisolated let id = UUID()
    public let request: PairingRequest
    public private(set) var phase: Phase = .preparing

    @ObservationIgnored private let factory: any HostLinkFactory
    @ObservationIgnored private let deviceHello: DeviceHello
    @ObservationIgnored private let approvalTimeout: Duration
    @ObservationIgnored private let onPaired: @MainActor (VaultRecord, any HostLink, HostInfo) -> Void
    @ObservationIgnored private let deviceKey = Curve25519.KeyAgreement.PrivateKey()
    @ObservationIgnored private var link: (any HostLink)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var approvalTask: Task<Void, Never>?
    @ObservationIgnored private var hello: HostHello?
    @ObservationIgnored private var hostKey: Data?

    public init(request: PairingRequest, factory: any HostLinkFactory, deviceHello: DeviceHello,
                approvalTimeout: Duration = .seconds(90),
                onPaired: @escaping @MainActor (VaultRecord, any HostLink, HostInfo) -> Void) {
        self.request = request
        self.factory = factory
        self.deviceHello = deviceHello
        self.approvalTimeout = approvalTimeout
        self.onPaired = onPaired
    }

    /// The name to show: the computer's own once known, else the QR code's.
    public var computerName: String? {
        if case .confirming(let name?) = phase { return name }
        if case .paired(let computer) = phase { return computer.name }
        return hello?.givenName ?? request.hostName
    }

    public func start() {
        guard task == nil else { return }
        let code = request.code
        task = Task { [weak self] in
            // PBKDF2 is slow on purpose: off the main actor.
            let secrets = await Task.detached(priority: .userInitiated) { code.deriveSecrets() }.value
            guard let self, !Task.isCancelled, self.phase == .preparing else { return }
            let channel = SecureChannelConfiguration(
                kind: .pair(lookup: secrets.lookup, psk: secrets.psk),
                deviceStaticKey: self.deviceKey.rawRepresentation, pinnedHostKey: self.request.pinnedHostKey,
                deviceHello: self.deviceHello)
            let link = self.factory.makeLink(HostLinkRequest(relay: self.request.relay, channel: channel,
                                                             pairingCode: code))
            self.link = link
            self.phase = .connecting
            await link.start()
            for await event in link.events {
                if self.handle(event, from: link) { return }
            }
        }
    }

    public func cancel() {
        guard !isFinished else { return }
        phase = .cancelled
        end()
    }

    private var isFinished: Bool {
        switch phase {
        case .paired, .failed, .cancelled: true
        default: false
        }
    }

    /// Returns true once the flow is over (the link handed over or closed).
    private func handle(_ event: LinkEvent, from link: any HostLink) -> Bool {
        guard !isFinished else { return true }
        switch event {
        case .hostPresence(let online):
            if !online, phase == .connecting { phase = .waitingForComputer }
            if online, phase == .waitingForComputer { phase = .connecting }
        case .secured(let hello, let hostKey):
            self.hello = hello
            self.hostKey = hostKey
            // Atelier names nothing in the handshake (only hosts before that did): the QR code's name, if any.
            phase = .confirming(computerName: hello.givenName ?? request.hostName)
            let timeout = approvalTimeout
            approvalTask = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled, let self, case .confirming = self.phase else { return }
                self.fail(.timedOut)
            }
        case .message(.welcome(let host, let room)):
            guard let room, !room.isEmpty, let hostKey else {
                fail(.incompatible)
                return true
            }
            let now = Date()
            let computer = PairedComputer(
                id: UUID(), name: host.name.isEmpty ? (hello?.givenName ?? request.hostName ?? "Computer") : host.name,
                platform: host.platform ?? hello?.platform, roomId: room, relay: request.relay, hostKey: hostKey,
                pairedAt: now, lastConnectedAt: now)
            approvalTask?.cancel()
            phase = .paired(computer)
            onPaired(VaultRecord(computer: computer, deviceKey: deviceKey.rawRepresentation), link, host)
            return true
        case .message(.denied(let reason)):
            switch reason {
            case .declined, .unknownDevice, .other: fail(.declined)
            case .expired: fail(.expired)
            case .disabled: fail(.remoteAccessOff)
            }
            return true
        case .message:
            break
        case .closed(let closure):
            fail(failure(for: closure))
            return true
        }
        return false
    }

    private func failure(for closure: LinkClosure) -> Failure {
        switch closure {
        case .http(status: 404), .relay(code: 4404): .codeNotFound
        case .http(status: 429), .relay(code: 4429): .tooManyAttempts
        case .hostKeyMismatch: .identityMismatch
        case .relay(code: 4408), .timedOut: .timedOut
        case .hostWentAway: .interrupted
        case .protocolError: .incompatible
        case .network, .http, .cancelled: .unreachable
        case .relay:
            if case .confirming = phase { .interrupted } else { .unreachable }
        }
    }

    private func fail(_ failure: Failure) {
        guard !isFinished else { return }
        phase = .failed(failure)
        end()
    }

    private func end() {
        approvalTask?.cancel()
        task?.cancel()
        if let link { Task { await link.close() } }
    }
}
