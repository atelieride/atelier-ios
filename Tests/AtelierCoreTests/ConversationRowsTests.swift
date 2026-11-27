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

    @Test("the card is the last row, after the working line, and only while one shows")
    func cardIsTheLastRow() {
        let entries = [Entry(n: 1, .prompt("go")), Entry(n: 2, .reply("asking"))]
        let wait = pending()
        let rows = ConversationRows.make(entries: entries, pending: [wait], reachedStart: true, loadingOlder: false,
                                         startedOver: false, working: true, card: true)
        #expect(rows.map(\.id) == ["top", "entry-1", "entry-2", "pending-\(wait.id)", "working", "card"])
        let without = ConversationRows.make(entries: entries, pending: [], reachedStart: true, loadingOlder: false,
                                            startedOver: false, working: false)
        #expect(!without.contains { $0.kind == .card })
    }

    /// The entries' rows, in the order the list shows them.
    private func entryRows(_ entries: [Entry]) -> [String] {
        ConversationRows.make(entries: entries, pending: [], reachedStart: true, loadingOlder: false,
                              startedOver: false, working: false)
            .map(\.id).filter { $0.hasPrefix("entry-") }
    }

    @Test("a /compact shows above the divider of the compaction it asked for, every entry keeping its number")
    func compactCommandAboveItsDivider() {
        // Claude Code writes the compaction's boundary first, then the command that asked for it.
        let entries = [Entry(n: 1, .prompt("go")), Entry(n: 2, .reply("done")), Entry(n: 3, .compact),
                       Entry(n: 4, .prompt("/compact")), Entry(n: 5, .reply("Compacted."))]
        #expect(entryRows(entries) == ["entry-1", "entry-2", "entry-4", "entry-3", "entry-5"])
        let rows = ConversationRows.make(entries: entries, pending: [], reachedStart: true, loadingOlder: false,
                                         startedOver: false, working: false)
        let content = RowContent.make(rows: rows, entries: entries, pending: [], waitingFor: nil, detail: nil,
                                      since: nil)
        // Each row still draws its own entry: the numbers key replies, cards and paging.
        #expect(content["entry-4"] == .entry(entries[3], place: .alone, waiting: false))
        #expect(content["entry-3"] == .entry(entries[2], place: .alone, waiting: false))
        // With instructions, and as the newest entries.
        let focused = [Entry(n: 7, .compact), Entry(n: 8, .prompt("/compact keep the test plan"))]
        #expect(entryRows(focused) == ["entry-8", "entry-7"])
    }

    @Test("nothing else moves around a compaction")
    func onlyACompactCommandRightAfterItsDividerMoves() {
        // A compaction of its own (automatic), its command not written yet, or another prompt after it.
        let alone = [Entry(n: 1, .reply("done")), Entry(n: 2, .compact), Entry(n: 3, .reply("Where things stand"))]
        #expect(entryRows(alone) == ["entry-1", "entry-2", "entry-3"])
        #expect(entryRows([Entry(n: 1, .prompt("go")), Entry(n: 2, .compact)]) == ["entry-1", "entry-2"])
        let other = [Entry(n: 1, .compact), Entry(n: 2, .prompt("go on"))]
        #expect(entryRows(other) == ["entry-1", "entry-2"])
        // Another command, or one that only starts like it.
        #expect(entryRows([Entry(n: 1, .compact), Entry(n: 2, .prompt("/clear"))]) == ["entry-1", "entry-2"])
        #expect(entryRows([Entry(n: 1, .compact), Entry(n: 2, .prompt("/compacting"))]) == ["entry-1", "entry-2"])
        // A /compact not right after a divider: typed after the reply that followed it.
        let later = [Entry(n: 1, .compact), Entry(n: 2, .reply("ok")), Entry(n: 3, .prompt("/compact"))]
        #expect(entryRows(later) == ["entry-1", "entry-2", "entry-3"])
        // Two compactions in a row: the command goes above the one it follows only.
        let twice = [Entry(n: 1, .compact), Entry(n: 2, .compact), Entry(n: 3, .prompt("/compact"))]
        #expect(entryRows(twice) == ["entry-1", "entry-3", "entry-2"])
        // Tool runs around it group as before.
        let tools = [Entry(n: 1, .tool(tool("Read"))), Entry(n: 2, .compact), Entry(n: 3, .prompt("/compact")),
                     Entry(n: 4, .tool(tool("Bash")))]
        #expect(ConversationRows.places(tools) == [1: .alone, 4: .alone])
    }

    private func session(_ state: SessionState, detail: String?) -> Session {
        Session(id: "s", project: "p", title: "t", claude: true, state: state, createdAt: 0, detail: detail)
    }

    @Test("while Claude compacts, the working line shows with Atelier's word, a time only while Claude works")
    func compactingWorks() {
        // A /compact typed while Claude waited: the session stays idle, only its detail says so.
        let compacting = session(.idle, detail: "Compacting…")
        #expect(compacting.compacting)
        #expect(ConversationRows.works(compacting))
        // The last prompt in the transcript is older than the compaction: no time rather than a wrong one.
        #expect(ConversationRows.workingSince(compacting, stream: 1000) == nil)
        let rows = ConversationRows.make(entries: [Entry(n: 1, .prompt("go"))], pending: [], reachedStart: true,
                                         loadingOlder: false, startedOver: false,
                                         working: ConversationRows.works(compacting))
        #expect(rows.last?.kind == .working)
        let content = RowContent.make(rows: rows, entries: [Entry(n: 1, .prompt("go"))], pending: [],
                                      waitingFor: nil, detail: compacting.detail,
                                      since: ConversationRows.workingSince(compacting, stream: 1000))
        #expect(content["working"] == .working(since: nil, detail: "Compacting…"))
        // Compacting in the middle of Claude's work (automatic): the work's time goes on.
        let midWork = session(.running, detail: "Compacting…")
        #expect(ConversationRows.works(midWork))
        #expect(ConversationRows.workingSince(midWork, stream: 1000) == 1000)
        // Working or not as before otherwise.
        #expect(ConversationRows.works(session(.running, detail: "Edit README.md")))
        #expect(ConversationRows.workingSince(session(.running, detail: nil), stream: 1000) == 1000)
        #expect(!ConversationRows.works(session(.idle, detail: nil)))
        #expect(!ConversationRows.works(session(.done, detail: nil)))
        #expect(!ConversationRows.works(session(.waiting, detail: "Needs permission: Bash npm test")))
        // Only Atelier's exact word.
        #expect(!ConversationRows.works(session(.idle, detail: "Compacting")))
    }

    @Test("the Terminal style's working line has one ellipsis")
    @MainActor
    func terminalWorkingWords() {
        #expect(WorkingLine.terminalWhat(nil) == "Working…")
        #expect(WorkingLine.terminalWhat("Edit README.md") == "Edit README.md…")
        #expect(WorkingLine.terminalWhat("Compacting…") == "Compacting…")
        #expect(WorkingLine.label(detail: "Compacting…", elapsed: nil) == "Compacting…")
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
