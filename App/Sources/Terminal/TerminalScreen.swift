import AtelierCore
import SwiftUI
import UniformTypeIdentifiers

/// A session's terminal: SwiftTerm, the session's state and what it's doing above it, the keys an iPhone lacks, and
/// "Fit to iPhone" while an Atelier window owns the size. On a phone the keys stay at the bottom, the keyboard's own
/// key last among them, and ride above the keyboard while it is up; beside the list they come with the keyboard; on a
/// folded iPhone Duo they sit in the action rail.
struct TerminalScreen: View {
    let connection: ComputerConnection
    let sessionID: String
    /// The computer's window keeps its size until the phone types (a Claude session's terminal, opened from its
    /// conversation or standing in for it).
    var fit = false
    /// Why the terminal shows instead of the conversation: one quiet line under the session bar.
    var notice: String?
    /// Open Terminal's live terminal, drawn in place of the session's conversation: its ··· goes back to the
    /// conversation. Otherwise the terminal is the session itself.
    var overConversation = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.actionRail) private var actionRail
    @Environment(\.isSplit) private var isSplit
    @Environment(Router.self) private var router
    @Environment(LaunchCoordinator.self) private var launch: LaunchCoordinator?
    @State private var stream: TerminalStream?
    /// This screen holds the stream: one `closeTerminal` for each `openTerminal`, however often it comes and goes.
    @State private var holds = false
    @State private var controller = TerminalController()
    @State private var answer: AnswerFeedback?
    /// The entry: from the push's start (a phone) or the column's switch (beside the list) until every part has
    /// risen into place.
    @State private var enteredAt = ContinuousClock.now
    @State private var entering = true
    /// This screen, among the session screens on screen.
    @State private var screen = UUID()

    private var session: Session? { connection.sessions.first { $0.id == sessionID } }
    private var project: Project? { session.flatMap { s in connection.projects.first { $0.id == s.project } } }

    /// On a phone the bar's parts rise one after another, then the terminal; beside the list the column rises as
    /// one block instead (its parent's).
    private var partsRise: Bool { !isSplit }

    /// Nothing is pushed when the terminal takes the conversation's place: its parts rise at once, as in the column.
    private var lead: Double { overConversation ? EnterTiming.columnLead : EnterTiming.pushLead }

    /// The terminal's turn: after the bar's parts.
    private var terminalStep: Int {
        session.map { SessionBar.parts(session: $0, account: chipAccount($0.account), feedback: answer) } ?? 0
    }

    /// No sheet, alert, lock or launch over the screen.
    private var inSight: Bool { !router.coversSessions && (launch?.phase ?? .done) == .done }

    /// A phone's own terminal: the keys stay at the bottom, the keyboard's key last among them. Beside the list
    /// (two hands, a wide screen) the keyboard's key stays in the column's bar and the keys come with the keyboard;
    /// on a folded Duo everything is in the rail.
    private var docksKeys: Bool { !actionRail && !isSplit }

    /// The room under the terminal the keys at the bottom take: kept while something covers them, so a sheet or
    /// the lock never resizes the terminal (nor the computer's).
    private var keysRoom: Bool { docksKeys && stream != nil && controller.attached }

    /// The keys at the bottom are on screen: their room, and nothing over the terminal.
    private var keysAtBottom: Bool { keysRoom && inSight }

    var body: some View {
        ZStack(alignment: .bottom) {
            content
            if keysAtBottom {
                // Once the keyboard is all the way up it covers them and its own keys take over: they step out until
                // it starts going, so the keyboard always slides over one row of keys.
                DockedKeys(controller: controller, look: LiveLook.shared.look, hidden: controller.keyboardSettled)
                    .frame(height: TerminalAccessoryBar.rowHeight)
                    // Above the home indicator, their color down to the screen's edge.
                    .background(alignment: .top) {
                        Aurora.bg1.ignoresSafeArea(.container, edges: .bottom).opacity(controller.keyboardSettled ? 0 : 1)
                    }
                    .ignoresSafeArea(.keyboard)
            }
        }
        .environment(\.enterStart, enteredAt)
        .background(Aurora.bg0.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            if actionRail {
                TerminalRail(controller: controller, back: leave,
                             backToConversation: overConversation ? { router.backToConversation() } : nil)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !actionRail { toolbar } }
        // In the rail, the screen's own controls replace the bar: the content runs to the top.
        .toolbar(actionRail ? .hidden : .automatic, for: .navigationBar)
        .toolbarBackground(Aurora.bg1, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .onAppear {
            router.sessionScreenAppeared(screen)
            guard !holds else { return }
            // The stream another screen of this session holds already, or a new one.
            stream = connection.openTerminal(sessionID, fit: fit)
            holds = true
        }
        .onDisappear {
            router.sessionScreenDisappeared(screen)
            guard holds, let stream else { return }
            connection.closeTerminal(stream)
            holds = false
        }
        .task { await enter() }
        .sensoryFeedback(.impact(weight: .light), trigger: stream?.ownsSize)
        .animation(Aurora.medium, value: session?.state)
    }

    /// The session bar, then the terminal.
    private var content: some View {
        VStack(spacing: 0) {
            if let session {
                SessionBar(session: session, project: project, account: chipAccount(session.account),
                           showsTitle: actionRail, feedback: answer, rises: partsRise, lead: lead,
                           inSight: inSight) { choice in
                    respond(session, choice)
                }
                .transition(.opacity)
            }
            if let notice {
                Text(notice)
                    .font(AuroraFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Aurora.bg0)
                    .accessibilityIdentifier("conversation-notice")
            }
            ZStack {
                // The terminal's own background, so its margins and the moment before it attaches are one surface.
                Color(LiveLook.shared.look.terminalPalette.background)
                if let stream {
                    // One block, moved and faded, never resized: SwiftTerm keeps its size throughout.
                    ZStack {
                        TerminalHost(stream: stream, controller: controller, keysInRail: actionRail,
                                     keyboardKey: docksKeys, keysAllowed: inSight, look: LiveLook.shared.look,
                                     reportsMouse: stream.reportsMouse)
                            // A stream let go while out of sight is a new one on the way back: a new view draws it.
                            .id(ObjectIdentifier(stream))
                        overlays(stream)
                    }
                    .overlay(alignment: .top) { ImagePastePill(paste: controller.imagePaste) }
                    .enterRise(step: terminalStep, lead: lead, if: partsRise)
                }
            }
            .motionProbe("enter", active: entering)
            // The keys at the bottom hold the room under the terminal while the keyboard is closed; with it up, the
            // keyboard's room is SwiftUI's own.
            .padding(.bottom, keysRoom && !controller.keyboardShown ? TerminalAccessoryBar.rowHeight : 0)
            .ignoresSafeArea(.container, edges: docksKeys ? [] : .bottom)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) { title }
        // On a phone the keyboard's key is the last of the keys at the bottom instead.
        if !docksKeys {
            ToolbarItem(placement: .topBarTrailing) { keyboardButton }
        }
        if overConversation {
            ToolbarItem(placement: .topBarTrailing) { more }
        }
    }

    private var more: some View {
        MoreMenu(id: "terminal-more") {
            Button("Back to Chat", systemImage: "bubble.left.and.text.bubble.right") {
                router.backToConversation()
            }
        }
    }

    private var keyboardButton: some View {
        Button {
            controller.toggleKeyboard()
        } label: {
            Image(systemName: controller.keyboardShown ? "keyboard.chevron.compact.down" : "keyboard")
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(controller.keyboardShown ? "Hide keyboard" : "Show keyboard")
        .accessibilityIdentifier("toggle-keyboard")
    }

    private var title: some View {
        VStack(spacing: 1) {
            HStack(spacing: 7) {
                // Working pulses here too; waiting breathes only in the session bar's dot.
                if let session { StateDot(state: session.state, size: 8, pulse: .cued(0)) }
                Text(session?.title ?? "Terminal")
                    .font(AuroraFont.ui(16, .semibold, relativeTo: .headline))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
            }
            if let session {
                HStack(spacing: 5) {
                    if let project {
                        Text(project.name)
                            .font(AuroraFont.ui(12, .medium, relativeTo: .caption))
                            .foregroundStyle(Aurora.projectName(project.color, else: Aurora.text4))
                    }
                    Text("·")
                    Text(Aurora.label(session.state))
                        .foregroundStyle(Aurora.state(session.state))
                }
                .font(AuroraFont.ui(12, relativeTo: .caption))
                .foregroundStyle(Aurora.text4)
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("terminal-title")
    }

    private func chipAccount(_ id: String?) -> Account? {
        guard let id, let account = connection.accounts.first(where: { $0.id == id }), !account.isDefault else {
            return nil
        }
        return account
    }

    private func respond(_ session: Session, _ choice: PermissionChoice) {
        if let answer, !answer.isFailure { return }
        let sending = AnswerFeedback.sending(choice)
        answer = sending
        Task {
            let outcome: AnswerFeedback
            do {
                try await connection.answer(session, choice)
                outcome = .answered(choice)
            } catch {
                outcome = .failed(SessionsView.answerError(error))
            }
            guard answer == sending else { return }
            answer = outcome
            try? await Task.sleep(for: .seconds(outcome == .answered(choice) ? 1.6 : 4))
            if answer == outcome { answer = nil }
        }
    }

    @ViewBuilder
    private func overlays(_ stream: TerminalStream) -> some View {
        switch stream.phase {
        case .failed(let message):
            ZStack {
                Aurora.bg0.ignoresSafeArea()
                MessageView(symbol: "terminal", tint: Aurora.error, title: "This session isn't available",
                            message: message) {
                    Button("Back to sessions") { leave() }.buttonStyle(SecondaryButtonStyle())
                }
            }
            .transition(.opacity)
        case .waiting, .attaching:
            if !controller.hasContent {
                ProgressMessage(connection.status == .online ? "Opening the terminal…"
                                : "Waiting for \(connection.computer.name)…")
                .transition(.opacity)
            } else if connection.status != .online {
                VStack {
                    ConnectionPill(connection: connection)
                        .padding(.top, 10)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        case .ended:
            VStack {
                Spacer()
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Aurora.text3)
                    Text("This session ended")
                        .font(AuroraFont.ui(15, .medium, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.text2)
                    Spacer()
                    Button("Back") { leave() }
                        .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.violetLight)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bgFloat))
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                    .strokeBorder(Aurora.lineStrong, lineWidth: 1))
                .padding(16)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        case .live:
            if !stream.ownsSize {
                FitBar(size: stream.hostSize, drags: controller.lookingDrags,
                       dragging: controller.lookingDragUnderWay) {
                    withAnimation(Aurora.slow) { stream.takeSize() }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private func leave() {
        router.leave(sessionID, split: isSplit, dismiss: dismiss)
    }

    /// The entry's interval, from the first frame until the last part is in place.
    private func enter() async {
        guard entering else { return }
        let interval = MotionSignposts.interval(.enter)
        let end = partsRise ? EnterTiming.end(terminalStep, lead: lead) : EnterTiming.end(0, lead: EnterTiming.columnLead)
        try? await Task.sleep(for: .seconds(Motion.seconds(end)))
        interval.end()
        entering = false
    }
}

/// The terminal's controls in the action rail of a folded iPhone Duo: under the system's clock and status, in the
/// window's trailing safe area, back and the keyboard, then the keys an iPhone lacks in two columns. While the
/// keyboard is up it covers the column's bottom: Paste, the last key, steps aside (the keyboard's own edit menu
/// pastes too).
private struct TerminalRail: View {
    let controller: TerminalController
    let back: () -> Void
    /// Over a conversation: the way back to it, in a ··· key under the keys.
    var backToConversation: (() -> Void)?
    /// The column's width: the window's trailing safe area.
    @Environment(\.railWidth) private var width
    /// The system's clock and status occupy the column's top; its own rail items start below them, as do ours.
    static let top: CGFloat = 174
    static let key: CGFloat = 30
    static let gap: CGFloat = 3
    static let inset: CGFloat = 4
    /// The system centres its own rail items a little in from the display's edge and rounded corners: so do we.
    static let edgeMargin: CGFloat = 10

    var body: some View {
        VStack(spacing: 10) {
            keys
            if let backToConversation {
                // Navigation, not a key: outside the keys' accessibility container, and below them so none moves.
                RailMore(backToConversation: backToConversation)
            }
        }
        // Centred in the column, short of its outer edge.
        .padding(.trailing, Self.edgeMargin)
        .frame(width: width)
        .padding(.top, Self.top)
        // Laid over the screen's trailing edge: moved into the safe area beyond it.
        .offset(x: width)
        .animation(Aurora.medium, value: controller.keyboardShown)
        // Keys of a fixed size in a column of a fixed width: their labels don't grow past it.
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private var keys: some View {
        VStack(spacing: 10) {
            HStack(spacing: Self.gap) {
                RailKey(symbol: "chevron.left", label: "Back", id: "rail-back", action: back)
                RailKey(symbol: controller.keyboardShown ? "keyboard.chevron.compact.down" : "keyboard",
                        label: controller.keyboardShown ? "Hide keyboard" : "Show keyboard",
                        id: "toggle-keyboard", tint: Aurora.violetLight) { controller.toggleKeyboard() }
            }
            .padding(Self.inset)
            .railSurface(Capsule())
            Grid(horizontalSpacing: Self.gap, verticalSpacing: Self.gap) {
                GridRow {
                    RailKey(text: "esc", label: "Escape", id: "rail-esc") { controller.press(.escape) }
                    RailKey(text: "tab", label: "Tab", id: "rail-tab") { controller.press(.tab) }
                }
                GridRow {
                    RailKey(text: "ctrl", label: "Control", id: "rail-ctrl", armed: controller.controlArmed) {
                        controller.toggleControl()
                    }
                    RailKey(symbol: "return", label: "New line", id: "rail-newline") { controller.press(.newline) }
                }
                GridRow {
                    RailKey(symbol: "arrow.up", label: "Up", id: "rail-up", repeats: true) { controller.press(.up) }
                    RailKey(symbol: "arrow.down", label: "Down", id: "rail-down", repeats: true) {
                        controller.press(.down)
                    }
                }
                GridRow {
                    RailKey(symbol: "arrow.left", label: "Left", id: "rail-left", repeats: true) {
                        controller.press(.left)
                    }
                    RailKey(symbol: "arrow.right", label: "Right", id: "rail-right", repeats: true) {
                        controller.press(.right)
                    }
                }
                if !controller.keyboardShown {
                    GridRow {
                        // Text, or images, as the terminal's own Paste key takes them.
                        PasteButton(supportedContentTypes: [.plainText, .text, .image]) { providers in
                            nonisolated(unsafe) let providers = providers
                            Task { @MainActor in controller.paste(providers: providers) }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                        .tint(Aurora.bg3)
                        .gridCellColumns(2)
                        .accessibilityIdentifier("rail-paste")
                    }
                    .transition(.opacity)
                }
            }
            .padding(Self.inset)
            .railSurface(RoundedRectangle(cornerRadius: (Self.key + 2 * Self.inset) / 2, style: .continuous))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Terminal keys")
    }
}

/// One key of the rail: a glass circle, or the brand fill while it is armed (Ctrl).
private struct RailKey: View {
    var text: String?
    var symbol: String?
    let label: String
    let id: String
    var tint: Color = Aurora.text2
    var armed = false
    var repeats = false
    let action: () -> Void

    init(text: String? = nil, symbol: String? = nil, label: String, id: String, tint: Color = Aurora.text2,
         armed: Bool = false, repeats: Bool = false, action: @escaping () -> Void) {
        self.text = text
        self.symbol = symbol
        self.label = label
        self.id = id
        self.tint = tint
        self.armed = armed
        self.repeats = repeats
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let text {
                    Text(text).font(AuroraFont.mono(11, .bold, relativeTo: .footnote))
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 13.5, weight: .semibold))
                }
            }
            .foregroundStyle(armed ? Aurora.onBrand : tint)
            .frame(width: TerminalRail.key, height: TerminalRail.key)
            .background { if armed { Circle().fill(Aurora.brand) } }
            .contentShape(Circle())
        }
        .buttonStyle(RailKeyStyle())
        .buttonRepeatBehavior(repeats ? .enabled : .disabled)
        .accessibilityLabel(label)
        .accessibilityValue(text == "ctrl" ? (armed ? "on" : "off") : "")
        .accessibilityIdentifier(id)
    }
}

/// The rail's ··· key over a conversation, shaped like its other keys.
private struct RailMore: View {
    let backToConversation: () -> Void

    var body: some View {
        Menu {
            Button("Back to Chat", systemImage: "bubble.left.and.text.bubble.right", action: backToConversation)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Aurora.violetLight)
                .frame(width: TerminalRail.key, height: TerminalRail.key)
                .contentShape(Circle())
        }
        .buttonStyle(RailKeyStyle())
        .padding(TerminalRail.inset)
        .railSurface(Capsule())
        .accessibilityLabel("More")
        .accessibilityIdentifier("rail-more")
    }
}

/// Pressed, a key lights up a step; nothing shrinks or shifts.
private struct RailKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(Aurora.violet.opacity(configuration.isPressed ? 0.3 : 0)))
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

extension View {
    /// The system's Liquid Glass where there is one, an indigo float otherwise.
    @ViewBuilder
    func railSurface(_ shape: some Shape) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(shape.fill(Aurora.bgFloat))
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Aurora.lineStrong, lineWidth: 1))
        }
    }
}

extension Session {
    /// What the session is doing, as the session bar words it: its own detail, else its state in a few words.
    var detailLine: String? {
        if let detail { return detail }
        if starting { return "Starting…" }
        return switch state {
        case .running: "Working"
        case .waiting: waitingFor == .question ? "Has a question" : "Waiting for you"
        case .done: "Done"
        case .error: "Stopped"
        case .idle, .unknown: claude ? "Ready" : command.map { "Running \($0)" }
        }
    }

    /// The detail line's colour: a wait in its amber, a stop in the error tone.
    var detailTone: Color {
        switch state {
        case .waiting: Aurora.waiting
        case .error: Aurora.textError
        default: Aurora.text3
        }
    }

    var detailWeight: AuroraFont.Weight { state == .waiting ? .medium : .regular }
}

/// Above the terminal: what the session is doing and its context, as Atelier's session bar shows them; Deny and
/// Allow while it waits for a permission. With the title too where there is no navigation bar to show it (the action
/// rail); on a phone and beside the list the title is the navigation bar's. The session finishing meanwhile, a wave
/// crosses it (and its avatar's ring draws itself); starting to wait, its state dot or its avatar's ring breathes
/// twice.
private struct SessionBar: View {
    let session: Session
    let project: Project?
    let account: Account?
    let showsTitle: Bool
    let feedback: AnswerFeedback?
    /// Its parts rise one after another as the screen enters.
    let rises: Bool
    var lead = EnterTiming.pushLead
    /// No sheet, lock or launch over it: its cues may play.
    let inSight: Bool
    let answer: (PermissionChoice) -> Void
    @Environment(\.motionReduced) private var reduced
    @Environment(Router.self) private var router
    @State private var cue: PlayingCue?
    /// Each step breathes the state dot twice (where the avatar isn't shown).
    @State private var dotBreaths = 0

    /// The chips past the first line: the account, mode, background work and wake-ups, ports, pull request.
    private static func hasExtras(_ session: Session, account: Account?) -> Bool {
        account != nil || session.mode != nil || RowLook.showsBackground(session) || session.pr != nil
            || !session.ports.isEmpty
    }

    private static func asks(_ session: Session, feedback: AnswerFeedback?) -> Bool {
        session.answerableWait != nil || feedback != nil
    }

    /// How many parts the bar shows, one above the other: what it says, its extra chips, Deny and Allow.
    static func parts(session: Session, account: Account?, feedback: AnswerFeedback?) -> Int {
        1 + (hasExtras(session, account: account) ? 1 : 0) + (asks(session, feedback: feedback) ? 1 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                if showsTitle {
                    SessionAvatar(title: session.title, color: Aurora.sessionColor(session.color),
                                  ring: session.state == .waiting ? Aurora.waiting : nil, size: 28, cue: cue)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if showsTitle {
                        Text(session.title)
                            .font(AuroraFont.ui(16, .semibold, relativeTo: .headline))
                            .foregroundStyle(Aurora.text)
                            .lineLimit(1)
                            .accessibilityIdentifier("terminal-title")
                    }
                    if let detail = session.detailLine {
                        HStack(spacing: 6) {
                            if !showsTitle { StateDot(state: session.state, size: 7, pulse: .cued(dotBreaths)) }
                            Text(detail)
                                .font(AuroraFont.ui(13.5, session.detailWeight, relativeTo: .footnote))
                                .foregroundStyle(session.detailTone)
                                .lineLimit(1)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("terminal-detail")
                        // The dot breathing, breath by breath as its ring's animation draws them.
                        .breathProbe("dot-breath", key: DotBreathKey.self)
                    }
                }
                Spacer(minLength: 6)
                if session.model != nil || session.contextPct != nil {
                    ModelChip(model: session.model, contextPct: session.contextPct)
                        .layoutPriority(1)
                        .accessibilityIdentifier("terminal-context")
                }
            }
            .enterRise(step: 0, lead: lead, if: rises)
            let extras = Self.hasExtras(session, account: account)
            if extras {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        if let account { AccountChip(account: account) }
                        if let mode = session.mode { ModeBadge(mode: mode) }
                        if RowLook.showsBackground(session) {
                            BackgroundChips(session: session, id: "terminal-background") {
                                router.sheet = .background(session)
                            }
                        }
                        ForEach(session.ports, id: \.port) { PortChip(port: $0) }
                        if let pr = session.pr { PRChip(pr: pr) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .enterRise(step: 1, lead: lead, if: rises)
            }
            if Self.asks(session, feedback: feedback) {
                PermissionBar(session: session, feedback: feedback, answer: answer)
                    .enterRise(step: extras ? 2 : 1, lead: lead, if: rises)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if let cue, cue.waves {
                StateWave()
                    .clipped()
                    .id(cue.id)
            }
        }
        .background(Aurora.bg1)
        .overlay(alignment: .bottom) { Rectangle().fill(Aurora.line).frame(height: 1) }
        .animation(Aurora.medium, value: feedback)
        .animation(Aurora.medium, value: session.answerableWait)
        // Under Reduce Motion a new state's colours (the dot, what it is doing) dissolve.
        .transaction(value: session.state) { transaction in
            if reduced { transaction.animation = Motion.standard(StateCueTiming.dissolve) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session-bar")
        .modifier(StateCueStage(id: session.id, state: session.state, viewer: .bar, inSight: inSight,
                                onDot: !showsTitle, playing: $cue))
        // In the action rail, its avatar's ring breathing, breath by breath as its animation draws them.
        .breathProbe("ring-breath", key: RingBreathKey.self)
        .onChange(of: cue?.id) { if cue?.breathes == true, !showsTitle { dotBreaths += 1 } }
    }
}

/// Shown while another view owns the terminal's size. A drag that can't scroll while the phone only looks
/// (`TerminalController.lookingDrags`) is answered here: the bar lifts once and settles, with a light tap, and its
/// first line says how to scroll until a while after the finger lifts; VoiceOver hears the same words. Under Reduce
/// Motion only its colours change.
private struct FitBar: View {
    let size: TerminalSize?
    /// The drags answered so far, and whether one is under way.
    let drags: Int
    let dragging: Bool
    let fit: () -> Void
    @Environment(\.motionReduced) private var reduced
    /// The first line says how to scroll.
    @State private var asks = false
    /// The lift's peak, on its way up.
    @State private var lifted = false
    @State private var settle: Task<Void, Never>?

    /// How long the words stay after the finger lifts: long enough to read them.
    static let hold: Duration = .seconds(2)
    /// How much the bar grows at the lift's peak.
    static let lift: CGFloat = 1.03

    private var fitLabel: String { "Fit to \(UIDevice.current.model)" }

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                Image(systemName: "macwindow")
                    .foregroundStyle(Aurora.violetLight)
                VStack(alignment: .leading, spacing: 1) {
                    Text(asks ? "\(fitLabel) to scroll" : "Sized for the computer")
                        .font(AuroraFont.ui(14, .medium, relativeTo: .footnote))
                        .foregroundStyle(asks ? Aurora.violetLight : Aurora.text2)
                        .contentTransition(.opacity)
                    if let size {
                        Text("\(size.cols) × \(size.rows)")
                            .font(AuroraFont.mono(12, relativeTo: .caption))
                            .foregroundStyle(Aurora.text4)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("fit-bar-words")
                Spacer(minLength: 8)
                Button(action: fit) {
                    Text(fitLabel)
                        .font(AuroraFont.ui(14, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Aurora.onBrand)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Aurora.brand))
                        .shadow(color: Aurora.brand.opacity(0.4), radius: 8, y: 3)
                }
                .accessibilityIdentifier("fit-to-device")
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous).fill(Aurora.bgFloat))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Aurora.radiusLarge, style: .continuous)
                .strokeBorder(asks ? Aurora.violetLight : Aurora.violetSoft.opacity(0.3), lineWidth: 1))
            .shadow(color: Aurora.shade(0.5), radius: 20, y: 10)
            .scaleEffect(lifted ? Self.lift : 1)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: drags)
        .onChange(of: drags) { answerDrag() }
        .onChange(of: dragging) { _, now in if !now { settleLater() } }
        .onDisappear { settle?.cancel() }
    }

    /// A drag that scrolled nothing: the words, the lift, and what VoiceOver says.
    private func answerDrag() {
        settle?.cancel()
        withAnimation(Aurora.medium) { asks = true }
        UIAccessibility.post(notification: .announcement, argument: "\(fitLabel) to scroll")
        if !reduced {
            withAnimation(Aurora.medium) {
                lifted = true
            } completion: {
                withAnimation(Aurora.medium) { lifted = false }
            }
        }
        // VoiceOver's scroll starts and ends at once.
        if !dragging { settleLater() }
    }

    /// The words go back once the finger has been up a while.
    private func settleLater() {
        settle?.cancel()
        settle = Task {
            try? await Task.sleep(for: Self.hold)
            guard !Task.isCancelled else { return }
            withAnimation(Aurora.medium) { asks = false }
        }
    }
}

/// While an image pasted into the terminal goes to the computer, a pill over the terminal's top says so; one that
/// didn't go says why, for a few seconds (and VoiceOver says it).
private struct ImagePastePill: View {
    let paste: TerminalController.ImagePaste?
    @Environment(\.motionReduced) private var reduced

    var body: some View {
        ZStack {
            if let paste {
                pill(paste)
                    .transition(reduced ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.top, 10)
        .padding(.horizontal, 16)
        .animation(reduced ? Motion.standard(120) : Aurora.medium, value: paste)
        .onChange(of: paste) { _, now in
            switch now {
            case .failed(let message), .notice(let message):
                UIAccessibility.post(notification: .announcement, argument: message)
            case .sending, nil:
                break
            }
        }
    }

    private func pill(_ paste: TerminalController.ImagePaste) -> some View {
        HStack(spacing: 8) {
            switch paste {
            case .sending:
                BrandSpinner(size: 13, lineWidth: 1.5)
                Text("Pasting the image…")
                    .foregroundStyle(Aurora.text)
            case .failed(let message):
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(Aurora.error)
                Text(message)
                    .foregroundStyle(Aurora.textError)
                    .fixedSize(horizontal: false, vertical: true)
            case .notice(let message):
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(Aurora.violetLight)
                Text(message)
                    .foregroundStyle(Aurora.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(AuroraFont.ui(13.5, .medium, relativeTo: .footnote))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(Aurora.bgFloat))
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Aurora.lineStrong, lineWidth: 1))
        .shadow(color: Aurora.shade(0.4), radius: 14, y: 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("terminal-image-paste")
    }
}

/// The keys at the bottom of a phone's terminal while the keyboard is closed, in the app's own window: the keys the
/// keyboard brings, with Return for a menu's choice and the keyboard's key last.
private struct DockedKeys: UIViewRepresentable {
    let controller: TerminalController
    let look: EffectiveLook
    /// Under the keyboard: out of sight, out of reach, out of VoiceOver's way.
    let hidden: Bool

    func makeUIView(context: Context) -> TerminalAccessoryBar {
        let keys = TerminalAccessoryBar(terminal: controller.terminalView, place: .bottom)
        keys.withKeyboardKey = true
        keys.toggleKeyboard = { [controller] in controller.toggleKeyboard() }
        return keys
    }

    func updateUIView(_ keys: TerminalAccessoryBar, context: Context) {
        keys.terminal = controller.terminalView
        keys.wear(look.palette)
        keys.isHidden = hidden
    }
}
