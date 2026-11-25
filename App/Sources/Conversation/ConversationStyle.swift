import Foundation

/// How a Claude session's conversation is drawn: bubbles, rows and cards, or the entries as Claude Code draws them in
/// a terminal. One list over the same data in both.
enum ConversationStyle: String, CaseIterable {
    case conversation, terminal
}
