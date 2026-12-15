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

    /// `listed`: the computer still lists the session. `starting`: Claude hasn't started in it yet. `waitingPrompts`:
    /// prompts said here are on their way into the transcript; they show in the conversation as its entries do, so a
    /// session's first prompt shows at once, before Claude Code has written anything.
    static func of(listed: Bool, starting: Bool, phase: ConversationStream.Phase, hasEntries: Bool,
                   waitingPrompts: Bool, online: Bool) -> ConversationState? {
        guard listed else { return .ended }
        let hasRows = hasEntries || waitingPrompts
        switch phase {
        case .failed(let message):
            return .failed(message)
        case .waiting, .loading:
            // What was shown stays shown while it is asked for again (after a reconnect).
            guard !hasRows else { return nil }
            return online ? .opening : .waiting
        case .live:
            guard !hasRows else { return nil }
            return starting ? .starting : .empty
        case .unsupported, .terminal:
            // The session's screen shows the terminal instead.
            return nil
        }
    }
}

/// The ··· menu in a session screen's bar, the same on the conversation and on the live terminal.
struct MoreMenu<Items: View>: View {
    let id: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu {
            items
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Aurora.violetLight)
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier(id)
    }
}

/// A Claude session's conversation (protocol §6.6): the session's name and what it is doing on top, the ··· menu with
/// Talk (while the computer offers voice) and Open Terminal, the conversation (the card of what Claude Code asks is its
/// last row, scrolling with it), or what stands in for it while there is none to show, and the composer at the bottom.
/// The stream is the session screen's, kept across Open Terminal. It is drawn in the style Settings › Claude sessions
/// chose, and drawn again at once when it changes there.
struct ConversationScreen: View {
    let connection: ComputerConnection
    let stream: ConversationStream
    /// As listed, or as last listed once the computer has dropped it.
    let session: Session
    /// The app's settings (the fake host's own under UI tests).
    let defaults: UserDefaults
    @Environment(Router.self) private var router
    @Environment(VoiceController.self) private var voice
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isSplit) private var isSplit
    /// The session screen's: what was unfolded, typed and refused outlives this screen's visits to the live terminal.
    let viewState: ConversationViewState
    @State private var atBottom = true
    @State private var unseen = 0
    @State private var scrollRequest = 0
    /// A card shows in the list and the reader is scrolled away from it.
    @State private var cardAway = false
    /// Bumped to bring the card into view.
    @State private var cardRequest = 0
    /// What the composer holds.
    @Binding var draft: String
    /// Why the last send or Stop didn't go.
    @Binding var refusal: Composer.Refusal?
    /// The images the composer holds for the next prompt.
    let images: ComposerImages
    /// The screen's height, its bars included: a card at the bottom takes at most 60 % of it.
    @State private var screenHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Conversation or Terminal style, as Settings keeps it in `defaults`.
    @AppStorage private var style: ConversationStyle

    init(connection: ComputerConnection, stream: ConversationStream, session: Session, defaults: UserDefaults,
         viewState: ConversationViewState, draft: Binding<String>, refusal: Binding<Composer.Refusal?>,
         images: ComposerImages) {
        self.connection = connection
        self.stream = stream
        self.session = session
        self.defaults = defaults
        self.viewState = viewState
        _draft = draft
        _refusal = refusal
        self.images = images
        _style = ConversationStyle.storage(in: defaults)
    }

    static let olderAtelier = "The conversation needs a newer Atelier on the computer."

    /// The computer still lists the session.
    private var listed: Bool { connection.sessions.contains { $0.id == stream.id } }
    private var online: Bool { connection.status == .online }

    private var state: ConversationState? {
        ConversationState.of(listed: listed, starting: session.starting, phase: stream.phase,
                             hasEntries: !stream.entries.isEmpty, waitingPrompts: !stream.waitingPrompts.isEmpty,
                             online: online)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let state {
                    stateView(state)
                        .transition(.opacity)
                } else {
                    list
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                // Its own view: the reader's position changing redraws the pill, not the list's rows.
                ConversationPill(atBottom: $atBottom, unseen: $unseen, cardAway: $cardAway, request: $scrollRequest,
                                 cardRequest: $cardRequest, dialog: stream.dialog, hidden: state != nil)
            }
            bottom
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
        } action: { screenHeight = $0 }
        .background(Aurora.bg0.ignoresSafeArea())
        .animation(Aurora.medium, value: state)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { header }
            // The context's ring beside ···: a tap shows the context and the account's limits.
            ToolbarItem(placement: .topBarTrailing) {
                SessionUsageButton(session: session) { router.sheet = .sessionUsage(session) }
            }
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
        MoreMenu(id: "conversation-more") {
            // Voice mode, while the computer offers it for this session and the phone can run it: in the menu, so the
            // bar keeps its room for the session's name.
            if voice.offers(connection, session), listed {
                Button("Talk", systemImage: "waveform") {
                    voice.talk(on: connection, id: session.id, title: session.title)
                }
                .disabled(!online)
                .accessibilityHint("Talk with Claude in this session")
            }
            Button("Open Terminal", systemImage: "apple.terminal") { router.openLiveTerminal() }
            // Also from an Atelier older than the changes view: the sheet then says to update it.
            if session.claude {
                Button("Changes", systemImage: "doc.on.doc") { router.sheet = .changes(session) }
            }
        }
    }

    // MARK: The list

    private var list: some View {
        let entries = stream.entries
        // A prompt Claude finished without leaves the list for a notice above the composer.
        let pending = stream.waitingPrompts
        let card = CardRow.of(stream.dialog) { stream.entry($0) }
        let rows = ConversationRows.make(entries: entries, pending: pending,
                                         reachedStart: stream.reachedStart, loadingOlder: stream.loadingOlder,
                                         startedOver: stream.startedOver, working: ConversationRows.works(session),
                                         card: card != nil)
        let content = RowContent.make(rows: rows, entries: entries, pending: pending, waitingFor: waitingFor,
                                      detail: session.detail,
                                      since: ConversationRows.workingSince(session, stream: stream.workingSince),
                                      card: card)
        // Read here, so the list hears the stream come back after a dropped link: nothing it shows changes then.
        let olderReachable = stream.phase == .live && connection.status == .online
        return ConversationList(rows: rows, content: content, style: style, state: viewState,
                                loadOlder: { [stream] in stream.loadOlder() }, olderReachable: olderReachable,
                                bottom: $atBottom, unseen: $unseen, scrollRequest: scrollRequest,
                                card: CardHost(dialog: stream.dialog, openTerminal: { router.openLiveTerminal() }),
                                cardAway: $cardAway, cardRequest: cardRequest)
            // Edge to edge, inset by the bars: rows scroll beneath the navigation bar and the home indicator, and the
            // ones just past the screen's edges are laid out.
            .ignoresSafeArea(.container, edges: .vertical)
    }

    /// The entry the card is about.
    private var waitingFor: Int? {
        if case .answer(let screen) = stream.dialog.card { return screen.entry }
        return nil
    }

    // MARK: The bottom

    /// The composer, but while Claude Code asks something (the card, at the end of the conversation) unless an option
    /// of it takes the text; while there is no conversation to scroll, the card itself in the composer's place (its
    /// title row above the composer while an option of it takes the text). Above them what became of a prompt that
    /// never came into the conversation, or found Claude asking something; right above the composer (or the card) what
    /// runs in the session's background.
    private var bottom: some View {
        let dialog = stream.dialog
        // The list has the card as its last row.
        let inList = state == nil
        let rises: AnyTransition = reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity)
        let notices: AnyTransition = reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
        return VStack(spacing: 0) {
            ForEach(stream.missingPrompts) { prompt in
                MissingPromptNotice(prompt: prompt, dismiss: { stream.dismissMissing(prompt.id) })
                    .transition(notices)
            }
            if stream.leftOnComputer != nil {
                LeftOnComputerNotice(openTerminal: { router.openLiveTerminal() },
                                     dismiss: { stream.dismissLeftOnComputer() })
                    .transition(notices)
            }
            if showsBackground || showsChanges {
                BottomChips(background: showsBackground ? session : nil, changes: showsChanges ? session.changes : nil,
                            openBackground: { router.sheet = .background(session) },
                            openChanges: { router.sheet = .changes(session) })
                    .transition(notices)
            }
            switch dialog.card {
            case .answer(let screen):
                if !inList {
                    let content = CardContent.make(screen, entry: screen.entry.flatMap { stream.entry($0) })
                    Group {
                        if style == .terminal {
                            TerminalDialogCard(content: content, screen: screen, dialog: dialog,
                                               openTerminal: { router.openLiveTerminal() },
                                               placement: .bottom(limit: cardLimit))
                        } else {
                            DialogCard(content: content, screen: screen, dialog: dialog,
                                       openTerminal: { router.openLiveTerminal() }, placement: .bottom(limit: cardLimit))
                        }
                    }
                    .transition(rises)
                }
                if dialog.field != nil {
                    composer
                        .transition(.opacity)
                }
            case .terminal(let reason):
                if !inList {
                    TerminalOnlyCard(reason: reason, dialog: dialog, openTerminal: { router.openLiveTerminal() },
                                     mono: style == .terminal, placement: .bottom(limit: cardLimit))
                        .transition(rises)
                }
            case .none:
                composer
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Aurora.medium, value: stream.leftOnComputer)
        .animation(reduceMotion ? nil : Aurora.medium, value: stream.missingPrompts)
        .animation(reduceMotion ? nil : Aurora.medium, value: dialog.card)
        .animation(reduceMotion ? nil : Aurora.medium, value: dialog.field)
        .animation(reduceMotion ? nil : Aurora.medium, value: showsBackground)
        // The row is taller with the pill: it grows with it when the chips were there already.
        .animation(reduceMotion ? nil : Aurora.medium, value: showsChanges)
    }

    /// The background pill shows while the computer, reachable, lists background work or a wake-up for the session:
    /// offline its counts could be stale.
    private var showsBackground: Bool { online && listed && RowLook.showsBackground(session) }

    /// The files pill shows while the computer, reachable, counts changed files for the session (an older Atelier sends
    /// none): offline its counts could be stale.
    private var showsChanges: Bool {
        online && listed && session.claude && (session.changes?.files ?? 0) > 0
    }

    /// A card at the bottom takes at most 60 % of the screen.
    private var cardLimit: CGFloat { screenHeight > 0 ? screenHeight * 0.6 : .infinity }

    private var composer: some View {
        let field = stream.dialog.field
        return Composer(text: $draft, images: images,
                        placeholder: Composer.placeholder(computer: connection.computer.name, online: online,
                                                          listed: listed, field: field),
                        field: field, working: listed && session.state == .running, enabled: online && listed,
                        problem: Composer.problem(text: draft, answering: field != nil, refusal: refusal,
                                                  images: images.ids, imagesProblem: images.problem),
                        send: send, stop: stopClaude, cancelField: { stream.dialog.disarm() })
    }

    /// Sends the composer's text: to the option armed from the card, else as a prompt with the composer's images. The
    /// composer clears at once and the list goes down to the prompt, its images uploading in its bubble; what didn't
    /// go comes back, unless it waits in Claude's prompt on the computer.
    private func send() {
        let text = draft
        let answering = stream.dialog.field != nil
        guard Composer.canSend(text, answering: answering, enabled: online && listed,
                               images: answering ? 0 : images.items.count,
                               preparing: !answering && images.preparing) else { return }
        draft = ""
        let sent = answering ? [] : images.take()
        refusal = nil
        stream.dismissLeftOnComputer()
        scrollRequest += 1
        Task {
            do {
                if answering { try await stream.dialog.send(text) } else { try await stream.say(text, images: sent) }
            } catch {
                // A refusal of the answer is said once: on the card, when it says it.
                let outcome = Composer.outcome(error, answering: answering, cardSays: stream.dialog.problem != nil)
                guard case .giveBack(let problem) = outcome else { return }
                // What was typed meanwhile stays, after the text given back.
                draft = draft.isEmpty ? text : text + "\n" + draft
                images.giveBack(sent)
                let held = answering ? [] : images.ids
                refusal = problem.map { Composer.Refusal(message: $0, text: draft, images: held) }
            }
        }
    }

    private func stopClaude() {
        refusal = nil
        Task {
            do {
                try await stream.stop()
            } catch {
                refusal = Composer.Refusal(message: SessionsView.answerError(error), text: draft)
            }
        }
    }

    // MARK: States

    @ViewBuilder
    private func stateView(_ state: ConversationState) -> some View {
        Group {
            switch state {
            case .waiting:
                ProgressMessage("Waiting for \(connection.computer.name)…")
            case .opening:
                ProgressMessage("Opening the conversation…")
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
                    if !cardOpensTheTerminal { openTerminal(QuietButtonStyle()) }
                }
            case .empty:
                MessageView(symbol: "text.bubble", title: "Nothing yet",
                            message: "What you and Claude write shows here.") {
                    if !cardOpensTheTerminal { openTerminal(QuietButtonStyle()) }
                }
            case .ended:
                MessageView(symbol: "checkmark.circle", tint: Aurora.text3, title: "This session ended",
                            message: "\(connection.computer.name) no longer has it.") {
                    Button("Back to sessions") { router.leave(stream.id, split: isSplit, dismiss: dismiss) }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("conversation-back")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation-state")
    }

    /// The card at the bottom offers the terminal already (the folder trust dialog of a session just started).
    private var cardOpensTheTerminal: Bool {
        if case .terminal = stream.dialog.card { true } else { false }
    }

    private func openTerminal(_ style: some ButtonStyle) -> some View {
        Button("Open the terminal") { router.openLiveTerminal() }
            .buttonStyle(style)
            .accessibilityIdentifier("conversation-open-terminal")
    }
}

/// The pill over the conversation's bottom, while the reader is further up: Claude Code asking something (its card
/// out of view), else entries that came meanwhile. A tap brings the card, or the newest entries, into view.
private struct ConversationPill: View {
    @Binding var atBottom: Bool
    @Binding var unseen: Int
    @Binding var cardAway: Bool
    /// Bumped to scroll the list to the bottom.
    @Binding var request: Int
    /// Bumped to bring the card into view.
    @Binding var cardRequest: Int
    let dialog: SessionDialog
    /// A state view stands in for the conversation.
    let hidden: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How many times "Claude needs you" came up on this screen: a Debug probe's value, for the UI tests.
    @State private var cardShows = 0

    static let needsYou = "Claude needs you"

    private enum Shown: Equatable { case card, newMessages }

    private var hasCard: Bool {
        if case .none = dialog.card { false } else { true }
    }

    private var shown: Shown? {
        guard !hidden else { return nil }
        if hasCard, cardAway { return .card }
        return !atBottom && unseen > 0 ? .newMessages : nil
    }

    var body: some View {
        ZStack {
            switch shown {
            case .card:
                pill(Self.needsYou, id: "card-pill", waiting: true) { cardRequest += 1 }
            case .newMessages:
                pill("New messages", id: "new-messages", waiting: false) { request += 1 }
            case nil:
                EmptyView()
            }
        }
        .animation(reduceMotion ? nil : Aurora.medium, value: shown)
        .onChange(of: shown) { _, now in
            if now == .card { cardShows += 1 }
        }
        .cornerProbe("card-pill-shows", active: true, alignment: .bottom, value: "\(cardShows)")
    }

    /// `waiting`: the arrow and the rim in the waiting colour, as the session's state shows it.
    private func pill(_ title: String, id: String, waiting: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down")
                    .font(AuroraFont.ui(12, .bold, relativeTo: .subheadline))
                    .foregroundStyle(waiting ? Aurora.waiting : Aurora.text)
                Text(title)
                    .font(AuroraFont.ui(13.5, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Aurora.bgFloat))
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(waiting ? Aurora.waiting.opacity(0.5) : Aurora.lineStrong, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(waiting ? "Shows what Claude asks" : "Shows the newest messages")
        .accessibilityIdentifier(id)
        .padding(.bottom, 12)
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }
}
