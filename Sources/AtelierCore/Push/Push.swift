import CryptoKit
import Foundation
import Security
import Synchronization
import UserNotifications

/// The key a computer seals this device's notifications with (protocol §7): 32 random bytes, one per paired
/// computer, never leaving the device but in the `push` registration to that computer.
public struct PushKey: Sendable, Hashable {
    public let bytes: Data

    public init?(bytes: Data) {
        guard bytes.count == 32 else { return nil }
        // Zero-based: CryptoKit traps on a slice.
        self.bytes = Data(bytes)
    }

    public init?(encoded: String) {
        guard let bytes = Base64URL.decode(encoded) else { return nil }
        self.init(bytes: bytes)
    }

    public static func generate() -> PushKey {
        PushKey(bytes: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })!
    }

    /// base64url, as `push` sends it.
    public var encoded: String { Base64URL.encode(bytes) }

    /// `b64url(SHA-256("atelier-push-v1" ‖ pushKey)[0..8])`: how a notification names its key without giving it away.
    public var keyId: String {
        let digest = SHA256.hash(data: Data(PushSeal.label.utf8) + bytes)
        return Base64URL.encode(Data(digest.prefix(8)))
    }
}

/// What a notification says, once opened (protocol §7).
public struct PushNotice: Codable, Sendable, Hashable {
    public enum Kind: Sendable, Hashable, Codable {
        case waiting, done, error
        case other(String)

        public init(from decoder: any Decoder) throws {
            switch try decoder.singleValueContainer().decode(String.self) {
            case "waiting": self = .waiting
            case "done": self = .done
            case "error": self = .error
            case let other: self = .other(other)
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .waiting: try container.encode("waiting")
            case .done: try container.encode("done")
            case .error: try container.encode("error")
            case .other(let value): try container.encode(value)
            }
        }
    }

    public var kind: Kind
    public var title: String
    /// The project's name.
    public var subtitle: String
    public var body: String
    /// The project's id: notifications are threaded by it.
    public var project: String
    /// The terminal's id: a tap opens it.
    public var id: String
    /// Milliseconds since 1970.
    public var at: Double
    /// A session waiting for a permission its row can answer: that wait's key (`Session.answerableWait`), so the
    /// notification offers Allow and Deny for that very request. Nil for every other notice, and from a computer
    /// whose Atelier predates it.
    public var wait: String?

    public init(kind: Kind, title: String, subtitle: String, body: String, project: String, id: String, at: Double,
                wait: String? = nil) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.project = project
        self.id = id
        self.at = at
        self.wait = wait
    }

    private enum CodingKeys: String, CodingKey { case kind, title, subtitle, body, project, id, at, wait }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .other("")
        title = try c.decode(String.self, forKey: .title)
        subtitle = (try? c.decodeIfPresent(String.self, forKey: .subtitle)) ?? ""
        body = try c.decode(String.self, forKey: .body)
        project = try c.decode(String.self, forKey: .project)
        id = try c.decode(String.self, forKey: .id)
        at = (try? c.decodeIfPresent(Double.self, forKey: .at)) ?? 0
        wait = (try? c.decodeIfPresent(String.self, forKey: .wait)).flatMap { $0?.isEmpty == false ? $0 : nil }
    }
}

/// `p = b64url(nonce ‖ AES-256-GCM(pushKey, nonce, plaintext, aad = "atelier-push-v1" ‖ keyId))`, the tag after the
/// ciphertext (protocol §7).
public enum PushSeal {
    static let label = "atelier-push-v1"
    private static let nonceLength = 12
    private static let tagLength = 16

    public enum Failure: Error, Equatable, Sendable {
        /// Not base64url, or too short to hold a nonce and a tag.
        case malformed
        /// Another key, or an altered payload.
        case notAuthentic
        /// Authentic, but not a notice this version can read.
        case unreadable
    }

    private static func aad(_ key: PushKey) -> Data {
        Data((label + key.keyId).utf8)
    }

    public static func open(_ p: String, key: PushKey) throws -> PushNotice {
        guard let bytes = Base64URL.decode(p), bytes.count >= nonceLength + tagLength else { throw Failure.malformed }
        let plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: Data(bytes.prefix(nonceLength))),
                ciphertext: Data(bytes.dropFirst(nonceLength).dropLast(tagLength)),
                tag: Data(bytes.suffix(tagLength)))
            plaintext = try AES.GCM.open(box, using: SymmetricKey(data: key.bytes), authenticating: aad(key))
        } catch {
            throw Failure.notAuthentic
        }
        do {
            return try JSONDecoder().decode(PushNotice.self, from: plaintext)
        } catch {
            throw Failure.unreadable
        }
    }

    /// What the computer does; here for the fake host and the tests.
    public static func seal(_ plaintext: Data, key: PushKey, nonce: Data? = nil) throws -> String {
        let nonce = try nonce.map { try AES.GCM.Nonce(data: Data($0)) } ?? AES.GCM.Nonce()
        let box = try AES.GCM.seal(Data(plaintext), using: SymmetricKey(data: key.bytes), nonce: nonce,
                                   authenticating: aad(key))
        return Base64URL.encode(Data(nonce) + box.ciphertext + box.tag)
    }
}

/// Each paired computer's push key, where the notification service extension can read it.
public protocol PushKeyStore: Sendable {
    /// The computer's key, made the first time it's asked for.
    func key(for computer: UUID) throws -> PushKey
    /// The key a notification names, and whose it is.
    func find(keyId: String) throws -> (computer: UUID, key: PushKey)?
    /// Unpairing forgets the key.
    func delete(for computer: UUID) throws
}

/// Push keys in the Keychain, one generic-password item per computer, in a group the app and its notification
/// service extension share. Readable after the first unlock (notifications arrive while the phone is locked), never
/// synced or restored to another device.
public struct KeychainPushKeyStore: PushKeyStore {
    public static let defaultService = "dev.useatelier.ios.push"
    public let service: String
    /// The keychain access group shared with the extension; nil uses the app's default group.
    public let accessGroup: String?

    public init(service: String = KeychainPushKeyStore.defaultService, accessGroup: String?) {
        self.service = service
        self.accessGroup = accessGroup
    }

    private var baseQuery: [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecUseDataProtectionKeychain as String: true]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    public func key(for computer: UUID) throws -> PushKey {
        var query = baseQuery
        query[kSecAttrAccount as String] = computer.uuidString
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, let key = PushKey(bytes: data) { return key }
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError.keychain(status) }
        if status == errSecSuccess { try delete(for: computer) }

        let key = PushKey.generate()
        var add = baseQuery
        add[kSecAttrAccount as String] = computer.uuidString
        add[kSecValueData as String] = key.bytes
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrSynchronizable as String] = false
        add[kSecAttrLabel as String] = "Atelier notifications"
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw VaultError.keychain(added) }
        return key
    }

    public func find(keyId: String) throws -> (computer: UUID, key: PushKey)? {
        var query = baseQuery
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
        for item in result as? [[String: Any]] ?? [] {
            guard let account = item[kSecAttrAccount as String] as? String, let computer = UUID(uuidString: account),
                  let data = item[kSecValueData as String] as? Data, let key = PushKey(bytes: data),
                  key.keyId == keyId else { continue }
            return (computer, key)
        }
        return nil
    }

    public func delete(for computer: UUID) throws {
        var query = baseQuery
        query[kSecAttrAccount as String] = computer.uuidString
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError.keychain(status) }
    }

    /// Removes every key of this service (tests use a service of their own).
    func deleteAll() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError.keychain(status) }
    }

    #if DEBUG
    /// A given key for a computer: the fake host's push check seals with a key it knows.
    public func adopt(_ key: PushKey, for computer: UUID) throws {
        try delete(for: computer)
        var add = baseQuery
        add[kSecAttrAccount as String] = computer.uuidString
        add[kSecValueData as String] = key.bytes
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
    }
    #endif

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

/// Push keys that live as long as the process: tests, previews and the fake host.
public final class InMemoryPushKeyStore: PushKeyStore {
    private let keys = Mutex<[UUID: PushKey]>([:])

    public init() {}

    public func key(for computer: UUID) throws -> PushKey {
        keys.withLock { keys in
            if let key = keys[computer] { return key }
            let key = PushKey.generate()
            keys[computer] = key
            return key
        }
    }

    public func find(keyId: String) throws -> (computer: UUID, key: PushKey)? {
        keys.withLock { keys in keys.first { $0.value.keyId == keyId }.map { ($0.key, $0.value) } }
    }

    public func delete(for computer: UUID) throws {
        _ = keys.withLock { $0.removeValue(forKey: computer) }
    }

    /// A given key for a computer (tests that open fixed vectors).
    func adopt(_ key: PushKey, for computer: UUID) throws {
        keys.withLock { $0[computer] = key }
    }
}

/// A delivered notification, as the notification service extension and the app read it: `k` names the key, `p` is
/// the sealed notice (protocol §7).
public enum PushInbox {
    /// What the extension adds to a notification it opened, so the app routes a tap without opening it again.
    static let routeKey = "atelier"
    /// The notifications that offer Allow and Deny: a session's permission request its row can answer.
    public static let answerCategory = "answer"
    /// The two actions of `answerCategory`. Each opens the app on the confirmation of that very request, never
    /// answering from the notification itself.
    public static let allowAction = "allow"
    public static let denyAction = "deny"

    public struct Opened: Sendable, Equatable {
        public let computer: UUID
        public let notice: PushNotice

        public init(computer: UUID, notice: PushNotice) {
            self.computer = computer
            self.notice = notice
        }

        /// Notifications are threaded by project, per computer.
        public var threadIdentifier: String { "\(computer.uuidString)/\(notice.project)" }

        /// Allow and Deny for a wait the notice carries; nil (a plain notification) for anything else.
        public var categoryIdentifier: String? {
            notice.kind == .waiting && notice.wait != nil ? PushInbox.answerCategory : nil
        }

        /// Added to the notification's `userInfo`.
        public var routeInfo: [AnyHashable: Any] {
            var info = ["computer": computer.uuidString, "id": notice.id, "project": notice.project]
            // Only where the notification offers Allow and Deny: no other notice answers anything.
            if categoryIdentifier != nil, let wait = notice.wait { info["wait"] = wait }
            return [PushInbox.routeKey: info]
        }
    }

    public struct Route: Sendable, Equatable {
        public let computer: UUID
        public let terminal: String
        /// The request an Allow or Deny on the notification answers; nil when it offered none.
        public let wait: String?

        public init(computer: UUID, terminal: String, wait: String? = nil) {
            self.computer = computer
            self.terminal = terminal
            self.wait = wait
        }
    }

    /// Opens `p` with the key `k` names; nil when it can't (unknown key, altered or missing payload): the generic
    /// text then stays.
    public static func open(_ userInfo: [AnyHashable: Any], keys: any PushKeyStore) -> Opened? {
        guard let keyId = userInfo["k"] as? String, let sealed = userInfo["p"] as? String,
              let found = try? keys.find(keyId: keyId),
              let notice = try? PushSeal.open(sealed, key: found.key) else { return nil }
        return Opened(computer: found.computer, notice: notice)
    }

    /// Where a tap goes: what the extension left, or (it couldn't run or open it) what the payload says when this
    /// device can open it.
    public static func route(_ userInfo: [AnyHashable: Any], keys: (any PushKeyStore)? = nil) -> Route? {
        if let info = userInfo[routeKey] as? [String: Any], let computer = (info["computer"] as? String).flatMap(UUID.init),
           let terminal = info["id"] as? String {
            let wait = (info["wait"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return Route(computer: computer, terminal: terminal, wait: wait)
        }
        guard let keys, let opened = open(userInfo, keys: keys) else { return nil }
        return Route(computer: opened.computer, terminal: opened.notice.id,
                     wait: opened.categoryIdentifier == nil ? nil : opened.notice.wait)
    }

    /// The link an Allow or Deny on the notification follows: the answer of the request it carries, which the app
    /// confirms with Face ID before anything goes. Nil for a plain tap, a dismissal, or a notice with no request.
    public static func answerLink(_ userInfo: [AnyHashable: Any], action: String,
                                  keys: (any PushKeyStore)? = nil) -> AtelierLink? {
        let choice: PermissionChoice
        switch action {
        case allowAction: choice = .allow
        case denyAction: choice = .deny
        default: return nil
        }
        guard let route = route(userInfo, keys: keys), let wait = route.wait else { return nil }
        return .answer(computer: route.computer, session: route.terminal, wait: wait, choice: choice)
    }
}

extension PushInbox {
    /// Dresses a delivered notification from what the extension opened, and from nothing else: the relay is a blind
    /// forwarder, so a category or route it put on the payload is dropped first. Nothing opened: the relay's generic
    /// text, no buttons, and a tap that finds nothing to open. `register` makes Allow and Deny known before the
    /// category that needs them is set.
    public static func dress(_ content: UNMutableNotificationContent, with opened: Opened?,
                             register: () -> Void = registerCategories) {
        var info = content.userInfo
        info[routeKey] = nil
        content.userInfo = info
        content.categoryIdentifier = ""
        guard let opened else { return }
        content.title = opened.notice.title
        content.subtitle = opened.notice.subtitle
        content.body = opened.notice.body
        content.threadIdentifier = opened.threadIdentifier
        content.userInfo.merge(opened.routeInfo) { _, new in new }
        if let category = opened.categoryIdentifier {
            register()
            content.categoryIdentifier = category
        }
    }

    /// Allow and Deny on a permission request's notification (iOS shows them when it is pressed or pulled down).
    /// Both open the app, which asks Face ID for that very request before answering: nothing is answered from the
    /// notification itself.
    public static var answerActions: UNNotificationCategory {
        let allow = UNNotificationAction(identifier: allowAction, title: "Allow", options: [.foreground],
                                         icon: UNNotificationActionIcon(systemImageName: "checkmark"))
        let deny = UNNotificationAction(identifier: denyAction, title: "Deny", options: [.foreground],
                                        icon: UNNotificationActionIcon(systemImageName: "hand.raised"))
        return UNNotificationCategory(identifier: answerCategory, actions: [allow, deny], intentIdentifiers: [])
    }

    /// Tells the system the app's notification categories (the app at launch, the extension before a notice that
    /// needs one, so the buttons show even before the app first runs after an update). Setting them replaces the
    /// ones set before: this is the whole list.
    public static func registerCategories() {
        UNUserNotificationCenter.current().setNotificationCategories([answerActions])
    }
}

/// The App Group the app and its extensions share; its name is also the keychain access group of the push keys. Each
/// bundle's Info.plist names it (`AtelierAppGroup`, from the `ATELIER_APP_GROUP` build setting), so a device build
/// signed by another Apple Developer team, which can't use this team's App Group, brings its own.
public enum SharedGroup {
    public static let infoKey = "AtelierAppGroup"
    static let defaultIdentifier = "group.dev.useatelier.ios"

    public static let identifier = identifier(in: Bundle.main.infoDictionary)

    /// The App Group an Info.plist names; the default when it names none (an App Group's name starts with `group.`).
    static func identifier(in info: [String: Any]?) -> String {
        guard let name = info?[infoKey] as? String, name.hasPrefix("group."), name.count > "group.".count else {
            return defaultIdentifier
        }
        return name
    }
}
