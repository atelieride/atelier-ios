import AtelierCore
import Testing

/// A reply's blocks gathered into runs: the prose drawn as one text, and the blocks that keep views of their own.
@Suite("Markdown runs")
struct MarkdownRunsTests {
    private let item = ListItem(marker: "•", depth: 0, text: "three", checked: nil)

    @Test("paragraphs, headings and lists gather into one run until a code block")
    func proseGathersUntilCode() {
        let blocks: [MarkdownBlock] = [
            .paragraph("One"),
            .heading(level: 2, text: "Two"),
            .list(ordered: false, items: [item]),
            .code(language: "swift", text: "let x = 1"),
            .paragraph("Four"),
        ]
        #expect(MarkdownRun.runs(blocks) == [
            .prose(Array(blocks[0..<3])),
            .code(index: 3, language: "swift", text: "let x = 1"),
            .prose([.paragraph("Four")]),
        ])
    }

    @Test("a table or a quote ends a run, and blocks of their own in a row leave no empty run between them")
    func tableAndQuoteEndARun() {
        let blocks: [MarkdownBlock] = [
            .paragraph("a"),
            .table(header: ["h"], alignments: [.leading], rows: [["c"]]),
            .paragraph("b"),
            .quote([.paragraph("q")]),
            .code(language: nil, text: "x"),
            .paragraph("c"),
        ]
        #expect(MarkdownRun.runs(blocks) == [
            .prose([.paragraph("a")]),
            .table(header: ["h"], alignments: [.leading], rows: [["c"]]),
            .prose([.paragraph("b")]),
            .quote(index: 3, [.paragraph("q")]),
            .code(index: 4, language: nil, text: "x"),
            .prose([.paragraph("c")]),
        ])
        #expect(MarkdownRun.runs([]) == [])
    }

    @Test("a rule stays in the prose around it")
    func ruleStaysInProse() {
        let blocks: [MarkdownBlock] = [.paragraph("a"), .rule, .paragraph("b")]
        #expect(MarkdownRun.runs(blocks) == [.prose(blocks)])
    }
}
