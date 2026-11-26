import Foundation
import SwiftUI

/// How a Claude session's conversation is drawn: bubbles, rows and cards, or the entries as Claude Code draws them in
/// a terminal. One list over the same data in both.
enum ConversationStyle: String, CaseIterable {
    case conversation, terminal

    /// Where Settings › Claude sessions keeps the choice, in the model's defaults.
    static let key = "claudeSessionStyle"

    /// The style as Settings and the conversation screen read and write it, in `defaults`: the conversation until
    /// Terminal style is chosen, and for a value this version doesn't know.
    static func storage(in defaults: UserDefaults) -> AppStorage<ConversationStyle> {
        AppStorage(wrappedValue: .conversation, key, store: defaults)
    }

    /// The style chosen, read as the views read it.
    static func stored(in defaults: UserDefaults) -> ConversationStyle {
        storage(in: defaults).wrappedValue
    }
}
