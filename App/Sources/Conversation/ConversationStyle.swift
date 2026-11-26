import Foundation

/// How a Claude session's conversation is drawn: bubbles, rows and cards, or the entries as Claude Code draws them in
/// a terminal. One list over the same data in both.
enum ConversationStyle: String, CaseIterable {
    case conversation, terminal

    /// Where Settings › Claude sessions keeps the choice, in the model's defaults.
    static let key = "claudeSessionStyle"

    /// The style chosen: the conversation until Terminal style is, and for a value this version doesn't know.
    static func stored(in defaults: UserDefaults) -> ConversationStyle {
        defaults.string(forKey: key).flatMap(ConversationStyle.init(rawValue:)) ?? .conversation
    }
}
