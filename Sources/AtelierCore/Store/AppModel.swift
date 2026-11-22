import Foundation
import Observation

/// What the app model is built from: real Keychain and relay in the app, in-memory ones in tests, previews and the
/// fake host.
public struct AppEnvironment {
    public var vault: any ComputerVault
    public var linkFactory: any HostLinkFactory
    public var deviceHello: DeviceHello
    public var defaults: UserDefaults
    public var relayPolicy: RelayPolicy
    public var backoff: Backoff

    public init(vault: any ComputerVault, linkFactory: any HostLinkFactory, deviceHello: DeviceHello,
                defaults: UserDefaults, relayPolicy: RelayPolicy = .current, backoff: Backoff = Backoff()) {
        self.vault = vault
        self.linkFactory = linkFactory
        self.deviceHello = deviceHello
        self.defaults = defaults
        self.relayPolicy = relayPolicy
        self.backoff = backoff
    }
}

/// The app's state: paired computers (several may be paired; one is shown at a time), their connections, and the
/// pairing in progress.
@MainActor
@Observable
public final class AppModel {
    public private(set) var computers: [PairedComputer] = []
    public private(set) var connections: [UUID: ComputerConnection] = [:]
    public private(set) var pairing: PairingFlow?
    /// Set when the Keychain couldn't be read or written.
    public private(set) var storageError: String?
    public private(set) var selectedComputerID: UUID?

    @ObservationIgnored public let environment: AppEnvironment
    @ObservationIgnored private var isActive = true

    static let selectedKey = "selectedComputer"
    static let relayOverrideKey = "relayOverride"

    public init(environment: AppEnvironment) {
        self.environment = environment
        do {
            for record in try environment.vault.load() { add(record) }
        } catch {
            storageError = "Couldn't read paired computers from the Keychain."
        }
        let stored = environment.defaults.string(forKey: Self.selectedKey).flatMap(UUID.init(uuidString:))
        selectedComputerID = computers.first { $0.id == stored }?.id ?? computers.last?.id
    }

    public var selectedConnection: ComputerConnection? {
        selectedComputerID.flatMap { connections[$0] }
    }

    // MARK: Relay

    /// The relay for typed codes: the Debug override if set, else the build's default.
    public var relayForCodes: String {
        get {
            if environment.relayPolicy.allowsLocalHTTP,
               let override = environment.defaults.string(forKey: Self.relayOverrideKey), !override.isEmpty {
                return override
            }
            return RelayEndpoint.buildDefault
        }
        set {
            environment.defaults.set(newValue == RelayEndpoint.buildDefault ? nil : newValue, forKey: Self.relayOverrideKey)
        }
    }

    // MARK: Computers

    @discardableResult
    private func add(_ record: VaultRecord) -> ComputerConnection {
        let connection = ComputerConnection(
            record: record, factory: environment.linkFactory, deviceHello: environment.deviceHello,
            backoff: environment.backoff
        ) { [weak self] computer in
            self?.computerChanged(computer, deviceKey: record.deviceKey)
        }
        connections[record.computer.id] = connection
        computers.removeAll { $0.id == record.computer.id }
        computers.append(record.computer)
        return connection
    }

    private func computerChanged(_ computer: PairedComputer, deviceKey: Data) {
        if let index = computers.firstIndex(where: { $0.id == computer.id }) { computers[index] = computer }
        do {
            try environment.vault.save(VaultRecord(computer: computer, deviceKey: deviceKey))
        } catch {
            storageError = "Couldn't save \(computer.name) to the Keychain."
        }
    }

    public func select(_ id: UUID) {
        guard connections[id] != nil, id != selectedComputerID else { return }
        selectedConnection?.pause()
        selectedComputerID = id
        environment.defaults.set(id.uuidString, forKey: Self.selectedKey)
        if isActive { selectedConnection?.resume() }
    }

    /// Forgets a computer on this device: closes its connection and deletes its key. The computer keeps listing the
    /// device until removed there (the protocol has no device-side unpair).
    public func unpair(_ id: UUID) {
        connections[id]?.stop()
        connections[id] = nil
        computers.removeAll { $0.id == id }
        do {
            try environment.vault.delete(id)
        } catch {
            storageError = "Couldn't remove the pairing from the Keychain."
        }
        if selectedComputerID == id {
            selectedComputerID = computers.last?.id
            environment.defaults.set(selectedComputerID?.uuidString, forKey: Self.selectedKey)
            if isActive { selectedConnection?.resume() }
        }
    }

    // MARK: Pairing

    @discardableResult
    public func beginPairing(_ request: PairingRequest) -> PairingFlow {
        pairing?.cancel()
        let flow = PairingFlow(request: request, factory: environment.linkFactory,
                               deviceHello: environment.deviceHello) { [weak self] record, link, host in
            self?.paired(record, link: link, host: host)
        }
        pairing = flow
        flow.start()
        return flow
    }

    /// Dismisses the pairing (cancelling it if still running).
    public func endPairing() {
        pairing?.cancel()
        pairing = nil
    }

    private func paired(_ record: VaultRecord, link: any HostLink, host: HostInfo) {
        do {
            try environment.vault.save(record)
        } catch {
            storageError = "Couldn't save the pairing to the Keychain."
        }
        selectedConnection?.pause()
        let connection = add(record)
        selectedComputerID = record.computer.id
        environment.defaults.set(record.computer.id.uuidString, forKey: Self.selectedKey)
        connection.adopt(link, host: host)
    }

    // MARK: Foreground and background

    public func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active { selectedConnection?.resume() } else { connections.values.forEach { $0.pause() } }
    }

    /// The first connection when the app starts.
    public func startSelected() {
        if isActive { selectedConnection?.start() }
    }
}
