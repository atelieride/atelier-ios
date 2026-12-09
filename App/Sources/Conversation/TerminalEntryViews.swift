import AtelierCore
import SwiftUI

/// The Terminal style's measures: Claude Code's monospace, 12.5 pt on 18.5 pt lines, a mark column on the left (⏺, >,
/// ✻) and the result lines (⎿) under the text after it. The columns and indents are at the default text size: the
/// views scale them with the text (`@ScaledMetric`), as the marks grow with it.
enum TerminalText {
    static var font: Font { AuroraFont.mono(12.5) }
    static var bold: Font { AuroraFont.mono(12.5, .bold) }
    /// 18.5 pt lines.
    static let lineSpacing: CGFloat = 2
    /// The mark column and the gap after it.
    static let mark: CGFloat = 12
    static let gap: CGFloat = 8
    /// Where a result line (⎿) starts.
    static let result: CGFloat = 20
    /// Where an unfolded detail (a diff, a command's output, an agent's report) starts.
    static let detail: CGFloat = 48
    /// Above every row.
    static let spacing: CGFloat = 12

    /// Claude Code's marks, in their text presentation (a font that has them as emoji draws them as text).
    static let callMark = "\u{23FA}\u{FE0E}"
    static let resultMark = "\u{23BF}"
    static let starMark = "\u{273B}"
}

/// One row of the conversation in the Terminal style: the same rows as the Conversation style, drawn the way Claude
/// Code draws them in a terminal, 12 pt apart.
struct TerminalCell: View {
    let content: RowContent
    let state: ConversationViewState

    var body: some View {
        row
            .font(TerminalText.font)
            .foregroundStyle(Aurora.text2)
            .lineSpacing(TerminalText.lineSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, TerminalText.spacing)
    }

    @ViewBuilder
    private var row: some View {
        switch content {
        case .top(let top):
            TopRow(top: top)
        case .entry(let entry, _, let waiting):
            TerminalEntry(entry: entry, waiting: waiting, state: state)
        case .pending(let prompt):
            TerminalPending(prompt: prompt)
        case .working(let since, let detail):
            TerminalWorking(since: since, detail: detail)
        case .card:
            // The list hosts the card itself, with the session's dialog (`CardCell`).
            EmptyView()
        }
    }
}

/// A mark in its column, then what it marks.
struct MarkedLine<Content: View>: View {
    let mark: String
    let tint: Color
    @ViewBuilder var content: Content
    @ScaledMetric(relativeTo: .body) private var column = TerminalText.mark
    @ScaledMetric(relativeTo: .body) private var gap = TerminalText.gap

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: gap) {
            Text(verbatim: mark)
                .foregroundStyle(tint)
                .frame(width: column, alignment: .leading)
                .accessibilityHidden(true)
            content
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// What a call or a question came to, under it: Claude Code's ⎿, then the words, in `text3` unless they say
/// otherwise.
struct ResultLine<Content: View>: View {
    @ViewBuilder var content: Content
    @ScaledMetric(relativeTo: .body) private var gap = TerminalText.gap
    @ScaledMetric(relativeTo: .body) private var indent = TerminalText.result

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: gap) {
            Text(verbatim: TerminalText.resultMark)
                .accessibilityHidden(true)
            content
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Aurora.text3)
        .padding(.leading, indent)
    }
}

/// Esc stopped Claude here, as Claude Code says it.
struct TerminalInterrupted: View {
    var body: some View {
        ResultLine {
            Text("Interrupted · What should Claude do instead?")
                .foregroundStyle(Aurora.textError)
        }
    }
}

/// An entry in the Terminal style, with the Conversation style's identifier and label.
struct TerminalEntry: View {
    let entry: Entry
    let waiting: Bool
    let state: ConversationViewState

    private var id: String { "entry-\(entry.n)" }
    private var label: String { entryLabel(entry, waiting: waiting) }

    var body: some View {
        switch entry.body {
        case .tool(let call):
            TerminalTool(entry: entry, call: call, waiting: waiting, label: label, state: state)
        case .agent(let run):
            TerminalAgent(entry: entry, run: run, label: label, state: state)
        case .reply(let text):
            TerminalReply(text: text, id: id, label: label, interrupted: entry.interrupted, state: state)
        default:
            VStack(alignment: .leading, spacing: 0) {
                lines
                if entry.interrupted { TerminalInterrupted() }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
        }
    }

    @ViewBuilder
    private var lines: some View {
        switch entry.body {
        case .prompt(let text):
            TerminalPrompt(text: text, tone: Aurora.text)
        case .question(let questions, let status):
            MarkedLine(mark: TerminalText.callMark, tint: status == .running ? Aurora.waiting : Aurora.text) {
                Text("Claude asked:")
            }
            ResultLine {
                // Each question a text of its own, its words selectable; Copy Message copies the questions.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(questions.enumerated()), id: \.offset) { _, question in
                        PlainText(text: "· \(question.question)", font: { AuroraFont.monoFont(12.5, traits: $0) },
                                  color: Aurora.text3, lineSpacing: TerminalText.lineSpacing)
                    }
                }
            }
            .environment(\.messageText, AskedCard.asked(questions))
        case .answer(let text):
            MarkedLine(mark: TerminalText.callMark, tint: Aurora.text) {
                Text("Answered Claude's questions:")
            }
            ResultLine {
                // Each line a text of its own, as Claude Code prints them: no line spacing between them.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(text.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                        TypedText(text: String(line), font: { AuroraFont.monoFont(12.5, traits: $0) },
                                  color: Aurora.text3, lineSpacing: TerminalText.lineSpacing)
                    }
                }
            }
            .environment(\.messageText, text)
        case .todos(let items):
            MarkedLine(mark: TerminalText.callMark, tint: Aurora.done) {
                Text("Update Todos")
                    .font(TerminalText.bold)
                    .foregroundStyle(Aurora.text)
            }
            ResultLine {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        TerminalTodo(item: item)
                    }
                }
            }
        case .compact:
            MarkedLine(mark: TerminalText.starMark, tint: Aurora.text4) {
                Text("Conversation compacted")
                    .foregroundStyle(Aurora.text4)
            }
        case .reply, .tool, .agent:
            EmptyView()
        }
    }
}

/// What the user said, or a prompt on its way: Claude Code's `>` on `bg2`. The words select, and Copy Message copies
/// the prompt as typed.
private struct TerminalPrompt: View {
    let text: String
    let tone: Color
    var suffix: String?

    var body: some View {
        MarkedLine(mark: ">", tint: Aurora.text4) {
            TypedText(text: suffix.map { "\(text) \($0)" } ?? text, font: { AuroraFont.monoFont(12.5, traits: $0) },
                      color: tone, lineSpacing: TerminalText.lineSpacing)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: Aurora.radiusSmall, style: .continuous).fill(Aurora.bg2))
        .environment(\.messageText, text)
    }
}

/// One item of Claude's task list: ☐ to do, ☒ done (struck through, quiet), the one under way brighter.
private struct TerminalTodo: View {
    let item: TodoItem

    var body: some View {
        switch item.status {
        case .completed:
            Text(verbatim: "\u{2612} ").foregroundStyle(Aurora.text4)
                + Text(verbatim: item.text).foregroundStyle(Aurora.text4).strikethrough()
        case .inProgress:
            Text(verbatim: "\u{2610} \(item.text)")
                .font(TerminalText.bold)
                .foregroundStyle(Aurora.text)
        case .pending:
            Text(verbatim: "\u{2610} \(item.text)")
                .foregroundStyle(Aurora.text2)
        }
    }
}

/// Claude's reply after its ⏺, in Markdown drawn as a terminal draws it. A reply with code or a table keeps them as
/// elements of their own (they scroll sideways); any other reply reads as one. Copy Message copies its Markdown as
/// it came.
private struct TerminalReply: View {
    let text: String
    let id: String
    let label: String
    let interrupted: Bool
    let state: ConversationViewState

    var body: some View {
        let blocks = MarkdownCache.blocks(text)
        let reply = VStack(alignment: .leading, spacing: 0) {
            MarkedLine(mark: TerminalText.callMark, tint: Aurora.text) {
                MarkdownView(blocks: blocks, look: .terminal, prefix: id, state: state)
            }
            if interrupted { TerminalInterrupted() }
        }
        .environment(\.messageText, text)
        if blocks.contains(where: ReplyView.scrollsSideways) {
            reply
                .accessibilityElement(children: .contain)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        } else {
            reply
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        }
    }
}

/// A call's ⏺ in its state's colour.
private func callTint(_ status: EntryStatus, waiting: Bool) -> Color {
    if waiting { return Aurora.waiting }
    return switch status {
    case .running: Aurora.working
    case .ok: Aurora.done
    case .error: Aurora.error
    }
}

/// The name in bold, then what it was called on in brackets: `Update(src/a.ts)`.
private func callLine(_ name: String, _ target: String?) -> Text {
    let name = Text(verbatim: name).font(TerminalText.bold).foregroundStyle(Aurora.text)
    guard let target, !target.isEmpty else { return name }
    return name + Text(verbatim: "(\(target))").foregroundStyle(Aurora.text2)
}

/// A row that a tap unfolds when it has a detail: the row is then a button with the entry's identifier and label,
/// its detail an element of its own (`entry-<n>-detail`).
private struct UnfoldingRow<Row: View, Detail: View>: View {
    let n: Int
    let label: String
    /// What the detail says, read as its own element; nil when there is none to unfold.
    let detailLabel: String?
    let state: ConversationViewState
    @ViewBuilder var row: Row
    @ViewBuilder var detail: Detail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var unfolds: Bool { detailLabel.map { !$0.isEmpty } ?? false }

    var body: some View {
        let unfolded = unfolds && state.unfolded.contains(n)
        VStack(alignment: .leading, spacing: 3) {
            if unfolds {
                Button {
                    withAnimation(reduceMotion ? nil : Aurora.medium) { state.toggleUnfolded(n) }
                } label: {
                    row.contentShape(Rectangle())
                }
                .buttonStyle(RowButtonStyle())
                .accessibilityLabel(label)
                .accessibilityValue(unfolded ? "unfolded" : "folded")
                .accessibilityIdentifier("entry-\(n)")
            } else {
                row
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(label)
                    .accessibilityIdentifier("entry-\(n)")
            }
            if unfolded {
                detail
                    .transition(.opacity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(detailLabel ?? "")
                    .accessibilityIdentifier("entry-\(n)-detail")
            }
        }
    }
}

/// A tool call: ⏺ in its state's colour, its name (an edit is "Update", as Claude Code says) and target, and what it
/// came to under ⎿: the result as Claude Code words it, what the user said instead, or that Esc stopped it.
private struct TerminalTool: View {
    let entry: Entry
    let call: ToolCall
    let waiting: Bool
    let label: String
    let state: ConversationViewState

    var body: some View {
        UnfoldingRow(n: entry.n, label: label, detailLabel: call.detail, state: state) {
            VStack(alignment: .leading, spacing: 0) {
                MarkedLine(mark: TerminalText.callMark, tint: callTint(call.status, waiting: waiting)) {
                    callLine(ToolLook.name(call, terminalStyle: true), call.target)
                }
                if entry.interrupted {
                    TerminalInterrupted()
                } else if let feedback = call.feedback, !feedback.isEmpty {
                    ResultLine {
                        Text(verbatim: "Rejected · \"\(feedback)\"")
                            .foregroundStyle(Aurora.textError)
                    }
                } else if !waiting, let result = ToolLook.terminalResult(call) {
                    ResultLine { resultText(result) }
                }
            }
        } detail: {
            TerminalToolDetail(call: call)
        }
    }

    /// An error in the error colour; an edit's additions green and its removals red, as Claude Code colours them.
    private func resultText(_ result: String) -> Text {
        if call.status == .error { return Text(verbatim: result).foregroundStyle(Aurora.textError) }
        guard ToolLook.isEdit(call), let summary = call.summary, let counts = ToolLook.counts(summary) else {
            return Text(verbatim: result)
        }
        var string = AttributedString(result)
        for (count, word, tone) in [(counts.added, "addition", Aurora.doneSoft), (counts.removed, "removal", Aurora.textError)]
            where count > 0 {
            if let range = string.range(of: "\(count) \(word)\(count == 1 ? "" : "s")") {
                string[range].foregroundColor = tone
            }
        }
        return Text(string)
    }
}

/// An unfolded call's detail, 48 pt in: an edit's diff (a write's new content as added lines), or the detail as it
/// came. Its words select, and Copy Message copies the detail as it came.
private struct TerminalToolDetail: View {
    let call: ToolCall
    @ScaledMetric(relativeTo: .body) private var indent = TerminalText.detail

    var body: some View {
        let detail = call.detail ?? ""
        Group {
            if ToolLook.isEdit(call) {
                TerminalDiff(lines: ToolLook.diff(detail))
            } else if ToolLook.isWrite(call) {
                TerminalDiff(lines: ToolLook.additions(detail))
            } else {
                PlainText(text: detail, font: { AuroraFont.monoFont(12.5, traits: $0) }, color: Aurora.text3,
                          lineSpacing: TerminalText.lineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, indent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .environment(\.messageText, call.detail)
    }
}

/// A diff as Claude Code prints it under an Update, in the conversation's diff colours: removed lines on a rose wash,
/// added ones on a green one, long lines scrolling sideways. Its lines select as one text.
private struct TerminalDiff: View {
    let lines: [DiffLine]
    /// The row's width: a short line's wash still reaches across it.
    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var indent = TerminalText.detail

    var body: some View {
        ScrollView(.horizontal) {
            DiffText(lines: lines, font: { AuroraFont.monoFont(12.5, traits: $0) }, indent: indent, trailing: 10,
                     minWidth: width)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .modifier(SidewaysFade())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// A subagent: `⏺ Agent(what it was asked)` and the first line of its report under ⎿; a tap unfolds the report,
/// whose words select, and Copy Message copies the report as it came.
private struct TerminalAgent: View {
    let entry: Entry
    let run: AgentRun
    let label: String
    let state: ConversationViewState
    @ScaledMetric(relativeTo: .body) private var indent = TerminalText.detail

    var body: some View {
        UnfoldingRow(n: entry.n, label: label, detailLabel: run.report.map(MarkdownCache.plain), state: state) {
            VStack(alignment: .leading, spacing: 0) {
                MarkedLine(mark: TerminalText.callMark, tint: callTint(run.status, waiting: false)) {
                    callLine("Agent", run.description)
                }
                if entry.interrupted {
                    TerminalInterrupted()
                } else if let first = firstLine {
                    ResultLine { Text(verbatim: first) }
                }
            }
        } detail: {
            if let report = run.report {
                MarkdownView(blocks: MarkdownCache.blocks(report), look: .terminal, prefix: "entry-\(entry.n)",
                             state: state)
                    .environment(\.messageText, report)
                    .padding(.leading, indent)
            }
        }
    }

    /// The report's first line with something in it, as plain words.
    private var firstLine: String? {
        guard let report = run.report else { return nil }
        let line = report.split(separator: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return line.map { MarkdownCache.plain(String($0)) }
    }
}

/// A prompt on its way: its images as small thumbnails, then `>` and its text, quiet, saying whether the computer has
/// typed it yet.
private struct TerminalPending: View {
    let prompt: PendingPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !prompt.images.isEmpty {
                PendingImages(prompt: prompt, side: 36)
            }
            TerminalPrompt(text: prompt.text, tone: Aurora.text4,
                           suffix: prompt.state == .sending ? "(sending)" : "(sent)")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pendingLabel(prompt))
        .accessibilityIdentifier("pending-prompt")
    }
}

/// While Claude works: `✻ Working… 1m 12s` (the session's detail when there is one), in the working colour.
private struct TerminalWorking: View {
    /// Milliseconds since 1970.
    let since: Double?
    let detail: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = since.map { max(0, Int(context.date.timeIntervalSince1970 - $0 / 1000)) }
            MarkedLine(mark: TerminalText.starMark, tint: Aurora.working) {
                Text(verbatim: WorkingLine.terminalWhat(detail) + (elapsed.map { " " + WorkingLine.short($0) } ?? ""))
                    .foregroundStyle(Aurora.working)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WorkingLine.label(detail: detail, elapsed: elapsed))
            .accessibilityIdentifier("working-line")
        }
    }
}
