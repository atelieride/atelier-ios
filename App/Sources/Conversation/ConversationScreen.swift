import AtelierCore
import SwiftUI

/// What the conversation screen shows in place of the conversation while there is none to show.
enum ConversationState: Equatable {
    /// The computer isn't online.
    case waiting
    /// The newest page is on its way.
    case opening
    /// Refused or unanswered, with the words to show beside Try Again.
    case failed(String)
    /// Nothing written yet: Claude is starting.
    case starting
    /// Nothing written yet.
    case empty
    /// The computer no longer lists the session.
    case ended

    /// `listed`: the computer still lists the session. `starting`: Claude hasn't started in it yet.
    static func of(listed: Bool, starting: Bool, phase: ConversationStream.Phase, hasEntries: Bool,
                   online: Bool) -> ConversationState? {
        guard listed else { return .ended }
        switch phase {
        case .failed(let message):
            return .failed(message)
        case .waiting, .loading:
            // What was shown stays shown while it is asked for again (after a reconnect).
            guard !hasEntries else { return nil }
            return online ? .opening : .waiting
        case .live:
            guard !hasEntries else { return nil }
            return starting ? .starting : .empty
        case .unsupported, .terminal:
            // The session's screen shows the terminal instead.
            return nil
        }
    }
}

/// A Claude session's conversation (protocol §6.6): the session's name and what it is doing on top, the ··· menu with
/// Open Terminal, and the conversation, or what stands in for it while there is none to show. The stream is the
/// session screen's, kept across Open Terminal.
struct ConversationScreen: View {
    let connection: ComputerConnection
    let stream: ConversationStream
    /// As listed, or as last listed once the computer has dropped it.
    let session: Session
    /// The app's settings (the fake host's own under UI tests).
    let defaults: UserDefaults
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isSplit) private var isSplit

    static let olderAtelier = "The conversation needs a newer Atelier on the computer."

    private var state: ConversationState? {
        ConversationState.of(listed: connection.sessions.contains { $0.id == stream.id }, starting: session.starting,
                             phase: stream.phase, hasEntries: !stream.entries.isEmpty,
                             online: connection.status == .online)
    }

    var body: some View {
        ZStack {
            Aurora.bg0.ignoresSafeArea()
            if let state {
                stateView(state)
                    .transition(.opacity)
            }
        }
        .animation(Aurora.medium, value: state)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { header }
            ToolbarItem(placement: .topBarTrailing) { more }
        }
        .toolbarBackground(Aurora.bg1, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }

    // MARK: Header

    /// The session's avatar (ringed while it waits), its name, and what it is doing as the session bar words it.
    private var header: some View {
        HStack(spacing: 10) {
            SessionAvatar(title: session.title, color: Aurora.sessionColor(session.color), state: session.state,
                          ring: session.state == .waiting ? Aurora.waiting : nil, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title)
                    .font(AuroraFont.ui(16, .semibold, relativeTo: .headline))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                if let detail = session.detailLine {
                    HStack(spacing: 6) {
                        StateDot(state: session.state, size: 7)
                        Text(detail)
                            .font(AuroraFont.ui(13, session.detailWeight, relativeTo: .footnote))
                            .foregroundStyle(session.detailTone)
                            .lineLimit(1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Aurora.medium, value: session.state)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("conversation-title")
    }

    private var more: some View {
        Menu {
            Button("Open Terminal", systemImage: "apple.terminal") { router.openLiveTerminal() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Aurora.violetLight)
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("conversation-more")
    }

    // MARK: States

    @ViewBuilder
    private func stateView(_ state: ConversationState) -> some View {
        Group {
            switch state {
            case .waiting:
                progress("Waiting for \(connection.computer.name)…")
            case .opening:
                progress("Opening the conversation…")
            case .failed(let message):
                MessageView(symbol: "exclamationmark.bubble", tint: Aurora.error, title: "Can't show the conversation",
                            message: message) {
                    Button("Try Again") { stream.retry() }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("conversation-retry")
                    openTerminal(SecondaryButtonStyle())
                }
            case .starting:
                MessageView(symbol: "sparkles", tint: Aurora.working, title: "Claude is starting",
                            message: "The conversation shows here once Claude is ready.") {
                    openTerminal(QuietButtonStyle())
                }
            case .empty:
                MessageView(symbol: "text.bubble", title: "Nothing yet",
                            message: "What you and Claude write shows here.") {
                    openTerminal(QuietButtonStyle())
                }
            case .ended:
                MessageView(symbol: "checkmark.circle", tint: Aurora.text3, title: "This session ended",
                            message: "\(connection.computer.name) no longer has it.") {
                    Button("Back to sessions") { leave() }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("conversation-back")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation-state")
    }

    private func progress(_ words: String) -> some View {
        VStack(spacing: 14) {
            BrandSpinner(size: 28, lineWidth: 3)
            Text(words)
                .font(AuroraFont.ui(15, relativeTo: .subheadline))
                .foregroundStyle(Aurora.text3)
        }
    }

    private func openTerminal(_ style: some ButtonStyle) -> some View {
        Button("Open the terminal") { router.openLiveTerminal() }
            .buttonStyle(style)
            .accessibilityIdentifier("conversation-open-terminal")
    }

    private func leave() {
        if isSplit { router.openSessionID = nil } else { dismiss() }
    }
}
