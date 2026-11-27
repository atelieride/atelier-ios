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
        // Not listed yet, it may be a Claude session an Atelier window shows: a computer that knows `fit` keeps its
        // size for it, and ignores `fit` for a plain terminal.
        guard let session else { return waitedOut ? .terminal(fit: support == .supported, notice: nil) : .pending }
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

    /// Open Terminal swaps only a conversation for the live terminal: every other route already is (or waits to
    /// become) the session's terminal, drawn by one view alone.
    func showsLiveTerminal(chosen: Bool) -> Bool {
        self == .conversation && chosen
    }

    /// Whether the person chose the live terminal, as this session's screen remembers it. Leaving the session from
    /// the terminal clears the router's choice (no session open) while the screen is still popping away: the
    /// screen keeps what it showed rather than flipping to the conversation as it goes.
    static func chosenTerminal(was chosen: Bool, routerChose: Bool, open: String?, session: String) -> Bool {
        open == session ? routerChose : chosen
    }
}

/// A session's screen, pushed from the list or beside it: a Claude session's conversation, or a terminal (a plain
/// one, a conversation the computer can't show, an Atelier older than conversations), kept up to date as the
/// session and the computer change. It owns the conversation's stream for as long as it lives, so moving between the
/// conversation and the terminal never follows again; under Open Terminal's live terminal, which takes the
/// conversation's place on this screen, the stream keeps following, and stops once the session is left. What the
/// reader had typed or unfolded in the conversation lives here too, so it is there again when the conversation is.
struct SessionScreen: View {
    let connection: ComputerConnection
    let sessionID: String
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var stream: ConversationStream?
    /// The session as last listed: a session that ended keeps its screen.
    @State private var lastListed: Session?
    @State private var waitedOut = false
    /// On screen: not gone.
    @State private var shown = false
    /// The person chose Open Terminal, as the router last said while this session was open.
    @State private var choseTerminal = false
    /// The conversation's own state, kept across the live terminal's visit.
    @State private var viewState = ConversationViewState()
    @State private var draft = ""
    @State private var refusal: Composer.Refusal?
    @State private var images = ComposerImages()
    /// This screen, among the session screens on screen: the list is back only once it has gone.
    @State private var screen = UUID()

    /// How long a session the computer hasn't listed yet waits for its state before its terminal opens.
    static let listingWait: Duration = .seconds(3)

    private var listed: Session? { connection.sessions.first { $0.id == sessionID } }
    private var session: Session? { listed ?? lastListed }
    private var route: SessionRoute {
        .pick(session: session, support: connection.conversationSupport, phase: stream?.phase, waitedOut: waitedOut)
    }
    /// The person chose Open Terminal: the live terminal is drawn in the conversation's place.
    private var showsLiveTerminal: Bool {
        route.showsLiveTerminal(chosen: SessionRoute.chosenTerminal(
            was: choseTerminal, routerChose: router.showsTerminal, open: router.openSessionID, session: sessionID))
    }
    /// Online with a fresh state: what isn't listed now isn't there yet.
    private var listsSessions: Bool { connection.status == .online && connection.hasFreshState }

    var body: some View {
        content
        .transition(.opacity)
        .animation(Aurora.medium, value: route)
        .animation(Aurora.medium, value: showsLiveTerminal)
        .onChange(of: router.showsTerminal, initial: true) { _, now in
            choseTerminal = SessionRoute.chosenTerminal(was: choseTerminal, routerChose: now,
                                                        open: router.openSessionID, session: sessionID)
        }
        // The conversation and its terminal are different screens to VoiceOver.
        .onChange(of: showsLiveTerminal) { UIAccessibility.post(notification: .screenChanged, argument: nil) }
        .onAppear {
            shown = true
            router.sessionScreenAppeared(screen)
            remember(listed)
            follow()
        }
        .onDisappear {
            shown = false
            router.sessionScreenDisappeared(screen)
            if let stream { connection.closeConversation(stream) }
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

    @ViewBuilder
    private var content: some View {
        // One call site for the terminal, whichever way it comes: a route change while it shows never rebuilds it.
        if let terminal {
            TerminalScreen(connection: connection, sessionID: sessionID, fit: terminal.fit, notice: terminal.notice,
                           overConversation: terminal.overConversation)
        } else if route == .conversation, let stream, let session {
            ConversationScreen(connection: connection, stream: stream, session: session,
                               defaults: model.environment.defaults, viewState: viewState, draft: $draft,
                               refusal: $refusal, images: images)
        } else {
            pending
        }
    }

    /// The terminal this screen draws, if any: the session's own, or Open Terminal's in the conversation's place.
    private var terminal: (fit: Bool, notice: String?, overConversation: Bool)? {
        if case .terminal(let fit, let notice) = route { return (fit, notice, false) }
        return showsLiveTerminal ? (true, nil, true) : nil
    }

    private var pending: some View {
        ZStack {
            Aurora.bg0.ignoresSafeArea()
            ProgressMessage(connection.status == .online ? "Opening the session…"
                            : "Waiting for \(connection.computer.name)…")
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

    /// A Claude session's conversation: the stream the connection has open for it, else a new one.
    private func follow() {
        guard session?.claude == true else { return }
        let open = connection.openConversation(sessionID)
        if open !== stream { stream = open }
    }
}
