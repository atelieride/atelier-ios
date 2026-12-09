import Foundation
import Testing
import UserNotifications
@testable import AtelierCore

@Suite("Push notifications: keys, sealing, the keys' store (protocol §7)")
struct PushTests {
    struct Vector {
        let pushKey: String
        let keyId: String
        let nonce: String
        let plaintext: String
        let p: String
    }

    static func vectors() throws -> [Vector] {
        let root = try #require(try Fixtures.json("push-vectors.json") as? [String: Any])
        let list = try #require(root["vectors"] as? [[String: String]])
        return try list.map { item in
            Vector(pushKey: try #require(item["pushKey"]), keyId: try #require(item["keyId"]),
                   nonce: try #require(item["nonce"]), plaintext: try #require(item["plaintext"]),
                   p: try #require(item["p"]))
        }
    }

    @Test("keyId and opening every vector, as the relay's fixtures say")
    func vectorsOpen() throws {
        let vectors = try Self.vectors()
        #expect(vectors.count >= 2)
        for vector in vectors {
            let key = try #require(PushKey(encoded: vector.pushKey))
            #expect(key.keyId == vector.keyId)
            #expect(key.keyId.count == 11)
            #expect(key.encoded == vector.pushKey)
            let notice = try PushSeal.open(vector.p, key: key)
            let expected = try JSONDecoder().decode(PushNotice.self, from: Data(vector.plaintext.utf8))
            #expect(notice == expected)
        }
        let first = try PushSeal.open(vectors[0].p, key: try #require(PushKey(encoded: vectors[0].pushKey)))
        #expect(first == PushNotice(kind: .waiting, title: "Refactor auth", subtitle: "atelier",
                                    body: "Needs permission · Bash npm test", project: "Zk3x9QmPa1bC2dE4",
                                    id: "0b7e6d1c-4f2a-4c3e-9a8b-1d2e3f4a5b6c", at: 1795400000000))
    }

    @Test("sealing with the vector's nonce gives the vector's p")
    func vectorsSeal() throws {
        for vector in try Self.vectors() {
            let key = try #require(PushKey(encoded: vector.pushKey))
            let sealed = try PushSeal.seal(Data(vector.plaintext.utf8), key: key,
                                           nonce: try #require(Base64URL.decode(vector.nonce)))
            #expect(sealed == vector.p)
        }
    }

    @Test("an altered payload, another key or garbage doesn't open")
    func refusals() throws {
        let vector = try #require(try Self.vectors().first)
        let key = try #require(PushKey(encoded: vector.pushKey))
        var bytes = try #require(Base64URL.decode(vector.p))
        bytes[20] ^= 0x01
        #expect(throws: PushSeal.Failure.self) { try PushSeal.open(Base64URL.encode(bytes), key: key) }
        #expect(throws: PushSeal.Failure.self) { try PushSeal.open(vector.p, key: PushKey.generate()) }
        #expect(throws: PushSeal.Failure.self) { try PushSeal.open("not base64!", key: key) }
        #expect(throws: PushSeal.Failure.self) { try PushSeal.open("AAAA", key: key) }
        // Sealed right, but not a notice.
        let other = try PushSeal.seal(Data(#"{"hello":1}"#.utf8), key: key, nonce: Data(repeating: 1, count: 12))
        #expect(throws: PushSeal.Failure.self) { try PushSeal.open(other, key: key) }
    }

    @Test("a notice of a kind this version doesn't know still opens")
    func unknownKind() throws {
        let key = PushKey.generate()
        let json = #"{"v":1,"kind":"celebrate","title":"T","subtitle":"S","body":"B","project":"p","id":"t","at":1,"x":2}"#
        let sealed = try PushSeal.seal(Data(json.utf8), key: key, nonce: Data(repeating: 2, count: 12))
        let notice = try PushSeal.open(sealed, key: key)
        #expect(notice.kind == .other("celebrate"))
        #expect(notice.title == "T")
    }

    @Test("generated keys are 32 random bytes; a key of another length is refused")
    func generated() {
        let a = PushKey.generate()
        let b = PushKey.generate()
        #expect(a.bytes.count == 32)
        #expect(a != b)
        #expect(PushKey(encoded: Base64URL.encode(Data(repeating: 1, count: 31))) == nil)
        #expect(PushKey(encoded: "nope!") == nil)
    }

    @Test("the in-memory store: one key per computer, found by keyId, forgotten with the computer")
    func memoryStore() throws {
        try Self.exercise(InMemoryPushKeyStore())
    }

    @Test("the Keychain store: the same, readable after first unlock and never synced")
    func keychainStore() throws {
        let store = KeychainPushKeyStore(service: "dev.useatelier.ios.tests.push.\(UUID().uuidString)", accessGroup: nil)
        defer { try? store.deleteAll() }
        try Self.exercise(store)
        let fresh = KeychainPushKeyStore(service: "dev.useatelier.ios.tests.push.\(UUID().uuidString)", accessGroup: nil)
        defer { try? fresh.deleteAll() }
        _ = try fresh.key(for: UUID())
        let attributes = try fresh.attributes()
        #expect(attributes.count == 1)
        #expect(attributes.first?[kSecAttrAccessible as String] as? String
                == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        #expect((attributes.first?[kSecAttrSynchronizable as String] as? Bool ?? false) == false)
    }

    @Test("the keychain group the app shares with its notification service extension works where the tests run")
    func sharedGroup() throws {
        let store = KeychainPushKeyStore(service: "dev.useatelier.ios.tests.push.\(UUID().uuidString)",
                                         accessGroup: SharedGroup.identifier)
        defer { try? store.deleteAll() }
        try Self.exercise(store)
        let attributes = try store.attributes()
        #expect(attributes.allSatisfy { $0[kSecAttrAccessGroup as String] as? String == SharedGroup.identifier })
    }

    static func exercise(_ store: any PushKeyStore) throws {
        let first = UUID()
        let second = UUID()
        let key = try store.key(for: first)
        #expect(try store.key(for: first) == key, "the same key on every connection")
        let other = try store.key(for: second)
        #expect(other != key)
        #expect(try store.find(keyId: key.keyId)?.computer == first)
        #expect(try store.find(keyId: key.keyId)?.key == key)
        #expect(try store.find(keyId: other.keyId)?.computer == second)
        #expect(try store.find(keyId: "AAAAAAAAAAA") == nil)
        try store.delete(for: first)
        #expect(try store.find(keyId: key.keyId) == nil)
        #expect(try store.find(keyId: other.keyId)?.computer == second)
        #expect(try store.key(for: first) != key, "a computer paired again gets a new key")
    }
}

@Suite("What a delivered notification carries (protocol §7)")
struct PushInboxTests {
    static func payload(_ vector: PushTests.Vector) -> [AnyHashable: Any] {
        ["aps": ["alert": ["title": "Atelier", "body": "A session needs you"], "mutable-content": 1],
         "k": vector.keyId, "p": vector.p]
    }

    @Test("opens with the key the notification names, and says whose computer it is")
    func opens() throws {
        let vector = try #require(try PushTests.vectors().first)
        let store = InMemoryPushKeyStore()
        let computer = UUID()
        try store.adopt(try #require(PushKey(encoded: vector.pushKey)), for: computer)
        let opened = try #require(PushInbox.open(Self.payload(vector), keys: store))
        #expect(opened.computer == computer)
        #expect(opened.notice.title == "Refactor auth")
        #expect(opened.threadIdentifier == "\(computer.uuidString)/Zk3x9QmPa1bC2dE4")
        // What the extension leaves for the app: where a tap goes.
        let route = try #require(PushInbox.route(opened.routeInfo))
        #expect(route.computer == computer)
        #expect(route.terminal == "0b7e6d1c-4f2a-4c3e-9a8b-1d2e3f4a5b6c")
    }

    @Test("an unknown key, a missing or altered payload: nothing opens, the generic text stays")
    func refuses() throws {
        let vector = try #require(try PushTests.vectors().first)
        let store = InMemoryPushKeyStore()
        #expect(PushInbox.open(Self.payload(vector), keys: store) == nil)
        try store.adopt(try #require(PushKey(encoded: vector.pushKey)), for: UUID())
        #expect(PushInbox.open(["aps": [:], "k": vector.keyId], keys: store) == nil)
        var altered = Self.payload(vector)
        altered["p"] = String(vector.p.dropLast(2)) + "AA"
        #expect(PushInbox.open(altered, keys: store) == nil)
        #expect(PushInbox.route(["aps": [:]]) == nil)
    }

    /// A notice the extension opened, sealed and opened again as a delivered one would be.
    static func opened(_ json: String, computer: UUID = UUID()) throws -> PushInbox.Opened {
        let store = InMemoryPushKeyStore()
        let key = try store.key(for: computer)
        let sealed = try PushSeal.seal(Data(json.utf8), key: key)
        return try #require(PushInbox.open(["aps": [:], "k": key.keyId, "p": sealed], keys: store))
    }

    static let waitingWithKey = #"{"v":1,"kind":"waiting","title":"Refactor the sidebar","subtitle":"aurora-web","body":"Needs permission · Bash npm test","project":"p-aurora","id":"s-refactor","at":1,"wait":"w-refactor-1"}"#

    @Test("a permission its row can answer: the notice carries the wait, gets Allow and Deny, and leaves the wait for the app")
    func answerableNotice() throws {
        let computer = UUID()
        let opened = try Self.opened(Self.waitingWithKey, computer: computer)
        #expect(opened.notice.wait == "w-refactor-1")
        #expect(opened.categoryIdentifier == PushInbox.answerCategory)
        let route = try #require(PushInbox.route(opened.routeInfo))
        #expect(route == PushInbox.Route(computer: computer, terminal: "s-refactor", wait: "w-refactor-1"))
    }

    @Test("the extension trusts only what it opened: a relay's own category and route are dropped")
    func dressTrustsOnlyTheOpenedNotice() throws {
        // What a relay could put on a notification the extension can't open: buttons and a request of its choosing.
        let forged: [AnyHashable: Any] = ["aps": ["category": "answer"],
                                         "atelier": ["computer": UUID().uuidString, "id": "s-other", "wait": "w-forged"]]
        let plain = UNMutableNotificationContent()
        plain.userInfo = forged
        plain.categoryIdentifier = PushInbox.answerCategory
        PushInbox.dress(plain, with: nil, register: {})
        #expect(plain.categoryIdentifier == "")
        #expect(plain.userInfo["atelier"] == nil)
        #expect(PushInbox.route(plain.userInfo) == nil)

        let computer = UUID()
        let opened = try Self.opened(Self.waitingWithKey, computer: computer)
        let dressed = UNMutableNotificationContent()
        dressed.userInfo = forged
        var registered = false
        PushInbox.dress(dressed, with: opened, register: { registered = true })
        #expect(registered)
        #expect(dressed.title == "Refactor the sidebar")
        #expect(dressed.subtitle == "aurora-web")
        #expect(dressed.body == "Needs permission · Bash npm test")
        #expect(dressed.threadIdentifier == opened.threadIdentifier)
        #expect(dressed.categoryIdentifier == PushInbox.answerCategory)
        #expect(PushInbox.route(dressed.userInfo) == PushInbox.Route(computer: computer, terminal: "s-refactor",
                                                                      wait: "w-refactor-1"))
    }

    @Test("no Allow and Deny without a wait, nor on a notice that isn't a wait: as before")
    func plainNotices() throws {
        let older = #"{"v":1,"kind":"waiting","title":"T","subtitle":"S","body":"Needs permission · Bash ls","project":"p","id":"t","at":1}"#
        let question = #"{"v":1,"kind":"waiting","title":"T","subtitle":"S","body":"Has a question","project":"p","id":"t","at":1}"#
        let done = #"{"v":1,"kind":"done","title":"T","subtitle":"S","body":"Finished","project":"p","id":"t","at":1,"wait":"w"}"#
        for json in [older, question, done] {
            let opened = try Self.opened(json)
            #expect(opened.categoryIdentifier == nil, "\(json)")
        }
        #expect(try #require(PushInbox.route(try Self.opened(older).routeInfo)).wait == nil)
        // A wait on a notice that isn't one (an Atelier gone wrong) answers nothing either.
        #expect(try #require(PushInbox.route(try Self.opened(done).routeInfo)).wait == nil)
    }

    @Test("Allow or Deny on the notification is the answer link of that very request; a plain tap is none")
    func answerLinks() throws {
        let computer = UUID()
        let info = try Self.opened(Self.waitingWithKey, computer: computer).routeInfo
        #expect(PushInbox.answerLink(info, action: PushInbox.allowAction)
                == .answer(computer: computer, session: "s-refactor", wait: "w-refactor-1", choice: .allow))
        #expect(PushInbox.answerLink(info, action: PushInbox.denyAction)
                == .answer(computer: computer, session: "s-refactor", wait: "w-refactor-1", choice: .deny))
        #expect(PushInbox.answerLink(info, action: "com.apple.UNNotificationDefaultActionIdentifier") == nil)
        #expect(PushInbox.answerLink(info, action: "com.apple.UNNotificationDismissActionIdentifier") == nil)
        // A notice without a wait never answers, whatever the action says.
        let older = try Self.opened(#"{"v":1,"kind":"waiting","title":"T","subtitle":"S","body":"B","project":"p","id":"t","at":1}"#)
        #expect(PushInbox.answerLink(older.routeInfo, action: PushInbox.allowAction) == nil)
        // The extension couldn't run: the payload itself, opened with the key the app keeps.
        let store = InMemoryPushKeyStore()
        let key = try store.key(for: computer)
        let sealed = try PushSeal.seal(Data(Self.waitingWithKey.utf8), key: key)
        #expect(PushInbox.answerLink(["aps": [:], "k": key.keyId, "p": sealed], action: PushInbox.denyAction, keys: store)
                == .answer(computer: computer, session: "s-refactor", wait: "w-refactor-1", choice: .deny))
    }

    @Test("a tap on a notice the extension couldn't open still finds its session through the key")
    func routeFallback() throws {
        let vector = try #require(try PushTests.vectors()[1])
        let store = InMemoryPushKeyStore()
        let computer = UUID()
        try store.adopt(try #require(PushKey(encoded: vector.pushKey)), for: computer)
        let route = try #require(PushInbox.route(Self.payload(vector), keys: store))
        #expect(route.computer == computer)
        #expect(route.terminal == "7c1b2a3d-0000-4000-8000-000000000001")
    }
}

@Suite("The App Group: named by each bundle's Info.plist, so a build for another team can bring its own")
struct SharedGroupTests {
    @Test("the App Group a bundle's Info.plist names is the one it uses")
    func fromInfo() {
        #expect(SharedGroup.identifier(in: [SharedGroup.infoKey: "group.com.example.atelier"])
                == "group.com.example.atelier")
    }

    @Test("a bundle that names no App Group, or not one, uses the default")
    func fallback() {
        let infos: [[String: Any]?] = [nil, [:], [SharedGroup.infoKey: ""], [SharedGroup.infoKey: 7],
                                       [SharedGroup.infoKey: "$(ATELIER_APP_GROUP)"],
                                       [SharedGroup.infoKey: "com.example.atelier"]]
        for info in infos {
            #expect(SharedGroup.identifier(in: info) == "group.dev.useatelier.ios")
        }
    }

    @Test("the app and every extension it embeds name the App Group the app uses: the build's own, the same for all")
    func builtBundles() throws {
        let group = try #require(Bundle.main.object(forInfoDictionaryKey: SharedGroup.infoKey) as? String)
        #expect(group.hasPrefix("group.") && !group.contains("$("))
        #expect(SharedGroup.identifier == group)
        let plugins = try #require(Bundle.main.builtInPlugInsURL)
        let extensions = try FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "appex" }
        #expect(Set(extensions.map { $0.deletingPathExtension().lastPathComponent })
                == ["AtelierNotifications", "AtelierWidgets"])
        for url in extensions {
            let info = try #require(Bundle(url: url)?.infoDictionary)
            #expect(info[SharedGroup.infoKey] as? String == group, "\(url.lastPathComponent)")
        }
    }
}
