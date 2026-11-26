import Foundation
import Testing
@testable import Atelier

/// How a Claude session opens (Settings › Claude sessions), as stored: Conversation unless Terminal style was chosen.
@Suite("Conversation style")
@MainActor
struct ConversationStyleTests {
    /// A suite of its own, empty, removed once the test is done.
    private func withSuite(_ body: (UserDefaults) -> Void) {
        let name = "dev.useatelier.ios.tests.style.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        body(defaults)
    }

    @Test("nothing stored: the conversation")
    func fresh() {
        withSuite { defaults in
            #expect(ConversationStyle.stored(in: defaults) == .conversation)
        }
    }

    @Test("Terminal style stored: Terminal style")
    func terminal() {
        withSuite { defaults in
            defaults.set("terminal", forKey: ConversationStyle.key)
            #expect(ConversationStyle.stored(in: defaults) == .terminal)
        }
    }

    @Test("a style this version doesn't know: the conversation")
    func unknown() {
        withSuite { defaults in
            defaults.set("teletype", forKey: ConversationStyle.key)
            #expect(ConversationStyle.stored(in: defaults) == .conversation)
        }
    }

    @Test("the key Settings and the screen share")
    func key() {
        #expect(ConversationStyle.key == "claudeSessionStyle")
    }
}
