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

    static func make(_ screen: DialogScreen, entry: Entry?) -> CardContent {
        let (title, request, descriptions) = describe(screen, entry: entry)
        let leads = screen.kind == .permission || screen.kind == .plan
        let choices = screen.options.enumerated().map { index, option in
            Choice(option: option, description: descriptions[option.label.trimmed.withoutFinalPeriod],
                   prominent: leads && index == 0)
        }
        return CardContent(title: title, request: request, options: choices, amends: screen.amendOptions)
    }

    private static func describe(_ screen: DialogScreen, entry: Entry?) -> (String, Request, [String: String]) {
        switch screen.kind {
        case .permission:
            guard let entry, case .tool(let call) = entry.body else {
                return ("Claude asks for permission", .rows(screen.rows), [:])
            }
            if call.tool == "Bash", let command = call.target {
                return ("Claude wants to run a command", .command(command), [:])
            }
            if ToolLook.isEdit(call) || call.tool == "Write" {
                return ("Claude wants to make an edit",
                        .edit(file: call.target, diff: call.detail.map(ToolLook.diff) ?? []), [:])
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
