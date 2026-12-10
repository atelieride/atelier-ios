import Foundation
import Security
import Synchronization

/// A computer this device is paired with.
public struct PairedComputer: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public var name: String
    public var platform: String?
    /// The room the device reconnects to (`/v1/device/{roomId}`), from the pairing `welcome`.
    public var roomId: String
    public var relay: RelayEndpoint
    /// The host's static public key, pinned on every connection.
    public var hostKey: Data
    public var pairedAt: Date
    public var lastConnectedAt: Date?

    public init(id: UUID, name: String, platform: String?, roomId: String, relay: RelayEndpoint, hostKey: Data,
                pairedAt: Date, lastConnectedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.platform = platform
        self.roomId = roomId
        self.relay = relay
        self.hostKey = hostKey
        self.pairedAt = pairedAt
        self.lastConnectedAt = lastConnectedAt
    }
}

/// A paired computer with this device's static private key for it. Each pairing gets a key of its own, so two
/// computers can't tell they talk to the same phone, and unpairing destroys the key.
public struct VaultRecord: Codable, Sendable, Equatable {
    public var computer: PairedComputer
    public var deviceKey: Data
    /// When this device unpaired the computer, on a farewell still owed to it (`AppEnvironment.farewells`); nil on a
    /// paired computer.
    public var unpairedAt: Date?

    public init(computer: PairedComputer, deviceKey: Data, unpairedAt: Date? = nil) {
        self.computer = computer
        self.deviceKey = deviceKey
        self.unpairedAt = unpairedAt
    }
}

public protocol ComputerVault: Sendable {
    /// Every paired computer, oldest pairing first.
    func load() throws -> [VaultRecord]
    func save(_ record: VaultRecord) throws
    func delete(_ id: UUID) throws
}

public enum VaultError: Error, Equatable {
    case keychain(OSStatus)
}

/// Paired computers in the Keychain: one generic-password item each, readable only while the device is unlocked,
/// never synced or backed up to another device.
public struct KeychainVault: ComputerVault {
    public static let defaultService = "dev.useatelier.ios.computers"
    /// Where the farewells still owed to unpaired computers are kept, apart from the paired ones.
    public static let farewellsService = "dev.useatelier.ios.farewells"
    public let service: String

    public init(service: String = KeychainVault.defaultService) {
        self.service = service
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecUseDataProtectionKeychain as String: true]
    }

    public func load() throws -> [VaultRecord] {
        var query = baseQuery
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
        let items = result as? [Data] ?? []
        // A record this build can't read (say, an http relay paired by a Debug build) is skipped, not fatal.
        return items.compactMap { try? JSONDecoder().decode(VaultRecord.self, from: $0) }
            .sorted { $0.computer.pairedAt < $1.computer.pairedAt }
    }

    public func save(_ record: VaultRecord) throws {
        let data = try JSONEncoder().encode(record)
        var query = baseQuery
        query[kSecAttrAccount as String] = record.computer.id.uuidString
        let update: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw VaultError.keychain(status) }
        query.merge(update) { $1 }
        query[kSecAttrSynchronizable as String] = false
        query[kSecAttrLabel as String] = "Atelier pairing"
        let added = SecItemAdd(query as CFDictionary, nil)
        guard added == errSecSuccess else { throw VaultError.keychain(added) }
    }

    public func delete(_ id: UUID) throws {
        var query = baseQuery
        query[kSecAttrAccount as String] = id.uuidString
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError.keychain(status) }
    }

    /// Removes every item of this service (tests use a service of their own).
    func deleteAll() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError.keychain(status) }
    }

    /// The items' attributes, for tests that check how they're stored.
    func attributes() throws -> [[String: Any]] {
        var query = baseQuery
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
        return result as? [[String: Any]] ?? []
    }
}

/// A vault that forgets everything on exit: tests, previews and the fake host.
public final class InMemoryVault: ComputerVault {
    private let records = Mutex<[UUID: VaultRecord]>([:])

    public init(_ initial: [VaultRecord] = []) {
        records.withLock { store in
            for record in initial { store[record.computer.id] = record }
        }
    }

    public func load() throws -> [VaultRecord] {
        records.withLock { Array($0.values) }.sorted { $0.computer.pairedAt < $1.computer.pairedAt }
    }

    public func save(_ record: VaultRecord) throws {
        records.withLock { $0[record.computer.id] = record }
    }

    public func delete(_ id: UUID) throws {
        _ = records.withLock { $0.removeValue(forKey: id) }
    }
}
