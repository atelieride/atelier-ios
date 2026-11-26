import AtelierCore
import Foundation

/// What an answer card (permission, question, plan) shows, worked out from the dialog and the entry it is about.
struct CardContent: Equatable {
    enum Request: Equatable {
        case command(String)
        case edit(file: String?, diff: [DiffLine])
        case tool(name: String, target: String?)
        case plan(String)
        case question(header: String?, text: String, index: Int, count: Int)
        /// The dialog's own rows, when nothing better is known.
        case rows([String])
    }

    struct Choice: Equatable {
        var option: DialogScreen.Option
        var description: String?
        /// The lead action: the first option of a permission or a plan, never on a question.
        var prominent: Bool
    }

    var title: String
    var request: Request
    var options: [Choice]
    /// The options that can carry feedback, as the dialog lists them.
    var amends: [DialogScreen.Option]
    /// The dialog's kind, as the card's value for VoiceOver and the UI tests, in both styles: "permission", "plan",
    /// "question", "menu", or the computer's own word.
    var kind: String

    /// What VoiceOver reads as the card's title, in both styles: a question's header after the title, as Claude
    /// Code's tab names it.
    var spokenTitle: String {
        if case .question(let header?, _, _, _) = request, !header.isEmpty { return "\(title): \(header)" }
        return title
    }

    static func make(_ screen: DialogScreen, entry: Entry?) -> CardContent {
        let (title, request, descriptions) = describe(screen, entry: entry)
        let leads = screen.kind == .permission || screen.kind == .plan
        let choices = screen.options.enumerated().map { index, option in
            Choice(option: option, description: descriptions[option.label.trimmed.withoutFinalPeriod],
                   prominent: leads && index == 0)
        }
        return CardContent(title: title, request: request, options: choices, amends: screen.amendOptions,
                           kind: kind(screen.kind))
    }

    private static func kind(_ kind: DialogScreen.Kind) -> String {
        switch kind {
        case .permission: "permission"
        case .plan: "plan"
        case .question: "question"
        case .menu: "menu"
        case .other(let raw): raw
        }
    }

    /// The dialog's rows the Terminal style's card shows under its first (its title row), around what it draws
    /// itself from the entry.
    struct TerminalRows: Equatable {
        /// Under the title: what a command is for, or the rows as they are.
        var about: [String]
        /// The row that asks, last, above the options.
        var question: String?
    }

    /// For a command, what it is for and the question, never the command again (whole, or the rows it wraps into on
    /// the computer); for an edit or a plan, the question alone (the diff and the plan are drawn from the entry, the
    /// rows have them too); for a question, nothing (its header and text are drawn); otherwise every row.
    func terminalRows(_ rows: [String]) -> TerminalRows {
        let rest = Array(rows.dropFirst())
        switch request {
        case .command(let command):
            // A row of the command itself, whole or one of the rows it wraps into: its words are in the command.
            func ofCommand(_ row: String) -> Bool {
                let text = row.trimmingCharacters(in: .whitespaces)
                return text.isEmpty || command.contains(text)
            }
            guard let last = rest.last, !ofCommand(last) else {
                return TerminalRows(about: rest.filter { !ofCommand($0) }, question: nil)
            }
            return TerminalRows(about: rest.dropLast().filter { !ofCommand($0) }, question: last)
        case .edit:
            // The file and the diff are drawn from the entry; a lone row after the title is the file.
            return TerminalRows(about: [], question: rest.count > 1 ? rest.last : nil)
        case .plan:
            return TerminalRows(about: [], question: rest.last)
        case .question:
            return TerminalRows(about: [], question: nil)
        case .tool, .rows:
            return TerminalRows(about: rest, question: nil)
        }
    }

    private static func describe(_ screen: DialogScreen, entry: Entry?) -> (String, Request, [String: String]) {
        switch screen.kind {
        case .permission:
            guard let entry, case .tool(let call) = entry.body else {
                return ("Claude asks for permission", .rows(screen.rows), [:])
            }
            if call.tool == "Bash" {
                // Without the command there is nothing to show but the dialog's own rows.
                guard let command = call.target, !command.isEmpty else {
                    return ("Claude wants to run a command", .rows(screen.rows), [:])
                }
                return ("Claude wants to run a command", .command(command), [:])
            }
            if ToolLook.isEdit(call) {
                return ("Claude wants to make an edit",
                        .edit(file: call.target, diff: call.detail.map(ToolLook.diff) ?? []), [:])
            }
            if ToolLook.isWrite(call) {
                // A write's detail is the new file, not a diff: every line is shown as added.
                return ("Claude wants to make an edit",
                        .edit(file: call.target, diff: call.detail.map(ToolLook.additions) ?? []), [:])
            }
            return ("Claude wants to use \(call.tool)", .tool(name: call.tool, target: call.target), [:])
        case .plan:
            if let entry, case .tool(let call) = entry.body, let plan = call.detail {
                return ("Claude's plan is ready", .plan(plan), [:])
            }
            return ("Claude's plan is ready", .rows(screen.rows), [:])
        case .question:
            let rows = Set(screen.rows.map(\.trimmed))
            if let entry, case .question(let asked, _) = entry.body,
               let index = asked.firstIndex(where: { rows.contains($0.question.trimmed) }) {
                let question = asked[index]
                let descriptions = question.options.reduce(into: [String: String]()) { found, option in
                    if let text = option.description { found[option.label.trimmed.withoutFinalPeriod] = text }
                }
                return ("Claude has a question",
                        .question(header: question.header, text: question.question.trimmed, index: index,
                                  count: asked.count), descriptions)
            }
            return ("Claude has a question", .rows(screen.rows), [:])
        case .menu, .other:
            return ("Claude Code asks", .rows(screen.rows), [:])
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var withoutFinalPeriod: String { hasSuffix(".") ? String(dropLast()) : self }
}
