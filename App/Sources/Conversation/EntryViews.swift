import AtelierCore
import SwiftUI

/// What VoiceOver and the UI tests read for an entry, in both styles: "You: …", "Claude: …", "<Tool> <target>,
/// done, <summary>", "Agent: …", "Claude asked: …", "You answered: …", "Tasks: 2 of 5 done", "Conversation
/// compacted", each followed by ", interrupted" when Esc stopped Claude there. `waiting`: the card at the bottom is
/// about this entry.
@MainActor
func entryLabel(_ entry: Entry, waiting: Bool = false) -> String {
    func status(_ status: EntryStatus) -> String {
        switch status {
        case .running: "running"
        case .ok: "done"
        case .error: "failed"
        }
    }
    var label: String
    switch entry.body {
    case .prompt(let text):
        // Claude Code's [Image #N] markers said as words.
        label = "You: \(PromptText.spoken(text))"
    case .reply(let text):
        label = "Claude: \(MarkdownCache.plain(text))"
    case .tool(let call):
        var parts = [[call.tool, call.target].compactMap { $0 }.joined(separator: " ")]
        parts.append(waiting ? "waiting for you" : status(call.status))
        if let summary = call.summary, !summary.isEmpty { parts.append(summary) }
        if let feedback = call.feedback, !feedback.isEmpty { parts.append("you said: \(feedback)") }
        label = parts.joined(separator: ", ")
    case .agent(let run):
        label = "Agent: \(run.description), \(status(run.status))"
    case .question(let questions, let state):
        label = "Claude asked: " + questions.map(\.question).joined(separator: " ")
        if state == .running { label += ", waiting for your answer" }
        if state == .error { label += ", not answered" }
    case .answer(let text):
        label = "You answered: \(text)"
    case .todos(let items):
        label = "Tasks: \(items.filter { $0.status == .completed }.count) of \(items.count) done"
    case .compact:
        label = "Conversation compacted"
    }
    if entry.interrupted { label += ", interrupted" }
    return label
}

/// What VoiceOver and the UI tests read for a prompt on its way, in both styles: "You: …, sending", then ", sent";
/// its images counted first ("You: 2 images, …").
func pendingLabel(_ prompt: PendingPrompt) -> String {
    let count = prompt.images.count
    let images = count == 0 ? [] : [count == 1 ? "1 image" : "\(count) images"]
    let words = prompt.text.isEmpty ? [] : [prompt.text]
    return "You: " + (images + words + [prompt.state == .sending ? "sending" : "sent"]).joined(separator: ", ")
}

/// One row of the conversation in the Conversation style: its own space above (14 pt; none inside a run of tool
/// rows, which draw as one card) and what it shows.
struct ConversationCell: View {
    let content: RowContent
    let state: ConversationViewState

    var body: some View {
        row
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Self.spaceAbove(content))
    }

    @ViewBuilder
    private var row: some View {
        switch content {
        case .top(let top):
            TopRow(top: top)
        case .entry(let entry, let place, let waiting):
            EntryView(entry: entry, place: place, waiting: waiting, state: state)
        case .pending(let prompt):
            PendingBubble(prompt: prompt)
        case .working(let since, let detail):
            WorkingLine(since: since, detail: detail)
        case .card:
            // The list hosts the card itself, with the session's dialog (`CardCell`).
            EmptyView()
        }
    }

    static func spaceAbove(_ content: RowContent) -> CGFloat {
        if case .entry(let entry, let place, _) = content, case .tool = entry.body, place == .middle || place == .last {
            return 0
        }
        return 14
    }
}

/// An entry as the mockup draws it.
struct EntryView: View {
    let entry: Entry
    let place: GroupPlace
    let waiting: Bool
    let state: ConversationViewState

    var body: some View {
        switch entry.body {
        case .tool(let call):
            ToolRow(entry: entry, call: call, place: place, waiting: waiting, state: state)
        case .agent(let run):
            AgentRow(entry: entry, run: run, state: state)
        default:
            VStack(alignment: .leading, spacing: 8) {
                content
                if entry.interrupted { InterruptedLine() }
            }
        }
    }

    private var label: String { entryLabel(entry, waiting: waiting) }
    private var id: String { "entry-\(entry.n)" }

    @ViewBuilder
    private var content: some View {
        switch entry.body {
        case .prompt(let text):
            PromptBubble(text: text)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        case .reply(let text):
            ReplyView(text: text, id: id, label: label, state: state)
        case .question(let questions, let status):
            AskedCard(questions: questions, status: status)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        case .answer(let text):
            AnswerBubble(text: text)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        case .todos(let items):
            TodosCard(items: items)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        case .compact:
            CompactDivider()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        case .tool, .agent:
            EmptyView()
        }
    }
}

// MARK: Prompts and replies

/// Lays its one child out at most `fraction` of the width offered, against the trailing edge.
struct TrailingFraction: SwiftUI.Layout {
    var fraction: CGFloat = 0.82

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        guard let width = proposal.width, width.isFinite else { return child.sizeThatFits(proposal) }
        let size = child.sizeThatFits(ProposedViewSize(width: width * fraction, height: nil))
        return CGSize(width: width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        let size = child.sizeThatFits(ProposedViewSize(width: bounds.width * fraction, height: nil))
        child.place(at: CGPoint(x: bounds.maxX - size.width, y: bounds.minY), proposal: ProposedViewSize(size))
    }
}

/// The bubble's corners: round but for the one by the trailing edge's foot.
private let bubbleShape = UnevenRoundedRectangle(topLeadingRadius: Aurora.radiusSheet,
                                                 bottomLeadingRadius: Aurora.radiusSheet,
                                                 bottomTrailingRadius: Aurora.radiusSmall,
                                                 topTrailingRadius: Aurora.radiusSheet, style: .continuous)

/// What a person typed (a prompt, an answer), selectable, drawn as the SwiftUI text it replaces: one font and colour,
/// `lineSpacing` between its lines, as wide as its widest line, its first baseline as a text's. With `markers`,
/// Claude Code's image markers among the words show as a photo symbol and "Image N" in that colour.
struct TypedText: View {
    let text: String
    /// The font, for the text size of the traits given (`AuroraFont.uiFont`, `AuroraFont.monoFont`).
    let font: (UITraitCollection) -> UIFont
    let color: Color
    var lineSpacing: CGFloat = 0
    var markers: Color?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let traits = StyledText.traits(dynamicTypeSize, scale: displayScale)
        let styled = StyledText.typed(text, font: font(traits), color: UIColor(color), lineSpacing: lineSpacing,
                                      markerColor: markers.map { UIColor($0) }, scale: displayScale)
        SelectableText(styled, hugs: true, label: text)
            .alignedOnFirstBaseline()
    }
}

/// Text as it came (a command, a tool's output, Claude's question), selectable, drawn as the SwiftUI text it replaces:
/// one font and colour, `lineSpacing` between its lines, as wide as its widest line, its first baseline as a text's.
struct PlainText: View {
    let text: String
    /// The font, for the text size of the traits given (`AuroraFont.uiFont`, `AuroraFont.monoFont`).
    let font: (UITraitCollection) -> UIFont
    let color: Color
    var lineSpacing: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let traits = StyledText.traits(dynamicTypeSize, scale: displayScale)
        SelectableText(StyledText.plain(text, font: font(traits), color: UIColor(color), lineSpacing: lineSpacing),
                       hugs: true, label: text)
            .alignedOnFirstBaseline()
    }
}

/// What the user said: on the right, in a violet-tinted bubble. The images Claude Code marks as `[Image #N]` show as
/// chips: the ones pasted before the words in a row of their own, any others where they are in the text. Empty words
/// (a prompt of images alone still on its way) leave the bubble out. The words select, and Copy Message copies the
/// prompt as typed.
struct PromptBubble: View {
    let text: String

    var body: some View {
        let (images, rest) = PromptText.leadingImages(text)
        if !images.isEmpty || !rest.isEmpty {
            TrailingFraction {
                VStack(alignment: .leading, spacing: 8) {
                    if !images.isEmpty {
                        FlowRow(spacing: 6) {
                            ForEach(Array(images.enumerated()), id: \.offset) { _, n in ImageChip(n: n) }
                        }
                    }
                    if !rest.isEmpty {
                        // A marker among the words (Claude Code's own order, rarely) in the chips' colour.
                        TypedText(text: rest, font: { AuroraFont.uiFont(15.5, traits: $0) }, color: Aurora.text,
                                  lineSpacing: 3, markers: Aurora.violetLight)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                // Violet at 20 % over bg2, a 34 % violet hairline.
                .background {
                    ZStack {
                        bubbleShape.fill(Aurora.bg2)
                        bubbleShape.fill(Aurora.violet.opacity(0.2))
                    }
                }
                .overlay(bubbleShape.strokeBorder(Aurora.violet.opacity(0.34), lineWidth: 1))
            }
            .environment(\.messageText, text)
        }
    }
}

/// An image Claude Code marked in a prompt: a photo symbol and "Image N", in the violet of the composer's chip.
struct ImageChip: View {
    let n: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "photo")
                .font(AuroraFont.ui(11.5, .semibold, relativeTo: .footnote))
            Text(verbatim: "Image \(n)")
                .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                .lineLimit(1)
        }
        .foregroundStyle(Aurora.violetLight)
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(Capsule().fill(Aurora.violet.opacity(0.14)))
        .overlay(Capsule().strokeBorder(Aurora.violet.opacity(0.34), lineWidth: 1))
    }
}

/// Its children in rows, left to right, wrapping when the width runs out.
struct FlowRow: SwiftUI.Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1] = (last.items + [index], last.width + spacing + size.width,
                                        max(last.height, size.height))
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}

/// A prompt on its way: its images as small thumbnails, each dim until it is on the computer (a spinner on the one
/// going), then the bubble, fainter, with a spinner under it until the computer has typed it, then "Sent" until the
/// transcript has it.
struct PendingBubble: View {
    let prompt: PendingPrompt

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            if !prompt.images.isEmpty {
                PendingImages(prompt: prompt, side: 48)
            }
            PromptBubble(text: prompt.text)
                .opacity(0.6)
            Group {
                if prompt.state == .sending {
                    BrandSpinner(size: 12, lineWidth: 1.5)
                } else {
                    Text("Sent")
                        .font(AuroraFont.ui(12, .medium, relativeTo: .caption))
                        .foregroundStyle(Aurora.text4)
                }
            }
            .frame(minHeight: 14)
            .padding(.trailing, 4)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pendingLabel(prompt))
        .accessibilityIdentifier("pending-prompt")
    }
}

/// A pending prompt's images in a row: the ones on the computer as they are, the others faint, the one going with a
/// spinner over it.
struct PendingImages: View {
    let prompt: PendingPrompt
    let side: CGFloat
    @Environment(\.motionReduced) private var reduced

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(prompt.images.enumerated()), id: \.element.id) { index, image in
                let there = index < prompt.uploaded || prompt.state != .sending
                ThumbnailTile(image: image, side: side, radius: Aurora.radiusInset)
                    .opacity(there ? 0.85 : 0.4)
                    .overlay {
                        if !there, index == prompt.uploaded { BrandSpinner(size: 14, lineWidth: 1.5) }
                    }
            }
        }
        .animation(reduced ? nil : Aurora.medium, value: prompt.uploaded)
    }
}

/// Claude's reply, full width. A reply with code or a table keeps them as elements of their own (they scroll
/// sideways); any other reply reads as one. Copy Message copies its Markdown as it came.
struct ReplyView: View {
    let text: String
    let id: String
    let label: String
    let state: ConversationViewState

    var body: some View {
        let blocks = MarkdownCache.blocks(text)
        let markdown = MarkdownView(blocks: blocks, look: .conversation, prefix: id, state: state)
            .environment(\.messageText, text)
        if blocks.contains(where: Self.scrollsSideways) {
            markdown
                .accessibilityElement(children: .contain)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        } else {
            markdown
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        }
    }

    static func scrollsSideways(_ block: MarkdownBlock) -> Bool {
        switch block {
        case .code, .table: true
        case .quote(let inner): inner.contains(where: scrollsSideways)
        default: false
        }
    }
}

/// Esc stopped Claude here.
struct InterruptedLine: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "stop.circle")
            Text("Interrupted · What should Claude do instead?")
        }
        .font(AuroraFont.ui(13, relativeTo: .footnote))
        .foregroundStyle(Aurora.text4)
        .accessibilityHidden(true)
    }
}

// MARK: Tool rows

/// A run of tool rows draws as one card: each row draws its part of it, the first the top corners, the last the
/// bottom ones. A row's top edge is the hairline between it and the row above.
struct ToolCardShape: Shape {
    var place: GroupPlace
    static let radius = Aurora.radiusCard

    private var radii: RectangleCornerRadii {
        let top = place == .alone || place == .first ? Self.radius : 0
        let bottom = place == .alone || place == .last ? Self.radius : 0
        return RectangleCornerRadii(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top)
    }

    /// The bottom edge belongs to the row below, unless this row ends the card.
    private var closed: Bool { place == .alone || place == .last }

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: rect)
    }

    /// The card's hairline around this row: open at the bottom where the next row's top edge draws it.
    func outline(in rect: CGRect) -> Path {
        guard !closed else { return path(in: rect.insetBy(dx: 0.5, dy: 0.5)) }
        let r = rect.insetBy(dx: 0.5, dy: 0).offsetBy(dx: 0, dy: 0.5)
        let top = radii.topLeading
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + top))
        if top > 0 {
            path.addQuadCurve(to: CGPoint(x: r.minX + top, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        }
        path.addLine(to: CGPoint(x: r.maxX - top, y: r.minY))
        if top > 0 {
            path.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + top), control: CGPoint(x: r.maxX, y: r.minY))
        }
        path.addLine(to: CGPoint(x: r.maxX, y: rect.maxY))
        return path
    }
}

private struct ToolCardOutline: Shape {
    var place: GroupPlace

    func path(in rect: CGRect) -> Path { ToolCardShape(place: place).outline(in: rect) }
}

/// A row of a tool card: its status dot, name, target and summary on one line (mono), what the user said instead
/// under it, and, unfolded with a tap, its detail.
struct ToolRow: View {
    let entry: Entry
    let call: ToolCall
    let place: GroupPlace
    let waiting: Bool
    let state: ConversationViewState

    var body: some View {
        FoldingCard(n: entry.n, place: place, label: entryLabel(entry, waiting: waiting),
                    detailLabel: call.detail, interrupted: entry.interrupted, feedback: call.feedback,
                    state: state) {
            ToolHeader(dot: Self.dot(call.status, waiting: waiting), name: call.tool, target: call.target) {
                summary
            }
        } detail: {
            ToolDetail(call: call)
        }
    }

    static func dot(_ status: EntryStatus, waiting: Bool) -> ToolDot {
        if waiting { return ToolDot(color: Aurora.waiting, halo: true) }
        return switch status {
        case .running: ToolDot(color: Aurora.working, halo: true)
        case .ok: ToolDot(color: Aurora.done, halo: false)
        case .error: ToolDot(color: Aurora.error, halo: false)
        }
    }

    @ViewBuilder
    private var summary: some View {
        let text = call.summary.flatMap { $0.isEmpty ? nil : $0 }
        if waiting {
            Text("waiting").foregroundStyle(Aurora.waiting)
        } else if call.status == .running {
            Text(verbatim: text ?? "…").foregroundStyle(Aurora.text4)
        } else if let text {
            if call.status == .error {
                Text(verbatim: text).foregroundStyle(Aurora.textError)
            } else if let counts = ToolLook.counts(text) {
                Text(verbatim: "+\(counts.added)").foregroundStyle(Aurora.doneSoft)
                    + Text(verbatim: " ")
                    + Text(verbatim: "\u{2212}\(counts.removed)").foregroundStyle(Aurora.textError)
            } else {
                Text(verbatim: text).foregroundStyle(Aurora.text4)
            }
        }
    }
}

/// A subagent: a tool-like row ("Agent", what it was asked) that unfolds its report.
struct AgentRow: View {
    let entry: Entry
    let run: AgentRun
    let state: ConversationViewState

    var body: some View {
        FoldingCard(n: entry.n, place: .alone, label: entryLabel(entry),
                    detailLabel: run.report.map(MarkdownCache.plain),
                    interrupted: entry.interrupted, feedback: nil, state: state) {
            ToolHeader(dot: ToolRow.dot(run.status, waiting: false), name: "Agent", target: run.description) {
                if run.status == .running { Text(verbatim: "…").foregroundStyle(Aurora.text4) }
                if run.status == .error { Text("failed").foregroundStyle(Aurora.textError) }
            }
        } detail: {
            if let report = run.report {
                MarkdownView(blocks: MarkdownCache.blocks(report), look: .conversation, prefix: "entry-\(entry.n)",
                             state: state)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Aurora.radiusInset, style: .continuous).fill(Aurora.bg0))
            }
        }
    }
}

/// A status dot, 7 pt; a running or waiting one with its soft halo.
struct ToolDot: View {
    let color: Color
    let halo: Bool

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .background {
                if halo { Circle().fill(color.opacity(0.18)).frame(width: 13, height: 13) }
            }
            .accessibilityHidden(true)
    }
}

/// A tool row's one line.
struct ToolHeader<Summary: View>: View {
    let dot: ToolDot
    let name: String
    let target: String?
    @ViewBuilder var summary: Summary

    var body: some View {
        HStack(spacing: 9) {
            dot
            Text(verbatim: name)
                .foregroundStyle(Aurora.text3)
                .lineLimit(1)
                .layoutPriority(2)
            Text(verbatim: target ?? "")
                .foregroundStyle(Aurora.text2)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            summary
                .font(AuroraFont.mono(12))
                .lineLimit(1)
                .layoutPriority(3)
        }
        .font(AuroraFont.mono(12.5))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 38)
    }
}

/// A row of a card that a tap unfolds: the header (the entry's element, a button when there is a detail), what the
/// user said under it, the interrupted line, and the detail (`entry-<n>-detail`).
struct FoldingCard<Header: View, Detail: View>: View {
    let n: Int
    let place: GroupPlace
    let label: String
    /// What the detail says, read as its own element; nil when there is none to unfold.
    let detailLabel: String?
    let interrupted: Bool
    let feedback: String?
    let state: ConversationViewState
    @ViewBuilder var header: Header
    @ViewBuilder var detail: Detail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var unfolds: Bool { detailLabel.map { !$0.isEmpty } ?? false }

    var body: some View {
        let unfolded = unfolds && state.unfolded.contains(n)
        let shape = ToolCardShape(place: place)
        VStack(alignment: .leading, spacing: 0) {
            if unfolds {
                Button {
                    withAnimation(reduceMotion ? nil : Aurora.medium) { state.toggleUnfolded(n) }
                } label: {
                    top.contentShape(Rectangle())
                }
                .buttonStyle(RowButtonStyle())
                .accessibilityLabel(label)
                .accessibilityValue(unfolded ? "unfolded" : "folded")
                .accessibilityIdentifier("entry-\(n)")
            } else {
                top
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(label)
                    .accessibilityIdentifier("entry-\(n)")
            }
            if unfolded {
                detail
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    .transition(.opacity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(detailLabel ?? "")
                    .accessibilityIdentifier("entry-\(n)-detail")
            }
        }
        .background(shape.fill(Aurora.bg1))
        .clipShape(shape)
        .overlay(ToolCardOutline(place: place).stroke(Aurora.lineSoft, lineWidth: 1))
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let feedback, !feedback.isEmpty {
                Text("You said: \(feedback)")
                    .font(AuroraFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 28)
                    .padding(.trailing, 12)
                    .padding(.bottom, 10)
            }
            if interrupted {
                InterruptedLine()
                    .padding(.leading, 28)
                    .padding(.trailing, 12)
                    .padding(.bottom, 10)
            }
        }
    }
}

/// An unfolded tool row's detail: an edit's diff (a write's new content as added lines), or the detail as it came.
/// Its words select, and Copy Message copies the detail as it came.
struct ToolDetail: View {
    let call: ToolCall

    var body: some View {
        let detail = call.detail ?? ""
        Group {
            if ToolLook.isEdit(call) {
                DiffView(lines: ToolLook.diff(detail))
            } else if ToolLook.isWrite(call) {
                DiffView(lines: ToolLook.additions(detail))
            } else {
                PlainText(text: detail, font: { AuroraFont.monoFont(11.5, traits: $0) }, color: Aurora.text3,
                          lineSpacing: 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Aurora.radiusInset, style: .continuous).fill(Aurora.bg0))
            }
        }
        .environment(\.messageText, call.detail)
    }
}

/// A diff on `bg0`: removed lines on a rose wash, added ones on a green one, the rest quiet, each line at least 19 pt
/// tall; long lines scroll sideways. Its lines select as one text. VoiceOver reads them line by line, as the texts
/// they were drawn with before.
struct DiffView: View {
    let lines: [DiffLine]
    /// The box's width: a short line's wash still reaches across it.
    @State private var width: CGFloat = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Aurora.radiusInset, style: .continuous)
        ScrollView(.horizontal) {
            DiffText(lines: lines, font: { AuroraFont.monoFont(11.5, traits: $0) }, indent: 10, trailing: 10,
                     lineHeight: 19, minWidth: width)
                .accessibilityRepresentation {
                    WidestRows(minWidth: width) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(verbatim: Self.sign(line.kind) + line.text)
                                .font(AuroraFont.mono(11.5))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 19, alignment: .leading)
                        }
                    }
                }
                .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .modifier(SidewaysFade())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(shape.fill(Aurora.bg0))
        .clipShape(shape)
    }

    /// The lines as they show, one under another: what Copy Message copies of a diff on its own (the card's).
    static func shown(_ lines: [DiffLine]) -> String {
        lines.map { sign($0.kind) + $0.text }.joined(separator: "\n")
    }

    /// The lines as one text for `DiffText`, each a paragraph of its own drawn as a SwiftUI text in a row: its sign
    /// and ink, its wash (`atelierLineWash`) across the whole width, `indent` in. Each row as tall as its text, or
    /// `lineHeight` when that is more, the text centred in it as SwiftUI centres a text in a taller frame; on whole
    /// pixels at `scale` (pixel blocks), never wrapped. Kept by lines, font, indent, height and scale, styled again in
    /// a new theme.
    static func styled(_ lines: [DiffLine], font: UIFont, indent: CGFloat, lineHeight: CGFloat,
                       scale: CGFloat) -> NSAttributedString {
        let key = "diff\u{0}\(font.fontName)\u{0}\(font.pointSize)\u{0}\(indent)\u{0}\(lineHeight)\u{0}\(scale)"
            + lines.map { "\u{0}\(sign($0.kind))\($0.text)" }.joined()
        return StyledText.kept(key) {
            let scale = max(scale, 1)
            // A SwiftUI text's height (its line, up to the pixel) and the row's, whose wash fills it all; where the
            // text stands in it as SwiftUI centres it, half the room above, on the nearest pixel. TextKit puts a
            // taller line's room above its text: the text goes up by what belongs below (`atelierTextRaise`).
            let text = (font.lineHeight * scale - 0.001).rounded(.up) / scale
            let row = max(lineHeight, text)
            let above = ((row - text) / 2 * scale).rounded() / scale
            // Tab stops count from the line's start, as the text's own did, not from the container's edge.
            let tabs = NSParagraphStyle.default.tabStops.map {
                NSTextTab(textAlignment: $0.alignment, location: $0.location + indent, options: $0.options)
            }
            let result = NSMutableAttributedString()
            for (index, line) in lines.enumerated() {
                let style = NSMutableParagraphStyle()
                style.firstLineHeadIndent = indent
                style.headIndent = indent
                style.tabStops = tabs
                style.lineBreakMode = .byClipping
                style.minimumLineHeight = row
                style.maximumLineHeight = row
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: font, .foregroundColor: UIColor(ink(line.kind)), .paragraphStyle: style,
                    .atelierPixelBlock: true, .atelierTextRaise: row - font.lineHeight - above,
                ]
                if line.kind == .added || line.kind == .removed {
                    attributes[.atelierLineWash] = UIColor(wash(line.kind))
                }
                // One paragraph a line: a carriage return (a file with Windows line ends) would end it.
                let words = sign(line.kind) + line.text.replacingOccurrences(of: "\r", with: "")
                result.append(NSAttributedString(string: words + (index < lines.count - 1 ? "\n" : ""),
                                                 attributes: attributes))
            }
            return result
        }
    }

    static func sign(_ kind: DiffLine.Kind) -> String {
        switch kind {
        case .added: "+ "
        case .removed: "- "
        case .context: "  "
        case .hunk: ""
        }
    }

    static func ink(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: Aurora.doneSoft
        case .removed: Aurora.textError
        case .context: Aurora.text3
        case .hunk: Aurora.text4
        }
    }

    static func wash(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: Aurora.done.opacity(0.13)
        case .removed: Aurora.error.opacity(0.13)
        case .context, .hunk: .clear
        }
    }
}

/// A diff's lines as one selectable text (`DiffView.styled`), `indent` in and `trailing` past its widest line, never
/// narrower than `minWidth` (the box it scrolls in), so a short line's wash still reaches across. Select All takes the
/// lines as they show, signs included.
struct DiffText: View {
    let lines: [DiffLine]
    /// The font, for the text size of the traits given.
    let font: (UITraitCollection) -> UIFont
    let indent: CGFloat
    let trailing: CGFloat
    /// The least height of a line (its text centred in it).
    var lineHeight: CGFloat = 0
    let minWidth: CGFloat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if lines.isEmpty {
            Color.clear.frame(width: minWidth, height: 0)
        } else {
            let traits = StyledText.traits(dynamicTypeSize, scale: displayScale)
            let scale = max(displayScale, 1)
            // Where SwiftUI would put the text: on the nearest pixel.
            let text = DiffView.styled(lines, font: font(traits), indent: (indent * scale).rounded() / scale,
                                       lineHeight: lineHeight, scale: scale)
            let width = TextMeasure.measure(text, width: nil, scale: scale).lineWidth + trailing
            SelectableText(text, label: DiffView.shown(lines))
                .frame(width: max(minWidth, width), alignment: .leading)
        }
    }
}

// MARK: Questions, answers, todos, compaction

/// A small card on `bg1` with a hairline: questions and the task list.
private struct EntryCard: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: ToolCardShape.radius, style: .continuous)
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Aurora.bg1))
            .overlay(shape.strokeBorder(Aurora.lineSoft, lineWidth: 1))
    }
}

/// What Claude asked: each question with its header chip and its options, and whether it still waits. A question's
/// words select, and Copy Message copies the questions.
struct AskedCard: View {
    let questions: [AskedQuestion]
    let status: EntryStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.bubble")
                Text("Claude asked")
            }
            .font(AuroraFont.ui(12.5, .semibold, relativeTo: .footnote))
            .foregroundStyle(Aurora.text3)
            ForEach(Array(questions.enumerated()), id: \.offset) { _, question in
                VStack(alignment: .leading, spacing: 6) {
                    if let header = question.header, !header.isEmpty {
                        Text(verbatim: header.uppercased())
                            .font(AuroraFont.ui(10.5, .semibold, relativeTo: .caption2))
                            .tracking(0.6)
                            .foregroundStyle(Aurora.text3)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Aurora.bg3))
                    }
                    PlainText(text: question.question, font: { AuroraFont.uiFont(15, .medium, traits: $0) },
                              color: Aurora.text)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(question.options.enumerated()), id: \.offset) { _, option in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(verbatim: "•").foregroundStyle(Aurora.text4)
                            Text(verbatim: option.label).foregroundStyle(Aurora.text2)
                        }
                        .font(AuroraFont.ui(13.5, relativeTo: .subheadline))
                    }
                }
            }
            if status == .running {
                Text("Waiting for your answer")
                    .font(AuroraFont.ui(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(Aurora.waiting)
            } else if status == .error {
                Text("Not answered")
                    .font(AuroraFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text4)
            }
        }
        .modifier(EntryCard())
        .environment(\.messageText, Self.asked(questions))
    }

    /// The questions, one a line: what Copy Message copies of them.
    static func asked(_ questions: [AskedQuestion]) -> String {
        questions.map(\.question).joined(separator: "\n")
    }
}

/// The user's answer to Claude's questions: a small bubble on the right. Its words select, and Copy Message copies
/// the answer.
struct AnswerBubble: View {
    let text: String

    var body: some View {
        TrailingFraction {
            VStack(alignment: .leading, spacing: 3) {
                Text("Answered")
                    .font(AuroraFont.ui(11.5, .semibold, relativeTo: .caption))
                    .foregroundStyle(Aurora.text4)
                TypedText(text: text, font: { AuroraFont.uiFont(14, relativeTo: .subheadline, traits: $0) },
                          color: Aurora.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(bubbleShape.fill(Aurora.bg2))
            .overlay(bubbleShape.strokeBorder(Aurora.line, lineWidth: 1))
        }
        .environment(\.messageText, text)
    }
}

/// Claude's task list as a checklist.
struct TodosCard: View {
    let items: [TodoItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tasks")
                    .font(AuroraFont.ui(12.5, .semibold, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text3)
                Spacer(minLength: 8)
                Text(verbatim: "\(items.filter { $0.status == .completed }.count) of \(items.count) done")
                    .font(AuroraFont.mono(12))
                    .foregroundStyle(Aurora.text4)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: Self.symbol(item.status))
                        .foregroundStyle(Self.tint(item.status))
                    Text(verbatim: item.text)
                        .foregroundStyle(item.status == .completed ? Aurora.text3
                                         : item.status == .inProgress ? Aurora.text : Aurora.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(AuroraFont.ui(14.5, relativeTo: .subheadline))
            }
        }
        .modifier(EntryCard())
    }

    private static func symbol(_ status: TodoItem.Status) -> String {
        switch status {
        case .completed: "checkmark.circle.fill"
        case .inProgress: "circle.inset.filled"
        case .pending: "circle"
        }
    }

    private static func tint(_ status: TodoItem.Status) -> Color {
        switch status {
        case .completed: Aurora.done
        case .inProgress: Aurora.working
        case .pending: Aurora.text4
        }
    }
}

/// Where the context was compacted: a quiet divider.
struct CompactDivider: View {
    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Aurora.lineSoft).frame(minWidth: 12, maxHeight: 1)
            Text("Conversation compacted")
                .font(AuroraFont.ui(12.5, .medium, relativeTo: .footnote))
                .foregroundStyle(Aurora.text4)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Rectangle().fill(Aurora.lineSoft).frame(minWidth: 12, maxHeight: 1)
        }
        .padding(.vertical, 4)
    }
}

// MARK: Top and bottom

/// Above the oldest entry shown: a spinner while an older page comes, or where the conversation begins.
struct TopRow: View {
    let top: ConversationRow.Top

    var body: some View {
        Group {
            switch top {
            case .loading:
                BrandSpinner(size: 18, lineWidth: 2)
            case .more:
                // Older entries are asked for before the reader gets here: the spinner shows once they are.
                Color.clear
            case .start(let startedOver):
                Text(startedOver ? "New conversation" : "Beginning of the conversation")
                    .font(AuroraFont.ui(12.5, .medium, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text4)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityIdentifier("conversation-top")
        // Nothing to read until the older page is on its way.
        .accessibilityHidden(top == .more)
    }

    private var label: String {
        switch top {
        case .loading: "Loading earlier messages"
        case .more: "Earlier messages"
        case .start(let startedOver): startedOver ? "New conversation" : "Beginning of the conversation"
        }
    }
}

/// While Claude works: what it is doing (the session's detail, else "Working") and for how long since the last
/// prompt.
struct WorkingLine: View {
    /// Milliseconds since 1970.
    let since: Double?
    let detail: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = since.map { max(0, Int(context.date.timeIntervalSince1970 - $0 / 1000)) }
            HStack(spacing: 8) {
                Image(systemName: "sparkle")
                    .font(AuroraFont.ui(13, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.working)
                Text(verbatim: what)
                    .font(AuroraFont.ui(13.5, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.text3)
                    .lineLimit(1)
                if let elapsed {
                    Text(verbatim: Self.short(elapsed))
                        .font(AuroraFont.mono(12))
                        .foregroundStyle(Aurora.text4)
                        .fixedSize()
                }
            }
            .frame(minHeight: 22)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.label(detail: detail, elapsed: elapsed))
            .accessibilityIdentifier("working-line")
        }
    }

    private var what: String { Self.what(detail) }

    /// The session's detail, else "Working".
    static func what(_ detail: String?) -> String {
        detail.flatMap { $0.isEmpty ? nil : $0 } ?? "Working"
    }

    /// The words in the Terminal style, Claude Code's "Working…": with an ellipsis after them, unless the detail ends
    /// with one already ("Compacting…").
    static func terminalWhat(_ detail: String?) -> String {
        let what = what(detail)
        return what.hasSuffix("\u{2026}") ? what : what + "\u{2026}"
    }

    /// "Edit README.md, 1 minute 12 seconds"; without a time, the words alone.
    static func label(detail: String?, elapsed: Int?) -> String {
        elapsed.map { "\(what(detail)), \(spoken($0))" } ?? what(detail)
    }

    /// "12s", "1m 12s", "1h 3m".
    static func short(_ seconds: Int) -> String {
        let (hours, minutes, rest) = (seconds / 3600, seconds % 3600 / 60, seconds % 60)
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m \(rest)s" }
        return "\(rest)s"
    }

    /// "12 seconds", "1 minute 12 seconds", "1 hour 3 minutes".
    static func spoken(_ seconds: Int) -> String {
        func unit(_ count: Int, _ name: String) -> String { "\(count) \(name)\(count == 1 ? "" : "s")" }
        let (hours, minutes, rest) = (seconds / 3600, seconds % 3600 / 60, seconds % 60)
        if hours > 0 { return unit(hours, "hour") + (minutes > 0 ? " " + unit(minutes, "minute") : "") }
        if minutes > 0 { return unit(minutes, "minute") + (rest > 0 ? " " + unit(rest, "second") : "") }
        return unit(rest, "second")
    }
}
