import AtelierCore
import Testing

@Suite("Markdown blocks")
struct MarkdownTests {
    private func item(_ marker: String, _ depth: Int, _ text: String, _ checked: Bool? = nil) -> ListItem {
        ListItem(marker: marker, depth: depth, text: text, checked: checked)
    }

    @Test func paragraphsKeepTheirLines() {
        #expect(Markdown.blocks("a\nb\n\nc") == [.paragraph("a\nb"), .paragraph("c")])
    }

    @Test func headings() {
        #expect(Markdown.blocks("## Plan ##") == [.heading(level: 2, text: "Plan")])
        #expect(Markdown.blocks("#nospace") == [.paragraph("#nospace")])
    }

    @Test func aHeadingKeepsItsOwnHash() {
        #expect(Markdown.blocks("## Using C#") == [.heading(level: 2, text: "Using C#")])
        #expect(Markdown.blocks("# F#") == [.heading(level: 1, text: "F#")])
        #expect(Markdown.blocks("## Plan ##") == [.heading(level: 2, text: "Plan")])
    }

    @Test func aBlankLineKeepsAListOpen() {
        #expect(
            Markdown.blocks("1. a\n\n2. b") == [.list(ordered: true, items: [item("1.", 0, "a"), item("2.", 0, "b")])])
        #expect(
            Markdown.blocks("- a\n\nb") == [.list(ordered: false, items: [item("•", 0, "a")]), .paragraph("b")])
    }

    @Test func switchingListTypeStartsANewList() {
        #expect(
            Markdown.blocks("- a\n1. b") == [
                .list(ordered: false, items: [item("•", 0, "a")]),
                .list(ordered: true, items: [item("1.", 0, "b")]),
            ])
        #expect(
            Markdown.blocks("- a\n  1. b") == [.list(ordered: false, items: [item("•", 0, "a"), item("1.", 1, "b")])])
    }

    @Test func aTabIsFourSpacesOfIndent() {
        #expect(
            Markdown.blocks("- a\n\t- b") == [.list(ordered: false, items: [item("•", 0, "a"), item("•", 2, "b")])])
    }

    @Test func anUnclosedFenceDropsTheTrailingNewline() {
        #expect(Markdown.blocks("```\nx\n") == [.code(language: nil, text: "x")])
    }

    @Test func listAfterAParagraph() {
        #expect(
            Markdown.blocks("The fix:\n1. share one refresh;\n2. accept the old token.") == [
                .paragraph("The fix:"),
                .list(ordered: true, items: [item("1.", 0, "share one refresh;"), item("2.", 0, "accept the old token.")]),
            ])
        #expect(Markdown.blocks("3. third") == [.list(ordered: true, items: [item("3.", 0, "third")])])
    }

    @Test func nestedAndTaskItems() {
        #expect(
            Markdown.blocks("- a\n  - b\n- [x] c\n- [ ] d") == [
                .list(
                    ordered: false,
                    items: [item("•", 0, "a"), item("•", 1, "b"), item("•", 0, "c", true), item("•", 0, "d", false)])
            ])
    }

    @Test func fences() {
        #expect(Markdown.blocks("```swift\nlet a = 1\n```") == [.code(language: "swift", text: "let a = 1")])
        #expect(Markdown.blocks("~~~\nx\n~~~") == [.code(language: nil, text: "x")])
        // A closing run shorter than the opening one does not close it.
        #expect(Markdown.blocks("````\na\n```\nb\n````") == [.code(language: nil, text: "a\n```\nb")])
        #expect(
            Markdown.blocks("- a\n  ```\n  x\n  ```") == [
                .list(ordered: false, items: [item("•", 0, "a")]),
                .code(language: nil, text: "x"),
            ])
    }

    @Test func unclosedFenceRunsToTheEnd() {
        #expect(Markdown.blocks("```\nline 1\nline 2") == [.code(language: nil, text: "line 1\nline 2")])
    }

    @Test func quotesNest() {
        #expect(
            Markdown.blocks("> a\n> - b") == [
                .quote([.paragraph("a"), .list(ordered: false, items: [item("•", 0, "b")])])
            ])
    }

    @Test func tables() {
        #expect(
            Markdown.blocks("| A | B |\n|:--|--:|\n| 1 | 2 |") == [
                .table(header: ["A", "B"], alignments: [.leading, .trailing], rows: [["1", "2"]])
            ])
    }

    @Test func tableRowsFitTheHeader() {
        #expect(
            Markdown.blocks("| A | B |\n|---|---|\n| 1 | 2 | 3 |\n| 1 |") == [
                .table(header: ["A", "B"], alignments: [.leading, .leading], rows: [["1", "2"], ["1", ""]])
            ])
    }

    @Test func rules() {
        #expect(Markdown.blocks("---") == [.rule])
        #expect(Markdown.blocks("***") == [.rule])
        #expect(Markdown.blocks("_ _ _") == [.rule])
        #expect(Markdown.blocks("a\n---") == [.paragraph("a"), .rule])
    }

    @Test func aPlanAsClaudeWritesIt() {
        #expect(
            Markdown.blocks("# Plan\n1. Append bye\n2. Verify") == [
                .heading(level: 1, text: "Plan"),
                .list(ordered: true, items: [item("1.", 0, "Append bye"), item("2.", 0, "Verify")]),
            ])
    }
}
