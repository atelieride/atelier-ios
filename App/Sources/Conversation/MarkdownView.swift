import AtelierCore
import SwiftUI

/// How Markdown is drawn: the Conversation style's sans text, or the Terminal style's monospace.
enum MarkdownLook: Hashable {
    case conversation, terminal

    var body: Font {
        switch self {
        case .conversation: AuroraFont.ui(15.5)
        case .terminal: AuroraFont.mono(12.5)
        }
    }

    var strong: Font {
        switch self {
        case .conversation: AuroraFont.ui(15.5, .semibold)
        case .terminal: AuroraFont.mono(12.5, .bold)
        }
    }

    var inlineCode: Font {
        switch self {
        case .conversation: AuroraFont.mono(13.5)
        case .terminal: AuroraFont.mono(12.5, .bold)
        }
    }

    var inlineCodeColor: Color {
        switch self {
        case .conversation: Aurora.violetLight
        case .terminal: Aurora.text
        }
    }

    var codeBlock: Font {
        switch self {
        case .conversation: AuroraFont.mono(13)
        case .terminal: AuroraFont.mono(12.5)
        }
    }

    func heading(_ level: Int) -> Font {
        switch self {
        case .conversation: AuroraFont.ui(level == 1 ? 19 : level == 2 ? 17.5 : 16, .semibold, relativeTo: .headline)
        case .terminal: AuroraFont.mono(12.5, .bold)
        }
    }

    /// Between the lines of a paragraph: 23 pt lines for 15.5 pt text, 18.5 pt for 12.5 pt monospace.
    var lineSpacing: CGFloat { self == .conversation ? 4 : 2 }

    var blockSpacing: CGFloat { self == .conversation ? 8 : 6 }
}

/// Parsed replies and styled inline text, kept by their text so a row scrolled back into view isn't parsed again.
@MainActor
enum MarkdownCache {
    /// The most texts each cache keeps.
    static let limit = 500

    private final class Box<Value> {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    private static func cache<Value>() -> NSCache<NSString, Box<Value>> {
        let cache = NSCache<NSString, Box<Value>>()
        cache.countLimit = limit
        return cache
    }

    private static let parsed: NSCache<NSString, Box<[MarkdownBlock]>> = cache()
    private static let styled: NSCache<NSString, Box<AttributedString>> = cache()
    private static let plainTexts: NSCache<NSString, Box<String>> = cache()

    private static let inlineOptions = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)

    static func blocks(_ text: String) -> [MarkdownBlock] {
        let key = text as NSString
        if let hit = parsed.object(forKey: key) { return hit.value }
        let blocks = Markdown.blocks(text)
        parsed.setObject(Box(blocks), forKey: key)
        return blocks
    }

    /// Inline Markdown (emphasis, code spans, links) in the look's fonts and colours.
    static func inline(_ text: String, look: MarkdownLook) -> AttributedString {
        let key = "\(look)\u{0}\(text)" as NSString
        if let hit = styled.object(forKey: key) { return hit.value }
        var string = (try? AttributedString(markdown: text, options: inlineOptions)) ?? AttributedString(text)
        for run in string.runs {
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                string[run.range].font = look.inlineCode
                string[run.range].foregroundColor = look.inlineCodeColor
                if look == .conversation { string[run.range].backgroundColor = Aurora.bg3 }
            } else if intent.contains(.stronglyEmphasized) {
                string[run.range].font = look.strong
                string[run.range].foregroundColor = Aurora.text
            } else if intent.contains(.emphasized) {
                string[run.range].font = look.body.italic()
            }
            if intent.contains(.strikethrough) { string[run.range].strikethroughStyle = .single }
            if run.link != nil { string[run.range].foregroundColor = Aurora.link }
        }
        styled.setObject(Box(string), forKey: key)
        return string
    }

    /// A reply as plain words, for VoiceOver and the UI tests: the Markdown marks dropped, one line.
    static func plain(_ text: String) -> String {
        let key = text as NSString
        if let hit = plainTexts.object(forKey: key) { return hit.value }
        let words = blocks(text).map(plain).filter { !$0.isEmpty }.joined(separator: " ")
        plainTexts.setObject(Box(words), forKey: key)
        return words
    }

    private static func plain(_ block: MarkdownBlock) -> String {
        switch block {
        case .paragraph(let text), .heading(_, let text): inlinePlain(text)
        case .list(_, let items): items.map { inlinePlain($0.text) }.joined(separator: " ")
        case .code(_, let text): text.replacingOccurrences(of: "\n", with: " ")
        case .quote(let inner): inner.map(plain).filter { !$0.isEmpty }.joined(separator: " ")
        case .table(let header, _, let rows): ([header] + rows).map { $0.map(inlinePlain).joined(separator: ", ") }
                .joined(separator: ". ")
        case .rule: ""
        }
    }

    private static func inlinePlain(_ text: String) -> String {
        let string = (try? AttributedString(markdown: text, options: inlineOptions)) ?? AttributedString(text)
        return String(string.characters).replacingOccurrences(of: "\n", with: " ")
    }
}

/// A reply's Markdown blocks: paragraphs, headings, lists, code blocks that scroll sideways (folded past 30 lines),
/// quotes, tables that scroll sideways, rules.
struct MarkdownView: View {
    let blocks: [MarkdownBlock]
    let look: MarkdownLook
    /// What its code blocks are named after, `<prefix>-code-<i>` (the entry's identifier).
    var prefix: String?
    /// Where the code blocks shown whole are kept; without it each block keeps that itself.
    var state: ConversationViewState?
    /// Inside a quote: the quieter text colour.
    var quoted = false

    var body: some View {
        let codeIndexes = Self.codeIndexes(blocks)
        VStack(alignment: .leading, spacing: look.blockSpacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                blockView(block, code: codeIndexes[index])
            }
        }
    }

    private var tone: Color { quoted ? Aurora.text3 : Aurora.text2 }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock, code: Int?) -> some View {
        switch block {
        case .paragraph(let text):
            inlineText(text)
        case .heading(let level, let text):
            Text(MarkdownCache.inline(text, look: look))
                .font(look.heading(level))
                .foregroundStyle(Aurora.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, look == .conversation ? 4 : 0)
        case .list(let ordered, let items):
            list(ordered: ordered, items: items)
        case .code(_, let text):
            CodeBlockView(text: text, look: look, id: prefix.flatMap { prefix in code.map { "\(prefix)-code-\($0)" } },
                          state: state)
        case .quote(let inner):
            MarkdownView(blocks: inner, look: look, quoted: true)
                .padding(.leading, 13)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Aurora.lineStrong)
                        .frame(width: 3)
                }
        case .table(let header, let alignments, let rows):
            MarkdownTable(header: header, alignments: alignments, rows: rows, look: look)
        case .rule:
            Rectangle()
                .fill(Aurora.lineSoft)
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }

    private func inlineText(_ text: String) -> some View {
        Text(MarkdownCache.inline(text, look: look))
            .font(look.body)
            .foregroundStyle(tone)
            .lineSpacing(look.lineSpacing)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func list(ordered: Bool, items: [ListItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    marker(item, ordered: ordered)
                        .frame(minWidth: ordered ? 18 : 10, alignment: .trailing)
                    inlineText(item.text)
                }
                .padding(.leading, CGFloat(item.depth) * 18 + 2)
            }
        }
    }

    @ViewBuilder
    private func marker(_ item: ListItem, ordered: Bool) -> some View {
        if let checked = item.checked {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .font(look.body)
                .foregroundStyle(checked ? Aurora.violetSoft : Aurora.text4)
        } else {
            Text(verbatim: ordered ? item.marker : "•")
                .font(look.body)
                .monospacedDigit()
                .foregroundStyle(Aurora.text3)
        }
    }

    /// The place of each code block among the code blocks, by its index among the blocks.
    private static func codeIndexes(_ blocks: [MarkdownBlock]) -> [Int: Int] {
        var indexes: [Int: Int] = [:]
        for (index, block) in blocks.enumerated() {
            if case .code = block { indexes[index] = indexes.count }
        }
        return indexes
    }
}

/// A code block in monospace on `bg2`: its lines never wrap, the block scrolls sideways inside the list. Past 30
/// lines it shows the first 30 and "Show all N lines".
struct CodeBlockView: View {
    let text: String
    let look: MarkdownLook
    /// `entry-<n>-code-<i>`: for the UI tests, and the key of the block shown whole in `state`.
    let id: String?
    let state: ConversationViewState?
    @State private var shownWhole = false

    static let foldedLines = 30

    private var whole: Bool {
        if let id, let state { return state.expandedCode.contains(id) }
        return shownWhole
    }

    var body: some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let folds = lines.count > Self.foldedLines
        let shown = folds && !whole ? lines.prefix(Self.foldedLines).joined(separator: "\n") : text
        let shape = RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal) {
                Text(verbatim: shown)
                    .font(look.codeBlock)
                    .foregroundStyle(Aurora.text2)
                    .lineSpacing(3)
                    .fixedSize()
                    .overlay(alignment: .topTrailing) { lineEnd }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .accessibilityElement(children: .contain)
            .modifier(Identified(id: id))
            if folds {
                Button {
                    if let id, let state { state.toggleCode(id) } else { shownWhole.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: whole ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                        Text(whole ? "Show fewer lines" : "Show all \(lines.count) lines")
                    }
                    .font(AuroraFont.ui(13.5, .medium, relativeTo: .subheadline))
                    .foregroundStyle(Aurora.link)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .overlay(alignment: .top) { Rectangle().fill(Aurora.lineSoft).frame(height: 1) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowButtonStyle())
                .modifier(Identified(id: id.map { "\($0)-more" }))
            }
        }
        .background(shape.fill(Aurora.bg2))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Aurora.lineSoft, lineWidth: 1))
    }

    /// Debug only: a point at the end of the widest line, which a UI test sees come on screen as the block scrolls
    /// sideways.
    @ViewBuilder
    private var lineEnd: some View {
        #if DEBUG
        if let id {
            Rectangle()
                .fill(Aurora.bg2.opacity(0.02))
                .frame(width: 2, height: 2)
                .accessibilityElement()
                .accessibilityLabel("End of the line")
                .accessibilityIdentifier("\(id)-end")
        }
        #endif
    }
}

/// A Markdown table: a header row on `bg2`, hairlines between rows, cells wrapped past 240 pt, scrolling sideways
/// when wider than the reply.
struct MarkdownTable: View {
    let header: [String]
    let alignments: [TableAlignment]
    let rows: [[String]]
    let look: MarkdownLook

    static let cellWidth: CGFloat = 240

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Aurora.radiusSmall + 2, style: .continuous)
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(header.indices, id: \.self) { column in
                        cell(header[column], column: column, header: true)
                            .gridColumnAlignment(gridAlignment(column))
                    }
                }
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { column in
                            cell(rows[row][column], column: column, header: false)
                        }
                    }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Aurora.lineSoft, lineWidth: 1))
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func cell(_ text: String, column: Int, header: Bool) -> some View {
        Text(MarkdownCache.inline(text, look: look))
            .font(header ? look.strong : look.body)
            .foregroundStyle(header ? Aurora.text : Aurora.text2)
            .multilineTextAlignment(textAlignment(column))
            .modifier(CappedWidth(width: Self.cellWidth))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: frameAlignment(column))
            .background(header ? Aurora.bg2 : .clear)
            .overlay(alignment: .top) {
                if !header { Rectangle().fill(Aurora.lineSoft).frame(height: 1) }
            }
    }

    private func alignment(_ column: Int) -> TableAlignment {
        alignments.indices.contains(column) ? alignments[column] : .leading
    }

    private func gridAlignment(_ column: Int) -> HorizontalAlignment {
        switch alignment(column) {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private func frameAlignment(_ column: Int) -> Alignment {
        switch alignment(column) {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private func textAlignment(_ column: Int) -> TextAlignment {
        switch alignment(column) {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

/// As wide as its content wants, up to `width`; wrapped below it.
struct CappedWidth: ViewModifier {
    let width: CGFloat

    func body(content: Content) -> some View {
        CappedWidthLayout(width: width) { content }
    }
}

private struct CappedWidthLayout: SwiftUI.Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(.unspecified)
        return child.sizeThatFits(ProposedViewSize(width: min(ideal.width, width), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// An accessibility identifier, only when there is one.
struct Identified: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}
