import Foundation

/// One block of a Markdown reply. Inline syntax (emphasis, code spans, links) stays in the strings: the app styles
/// it with `AttributedString(markdown:)`.
public enum MarkdownBlock: Sendable, Hashable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case list(ordered: Bool, items: [ListItem])
    case code(language: String?, text: String)
    case quote([MarkdownBlock])
    case table(header: [String], alignments: [TableAlignment], rows: [[String]])
    case rule
}

public struct ListItem: Sendable, Hashable {
    /// As written for an ordered item ("3."), "•" for a bullet.
    public let marker: String
    /// Nesting level, 0 to 3.
    public let depth: Int
    public let text: String
    /// A task item's box: true for `[x]`, false for `[ ]`, nil for a plain item.
    public let checked: Bool?

    public init(marker: String, depth: Int, text: String, checked: Bool?) {
        self.marker = marker
        self.depth = depth
        self.text = text
        self.checked = checked
    }
}

public enum TableAlignment: Sendable, Hashable {
    case leading, center, trailing
}

public enum Markdown {
    /// Splits a reply into blocks in a single pass over its lines. There are no setext headings: a `---` under a
    /// paragraph is a rule.
    public static func blocks(_ text: String) -> [MarkdownBlock] {
        parse(text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"))
    }

    private static func parse(_ lines: [String]) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var items: [ListItem] = []
        var ordered = false
        // True right after a blank line: an indented line then no longer continues the last list item.
        var afterBlank = false

        func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        func flushList() {
            if !items.isEmpty { blocks.append(.list(ordered: ordered, items: items)) }
            items = []
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                // A list survives blank lines between its items.
                if !items.isEmpty, !nextNonBlankIsItem(lines, after: i) { flushList() }
                afterBlank = true
                i += 1
                continue
            }
            let wasAfterBlank = afterBlank
            afterBlank = false

            // A fence goes first, so an indented one ends a list item instead of continuing it.
            if let fence = fenceOpening(trimmed) {
                flushParagraph()
                flushList()
                let indent = line.prefix { $0 == " " }.count
                var body: [String] = []
                var closed = false
                i += 1
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if isFenceClose(candidate, character: fence.character, length: fence.length) {
                        i += 1
                        closed = true
                        break
                    }
                    body.append(dropIndent(lines[i], upTo: indent))
                    i += 1
                }
                // Input ending in a newline leaves one empty line that is not code.
                if !closed, body.last == "" { body.removeLast() }
                blocks.append(.code(language: fence.language, text: body.joined(separator: "\n")))
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                flushList()
                var inner: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var rest = t.dropFirst()
                    if rest.first == " " { rest = rest.dropFirst() }
                    inner.append(String(rest))
                    i += 1
                }
                blocks.append(.quote(parse(inner)))
                continue
            }

            if isRule(trimmed) {
                flushParagraph()
                flushList()
                blocks.append(.rule)
                i += 1
                continue
            }

            if let heading = headingParts(trimmed) {
                flushParagraph()
                flushList()
                blocks.append(.heading(level: heading.level, text: heading.text))
                i += 1
                continue
            }

            if trimmed.contains("|"), i + 1 < lines.count, let alignments = separatorAlignments(lines[i + 1]) {
                flushParagraph()
                flushList()
                let header = cells(trimmed)
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !t.isEmpty, t.contains("|") else { break }
                    rows.append(fit(cells(t), to: header.count))
                    i += 1
                }
                let fitted = (alignments + Array(repeating: .leading, count: header.count)).prefix(header.count)
                blocks.append(.table(header: header, alignments: Array(fitted), rows: rows))
                continue
            }

            if let item = listItem(line) {
                flushParagraph()
                // A different kind of list starts a new one.
                if !items.isEmpty, item.ordered != ordered, item.item.depth == 0 { flushList() }
                if items.isEmpty { ordered = item.ordered }
                items.append(item.item)
                i += 1
                continue
            }

            // An indented line right under an item belongs to it.
            if !items.isEmpty, !wasAfterBlank, line.first == " " || line.first == "\t" {
                let last = items.removeLast()
                items.append(
                    ListItem(marker: last.marker, depth: last.depth, text: last.text + "\n" + trimmed,
                             checked: last.checked))
                i += 1
                continue
            }

            flushList()
            paragraph.append(trimmed)
            i += 1
        }
        flushParagraph()
        flushList()
        return blocks
    }

    // MARK: Lines

    private static func nextNonBlankIsItem(_ lines: [String], after index: Int) -> Bool {
        var j = index + 1
        while j < lines.count {
            if !lines[j].trimmingCharacters(in: .whitespaces).isEmpty {
                let trimmed = lines[j].trimmingCharacters(in: .whitespaces)
                return !isRule(trimmed) && listItem(lines[j]) != nil
            }
            j += 1
        }
        return false
    }

    private static func fenceOpening(_ trimmed: String) -> (character: Character, length: Int, language: String?)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let length = trimmed.prefix { $0 == first }.count
        guard length >= 3 else { return nil }
        let info = trimmed.dropFirst(length).trimmingCharacters(in: .whitespaces)
        // A backtick fence's info string has no backticks: "```x```" is an inline span.
        if first == "`", info.contains("`") { return nil }
        let language = info.split(separator: " ").first.map(String.init)
        return (first, length, language)
    }

    private static func isFenceClose(_ trimmed: String, character: Character, length: Int) -> Bool {
        let run = trimmed.prefix { $0 == character }.count
        return run >= length && run == trimmed.count
    }

    private static func dropIndent(_ line: String, upTo indent: Int) -> String {
        var rest = Substring(line)
        var left = indent
        while left > 0, rest.first == " " {
            rest = rest.dropFirst()
            left -= 1
        }
        return String(rest)
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { $0 != " " }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func headingParts(_ trimmed: String) -> (level: Int, text: String)? {
        let level = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // The optional closing run of #.
        // It counts only after a space (or when the text is nothing but #s): "Using C#" keeps its #.
        let run = text.reversed().prefix { $0 == "#" }.count
        if run > 0 {
            let before = text.dropLast(run)
            if before.isEmpty || before.last == " " || before.last == "\t" { text = String(before) }
        }
        return (level, text.trimmingCharacters(in: .whitespaces))
    }

    private static func listItem(_ line: String) -> (ordered: Bool, item: ListItem)? {
        // A tab counts as four spaces of indent.
        var indent = 0
        var rest = Substring(line)
        while let first = rest.first, first == " " || first == "\t" {
            indent += first == "\t" ? 4 : 1
            rest = rest.dropFirst()
        }
        var marker = ""
        var ordered = false
        var after = rest
        if let first = rest.first, "-*+".contains(first) {
            marker = "•"
            after = rest.dropFirst()
        } else {
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty else { return nil }
            let tail = rest.dropFirst(digits.count)
            guard let punctuation = tail.first, punctuation == "." || punctuation == ")" else { return nil }
            marker = String(digits) + String(punctuation)
            ordered = true
            after = tail.dropFirst()
        }
        guard after.first == " " || after.first == "\t" else { return nil }
        var text = after.trimmingCharacters(in: .whitespaces)
        var checked: Bool?
        if text.hasPrefix("[ ]") || text.hasPrefix("[x]") || text.hasPrefix("[X]") {
            let rest = text.dropFirst(3)
            if rest.isEmpty || rest.first == " " {
                checked = text.hasPrefix("[ ]") ? false : true
                text = rest.trimmingCharacters(in: .whitespaces)
            }
        }
        let depth = min(indent / 2, 3)
        return (ordered, ListItem(marker: marker, depth: depth, text: text, checked: checked))
    }

    // MARK: Tables

    /// The columns' alignments when the line is a table's separator row, else nil.
    private static func separatorAlignments(_ line: String) -> [TableAlignment]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return nil }
        let parts = cells(trimmed)
        guard !parts.isEmpty else { return nil }
        var result: [TableAlignment] = []
        for part in parts {
            let core = part.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            guard !core.isEmpty, core.allSatisfy({ $0 == "-" }) else { return nil }
            switch (part.hasPrefix(":"), part.hasSuffix(":")) {
            case (true, true): result.append(.center)
            case (false, true): result.append(.trailing)
            default: result.append(.leading)
            }
        }
        return result
    }

    /// The cells of a row: split on unescaped `|`, the outer pipes dropped, each cell trimmed.
    private static func cells(_ row: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var escaped = false
        for character in row {
            if escaped {
                current.append(character)
                escaped = false
            } else if character == "\\" {
                current.append(character)
                escaped = true
            } else if character == "|" {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current)
        if parts.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { parts.removeFirst() }
        if parts.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { parts.removeLast() }
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func fit(_ row: [String], to count: Int) -> [String] {
        Array((row + Array(repeating: "", count: count)).prefix(count))
    }
}
