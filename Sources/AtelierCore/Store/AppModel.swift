import Foundation
import Observation

/// What the app model is built from: real Keychain and relay in the app, in-memory ones in tests, previews and the
/// fake host.
public struct AppEnvironment {
    public var vault: any ComputerVault
    /// Computers unpaired on this device that haven't heard it yet (protocol §6.2 "Unpairing on the device"), apart
    /// from the paired ones so that nothing lists them.
    public var farewells: any ComputerVault
    public var linkFactory: any HostLinkFactory
    public var deviceHello: DeviceHello
    public var defaults: UserDefaults
    public var relayPolicy: RelayPolicy
    public var backoff: Backoff
    /// Each computer's push key, shared with the notification service extension.
    public var pushKeys: any PushKeyStore
    /// Where this build's push token is valid.
    public var pushEnvironment: PushEnvironment
    /// How each conversation's dialog paces its reads (fast against the fake host in tests).
    public var dialogTiming: DialogTiming

    public init(vault: any ComputerVault, farewells: any ComputerVault = InMemoryVault(),
                linkFactory: any HostLinkFactory, deviceHello: DeviceHello,
                defaults: UserDefaults, relayPolicy: RelayPolicy = .current, backoff: Backoff = Backoff(),
                pushKeys: any PushKeyStore = InMemoryPushKeyStore(),
                pushEnvironment: PushEnvironment = .current, dialogTiming: DialogTiming = DialogTiming()) {
        self.vault = vault
        self.farewells = farewells
        self.linkFactory = linkFactory
        self.deviceHello = deviceHello
        self.defaults = defaults
        self.relayPolicy = relayPolicy
        self.backoff = backoff
        self.pushKeys = pushKeys
        self.pushEnvironment = pushEnvironment
        self.dialogTiming = dialogTiming
    }
}

extension PushEnvironment {
    /// Debug builds are signed for development, so their tokens are sandbox ones.
    public static var current: PushEnvironment {
        #if DEBUG
        .sandbox
        #else
        .production
        #endif
    }
}

/// Whether this device shows notifications, as the system says.
public enum PushAuthorization: Sendable, Equatable {
    /// Not asked yet: nothing is registered or unregistered.
    case undecided
    case allowed
    case denied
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
    /// The APNs device token, hex; nil until the system gives one.
    public private(set) var pushToken: String?
    public private(set) var pushAuthorization: PushAuthorization = .undecided
    /// The phone's own appearance (Settings › Appearance); off, it dresses like the computer shown.
    public private(set) var phoneLook: PhoneLook

    @ObservationIgnored public let environment: AppEnvironment
    /// The places this device started or opened sessions in, per computer, in the model's defaults (the fake host's
    /// are emptied at each launch).
    @ObservationIgnored public let recentPlaces: RecentPlacesStore
    @ObservationIgnored private let looks: LookCache
    @ObservationIgnored private var isActive = true
    /// Computers unpaired here that haven't heard it yet: each has a connection of its own, never shown, that says
    /// `unpair` once the computer can be reached (protocol §6.2 "Unpairing on the device").
    @ObservationIgnored private var farewells: [UUID: ComputerConnection] = [:]

    static let selectedKey = "selectedComputer"
    static let relayOverrideKey = "relayOverride"
    /// How long a farewell is owed: a computer out of reach for longer is given up on.
    static let farewellLife: TimeInterval = 30 * 24 * 3600

    public init(environment: AppEnvironment) {
        self.environment = environment
        recentPlaces = RecentPlacesStore(defaults: environment.defaults)
        looks = LookCache(defaults: environment.defaults)
        phoneLook = looks.phone
        do {
            for record in try environment.vault.load() { add(record) }
        } catch {
            storageError = "Couldn't read paired computers from the Keychain."
        }
        // Unreadable farewells are tried again at the next launch: nothing to show for them.
        for record in (try? environment.farewells.load()) ?? [] { owe(record, start: false) }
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
            backoff: environment.backoff, dialogTiming: environment.dialogTiming
        ) { [weak self] computer in
            self?.computerChanged(computer, deviceKey: record.deviceKey)
        }
        connection.onOnline = { [weak self] connection in self?.registerPush(on: connection) }
        let id = record.computer.id
        connection.look = looks.look(for: id)
        connection.onLook = { [looks] look in looks.save(look, for: id) }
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
        // A voice on the computer shown until now keeps its connection: it needs it whichever computer is shown.
        selectedConnection?.background()
        selectedComputerID = id
        environment.defaults.set(id.uuidString, forKey: Self.selectedKey)
        if isActive { selectedConnection?.resume() }
    }

    /// Forgets a computer on this device: closes its connection, drops what the device kept of it (its look, the places
    /// the person was in there, its push key), and tells the computer, which removes this device too. Until it has
    /// heard, the device keeps only that pairing's key, as a farewell nothing lists.
    public func unpair(_ id: UUID) {
        // A computer that removed this device, or isn't the one paired any more, has nothing left to hear.
        let owed = switch connections[id]?.status {
        case .stopped(.removed), .stopped(.identityChanged): false
        default: true
        }
        let record = owed ? (try? environment.vault.load())?.first { $0.computer.id == id } : nil
        connections[id]?.stop()
        connections[id] = nil
        computers.removeAll { $0.id == id }
        looks.forget(id)
        recentPlaces.forget(id)
        do {
            // The farewell is kept before the pairing goes, so the key the computer knows is never lost meanwhile.
            if var record {
                record.unpairedAt = Date()
                try environment.farewells.save(record)
                owe(record, start: isActive)
            }
            try environment.vault.delete(id)
            try environment.pushKeys.delete(for: id)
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

    // MARK: Look

    /// What the phone wears now: its own look when customized, else the shown computer's, else Aurora.
    public var effectiveLook: EffectiveLook {
        EffectiveLook.resolve(computer: selectedConnection?.look, phone: phoneLook)
    }

    /// The theme whose icon the Home Screen shows: the look's, or the one picked while customized.
    public var appIconTheme: String {
        phoneLook.iconTheme(wearing: effectiveLook)
    }

    /// Changes the phone's own appearance, given the shown computer's look, and keeps it.
    public func changePhoneLook(_ change: (inout PhoneLook, ComputerLook?) -> Void) {
        var look = phoneLook
        change(&look, selectedConnection?.look)
        guard look != phoneLook else { return }
        phoneLook = look
        looks.phone = look
    }

    // MARK: Push notifications

    /// The system's device token (nil when registration failed). Online computers hear of a new one at once.
    public func setPushToken(_ token: Data?) {
        let hex = token.map { $0.map { String(format: "%02x", $0) }.joined() }
        guard hex != pushToken else { return }
        pushToken = hex
        connections.values.filter { $0.status == .online }.forEach(registerPush(on:))
    }

    public func setPushAuthorization(_ authorization: PushAuthorization) {
        guard authorization != pushAuthorization else { return }
        pushAuthorization = authorization
        connections.values.filter { $0.status == .online }.forEach(registerPush(on:))
    }

    /// Tells a computer where to send notifications, or to stop. Sent on every connection: tokens change, and the
    /// computer may have forgotten a dead one.
    private func registerPush(on connection: ComputerConnection) {
        let registration: PushRegistration?
        switch pushAuthorization {
        case .undecided:
            return
        case .denied:
            registration = nil
        case .allowed:
            guard let pushToken, let key = try? environment.pushKeys.key(for: connection.id) else { return }
            registration = PushRegistration(token: pushToken, environment: environment.pushEnvironment,
                                            key: key.encoded)
        }
        Task { try? await connection.registerPush(registration) }
    }

    /// The paired computer whose key a notification names.
    public func computer(forKeyId keyId: String) -> UUID? {
        guard let id = (try? environment.pushKeys.find(keyId: keyId))?.computer else { return nil }
        return connections[id] == nil ? nil : id
    }

    // MARK: Widgets

    /// What widgets show: the computer on screen, as its connection lists it now; nil when none is shown. It is dated
    /// when its lists were last known current: now while online, else when the connection left online (lists kept
    /// since the computer went away must not look fresh).
    public func widgetSnapshot(now: Date) -> WidgetSnapshot? {
        guard let connection = selectedConnection else { return nil }
        let online = connection.status == .online
        var snapshot = WidgetSnapshot.make(
            computer: connection.computer, online: online, projects: connection.projects,
            sessions: connection.sessions, entries: connection.sectionEntries, accounts: connection.accounts,
            palette: effectiveLook.palette, now: now)
        if !online, let left = connection.leftOnlineAt { snapshot.updatedAt = min(left, now) }
        return snapshot
    }

    // MARK: Foreground and background

    public func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            selectedConnection?.resume()
            farewells.values.forEach { $0.resume() }
        } else {
            connections.values.forEach { $0.background() }
            farewells.values.forEach { $0.background() }
        }
    }

    /// The first connection when the app starts, and the farewells still owed.
    public func startSelected() {
        guard isActive else { return }
        selectedConnection?.start()
        farewells.values.forEach { $0.start() }
    }

    // MARK: Farewells

    /// Tells an unpaired computer, through a connection of its own, as soon as it can be reached; gives up on one
    /// unpaired more than `farewellLife` ago.
    private func owe(_ record: VaultRecord, start: Bool) {
        let id = record.computer.id
        if let since = record.unpairedAt, Date().timeIntervalSince(since) > Self.farewellLife {
            return farewellDone(id)
        }
        // Never saved back: the computer is no longer paired here, whatever its welcome says.
        let connection = ComputerConnection(
            record: record, factory: environment.linkFactory, deviceHello: environment.deviceHello,
            backoff: environment.backoff, dialogTiming: environment.dialogTiming) { _ in }
        connection.onOnline = { [weak self] connection in self?.sayGoodbye(on: connection) }
        connection.onStopped = { [weak self] connection, problem in
            // Removed there already, or another computer now: no one left to tell. Remote access turned off there:
            // the foreground tries again.
            if problem != .remoteAccessOff { self?.farewellDone(connection.id) }
        }
        farewells[id]?.stop()
        farewells[id] = connection
        if start { connection.start() }
    }

    private func sayGoodbye(on connection: ComputerConnection) {
        Task { [weak self] in
            do {
                try await connection.unpair()
            } catch let error as RequestError where error.needsNewerHost {
                // An Atelier from before `unpair`: it keeps listing this device, but wakes it no more.
                do { try await connection.registerPush(nil) } catch { return }
            } catch {
                // Not heard (the link dropped, no answer): said again when the connection is next online.
                return
            }
            self?.farewellDone(connection.id)
        }
    }

    private func farewellDone(_ id: UUID) {
        farewells.removeValue(forKey: id)?.stop()
        try? environment.farewells.delete(id)
    }
}
