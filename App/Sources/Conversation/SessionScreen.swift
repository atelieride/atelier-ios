import AtelierCore
import SwiftUI

/// What a session's screen shows.
enum SessionRoute: Equatable {
    /// The computer hasn't listed the session yet (one just started): its state is on the way.
    case pending
    case conversation
    /// `fit`: the computer's window keeps its size until the phone types. `notice`: why the terminal shows instead of
    /// the conversation, one quiet line under the session bar.
    case terminal(fit: Bool, notice: String?)

    /// `session`: as listed, or as last listed once the computer has dropped it (it ended); nil when never listed.
    /// `waitedOut`: a session not listed yet has had its moment.
    static func pick(session: Session?, support: ComputerConnection.ConversationSupport,
                     phase: ConversationStream.Phase?, waitedOut: Bool) -> SessionRoute {
        guard let session else { return waitedOut ? .terminal(fit: false, notice: nil) : .pending }
        // A plain terminal, or a session Atelier no longer counts as Claude's (it sat on the folder trust question
        // past Atelier's start time): its terminal answers it.
        guard session.claude else { return .terminal(fit: false, notice: nil) }
        // An Atelier that doesn't know `follow` doesn't know `fit` either.
        if support == .unsupported || phase == .unsupported {
            return .terminal(fit: false, notice: ConversationScreen.olderAtelier)
        }
        // The computer answered the follow, so it keeps its window's size for the phone.
        if case .terminal(let message)? = phase { return .terminal(fit: true, notice: message) }
        return .conversation
    }
}

/// A session's screen, pushed from the list or beside it: a Claude session's conversation, or a terminal (a plain
/// one, a conversation the computer can't show, an Atelier older than conversations), kept up to date as the
/// session and the computer change. It owns the conversation's stream for as long as it lives, so moving between the
/// conversation and the terminal never follows again; under Open Terminal's live terminal the stream keeps following,
/// and stops once the session is left.
struct SessionScreen: View {
    let connection: ComputerConnection
    let sessionID: String
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var stream: ConversationStream?
    /// The session as last listed: a session that ended keeps its screen.
    @State private var lastListed: Session?
    @State private var waitedOut = false
    /// On screen: not gone, nor covered by the live terminal.
    @State private var shown = false
    /// This screen, among the session screens on screen: the list is back only once it has gone.
    @State private var screen = UUID()

    /// How long a session the computer hasn't listed yet waits for its state before its terminal opens.
    static let listingWait: Duration = .seconds(3)

    private var listed: Session? { connection.sessions.first { $0.id == sessionID } }
    private var session: Session? { listed ?? lastListed }
    private var route: SessionRoute {
        .pick(session: session, support: connection.conversationSupport, phase: stream?.phase, waitedOut: waitedOut)
    }
    /// Online with a fresh state: what isn't listed now isn't there yet.
    private var listsSessions: Bool { connection.status == .online && connection.hasFreshState }

    var body: some View {
        Group {
            switch route {
            case .pending:
                pending
            case .conversation:
                if let stream, let session {
                    ConversationScreen(connection: connection, stream: stream, session: session,
                                       defaults: model.environment.defaults)
                } else {
                    pending
                }
            case .terminal(let fit, let notice):
                TerminalScreen(connection: connection, sessionID: sessionID, fit: fit, notice: notice)
            }
        }
        .transition(.opacity)
        .animation(Aurora.medium, value: route)
        .onAppear {
            shown = true
            router.sessionScreenAppeared(screen)
            // Back from the live terminal: this screen holds its conversation again.
            if router.coveredConversation?.session == sessionID { router.coveredConversation = nil }
            remember(listed)
            follow()
        }
        .onDisappear {
            shown = false
            router.sessionScreenDisappeared(screen)
            guard let stream else { return }
            if router.showsTerminal, router.openSessionID == sessionID {
                // The live terminal went over it: it follows on underneath until the session is left from there.
                router.coveredConversation = (session: sessionID, close: { [connection] in
                    connection.closeConversation(stream)
                })
            } else {
                connection.closeConversation(stream)
            }
        }
        .onChange(of: listed) { _, now in
            remember(now)
            // Listed as Claude's only now (a session just started).
            if shown { follow() }
        }
        .task(id: listsSessions) {
            guard listsSessions, listed == nil else { return }
            try? await Task.sleep(for: Self.listingWait)
            if !Task.isCancelled { waitedOut = true }
        }
    }

    private var pending: some View {
        ZStack {
            Aurora.bg0.ignoresSafeArea()
            VStack(spacing: 14) {
                BrandSpinner(size: 28, lineWidth: 3)
                Text(connection.status == .online ? "Opening the session…" : "Waiting for \(connection.computer.name)…")
                    .font(AuroraFont.ui(15, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text3)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("session-opening")
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Aurora.bg1, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }

    private func remember(_ session: Session?) {
        if let session { lastListed = session }
    }

    /// A Claude session's conversation: the stream the connection has open for it (this screen's own, back from the
    /// live terminal), else a new one.
    private func follow() {
        guard session?.claude == true else { return }
        let open = connection.openConversation(sessionID)
        if open !== stream { stream = open }
    }
}
