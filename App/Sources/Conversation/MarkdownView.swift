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

/// A run of inline code in a reply: drawn on its own rounded box.
struct InlineCode: TextAttribute {}

/// Text whose inline code sits on rounded `box`es (an attributed string's background has no radius). A span can
/// come as several runs (its padding is set in another font): one box takes each line's run of them.
struct InlineCodeRenderer: TextRenderer {
    /// The boxes' colour: the look's `bg3`, read by the view that draws the text, so a new look draws new boxes.
    let box: Color

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var box: CGRect?
            for run in line {
                if run[InlineCode.self] != nil {
                    let bounds = run.typographicBounds.rect
                    box = box.map { $0.union(bounds) } ?? bounds
                } else if let span = box {
                    fill(span, in: &context)
                    box = nil
                }
            }
            if let box { fill(box, in: &context) }
            context.draw(line)
        }
    }

    private func fill(_ span: CGRect, in context: inout GraphicsContext) {
        let box = Path(roundedRect: span.insetBy(dx: 0, dy: -1), cornerRadius: Aurora.radiusCode, style: .continuous)
        context.fill(box, with: .color(self.box))
    }
}

/// Inline Markdown made into text: `hasCode` when it has inline code to draw on boxes.
struct InlineText {
    let text: Text
    let hasCode: Bool
    /// The colours it was styled in: the look's palette when it was made.
    let palette: ThemePalette
}

/// Parsed replies and styled inline text, kept by their text so a row scrolled back into view isn't parsed again;
/// styled text only while the theme it was styled in is worn.
@MainActor
enum MarkdownCache {
    /// The most replies whose blocks are kept.
    static let limit = 500
    /// The most paragraphs, items and cells whose inline text is kept: a reply has several.
    static let inlineLimit = 2000

    private final class Box<Value> {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    private static func cache<Value>(_ limit: Int) -> NSCache<NSString, Box<Value>> {
        let cache = NSCache<NSString, Box<Value>>()
        cache.countLimit = limit
        return cache
    }

    private static let parsed: NSCache<NSString, Box<[MarkdownBlock]>> = cache(limit)
    private static let parsedInline: NSCache<NSString, Box<AttributedString>> = cache(inlineLimit)
    private static let texts: NSCache<NSString, Box<InlineText>> = cache(inlineLimit)
    private static let plainTexts: NSCache<NSString, Box<String>> = cache(limit)

    private static let inlineOptions = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)

    /// A thin space each side of inline code: its box's padding.
    private static let codePadding = "\u{2009}"

    static func blocks(_ text: String) -> [MarkdownBlock] {
        let key = text as NSString
        if let hit = parsed.object(forKey: key) { return hit.value }
        let blocks = Markdown.blocks(text)
        parsed.setObject(Box(blocks), forKey: key)
        return blocks
    }

    /// Inline Markdown (emphasis, code spans, links) as parsed, unstyled.
    static func inlineParse(_ text: String) -> AttributedString {
        let key = text as NSString
        if let hit = parsedInline.object(forKey: key) { return hit.value }
        let string = (try? AttributedString(markdown: text, options: inlineOptions)) ?? AttributedString(text)
        parsedInline.setObject(Box(string), forKey: key)
        return string
    }

    /// Inline Markdown in the look's fonts and colours. In the Conversation look inline code is marked to sit on a
    /// rounded box (`InlineCodeRenderer`), with a little room each side. Its colours are the theme's worn now: text
    /// kept from another theme is styled again (read in a view's body, a new theme redraws it).
    static func text(_ text: String, look: MarkdownLook) -> InlineText {
        let key = "\(look)\u{0}\(text)" as NSString
        let palette = LiveLook.shared.look.palette
        if let hit = texts.object(forKey: key), hit.value.palette == palette { return hit.value }
        let parsed = inlineParse(text)
        var result = Text(verbatim: "")
        var hasCode = false
        var pending = AttributedString()
        func flush() {
            guard !pending.characters.isEmpty else { return }
            result = result + Text(pending)
            pending = AttributedString()
        }
        for run in parsed.runs {
            var piece = AttributedString(parsed[run.range])
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                flush()
                let code = String(piece.characters)
                let boxed = look == .conversation
                var segment = Text(verbatim: boxed ? codePadding + code + codePadding : code)
                    .font(look.inlineCode)
                    .foregroundStyle(look.inlineCodeColor)
                if boxed {
                    segment = segment.customAttribute(InlineCode())
                    hasCode = true
                }
                result = result + segment
                continue
            }
            if intent.contains(.stronglyEmphasized) {
                piece.font = look.strong
                piece.foregroundColor = Aurora.text
            } else if intent.contains(.emphasized) {
                piece.font = look.body.italic()
            }
            if intent.contains(.strikethrough) { piece.strikethroughStyle = .single }
            if run.link != nil { piece.foregroundColor = Aurora.link }
            pending.append(piece)
        }
        flush()
        let inline = InlineText(text: result, hasCode: hasCode, palette: palette)
        texts.setObject(Box(inline), forKey: key)
        return inline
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

    static func inlinePlain(_ text: String) -> String {
        String(inlineParse(text).characters).replacingOccurrences(of: "\n", with: " ")
    }
}

/// Inline text, with its code runs on boxes when it has any (the renderer stays off text without code).
struct InlineMarkdown: View {
    let inline: InlineText

    var body: some View {
        if inline.hasCode {
            inline.text.textRenderer(InlineCodeRenderer(box: Aurora.bg3))
        } else {
            inline.text
        }
    }
}

/// A reply's Markdown blocks: its prose (paragraphs, headings, lists, rules) drawn as selectable text, one text for
/// each run of it, between code blocks that scroll sideways (folded past 30 lines), quotes and tables that scroll
/// sideways. In the Terminal look, as Claude Code prints them: code indented two columns in `text3`, tables as padded
/// columns, quotes behind `│ `.
struct MarkdownView: View {
    let blocks: [MarkdownBlock]
    let look: MarkdownLook
    /// What its code blocks are named after, `<prefix>-code-<i>` (the entry's identifier).
    var prefix: String?
    /// Where the code blocks shown whole are kept; without it each block keeps that itself.
    var state: ConversationViewState?
    /// Inside a quote: the quieter text colour.
    var quoted = false
    /// One column of the Terminal look's monospace (0.6 em of 12.5 pt), growing with the text size.
    @ScaledMetric(relativeTo: .body) private var column: CGFloat = 7.5
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let codeIndexes = Self.codeIndexes(blocks)
        VStack(alignment: .leading, spacing: look.blockSpacing) {
            ForEach(Array(MarkdownRun.runs(blocks).enumerated()), id: \.offset) { _, run in
                runView(run, codeIndexes: codeIndexes)
            }
        }
    }

    /// The text size, the screen's scale, the theme's appearance and the layout's direction the prose is styled for.
    private var traits: UITraitCollection {
        StyledText.traits(dynamicTypeSize, scale: displayScale, direction: layoutDirection)
    }

    @ViewBuilder
    private func runView(_ run: MarkdownRun, codeIndexes: [Int: Int]) -> some View {
        switch run {
        case .prose(let blocks):
            prose(blocks)
        case .code(let index, _, let text):
            let id = prefix.flatMap { prefix in codeIndexes[index].map { "\(prefix)-code-\($0)" } }
            if look == .terminal {
                TerminalCodeBlock(text: text, id: id, state: state)
            } else {
                CodeBlockView(text: text, look: look, id: id, state: state)
            }
        case .quote(let index, let inner):
            let quote = MarkdownView(blocks: inner, look: look, prefix: prefix.map { "\($0)-quote-\(index)" },
                                     state: state, quoted: true)
            if look == .terminal {
                // `│ `: a box-drawing bar in the first of two columns, joined from line to line as a terminal draws it.
                quote
                    .padding(.leading, column * 2)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Aurora.text4)
                            .frame(width: 1)
                            .padding(.leading, (column / 2).rounded())
                    }
            } else {
                quote
                    .padding(.leading, 13)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Aurora.lineStrong)
                            .frame(width: 3)
                    }
            }
        case .table(let header, let alignments, let rows):
            if look == .terminal {
                TerminalTable(header: header, alignments: alignments, rows: rows)
            } else {
                MarkdownTable(header: header, alignments: alignments, rows: rows, look: look)
            }
        }
    }

    /// A run of prose as one selectable text, which VoiceOver reads as the SwiftUI texts it was drawn with before. A
    /// heading that opens it stands its own space below the block before, which TextKit doesn't draw above a text's
    /// first line.
    private func prose(_ blocks: [MarkdownBlock]) -> some View {
        let text = StyledText.prose(blocks, look: look, quoted: quoted, traits: traits)
        let opensWithHeading = if case .heading = blocks.first { true } else { false }
        return SelectableText(text, label: StyledText.label(of: text))
            .alignedOnFirstBaseline()
            .accessibilityRepresentation { ProseAccessibility(blocks: blocks, look: look) }
            .padding(.top, opensWithHeading ? look.headingTop : 0)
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

/// What VoiceOver reads of a run of prose: the SwiftUI texts it was drawn with before it could be selected, laid out
/// as they were and never drawn. Each paragraph, heading and list item is an element of its own (in a container that
/// keeps its children apart), its links reachable and opened through `openURL`, a task's box saying whether the task
/// is done.
private struct ProseAccessibility: View {
    let blocks: [MarkdownBlock]
    let look: MarkdownLook

    var body: some View {
        VStack(alignment: .leading, spacing: look.blockSpacing) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                switch block {
                case .paragraph(let text):
                    inline(text, font: look.body, lineSpacing: look.lineSpacing)
                case .heading(let level, let text):
                    // The space above the run's first heading stands outside it.
                    inline(text, font: look.heading(level), lineSpacing: look.headingLineSpacing)
                        .padding(.top, index == 0 ? 0 : look.headingTop)
                case .list(let ordered, let items):
                    VStack(alignment: .leading, spacing: StyledText.itemSpacing) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: StyledText.markerGap) {
                                marker(item, ordered: ordered)
                                    .frame(minWidth: StyledText.markerColumn(ordered: ordered), alignment: .trailing)
                                inline(item.text, font: look.body, lineSpacing: look.lineSpacing)
                            }
                            .padding(.leading, CGFloat(item.depth) * StyledText.depthIndent + StyledText.listIndent)
                        }
                    }
                case .rule:
                    Color.clear.frame(height: MarkedLayoutFragment.ruleHeight)
                case .code, .quote, .table:
                    // Never in a run of prose.
                    EmptyView()
                }
            }
        }
    }

    private func inline(_ text: String, font: Font, lineSpacing: CGFloat) -> some View {
        MarkdownCache.text(text, look: look).text
            .font(font)
            .lineSpacing(lineSpacing)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func marker(_ item: ListItem, ordered: Bool) -> some View {
        if let checked = item.checked {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .font(look.body)
                .accessibilityLabel(checked ? "Checked" : "Unchecked")
        } else {
            Text(verbatim: ordered ? item.marker : "•")
                .font(look.body)
                .monospacedDigit()
        }
    }
}

/// A code block in monospace on `bg2`: its lines never wrap, the block scrolls sideways inside the list. Past 30
/// lines it shows the first 30 and "Show all N lines". Its words select as text of their own; Select All takes the
/// lines shown.
struct CodeBlockView: View {
    let text: String
    let look: MarkdownLook
    /// `entry-<n>-code-<i>`: for the UI tests, and the key of the block shown whole in `state`.
    let id: String?
    let state: ConversationViewState?
    @State private var shownWhole = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection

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
        let traits = StyledText.traits(dynamicTypeSize, scale: displayScale, direction: layoutDirection)
        let font = look.codeBlockFont(traits)
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal) {
                SelectableText(StyledText.plain(shown, font: font, color: UIColor(Aurora.text2), lineSpacing: 3,
                                                alignment: StyledText.leading(traits)),
                               wraps: false, label: shown)
                    .fixedSize()
                    .overlay(alignment: .topTrailing) { lineEnd }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .modifier(SidewaysFade())
            .accessibilityElement(children: .contain)
            .modifier(Identified(id: id))
            if folds {
                Button {
                    if let id, let state { state.toggleCode(id) } else { shownWhole.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: whole ? "chevron.up" : "chevron.down")
                            .font(AuroraFont.ui(11, .semibold, relativeTo: .subheadline))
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

/// A code block as Claude Code prints it: its lines two columns in, in `text3`, never wrapped (the block scrolls
/// sideways). Past 30 lines it shows the first 30 and "… +N lines", which shows the rest. Its words select as text
/// of their own; Select All takes the lines shown, and Copy puts them as written, without the two columns.
struct TerminalCodeBlock: View {
    let text: String
    /// `entry-<n>-code-<i>`: for the UI tests, and the key of the block shown whole in `state`.
    let id: String?
    let state: ConversationViewState?
    @State private var shownWhole = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection

    private var whole: Bool {
        if let id, let state { return state.expandedCode.contains(id) }
        return shownWhole
    }

    var body: some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let folds = lines.count > CodeBlockView.foldedLines
        let shown = folds && !whole ? lines.prefix(CodeBlockView.foldedLines) : lines[...]
        let traits = StyledText.traits(dynamicTypeSize, scale: displayScale, direction: layoutDirection)
        let font = MarkdownLook.terminal.codeBlockFont(traits)
        // The two columns before each line are spaces that are drawn, never copied.
        let styled = StyledText.plain(shown.joined(separator: "\n"), font: font, color: UIColor(Aurora.text3),
                                      lineSpacing: 2, margin: 2, alignment: StyledText.leading(traits))
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal) {
                // VoiceOver reads the lines as the text it was drawn with before, the two columns with them.
                SelectableText(styled, wraps: false, label: shown.map { "  " + $0 }.joined(separator: "\n"))
                    .fixedSize()
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .modifier(SidewaysFade())
            .accessibilityElement(children: .contain)
            .modifier(Identified(id: id))
            if folds {
                Button {
                    if let id, let state { state.toggleCode(id) } else { shownWhole.toggle() }
                } label: {
                    Text(verbatim: whole ? "  Show fewer lines"
                         : "  \u{2026} +\(lines.count - CodeBlockView.foldedLines) lines")
                        .font(AuroraFont.mono(12.5))
                        .foregroundStyle(Aurora.link)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RowButtonStyle())
                .accessibilityLabel(whole ? "Show fewer lines" : "Show all \(lines.count) lines")
                .modifier(Identified(id: id.map { "\($0)-more" }))
            }
        }
    }
}

/// A Markdown table as Claude Code prints it: its columns padded to their widest cell, two spaces apart, the header in
/// bold over a rule; it scrolls sideways when wider than the reply. Its lines select as one text, which VoiceOver
/// reads line by line as the SwiftUI texts it was drawn with before.
struct TerminalTable: View {
    let header: [String]
    let alignments: [TableAlignment]
    let rows: [[String]]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let cells = ([header] + rows).map { $0.map(MarkdownCache.inlinePlain) }
        let widths = Self.widths(cells)
        let head = line(cells[0], widths: widths)
        let rule = widths.map { String(repeating: "\u{2500}", count: $0) }.joined(separator: "  ")
        let rowLines = cells.dropFirst().map { line($0, widths: widths) }
        let traits = StyledText.traits(dynamicTypeSize, scale: displayScale, direction: layoutDirection)
        let font = MarkdownLook.terminal.bodyFont(traits)
        let text = StyledText.lines([(head, MarkdownLook.terminal.strongFont(traits), UIColor(Aurora.text)),
                                     (rule, font, UIColor(Aurora.text4))]
                                    + rowLines.map { ($0, font, UIColor(Aurora.text2)) },
                                    alignment: StyledText.leading(traits))
        ScrollView(.horizontal) {
            SelectableText(text, wraps: false, label: ([head, rule] + rowLines).joined(separator: "\n"))
                .fixedSize()
                .accessibilityRepresentation {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: head)
                            .font(AuroraFont.mono(12.5, .bold))
                        Text(verbatim: rule)
                        ForEach(Array(rowLines.enumerated()), id: \.offset) { _, row in Text(verbatim: row) }
                    }
                    .font(AuroraFont.mono(12.5))
                    .fixedSize()
                }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .modifier(SidewaysFade())
    }

    /// Each column's width, in characters: its widest cell.
    static func widths(_ cells: [[String]]) -> [Int] {
        let count = cells.map(\.count).max() ?? 0
        return (0..<count).map { column in
            cells.map { $0.indices.contains(column) ? $0[column].count : 0 }.max() ?? 0
        }
    }

    /// One row, each cell padded to its column's width as the column is aligned.
    private func line(_ row: [String], widths: [Int]) -> String {
        widths.indices.map { column in
            let cell = row.indices.contains(column) ? row[column] : ""
            let room = max(0, widths[column] - cell.count)
            let alignment = alignments.indices.contains(column) ? alignments[column] : .leading
            switch alignment {
            case .leading: return cell + String(repeating: " ", count: room)
            case .trailing: return String(repeating: " ", count: room) + cell
            case .center:
                let before = room / 2
                return String(repeating: " ", count: before) + cell + String(repeating: " ", count: room - before)
            }
        }
        .joined(separator: "  ")
    }
}

/// A Markdown table: a header row on `bg2`, hairlines between rows, cells wrapped past 240 pt, scrolling sideways
/// when wider than the reply. Each cell's words select as a text of its own.
struct MarkdownTable: View {
    let header: [String]
    let alignments: [TableAlignment]
    let rows: [[String]]
    let look: MarkdownLook
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection

    static let cellWidth: CGFloat = 240

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Aurora.radiusInset, style: .continuous)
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
        .modifier(SidewaysFade())
    }

    /// A cell: its text as wide as its words, up to 240 pt, wrapped below that. A cell with links reads to VoiceOver as
    /// the SwiftUI text it was drawn with before, its links reachable. Its text is drawn until a hold begins on it (a
    /// table has many cells, and a text view in each made the table many times slower to show).
    private func cell(_ text: String, column: Int, header: Bool) -> some View {
        let traits = StyledText.traits(dynamicTypeSize, scale: displayScale, direction: layoutDirection)
        let styled = StyledText.inline(text, look: look, font: header ? look.strongFont(traits) : look.bodyFont(traits),
                                       color: UIColor(header ? Aurora.text : Aurora.text2), traits: traits,
                                       alignment: paragraphAlignment(column, traits: traits))
        let selectable = SelectableText(styled, hugs: true, drawnUntilHeld: true, label: StyledText.label(of: styled))
        return Group {
            if StyledText.hasLinks(styled) {
                selectable.accessibilityRepresentation {
                    InlineMarkdown(inline: MarkdownCache.text(text, look: look))
                        .font(header ? look.strong : look.body)
                        .multilineTextAlignment(textAlignment(column))
                }
            } else {
                selectable
            }
        }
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

    /// The cell's lines aligned as the column is, its leading and trailing edges those of the layout in `traits`.
    private func paragraphAlignment(_ column: Int, traits: UITraitCollection) -> NSTextAlignment {
        switch alignment(column) {
        case .leading: StyledText.leading(traits)
        case .center: .center
        case .trailing: StyledText.trailing(traits)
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

/// A horizontal scroll view's trailing edge fades while more of its content lies that way: a line cut at the edge
/// reads as one that goes on, not as clipped.
struct SidewaysFade: ViewModifier {
    @State private var more = false

    static let width: CGFloat = 28

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.width - geometry.contentOffset.x - geometry.containerSize.width > 1
            } action: { _, now in
                more = now
            }
            .mask {
                // Only the mask's opacity counts.
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [Aurora.bg0, Aurora.bg0.opacity(more ? 0 : 1)], startPoint: .leading,
                                   endPoint: .trailing)
                        .frame(width: Self.width)
                }
            }
    }
}

/// Rows one under another, each as wide as the widest of them and at least `minWidth`: a short line's background
/// reaches as far as the longest line's.
struct WidestRows: SwiftUI.Layout {
    var minWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(minWidth, subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0)
        let height = subviews.reduce(0) { $0 + $1.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for subview in subviews {
            let height = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            subview.place(at: CGPoint(x: bounds.minX, y: y),
                          proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }
}

/// An accessibility identifier, only when there is one.
struct Identified: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}
