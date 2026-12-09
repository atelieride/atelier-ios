import AtelierCore
import SwiftUI

/// Claude Code's dialog in the Terminal style, the conversation's last row (or the bottom of the screen while there is
/// no conversation): its rows in monospace, the first in the waiting colour, and its options as text rows to tap, the
/// first under Claude Code's `❯`. A permission whose option can carry feedback says Claude Code's keys under them:
/// "Esc to cancel" chooses that option as it is, "Tab to amend" arms its text in the composer. Same identifiers,
/// labels and answers as the Conversation style's card.
struct TerminalDialogCard: View {
    let content: CardContent
    let screen: DialogScreen
    let dialog: SessionDialog
    let openTerminal: () -> Void
    var placement = CardPlacement.list

    var body: some View {
        // An option armed: the card steps back to its title row, the composer under it takes the text.
        let armed = dialog.field != nil
        let answered = dialog.isAnswered
        let shape = RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
        CardBody(placement: placement) {
            VStack(alignment: .leading, spacing: 2) {
                titleRow(armed: armed)
                if !armed { request.environment(\.messageText, content.request.copied) }
                if let problem = dialog.problem {
                    DialogProblem(message: SessionsView.answerError(problem), mono: true)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .transition(.opacity)
                }
                if !armed {
                    options
                    keys
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The page just answered stays shown, quieter, until the next one is read.
            .opacity(answered ? 0.5 : 1)
        }
        // A new page (the next question, another request) starts afresh (at the bottom, at its top), at once.
        .id(screen.ask ?? screen.id)
        .transaction(value: screen.ask ?? screen.id) { $0.animation = nil }
        // Meanwhile it takes no tap: a second one would land on what the dialog shows next.
        .allowsHitTesting(!answered)
        .font(TerminalText.font)
        .lineSpacing(TerminalText.lineSpacing)
        .foregroundStyle(Aurora.text2)
        .background(shape.fill(Aurora.bg1))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Aurora.waiting.opacity(0.34), lineWidth: 1))
        // In the list it lines up with the rows; at the bottom, 10 pt from the screen's sides and bottom.
        .padding(.horizontal, placement == .list ? 0 : 10)
        .padding(.bottom, placement == .list ? 0 : 10)
        .accessibilityElement(children: .contain)
    }

    // MARK: Title

    /// The dialog's first row (a question's header), in the waiting colour: the card's element, read as the
    /// Conversation style's title.
    @ViewBuilder
    private func titleRow(armed: Bool) -> some View {
        let sending = armed && dialog.busy != nil
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title)
                .font(TerminalText.bold)
                .foregroundStyle(Aurora.waiting)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(content.spokenTitle)
                .accessibilityValue(content.kind)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("dialog-card")
                // VoiceOver reads the card from here: the terminal is one action away, as the ··· menu has it.
                .accessibilityAction(named: "Open the terminal", openTerminal)
            if sending {
                // The answer typed in the composer is on its way.
                ProgressView()
                    .controlSize(.small)
                    .tint(Aurora.waiting)
                    .accessibilityLabel("Sending")
            }
            if case .question(_, _, let index, let count) = content.request, count > 1 {
                Text(verbatim: "\(index + 1) of \(count)")
                    .foregroundStyle(Aurora.text4)
                    .accessibilityIdentifier("dialog-progress")
            }
        }
        .padding(.horizontal, 10)
        if armed, case .question(_, let text, _, _) = content.request {
            // What the text answers stays in view above it.
            Text(verbatim: text)
                .foregroundStyle(Aurora.text)
                .lineLimit(2)
                .padding(.horizontal, 10)
                .padding(.top, 4)
        }
    }

    /// What the card shows first: a question's header, else the dialog's first row.
    private var title: String {
        if case .question(let header?, _, _, _) = content.request, !header.isEmpty { return header }
        return screen.rows.first ?? content.title
    }

    // MARK: The request

    /// What the entry gives (the command, the diff, the plan, the question), drawn once, with the dialog's rows the card
    /// still needs around it (`CardContent.terminalRows`), the question last. Its words select (the command, a tool's
    /// rows, the diff, the plan, the question), and Copy Message copies it whole (`CardContent.Request.copied`).
    @ViewBuilder
    private var request: some View {
        let shown = content.terminalRows(screen.rows)
        switch content.request {
        case .command(let command):
            // As Claude Code draws it: the command and what it is for between dashed rules.
            DashedRule()
            selectableRow(command, tone: Aurora.text, indent: 26)
            ForEach(Array(shown.about.enumerated()), id: \.offset) { _, line in
                row(line.trimmingCharacters(in: .whitespaces), tone: Aurora.text3, indent: 26)
            }
            DashedRule()
        case .edit(let file, let diff):
            if let file {
                row(file, tone: Aurora.text, indent: 26)
            }
            if !diff.isEmpty {
                DiffView(lines: diff)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }
        case .plan(let plan):
            PlanBox(markdown: plan, look: .terminal)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
        case .question(_, let text, _, _):
            PlainText(text: text, font: { AuroraFont.monoFont(12.5, .bold, traits: $0) }, color: Aurora.text,
                      lineSpacing: TerminalText.lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .accessibilityAddTraits(.isHeader)
        case .tool:
            // The tool and what it is called on, as the dialog words them: each row a text of its own.
            ForEach(Array(shown.about.enumerated()), id: \.offset) { _, line in
                selectableRow(line, tone: Aurora.text2)
            }
        case .rows:
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.about.enumerated()), id: \.offset) { _, line in row(line, tone: Aurora.text2) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("dialog-rows")
        }
        if let question = shown.question {
            row(question, tone: Aurora.text2)
        }
    }

    /// A row whose words select: the request's own words.
    private func selectableRow(_ text: String, tone: Color, indent: CGFloat = 10) -> some View {
        PlainText(text: text, font: { AuroraFont.monoFont(12.5, traits: $0) }, color: tone,
                  lineSpacing: TerminalText.lineSpacing)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, indent)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ text: String, tone: Color, indent: CGFloat = 10) -> some View {
        Text(verbatim: text)
            .foregroundStyle(tone)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, indent)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Options

    private var options: some View {
        let busy: Int? = if case .choosing(let n) = dialog.busy { n } else { nil }
        return VStack(spacing: 0) {
            ForEach(Array(content.options.enumerated()), id: \.element.option.n) { index, choice in
                TerminalOption(choice: choice, first: index == 0, sending: busy == choice.option.n,
                               quiet: dialog.busy != nil && busy != choice.option.n) {
                    dialog.choose(choice.option)
                }
                // The page just answered takes no tap: VoiceOver says so too.
                .disabled(dialog.busy != nil || dialog.isAnswered)
            }
        }
        .padding(.top, 4)
    }

    /// Claude Code's keys under a permission whose option can carry feedback.
    @ViewBuilder
    private var keys: some View {
        if screen.kind == .permission, let amend = content.amends.first {
            HStack(spacing: 0) {
                Button("Esc to cancel") { dialog.choose(amend) }
                    .buttonStyle(KeyHintStyle(tone: Aurora.text4))
                    .accessibilityHint("Chooses \(amend.label), as Esc does on the computer")
                    .accessibilityIdentifier("dialog-escape")
                Text(verbatim: " · ")
                    .foregroundStyle(Aurora.text4)
                    .accessibilityHidden(true)
                Button("Tab to amend") { dialog.armAmend(amend) }
                    .buttonStyle(KeyHintStyle(tone: Aurora.link))
                    .accessibilityHint(SessionDialog.amendText(amend))
                    .accessibilityIdentifier("dialog-amend")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .disabled(dialog.busy != nil || dialog.isAnswered)
        }
    }
}

/// An option as a text row, at least 40 pt: "1. Yes". The first is under Claude Code's `❯` on `bg3`; the others keep
/// the arrow's room. While it is on its way a spinner takes the arrow's place.
private struct TerminalOption: View {
    let choice: CardContent.Choice
    let first: Bool
    let sending: Bool
    /// Another option is on its way.
    let quiet: Bool
    let action: () -> Void
    /// The arrow's column and the gap after it, growing with the text size as the arrow does.
    @ScaledMetric(relativeTo: .body) private var mark = TerminalText.mark
    @ScaledMetric(relativeTo: .body) private var gap = TerminalText.gap

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: gap) {
                ZStack {
                    Text(verbatim: "\u{276F}")
                        .foregroundStyle(Aurora.violetLight)
                        .opacity(first && !sending ? 1 : 0)
                    if sending {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(Aurora.violetLight)
                    }
                }
                .frame(width: mark)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "\(choice.option.n). \(choice.option.label)")
                        .foregroundStyle(first ? Aurora.text : Aurora.text2)
                    if let description = choice.description {
                        Text(verbatim: description)
                            .foregroundStyle(Aurora.text3)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: Aurora.radiusSmall, style: .continuous))
        }
        .buttonStyle(TerminalOptionStyle(first: first, quiet: quiet))
        .accessibilityLabel(choice.accessibilityLabel)
        .accessibilityIdentifier("dialog-option-\(choice.option.n)")
    }
}

/// An option row's fill: `bg3` under the arrow, nothing on the others until pressed.
private struct TerminalOptionStyle: ButtonStyle {
    let first: Bool
    let quiet: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Aurora.radiusSmall, style: .continuous)
        configuration.label
            .background {
                if first || configuration.isPressed {
                    shape.fill(configuration.isPressed ? Aurora.lineStrong : Aurora.bg3)
                }
            }
            .opacity(quiet ? 0.45 : 1)
            .animation(Aurora.fast, value: configuration.isPressed)
            .animation(Aurora.fast, value: quiet)
    }
}

/// Claude Code's key hints, tappable: in their own colour, 40 pt tall to tap, fainter pressed or while an answer is
/// on its way.
private struct KeyHintStyle: ButtonStyle {
    let tone: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(tone)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : isEnabled ? 1 : 0.45)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}

/// A dashed rule in `lineStrong`, as Claude Code draws around a command.
private struct DashedRule: View {
    var body: some View {
        Line()
            .stroke(Aurora.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .frame(height: 1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .accessibilityHidden(true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}
