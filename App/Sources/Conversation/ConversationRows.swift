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
        /// The card of what Claude Code asks, the list's last row.
        case card
    }

    var kind: Kind

    var id: String {
        switch kind {
        case .top: "top"
        case .entry(let n): "entry-\(n)"
        case .pending(let id): "pending-\(id)"
        case .working: "working"
        case .card: "card"
        }
    }
}

/// Where a tool entry sits in its run of consecutive tool entries.
enum GroupPlace: Hashable {
    case alone, first, middle, last
}

enum ConversationRows {
    /// The list top to bottom: the top row, the entries (a `/compact` above the divider of the compaction it asked
    /// for), the prompts still on their way, the working line, and the card of what Claude Code asks (`card`), which
    /// scrolls with the conversation.
    static func make(entries: [Entry], pending: [PendingPrompt], reachedStart: Bool, loadingOlder: Bool,
                     startedOver: Bool, working: Bool, card: Bool = false) -> [ConversationRow] {
        let top: ConversationRow.Top = reachedStart ? .start(startedOver: startedOver) : loadingOlder ? .loading : .more
        var rows = [ConversationRow(kind: .top(top))]
        rows += asTyped(entries).map { ConversationRow(kind: .entry($0.n)) }
        rows += pending.map { ConversationRow(kind: .pending($0.id)) }
        if working { rows.append(ConversationRow(kind: .working)) }
        if card { rows.append(ConversationRow(kind: .card)) }
        return rows
    }

    /// The entries in the order they happened: Claude Code writes a compaction's boundary before the `/compact` that
    /// asked for it, so a `/compact` right after a compaction's divider goes above it. Nothing else moves, and every
    /// entry keeps its number.
    static func asTyped(_ entries: [Entry]) -> [Entry] {
        var ordered = entries
        var index = ordered.startIndex
        while index + 1 < ordered.endIndex {
            if case .compact = ordered[index].body, ordered[index + 1].isCompactCommand {
                ordered.swapAt(index, index + 1)
                // On after the pair, now in order.
                index += 2
            } else {
                index += 1
            }
        }
        return ordered
    }

    /// The working line shows while Claude works, and while Claude Code compacts the session's context, which Atelier
    /// says only in its detail: a `/compact` typed while Claude waited leaves the session idle meanwhile.
    static func works(_ session: Session) -> Bool {
        session.state == .running || session.compacting
    }

    /// When the work the working line times began: the stream's (`ConversationStream.workingSince`) while Claude
    /// works. A compaction outside Claude's work began at no moment the phone knows (the last prompt is older, the
    /// `/compact` comes only after it), so it shows no time rather than a wrong one.
    static func workingSince(_ session: Session, stream since: Double?) -> Double? {
        session.state == .running ? since : nil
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

    /// An edit of part of a file: its detail is a diff. A Write is not one (its name stays "Write" in both styles,
    /// its detail is the whole new content); `isWrite` tells it apart.
    static func isEdit(_ tool: ToolCall) -> Bool {
        tool.tool == "Edit" || tool.tool == "MultiEdit"
    }

    static func isWrite(_ tool: ToolCall) -> Bool {
        tool.tool == "Write"
    }

    /// A unified diff's lines: `@@` hunk headers, `+` and `-` lines, everything else context (its one leading space
    /// dropped).
    static func diff(_ detail: String) -> [DiffLine] {
        var lines = detail.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        var result: [DiffLine] = []
        var seenHunk = false
        for (index, line) in lines.enumerated() {
            if line.hasPrefix("@@") {
                seenHunk = true
                result.append(DiffLine(kind: .hunk, text: line))
            } else if line.hasPrefix("\\") {
                // "\ No newline at end of file" says something about the line above, not a line of the file.
                continue
            } else if !seenHunk, line.hasPrefix("--- "), index + 1 < lines.count, lines[index + 1].hasPrefix("+++ ") {
                continue
            } else if !seenHunk, line.hasPrefix("+++ "), index > 0, lines[index - 1].hasPrefix("--- ") {
                // The file headers of a unified diff, before its first hunk.
                continue
            } else if line.hasPrefix("+") {
                result.append(DiffLine(kind: .added, text: String(line.dropFirst())))
            } else if line.hasPrefix("-") {
                result.append(DiffLine(kind: .removed, text: String(line.dropFirst())))
            } else {
                result.append(DiffLine(kind: .context, text: line.hasPrefix(" ") ? String(line.dropFirst()) : line))
            }
        }
        return result
    }

    /// New content shown whole: every line added.
    static func additions(_ content: String) -> [DiffLine] {
        var lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        return lines.map { DiffLine(kind: .added, text: $0) }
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
            // A leading blank line says nothing: start at the first line with something in it.
            while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
            guard let first = lines.first else { return summary }
            let more = lines.count - 1
            return more > 0 ? "\(first) \u{2026} +\(more) \(more == 1 ? "line" : "lines")" : first
        default: return summary
        }
    }
}
