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

    private let questions = [
        AskedQuestion(header: "Cap", question: "Which cap for the backoff?", options: [
            AskedQuestion.Option(label: "30 seconds", description: "Quick to give up"),
        ]),
        AskedQuestion(header: "Jitter", question: "Add jitter to each retry?", options: [
            AskedQuestion.Option(label: "Yes, up to 20%", description: "Spreads the retries"),
            AskedQuestion.Option(label: "No"),
        ]),
    ]

    private func questionScreen(rows: [String]) -> DialogScreen {
        DialogScreen(id: "d2", ask: "a-2.page0002", kind: .question, rows: rows, options: [
            DialogScreen.Option(n: 1, label: "Yes, up to 20%"),
            DialogScreen.Option(n: 2, label: "No"),
            DialogScreen.Option(n: 3, label: "Type something.", field: true),
            DialogScreen.Option(n: 4, label: "Chat about this"),
        ], entry: 90)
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
        let page = questionScreen(rows: ["\u{2610} Cap  \u{2610} Jitter", " Add jitter to each retry? "])
        let card = CardContent.make(page, entry: entry)
        #expect(card.request == .question(header: "Jitter", text: "Add jitter to each retry?", index: 1, count: 2))
        #expect(card.options.map(\.description) == ["Spreads the retries", nil, nil, nil])
        #expect(card.options.map(\.prominent) == [false, false, false, false])

        let review = questionScreen(rows: ["Review your answers", "\u{25CF} Which cap for the backoff?"])
        let reviewCard = CardContent.make(review, entry: entry)
        #expect(reviewCard.request == .rows(review.rows))
    }

    @Test("a plan card carries the plan")
    func planCard() {
        let screen = DialogScreen(id: "d3", ask: "a-3.page0001", kind: .plan, rows: ["Ready to execute?"], options: [
            DialogScreen.Option(n: 1, label: "Yes, and use auto mode"),
            DialogScreen.Option(n: 2, label: "Yes, manually approve edits"),
            DialogScreen.Option(n: 3, label: "Tell Claude what to change", field: true, amend: true),
        ], entry: 70)
        let entry = Entry(n: 70, .tool(ToolCall(tool: "ExitPlanMode", status: .running, detail: "## Plan\n\nDo it.")))
        let card = CardContent.make(screen, entry: entry)
        #expect(card.title == "Claude's plan is ready")
        #expect(card.request == .plan("## Plan\n\nDo it."))
        #expect(card.options.map(\.prominent) == [true, false, false])
        #expect(card.amends.map(\.n) == [3])
    }
}
