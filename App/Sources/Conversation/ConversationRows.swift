import AtelierCore
import Foundation

/// One line of the conversation list.
struct ConversationRow: Hashable, Identifiable {
    enum Top: Hashable {
        case loading, more
        case start(startedOver: Bool)
    }

    enum Kind: Hashable {
        case top(Top)
        case entry(Int)
        case pending(UUID)
        case working
    }

    var kind: Kind

    var id: String {
        switch kind {
        case .top: "top"
        case .entry(let n): "entry-\(n)"
        case .pending(let id): "pending-\(id)"
        case .working: "working"
        }
    }
}

/// Where a tool entry sits in its run of consecutive tool entries.
enum GroupPlace: Hashable {
    case alone, first, middle, last
}

enum ConversationRows {
    /// The list top to bottom: the top row, the entries, the prompts still on their way, and the working line.
    static func make(entries: [Entry], pending: [PendingPrompt], reachedStart: Bool, loadingOlder: Bool,
                     startedOver: Bool, working: Bool) -> [ConversationRow] {
        let top: ConversationRow.Top = reachedStart ? .start(startedOver: startedOver) : loadingOlder ? .loading : .more
        var rows = [ConversationRow(kind: .top(top))]
        rows += entries.map { ConversationRow(kind: .entry($0.n)) }
        rows += pending.map { ConversationRow(kind: .pending($0.id)) }
        if working { rows.append(ConversationRow(kind: .working)) }
        return rows
    }

    /// The place of every tool entry (by `n`) in its run of consecutive tool entries.
    static func places(_ entries: [Entry]) -> [Int: GroupPlace] {
        func isTool(_ index: Int) -> Bool {
            guard entries.indices.contains(index), case .tool = entries[index].body else { return false }
            return true
        }
        var places: [Int: GroupPlace] = [:]
        for index in entries.indices where isTool(index) {
            switch (isTool(index - 1), isTool(index + 1)) {
            case (false, false): places[entries[index].n] = .alone
            case (false, true): places[entries[index].n] = .first
            case (true, true): places[entries[index].n] = .middle
            case (true, false): places[entries[index].n] = .last
            }
        }
        return places
    }
}

struct DiffLine: Hashable {
    enum Kind: Hashable { case added, removed, context, hunk }

    var kind: Kind
    var text: String
}

/// How a tool call reads: its name, its diff and its result.
enum ToolLook {
    /// The Terminal style names an edit "Update", as Claude Code does.
    static func name(_ tool: ToolCall, terminalStyle: Bool) -> String {
        terminalStyle && isEdit(tool) ? "Update" : tool.tool
    }

    static func isEdit(_ tool: ToolCall) -> Bool {
        tool.tool == "Edit" || tool.tool == "MultiEdit"
    }

    /// A unified diff's lines: `@@` hunk headers, `+` and `-` lines, everything else context (its one leading space
    /// dropped).
    static func diff(_ detail: String) -> [DiffLine] {
        var lines = detail.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        return lines.map { line in
            if line.hasPrefix("@@") { return DiffLine(kind: .hunk, text: line) }
            if line.hasPrefix("+") { return DiffLine(kind: .added, text: String(line.dropFirst())) }
            if line.hasPrefix("-") { return DiffLine(kind: .removed, text: String(line.dropFirst())) }
            return DiffLine(kind: .context, text: line.hasPrefix(" ") ? String(line.dropFirst()) : line)
        }
    }

    /// The additions and removals of an edit's summary ("+3 −1"; the minus is U+2212 or a hyphen).
    static func counts(_ summary: String) -> (added: Int, removed: Int)? {
        let parts = summary.split(separator: " ")
        guard parts.count == 2, parts[0].hasPrefix("+"), let sign = parts[1].first, sign == "\u{2212}" || sign == "-",
              let added = Int(parts[0].dropFirst()), let removed = Int(parts[1].dropFirst()) else { return nil }
        return (added, removed)
    }

    /// The line under a tool call in the Terminal style, or nil while there is nothing to say.
    static func terminalResult(_ tool: ToolCall) -> String? {
        guard let summary = tool.summary, !summary.isEmpty else { return nil }
        if tool.status == .error { return summary }
        switch tool.tool {
        case "Read": return "Read \(summary)"
        case "Write": return "Wrote \(summary)"
        case "Edit", "MultiEdit":
            guard let counts = counts(summary) else { return summary }
            let parts = [(counts.added, "addition"), (counts.removed, "removal")].filter { $0.0 > 0 }
                .map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
            return parts.isEmpty ? "Updated" : "Updated with " + parts.joined(separator: " and ")
        case "Grep", "Glob": return "Found \(summary)"
        case "Bash":
            guard let detail = tool.detail else { return summary }
            var lines = detail.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            while lines.last == "" { lines.removeLast() }
            guard let first = lines.first else { return summary }
            return lines.count > 1 ? "\(first) \u{2026} +\(lines.count - 1) lines" : first
        default: return summary
        }
    }
}
