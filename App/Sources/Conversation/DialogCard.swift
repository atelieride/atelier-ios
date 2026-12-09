import AtelierCore
import SwiftUI

/// Where a card sits: the conversation's last row, scrolling with it; or, while there is no conversation to scroll (a
/// session starting on the folder trust dialog), the bottom of the screen in the composer's place, at most `limit`
/// high and scrolling inside itself beyond.
enum CardPlacement: Equatable {
    case list
    case bottom(limit: CGFloat)
}

/// What the card at the end of the conversation shows, as the screen worked it out from the dialog.
enum CardRow: Hashable {
    /// A dialog the phone answers. `armed`: an option of it takes the composer's text, and the card steps back to its
    /// title row.
    case answer(DialogScreen, CardContent, armed: Bool)
    /// A dialog only the terminal answers.
    case terminal(SessionDialog.TerminalOnly)

    /// The page shown: a new one comes into view from its top.
    var page: String {
        switch self {
        case .answer(let screen, _, _): "answer-\(screen.ask ?? screen.id)"
        case .terminal(let reason): "terminal-\(reason)"
        }
    }

    var armed: Bool {
        if case .answer(_, _, let armed) = self { armed } else { false }
    }

    /// The card for `dialog` as it is now; nil while it shows none. `entry`: the entry `n` it is about, if loaded.
    @MainActor
    static func of(_ dialog: SessionDialog, entry: (Int) -> Entry?) -> CardRow? {
        switch dialog.card {
        case .answer(let screen):
            .answer(screen, CardContent.make(screen, entry: screen.entry.flatMap(entry)), armed: dialog.field != nil)
        case .terminal(let reason):
            .terminal(reason)
        case .none:
            nil
        }
    }
}

/// What the card in the list acts on: the session's dialog, and the way to its live terminal.
struct CardHost {
    let dialog: SessionDialog
    let openTerminal: () -> Void
}

/// The card as the conversation's last row, in the list's style.
struct CardCell: View {
    let row: CardRow
    let style: ConversationStyle
    let host: CardHost

    var body: some View {
        Group {
            switch row {
            case .answer(let screen, let content, _):
                if style == .terminal {
                    TerminalDialogCard(content: content, screen: screen, dialog: host.dialog,
                                       openTerminal: host.openTerminal)
                } else {
                    DialogCard(content: content, screen: screen, dialog: host.dialog,
                               openTerminal: host.openTerminal)
                }
            case .terminal(let reason):
                TerminalOnlyCard(reason: reason, dialog: host.dialog, openTerminal: host.openTerminal,
                                 mono: style == .terminal)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Self.spaceAbove(style))
    }

    /// A little more room above than between rows: the card is where the conversation waits.
    static func spaceAbove(_ style: ConversationStyle) -> CGFloat {
        style == .terminal ? TerminalText.spacing + 4 : 18
    }
}

/// What Claude Code asks (a permission, a plan, a question) and the dialog's own options, numbered with their keys on
/// the computer: the conversation's last row, or the bottom of the screen while there is no conversation. While an
/// option of it takes the composer's text (a field, or feedback), only its title row shows, above the composer.
struct DialogCard: View {
    let content: CardContent
    /// The page drawn: a new one starts afresh.
    let screen: DialogScreen
    let dialog: SessionDialog
    let openTerminal: () -> Void
    var placement = CardPlacement.list

    var body: some View {
        // An option armed: the card steps back to its title row, the composer under it takes the text.
        let armed = dialog.field != nil
        let answered = dialog.isAnswered
        CardBody(placement: placement) {
            VStack(alignment: .leading, spacing: 12) {
                titleRow(armed: armed)
                if !armed { request.environment(\.messageText, content.request.copied) }
                if let problem = dialog.problem {
                    DialogProblem(message: SessionsView.answerError(problem))
                        .transition(.opacity)
                }
                if !armed {
                    options
                    amendLinks
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The page just answered stays shown, quieter, until the next one is read.
            .opacity(answered ? 0.5 : 1)
        }
        // A new page (the next question, another request) starts afresh: its plan folded and, at the bottom, at its
        // top rather than scrolled to where the answer to the page before was. It replaces the old one at once.
        .id(page)
        .transaction(value: page) { $0.animation = nil }
        // Meanwhile it takes no tap: a second one would land on what the dialog shows next.
        .allowsHitTesting(!answered)
        .dialogSurface(rim: Aurora.waiting.opacity(0.3), placement: placement)
        .accessibilityElement(children: .contain)
    }

    /// The page drawn, by its `ask`: the screen the card was given, which may lag the dialog while the list moves.
    private var page: String { screen.ask ?? screen.id }

    // MARK: Title

    @ViewBuilder
    private func titleRow(armed: Bool) -> some View {
        let sending = dialog.busy != nil
        HStack(spacing: 8) {
            if case .question(let header?, _, _, _) = content.request, !header.isEmpty {
                // A question's header names it, as Claude Code's tabs do.
                Text(verbatim: header.uppercased())
                    .font(AuroraFont.ui(10.5, .semibold, relativeTo: .caption2))
                    .tracking(0.84)
                    .foregroundStyle(Aurora.waiting)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Aurora.waiting.opacity(0.12)))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(content.spokenTitle)
                    .accessibilityValue(content.kind)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("dialog-card")
                    // VoiceOver reads the card from here: the terminal is one action away, as the ··· menu has it.
                    .accessibilityAction(named: "Open the terminal", openTerminal)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: glyph)
                        .font(AuroraFont.ui(14, .semibold, relativeTo: .subheadline))
                        .accessibilityHidden(true)
                    Text(content.title)
                        .font(AuroraFont.ui(13.5, .semibold, relativeTo: .subheadline))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Aurora.waiting)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(content.spokenTitle)
                .accessibilityValue(content.kind)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("dialog-card")
                .accessibilityAction(named: "Open the terminal", openTerminal)
            }
            Spacer(minLength: 8)
            if armed, sending {
                // The answer typed in the composer is on its way.
                ProgressView()
                    .controlSize(.small)
                    .tint(Aurora.waiting)
                    .accessibilityLabel("Sending")
            }
            if case .question(_, _, let index, let count) = content.request, count > 1 {
                Text(verbatim: "\(index + 1) of \(count)")
                    .font(AuroraFont.mono(12, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text4)
                    .accessibilityIdentifier("dialog-progress")
            }
        }
        if armed, case .question(_, let text, _, _) = content.request {
            // What the text answers stays in view above it.
            Text(verbatim: text)
                .font(AuroraFont.ui(15, .semibold, relativeTo: .body))
                .foregroundStyle(Aurora.text)
                .lineLimit(2)
        }
    }

    /// Whether the card's surface rounds the ends of a row's background, as SwiftUI does inside a material from
    /// iOS 26: the diff's washes keep that look.
    private static var washesRound: Bool {
        if #available(iOS 26, *) { true } else { false }
    }

    private var glyph: String {
        switch content.request {
        case .command: "apple.terminal"
        case .edit: "square.and.pencil"
        case .tool: "wrench.and.screwdriver"
        case .plan: "bookmark"
        case .question: "questionmark.bubble"
        case .rows: content.kind == "question" ? "questionmark.bubble" : content.kind == "plan" ? "bookmark"
            : "hand.raised"
        }
    }

    // MARK: The request

    /// What Claude asks about: its words select (a command, a diff, the plan, the question), and Copy Message copies
    /// it whole (`CardContent.Request.copied`).
    @ViewBuilder
    private var request: some View {
        switch content.request {
        case .command(let command):
            CodeBox(text: command)
        case .edit(let file, let diff):
            VStack(alignment: .leading, spacing: 6) {
                if let file {
                    Text(verbatim: file)
                        .font(AuroraFont.mono(12.5))
                        .foregroundStyle(Aurora.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 2)
                }
                if !diff.isEmpty { DiffView(lines: diff, roundEnds: Self.washesRound) }
            }
        case .tool(let name, let target):
            CodeBox(text: [name, target].compactMap { $0 }.joined(separator: " "))
        case .plan(let plan):
            PlanBox(markdown: plan)
        case .question(_, let text, _, _):
            PlainText(text: text, font: { AuroraFont.uiFont(16.5, .semibold, relativeTo: .title3, traits: $0) },
                      color: Aurora.text, lineSpacing: 3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .rows(let rows):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    Text(verbatim: row)
                        .font(AuroraFont.mono(12.5))
                        .foregroundStyle(Aurora.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 2)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("dialog-rows")
        }
    }

    // MARK: Options

    private var options: some View {
        let busy: Int? = if case .choosing(let n) = dialog.busy { n } else { nil }
        let question = if case .question = content.request { true } else { false }
        return VStack(spacing: 8) {
            ForEach(content.options, id: \.option.n) { choice in
                OptionButton(choice: choice, question: question, sending: busy == choice.option.n,
                             quiet: dialog.busy != nil && busy != choice.option.n) {
                    dialog.choose(choice.option)
                }
                // The page just answered takes no tap: VoiceOver says so too.
                .disabled(dialog.busy != nil || dialog.isAnswered)
            }
        }
    }

    @ViewBuilder
    private var amendLinks: some View {
        ForEach(content.amends, id: \.n) { option in
            Button {
                dialog.armAmend(option)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "pencil")
                        .font(AuroraFont.ui(13, .semibold, relativeTo: .subheadline))
                        .accessibilityHidden(true)
                    Text(SessionDialog.amendText(option))
                        .multilineTextAlignment(.leading)
                }
            }
            .buttonStyle(LinkButtonStyle())
            .disabled(dialog.busy != nil || dialog.isAnswered)
            .accessibilityLabel(SessionDialog.amendText(option))
            .accessibilityIdentifier("dialog-amend")
        }
    }
}

/// One of the dialog's options, full width with its number on the computer: the lead one on the brand fill, the
/// others raised indigo. A question's option says what it means under its label; a field's has a pencil (it takes
/// text). Its number turns into a spinner while it is on its way.
private struct OptionButton: View {
    let choice: CardContent.Choice
    let question: Bool
    let sending: Bool
    /// Another option is on its way.
    let quiet: Bool
    let action: () -> Void
    /// The number's circle, growing with the text size.
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 22

    var body: some View {
        let option = choice.option
        let prominent = choice.prominent
        let described = question && choice.description != nil
        Button(action: action) {
            HStack(alignment: described ? .top : .center, spacing: 11) {
                number(option.n, prominent: prominent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: option.label)
                        .font(AuroraFont.ui(15, prominent || question && !option.field ? .semibold : .medium,
                                            relativeTo: .body))
                        .foregroundStyle(prominent ? Aurora.onBrand : option.field && question ? Aurora.text2
                            : Aurora.text)
                    if question, let description = choice.description {
                        Text(verbatim: description)
                            .font(AuroraFont.ui(13, relativeTo: .footnote))
                            .foregroundStyle(Aurora.text3)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if option.field {
                    Image(systemName: "pencil")
                        .font(AuroraFont.ui(14, .semibold, relativeTo: .body))
                        .foregroundStyle(prominent ? Aurora.onBrand : Aurora.text3)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 14)
            .padding(.vertical, described ? 11 : 10)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(OptionButtonStyle(prominent: prominent, quiet: quiet))
        .accessibilityLabel(choice.accessibilityLabel)
        .accessibilityIdentifier("dialog-option-\(option.n)")
    }

    private func number(_ n: Int, prominent: Bool) -> some View {
        ZStack {
            Circle().fill(prominent ? Aurora.onBrand.opacity(0.2) : Aurora.bg1)
            if !prominent { Circle().strokeBorder(Aurora.lineStrong, lineWidth: 1) }
            if sending {
                ProgressView()
                    .controlSize(.mini)
                    .tint(prominent ? Aurora.onBrand : Aurora.text2)
            } else {
                Text(verbatim: "\(n)")
                    .font(AuroraFont.mono(11.5))
                    .foregroundStyle(prominent ? Aurora.onBrand : Aurora.text3)
            }
        }
        .frame(width: circle, height: circle)
    }
}

extension CardContent.Choice {
    /// What VoiceOver and the UI tests read for an option, in both styles: "<n>. <label>", and what it means when
    /// Claude said.
    var accessibilityLabel: String {
        let label = "\(option.n). \(option.label)"
        guard let description else { return label }
        return "\(label), \(description)"
    }
}

extension CardContent.Request {
    /// What Copy Message copies on a card, in both styles: the command (a tool's name and target), the diff's lines as
    /// they show, the plan's Markdown or the question; nil for the dialog's own rows, which don't select.
    var copied: String? {
        switch self {
        case .command(let command): command
        case .edit(_, let diff): DiffView.shown(diff)
        case .tool(let name, let target): [name, target].compactMap { $0 }.joined(separator: " ")
        case .plan(let plan): plan
        case .question(_, let text, _, _): text
        case .rows: nil
        }
    }
}

/// An option's fill: the brand gradient with a light hairline, or `bg3` with a strong one. Pressed, it darkens;
/// nothing shrinks or shifts.
private struct OptionButtonStyle: ButtonStyle {
    let prominent: Bool
    let quiet: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        configuration.label
            .background {
                if prominent {
                    shape.fill(Aurora.brand)
                        .overlay(shape.strokeBorder(Aurora.onBrand.opacity(0.18), lineWidth: 1))
                } else {
                    shape.fill(configuration.isPressed ? Aurora.lineStrong : Aurora.bg3)
                        .overlay(shape.strokeBorder(Aurora.lineStrong, lineWidth: 1))
                }
            }
            .brightness(prominent && configuration.isPressed ? -0.08 : 0)
            .opacity(quiet ? 0.45 : 1)
            .animation(Aurora.fast, value: configuration.isPressed)
            .animation(Aurora.fast, value: quiet)
    }
}

/// A quiet action in link blue: "Read the whole plan", "No, and tell Claude what to do differently".
private struct LinkButtonStyle: ButtonStyle {
    /// In the Terminal style's monospace.
    var mono = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(mono ? AuroraFont.mono(12.5) : AuroraFont.ui(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(Aurora.link)
            .padding(.horizontal, 4)
            .frame(minHeight: 30)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : isEnabled ? 1 : 0.45)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

/// A command on `bg0`, in mono, as the computer will run it. Its words select.
private struct CodeBox: View {
    let text: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
        PlainText(text: text, font: { AuroraFont.monoFont(13, traits: $0) }, color: Aurora.text, lineSpacing: 3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Aurora.bg0))
            .overlay(shape.strokeBorder(Aurora.lineSoft, lineWidth: 1))
    }
}

/// The plan in Markdown on `bg0`, folded to its start with a fade; "Read the whole plan" shows the rest.
struct PlanBox: View {
    let markdown: String
    /// The Conversation style's text, or the Terminal style's monospace.
    var look: MarkdownLook = .conversation
    /// Shown whole rather than folded, when nothing outside keeps it (`planKeeper`).
    @State private var ownShown = false
    /// Keeps whether it is shown whole in the conversation's view state (a card in the list, whose cell is reused).
    @Environment(\.planKeeper) private var keeper
    /// The plan's own height, unfolded.
    @State private var natural: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.cardWillChange) private var willChange

    static let folded: CGFloat = 196

    private var shown: Bool {
        guard let keeper else { return ownShown }
        return keeper.state.expandedPlans.contains(keeper.page)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Aurora.radiusCard, style: .continuous)
        let folds = natural > Self.folded
        // Folded until measured too: a long plan never shows whole for a pass first (its row would jump).
        let folded = !shown && (natural == 0 || folds)
        VStack(alignment: .leading, spacing: 6) {
            MarkdownView(blocks: MarkdownCache.blocks(markdown), look: look)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { natural = $0 }
                .frame(maxHeight: folded ? Self.folded : nil, alignment: .top)
                .overlay(alignment: .bottom) {
                    if folds && !shown {
                        LinearGradient(colors: [Aurora.bg0.opacity(0), Aurora.bg0], startPoint: .top,
                                       endPoint: .bottom)
                            .frame(height: 56)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .accessibilityHidden(true)
                .background {
                    // The plan as one element, as large as the box shows it (its text runs on under the fold).
                    shape.fill(Aurora.bg0)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(MarkdownCache.plain(markdown))
                        .accessibilityIdentifier("dialog-plan")
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(Aurora.lineSoft, lineWidth: 1))
            if folds {
                Button {
                    willChange?()
                    if let keeper { keeper.state.togglePlan(keeper.page) } else { ownShown.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(shown ? "Show less" : "Read the whole plan")
                        Image(systemName: "chevron.down")
                            .font(AuroraFont.ui(11, .bold, relativeTo: .footnote))
                            .rotationEffect(.degrees(shown ? 180 : 0))
                    }
                }
                .buttonStyle(LinkButtonStyle(mono: look == .terminal))
                .accessibilityIdentifier("plan-expand")
            }
        }
        .animation(reduceMotion ? nil : Aurora.medium, value: shown)
    }
}

/// Why the last answer didn't go, on the card; in the Terminal style's monospace when `mono`.
struct DialogProblem: View {
    let message: String
    var mono = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(AuroraFont.ui(12, .semibold, relativeTo: .footnote))
                .foregroundStyle(Aurora.error)
            Text(message)
                .font(mono ? AuroraFont.mono(12.5) : AuroraFont.ui(13, relativeTo: .footnote))
                .foregroundStyle(Aurora.textError)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message)
        .accessibilityIdentifier("dialog-problem")
    }
}

// MARK: What only the terminal answers

/// What a card can't answer: a menu a slash command opened, the folder trust dialog, a question with several choices,
/// a dialog the computer can't read. One tap opens the terminal (fitted: the computer keeps its size); a menu can
/// also be closed from here. `mono`: in the Terminal style's monospace.
struct TerminalOnlyCard: View {
    let reason: SessionDialog.TerminalOnly
    let dialog: SessionDialog
    let openTerminal: () -> Void
    var mono = false
    var placement = CardPlacement.list

    static let keepsItsSize = "Answer it in the terminal. The computer keeps its size until you type there."

    /// The icon's tile, growing with the text size.
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 34
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        CardBody(placement: placement) {
            content
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .dialogSurface(rim: Aurora.lineStrong, placement: placement)
        .accessibilityElement(children: .contain)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: Self.symbol(reason))
                    .font(AuroraFont.ui(16, .semibold, relativeTo: .body))
                    .foregroundStyle(Aurora.violetLight)
                    .frame(width: tile, height: tile)
                    .background(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous).fill(Aurora.bg3))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(reason))
                        .font(mono ? AuroraFont.mono(12.5, .bold) : AuroraFont.ui(15.5, .semibold, relativeTo: .headline))
                        .foregroundStyle(Aurora.text)
                    Text(verbatim: Self.message(reason))
                        .font(mono ? AuroraFont.mono(12.5) : AuroraFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text3)
                        .lineSpacing(2)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Self.title(reason)). \(Self.message(reason))")
            .accessibilityValue(Self.kind(reason))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("dialog-card")
            if let problem = dialog.problem {
                DialogProblem(message: SessionsView.answerError(problem), mono: mono)
                    .transition(.opacity)
            }
            // Side by side, or one under the other at the accessibility sizes, where words would break inside.
            let buttons = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(WeightedRow(weights: reason == .menu ? [1, 1.3] : [1], spacing: 8))
            buttons {
                if reason == .menu {
                    // Esc on the computer: the menu goes, nothing chosen.
                    Button {
                        dialog.closeMenu()
                    } label: {
                        ZStack {
                            Text("Close the menu").opacity(dialog.busy == .closingMenu ? 0 : 1)
                            if dialog.busy == .closingMenu {
                                ProgressView().controlSize(.small).tint(Aurora.text2)
                            }
                        }
                    }
                    .buttonStyle(CardButtonStyle(prominent: false, mono: mono))
                    .disabled(dialog.busy != nil)
                    .accessibilityIdentifier("dialog-close-menu")
                }
                Button("Open the terminal", action: openTerminal)
                    .buttonStyle(CardButtonStyle(prominent: true, mono: mono))
                    .accessibilityIdentifier("dialog-open-terminal")
            }
        }
    }

    static func title(_ reason: SessionDialog.TerminalOnly) -> String {
        switch reason {
        case .menu: "Claude Code opened a menu"
        case .trust: "Claude Code asks to trust this folder"
        case .several, .refused: "Answer this one in the terminal"
        }
    }

    static func message(_ reason: SessionDialog.TerminalOnly) -> String {
        switch reason {
        case .menu, .trust: keepsItsSize
        case .several: "It takes several choices."
        case .refused(let message): message
        }
    }

    private static func kind(_ reason: SessionDialog.TerminalOnly) -> String {
        switch reason {
        case .menu: "menu"
        case .trust: "trust"
        case .several: "several"
        case .refused: "refused"
        }
    }

    private static func symbol(_ reason: SessionDialog.TerminalOnly) -> String {
        switch reason {
        case .menu, .refused: "apple.terminal"
        case .trust: "folder.badge.questionmark"
        case .several: "checklist"
        }
    }
}

/// The terminal card's buttons, 46 pt: Open the terminal on the brand fill, Close the menu raised indigo.
private struct CardButtonStyle: ButtonStyle {
    let prominent: Bool
    var mono = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        configuration.label
            .font(mono ? AuroraFont.mono(12.5, prominent ? .bold : .medium)
                  : AuroraFont.ui(15, prominent ? .semibold : .medium, relativeTo: .body))
            .foregroundStyle(prominent ? Aurora.onBrand : Aurora.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background {
                if prominent {
                    shape.fill(Aurora.brand)
                        .overlay(shape.strokeBorder(Aurora.onBrand.opacity(0.18), lineWidth: 1))
                } else {
                    shape.fill(configuration.isPressed ? Aurora.lineStrong : Aurora.bg3)
                        .overlay(shape.strokeBorder(Aurora.lineStrong, lineWidth: 1))
                }
            }
            .contentShape(shape)
            .brightness(prominent && configuration.isPressed ? -0.08 : 0)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

// MARK: Layout

extension EnvironmentValues {
    /// Told just before the reader unfolds or folds something in a card in the list, so the list keeps the card where
    /// it is rather than the bottom. Nil at the bottom of the screen, where the card scrolls inside itself.
    @Entry var cardWillChange: (() -> Void)? = nil
    /// Where a card's plan keeps whether it is shown whole, outside the card (in the list); nil: the plan keeps it.
    @Entry var planKeeper: PlanKeeper? = nil
}

/// A card's plan shown whole or folded, kept in the conversation's view state by the card's page.
struct PlanKeeper {
    let state: ConversationViewState
    let page: String
}

extension View {
    /// The cards' floating surface: `bgFloat` over a material and a hairline. In the list it lines up with the rows,
    /// a soft shadow under it; at the bottom, in the composer's place, it is 10 pt from the screen's sides and bottom
    /// and casts its shadow upward over what stands for the conversation.
    func dialogSurface(rim: Color, placement: CardPlacement) -> some View {
        let shape = RoundedRectangle(cornerRadius: Aurora.radiusSheet, style: .continuous)
        let atBottom = placement != .list
        return background {
            shape.fill(Aurora.bgFloat)
                .shadow(color: Aurora.shade(atBottom ? 0.5 : 0.3), radius: atBottom ? 34 : 18, y: atBottom ? -10 : 6)
        }
        .background(.ultraThinMaterial, in: shape)
        .overlay(shape.strokeBorder(rim, lineWidth: 1))
        .padding(.horizontal, atBottom ? 10 : 0)
        .padding(.bottom, atBottom ? 10 : 0)
    }
}

/// A card's content as its placement wants it: in the list as it is (the list scrolls), at the bottom up to the
/// limit, scrolling inside itself beyond.
struct CardBody<Content: View>: View {
    let placement: CardPlacement
    @ViewBuilder let content: Content

    var body: some View {
        switch placement {
        case .list:
            content
        case .bottom(let limit):
            UpTo(limit: limit) {
                ScrollView(.vertical) {
                    content
                }
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityIdentifier("dialog-card-scroll")
            }
        }
    }
}

/// Its one child at its own height, up to `limit`, whatever height it is offered: a scroll view inside shows the
/// rest. (Taking what it is offered, the card would share the screen with the conversation, as two flexible views
/// do.)
struct UpTo: SwiftUI.Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let own = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? own.width, height: min(own.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Its children side by side, sharing the width by their weights, as tall as the tallest.
private struct WeightedRow: SwiftUI.Layout {
    let weights: [CGFloat]
    let spacing: CGFloat

    private func widths(_ total: CGFloat, count: Int) -> [CGFloat] {
        let weights = (0..<count).map { $0 < self.weights.count ? self.weights[$0] : 1 }
        let sum = weights.reduce(0, +)
        let room = max(0, total - spacing * CGFloat(max(0, count - 1)))
        return weights.map { room * $0 / max(sum, 1) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width }
            + spacing * CGFloat(max(0, subviews.count - 1))
        let heights = zip(subviews, widths(width, count: subviews.count)).map { child, width in
            child.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (child, width) in zip(subviews, widths(bounds.width, count: subviews.count)) {
            child.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width,
                                                                                         height: bounds.height))
            x += width + spacing
        }
    }
}
