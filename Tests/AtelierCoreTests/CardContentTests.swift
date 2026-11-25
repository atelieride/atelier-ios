import AtelierCore
import Foundation
import Testing
@testable import Atelier

/// What the answer cards say, built from the screens the fake host shows.
@Suite("Card content")
struct CardContentTests {
    private let permission = DialogScreen(
        id: "d1", ask: "a-1.page0001", kind: .permission,
        rows: ["Bash command", "Run the sidebar tests", "npm test -- sidebar", "Do you want to proceed?"],
        options: [
            DialogScreen.Option(n: 1, label: "Yes"),
            DialogScreen.Option(n: 2, label: "Yes, and don't ask again for npm test commands in this project"),
            DialogScreen.Option(n: 3, label: "Yes, and switch to auto mode"),
            DialogScreen.Option(n: 4, label: "No", amend: true),
        ], entry: 160)

    /// The fake host's backoff questions.
    private let questions = [
        AskedQuestion(header: "Cap", question: "Which cap should reconnects use?", options: [
            AskedQuestion.Option(label: "30 seconds", description: "Recovers fast; more reconnects at once"),
            AskedQuestion.Option(label: "2 minutes", description: "Gentler on the relay; slower back online"),
        ]),
        AskedQuestion(header: "Jitter", question: "Add jitter to each retry?", options: [
            AskedQuestion.Option(label: "Yes, up to 20%"),
            AskedQuestion.Option(label: "No"),
        ]),
    ]

    private let tabs = "\u{2190}  \u{2610} Cap  \u{2610} Jitter  \u{2714} Submit  \u{2192}"

    private func questionScreen(_ index: Int) -> DialogScreen {
        let own = questions[index].options.enumerated().map { DialogScreen.Option(n: $0.offset + 1, label: $0.element.label) }
        return DialogScreen(id: "d2", ask: "a-2.page000\(index + 1)", kind: .question,
                            rows: [tabs, questions[index].question],
                            options: own + [DialogScreen.Option(n: own.count + 1, label: "Type something.", field: true),
                                            DialogScreen.Option(n: own.count + 2, label: "Chat about this")],
                            entry: 90)
    }

    @Test("a permission card for a command, an edit, and no entry")
    func permissionCard() {
        let bash = Entry(n: 160, .tool(ToolCall(tool: "Bash", target: "npm test -- sidebar", status: .running)))
        let card = CardContent.make(permission, entry: bash)
        #expect(card.title == "Claude wants to run a command")
        #expect(card.request == .command("npm test -- sidebar"))
        #expect(card.options.count == 4)
        #expect(card.options.map(\.prominent) == [true, false, false, false])
        #expect(card.amends.map(\.n) == [4])

        let bare = CardContent.make(permission, entry: nil)
        #expect(bare.title == "Claude asks for permission")
        #expect(bare.request == .rows(permission.rows))

        let edit = Entry(n: 160, .tool(ToolCall(tool: "Edit", target: "src/Vault.swift", status: .running,
                                                summary: "+1 \u{2212}1", detail: "@@ -1 +1 @@\n-a\n+b")))
        let editCard = CardContent.make(permission, entry: edit)
        #expect(editCard.title == "Claude wants to make an edit")
        #expect(editCard.request == .edit(file: "src/Vault.swift", diff: ToolLook.diff("@@ -1 +1 @@\n-a\n+b")))

        let read = Entry(n: 160, .tool(ToolCall(tool: "WebFetch", target: "https://example.com", status: .running)))
        #expect(CardContent.make(permission, entry: read).request
                == .tool(name: "WebFetch", target: "https://example.com"))
    }

    @Test("a question card names its page and gives no option the lead")
    func questionCard() {
        let entry = Entry(n: 90, .question(questions, status: .running))
        let jitter = CardContent.make(questionScreen(1), entry: entry)
        #expect(jitter.request == .question(header: "Jitter", text: "Add jitter to each retry?", index: 1, count: 2))
        #expect(jitter.options.map(\.description) == [nil, nil, nil, nil])
        #expect(jitter.options.map(\.prominent) == [false, false, false, false])

        let cap = CardContent.make(questionScreen(0), entry: entry)
        #expect(cap.request == .question(header: "Cap", text: "Which cap should reconnects use?", index: 0, count: 2))
        #expect(cap.options.map(\.description) == ["Recovers fast; more reconnects at once",
                                                   "Gentler on the relay; slower back online", nil, nil])

        let review = DialogScreen(id: "d4", ask: "a-2.review01", kind: .question,
                                  rows: [tabs, "Review your answers", "\u{25CF} Which cap should reconnects use?",
                                         "\u{2192} 30 seconds"],
                                  options: [DialogScreen.Option(n: 1, label: "Submit answers"),
                                            DialogScreen.Option(n: 2, label: "Cancel")], entry: 90)
        #expect(CardContent.make(review, entry: entry).request == .rows(review.rows))
    }

    @Test("a plan card carries the plan")
    func planCard() {
        let screen = DialogScreen(
            id: "d3", ask: "a-3.page0001", kind: .plan,
            rows: ["Claude has written up a plan and is ready to execute. Would you like to proceed?"], options: [
                DialogScreen.Option(n: 1, label: "Yes, and use auto mode"),
                DialogScreen.Option(n: 2, label: "Yes, manually approve edits"),
                DialogScreen.Option(n: 3, label: "Tell Claude what to change", field: true),
            ], entry: 70)
        let entry = Entry(n: 70, .tool(ToolCall(tool: "ExitPlanMode", status: .running, detail: "# Plan\n\n1. Do it.")))
        let card = CardContent.make(screen, entry: entry)
        #expect(card.title == "Claude's plan is ready")
        #expect(card.request == .plan("# Plan\n\n1. Do it."))
        #expect(card.options.map(\.prominent) == [true, false, false])
        #expect(card.amends.isEmpty)
    }

    @Test("a write shows its content as new lines; a command without one falls back to the rows")
    func writeAndBareCommand() {
        let content = "- one\n+ two\n@@ three"
        let write = Entry(n: 160, .tool(ToolCall(tool: "Write", target: "notes.yml", status: .running, detail: content)))
        #expect(CardContent.make(permission, entry: write).request == .edit(file: "notes.yml", diff: [
            DiffLine(kind: .added, text: "- one"), DiffLine(kind: .added, text: "+ two"),
            DiffLine(kind: .added, text: "@@ three"),
        ]))
        let bare = Entry(n: 160, .tool(ToolCall(tool: "Bash", status: .running)))
        #expect(CardContent.make(permission, entry: bare).request == .rows(permission.rows))
    }
}
