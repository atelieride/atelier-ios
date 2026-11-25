@testable import AtelierCore
import Foundation
import Testing
@testable import Atelier

/// Which rows the conversation shows, how tool runs group, and how a tool call reads in each style.
@Suite("Conversation rows")
struct ConversationRowsTests {
    private func tool(_ name: String, _ summary: String? = nil, detail: String? = nil,
                      status: EntryStatus = .ok) -> ToolCall {
        ToolCall(tool: name, status: status, summary: summary, detail: detail)
    }

    private func pending() -> PendingPrompt {
        PendingPrompt(text: "next", isCommand: false, after: nil)
    }

    @Test("rows come top, entries, pending prompts, working")
    func rowsInOrder() {
        let entries = [Entry(n: 1, .prompt("go")), Entry(n: 2, .tool(tool("Read"))), Entry(n: 3, .tool(tool("Grep"))),
                       Entry(n: 4, .reply("done"))]
        let wait = pending()
        let rows = ConversationRows.make(entries: entries, pending: [wait], reachedStart: false, loadingOlder: false,
                                         startedOver: false, working: true)
        #expect(rows.map(\.id) == ["top", "entry-1", "entry-2", "entry-3", "entry-4", "pending-\(wait.id)", "working"])
        #expect(rows.first?.kind == .top(.more))
        #expect(rows.last?.kind == .working)

        func top(reached: Bool, loading: Bool, over: Bool) -> ConversationRow.Kind {
            ConversationRows.make(entries: entries, pending: [], reachedStart: reached, loadingOlder: loading,
                                  startedOver: over, working: false)[0].kind
        }
        #expect(top(reached: false, loading: true, over: false) == .top(.loading))
        #expect(top(reached: true, loading: false, over: true) == .top(.start(startedOver: true)))
        #expect(top(reached: true, loading: false, over: false) == .top(.start(startedOver: false)))
    }

    @Test("a run of consecutive tool entries groups")
    func toolRunsGroup() {
        let entries = [Entry(n: 1, .prompt("go")), Entry(n: 2, .tool(tool("Read"))), Entry(n: 3, .tool(tool("Read"))),
                       Entry(n: 4, .reply("ok")), Entry(n: 5, .tool(tool("Bash")))]
        #expect(ConversationRows.places(entries) == [2: .first, 3: .last, 5: .alone])
        let three = [Entry(n: 1, .tool(tool("A"))), Entry(n: 2, .tool(tool("B"))), Entry(n: 3, .tool(tool("C")))]
        #expect(ConversationRows.places(three) == [1: .first, 2: .middle, 3: .last])
    }

    @Test("a diff's lines and an edit's counts")
    func diffAndCounts() {
        #expect(ToolLook.diff("@@ -1 +1 @@\n-a\n+b\n c") == [
            DiffLine(kind: .hunk, text: "@@ -1 +1 @@"), DiffLine(kind: .removed, text: "a"),
            DiffLine(kind: .added, text: "b"), DiffLine(kind: .context, text: "c"),
        ])
        let plus = ToolLook.counts("+3 \u{2212}1")
        #expect(plus?.added == 3 && plus?.removed == 1)
        let hyphen = ToolLook.counts("+2 -0")
        #expect(hyphen?.added == 2 && hyphen?.removed == 0)
        #expect(ToolLook.counts("12 lines") == nil)
    }

    @Test("a unified diff's file headers and no-newline note are not lines")
    func diffNoise() {
        let text = "--- a/x\n+++ b/x\n@@ -1 +1 @@\n-old\n\\ No newline at end of file\n+new"
        #expect(ToolLook.diff(text) == [
            DiffLine(kind: .hunk, text: "@@ -1 +1 @@"), DiffLine(kind: .removed, text: "old"),
            DiffLine(kind: .added, text: "new"),
        ])
        #expect(ToolLook.diff("-- a comment\n+b") == [
            DiffLine(kind: .removed, text: "- a comment"), DiffLine(kind: .added, text: "b"),
        ])
    }

    @Test("tool names per style")
    func names() {
        #expect(ToolLook.name(tool("Edit"), terminalStyle: true) == "Update")
        #expect(ToolLook.name(tool("Edit"), terminalStyle: false) == "Edit")
        #expect(ToolLook.name(tool("Bash"), terminalStyle: true) == "Bash")
        #expect(ToolLook.name(tool("Bash"), terminalStyle: false) == "Bash")
        #expect(ToolLook.isEdit(tool("Edit")) && !ToolLook.isEdit(tool("Bash")))
    }

    @Test("a tool's result in the Terminal style")
    func terminalResults() {
        let minus = "\u{2212}"
        #expect(ToolLook.terminalResult(tool("Read", "12 lines")) == "Read 12 lines")
        #expect(ToolLook.terminalResult(tool("Write", "3 lines")) == "Wrote 3 lines")
        #expect(ToolLook.terminalResult(tool("Edit", "+3 \(minus)1")) == "Updated with 3 additions and 1 removal")
        #expect(ToolLook.terminalResult(tool("Grep", "4 files")) == "Found 4 files")
        #expect(ToolLook.terminalResult(tool("Glob", "1 file")) == "Found 1 file")
        #expect(ToolLook.terminalResult(tool("Bash", "1 line", detail: "hello.txt")) == "hello.txt")
        #expect(ToolLook.terminalResult(tool("Bash", "5 lines", detail: "a\nb\nc\nd\ne")) == "a \u{2026} +4 lines")
        #expect(ToolLook.terminalResult(tool("Bash", "3 lines", detail: "\n\nfirst\nsecond")) == "first \u{2026} +1 line")
        #expect(ToolLook.terminalResult(tool("Bash", "4 lines", detail: "\nfirst\nsecond\nthird")) == "first \u{2026} +2 lines")
        #expect(ToolLook.terminalResult(tool("Bash", "No output")) == "No output")
        #expect(ToolLook.terminalResult(tool("Bash", "Rejected", status: .error)) == "Rejected")
        #expect(ToolLook.terminalResult(tool("ExitPlanMode", "Approved")) == "Approved")
        #expect(ToolLook.terminalResult(tool("mcp__github__get_issue", "Done")) == "Done")
        #expect(ToolLook.terminalResult(tool("Bash", status: .running)) == nil)
    }
}
