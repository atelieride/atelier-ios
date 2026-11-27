import Foundation

// The conversation of a Claude session as the host sends it (protocol §6.1, §6.6): entries in the order Claude Code
// wrote them, and the dialog at the bottom of the session's screen.

/// How far a tool call, a subagent or a question has got. A value this version doesn't know reads as finished.
public enum EntryStatus: Sendable, Hashable, Decodable {
    case running, ok, error

    public init(from decoder: any Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "running": self = .running
        case "error": self = .error
        default: self = .ok
        }
    }
}

public struct ToolCall: Sendable, Hashable {
    /// "Bash", "Edit", "mcp__github__get_issue"…
    public var tool: String
    /// A path, a command's first line, a pattern or a URL.
    public var target: String?
    public var status: EntryStatus
    /// "12 lines", "+3 −1", "Rejected"…
    public var summary: String?
    /// An edit's diff, a command's output tail, an error, or a plan's Markdown.
    public var detail: String?
    /// The user's words when they rejected the call with feedback.
    public var feedback: String?

    public init(tool: String, target: String? = nil, status: EntryStatus, summary: String? = nil,
                detail: String? = nil, feedback: String? = nil) {
        self.tool = tool
        self.target = target
        self.status = status
        self.summary = summary
        self.detail = detail
        self.feedback = feedback
    }
}

public struct AgentRun: Sendable, Hashable {
    public var description: String
    public var status: EntryStatus
    public var report: String?

    public init(description: String, status: EntryStatus, report: String? = nil) {
        self.description = description
        self.status = status
        self.report = report
    }
}

/// One question Claude asked, with the answers it offers.
public struct AskedQuestion: Sendable, Hashable {
    public struct Option: Sendable, Hashable {
        public var label: String
        public var description: String?

        public init(label: String, description: String? = nil) {
            self.label = label
            self.description = description
        }
    }

    public var header: String?
    public var question: String
    /// More than one answer can be chosen.
    public var several: Bool
    public var options: [Option]

    public init(header: String? = nil, question: String, several: Bool = false, options: [Option] = []) {
        self.header = header
        self.question = question
        self.several = several
        self.options = options
    }
}

public struct TodoItem: Sendable, Hashable {
    public enum Status: Sendable, Hashable {
        case pending, inProgress, completed
    }

    public var text: String
    public var status: Status

    public init(text: String, status: Status) {
        self.text = text
        self.status = status
    }
}

public struct Entry: Sendable, Hashable, Identifiable, Decodable {
    public enum Body: Sendable, Hashable {
        case prompt(String)
        case reply(String)
        case tool(ToolCall)
        case agent(AgentRun)
        case question([AskedQuestion], status: EntryStatus)
        case answer(String)
        case todos([TodoItem])
        /// The context was compacted here.
        case compact
    }

    /// 1, 2, 3… in the order Claude Code wrote the entries; one sent again with the same `n` replaces the earlier.
    public var n: Int
    /// Milliseconds since 1970.
    public var at: Double?
    /// Esc stopped Claude here.
    public var interrupted: Bool
    public var body: Body

    public var id: Int { n }

    public init(n: Int, at: Double? = nil, interrupted: Bool = false, _ body: Body) {
        self.n = n
        self.at = at
        self.interrupted = interrupted
        self.body = body
    }

    /// A `/compact` typed into Claude Code (a slash command's prompt is its text as typed), with or without
    /// instructions after it.
    public static func isCompactCommand(_ text: String) -> Bool {
        text == "/compact" || text.hasPrefix("/compact ")
    }

    public var isCompactCommand: Bool {
        if case .prompt(let text) = body { Self.isCompactCommand(text) } else { false }
    }

    /// A tool call, a subagent or a question still running.
    public var isUnfinished: Bool {
        switch body {
        case .tool(let call): call.status == .running
        case .agent(let run): run.status == .running
        case .question(_, let status): status == .running
        case .prompt, .reply, .answer, .todos, .compact: false
        }
    }

    private enum Key: String, CodingKey {
        case n, at, interrupted, k, text, tool, target, status, summary, detail, feedback, description, report,
             questions, items
    }

    private enum QuestionKey: String, CodingKey {
        case header, question, several, options
    }

    private struct OptionIn: Decodable {
        var label: String
        var description: String?

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            label = try c.decode(String.self, forKey: .label)
            description = try? c.decodeIfPresent(String.self, forKey: .description)
        }

        enum Keys: String, CodingKey { case label, description }
    }

    private struct TodoIn: Decodable {
        var text: String
        var status: String?

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            text = try c.decode(String.self, forKey: .text)
            status = try? c.decodeIfPresent(String.self, forKey: .status)
        }

        enum Keys: String, CodingKey { case text, status }
    }

    /// Throws for a kind this version doesn't know or an entry missing what its kind needs (a todos entry without
    /// `items` is an empty list, its unreadable items left out); `Lossy` skips it.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        n = try c.decode(Int.self, forKey: .n)
        at = try? c.decodeIfPresent(Double.self, forKey: .at)
        interrupted = (try? c.decodeIfPresent(Bool.self, forKey: .interrupted)) ?? false
        let status = (try? c.decodeIfPresent(EntryStatus.self, forKey: .status)) ?? .ok
        switch try c.decode(String.self, forKey: .k) {
        case "prompt":
            body = .prompt(try c.decode(String.self, forKey: .text))
        case "reply":
            body = .reply(try c.decode(String.self, forKey: .text))
        case "tool":
            body = .tool(ToolCall(tool: try c.decode(String.self, forKey: .tool),
                                  target: try? c.decodeIfPresent(String.self, forKey: .target),
                                  status: status,
                                  summary: try? c.decodeIfPresent(String.self, forKey: .summary),
                                  detail: try? c.decodeIfPresent(String.self, forKey: .detail),
                                  feedback: try? c.decodeIfPresent(String.self, forKey: .feedback)))
        case "agent":
            body = .agent(AgentRun(description: try c.decode(String.self, forKey: .description), status: status,
                                   report: try? c.decodeIfPresent(String.self, forKey: .report)))
        case "question":
            var list = try c.nestedUnkeyedContainer(forKey: .questions)
            var questions: [AskedQuestion] = []
            while !list.isAtEnd {
                let q = try list.nestedContainer(keyedBy: QuestionKey.self)
                // Each option decodes alone, so an unreadable one never costs its neighbour.
                let options = ((try? q.decodeIfPresent(Lossy<OptionIn>.self, forKey: .options))?.items ?? [])
                    .map { AskedQuestion.Option(label: $0.label, description: $0.description) }
                questions.append(AskedQuestion(header: try? q.decodeIfPresent(String.self, forKey: .header),
                                               question: try q.decode(String.self, forKey: .question),
                                               several: (try? q.decodeIfPresent(Bool.self, forKey: .several)) ?? false,
                                               options: options))
            }
            body = .question(questions, status: status)
        case "answer":
            body = .answer(try c.decode(String.self, forKey: .text))
        case "todos":
            let items = ((try? c.decodeIfPresent(Lossy<TodoIn>.self, forKey: .items))?.items ?? []).map {
                TodoItem(text: $0.text, status: $0.status == "in_progress" ? .inProgress
                                              : $0.status == "completed" ? .completed : .pending)
            }
            body = .todos(items)
        case "compact":
            body = .compact
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .k, in: c, debugDescription: "Unknown entry kind \(other)")
        }
    }
}

/// A `chat` message: a page of a followed conversation, or the entries added or changed since.
public struct ChatUpdate: Sendable, Hashable, Decodable {
    public var id: String
    /// The `follow` it answers; nil for entries that arrive while the conversation is followed.
    public var rid: Int?
    /// An opaque key of what is followed; another key replaces everything shown.
    public var conversation: String
    public var entries: [Entry]
    /// The page holds entry 1: nothing is older.
    public var start: Bool
    /// The session has no transcript yet.
    public var pending: Bool

    public init(id: String, rid: Int? = nil, conversation: String, entries: [Entry], start: Bool = false,
                pending: Bool = false) {
        self.id = id
        self.rid = rid
        self.conversation = conversation
        self.entries = entries
        self.start = start
        self.pending = pending
    }

    private enum Key: String, CodingKey {
        case id, rid, conversation, entries, start, pending
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        rid = try? c.decodeIfPresent(Int.self, forKey: .rid)
        conversation = try c.decode(String.self, forKey: .conversation)
        entries = (try? c.decodeIfPresent(Lossy<Entry>.self, forKey: .entries))?.items ?? []
        start = (try? c.decodeIfPresent(Bool.self, forKey: .start)) ?? false
        pending = (try? c.decodeIfPresent(Bool.self, forKey: .pending)) ?? false
    }
}

/// The dialog at the bottom of a session's screen, as the host read it.
public struct DialogScreen: Sendable, Hashable, Decodable {
    public enum Kind: Sendable, Hashable {
        case permission, plan, question, menu
        case other(String)

        init(_ raw: String) {
            switch raw {
            case "permission": self = .permission
            case "plan": self = .plan
            case "question": self = .question
            case "menu": self = .menu
            default: self = .other(raw)
            }
        }
    }

    public struct Option: Sendable, Hashable, Identifiable {
        /// The digit that chooses it on the computer.
        public var n: Int
        public var label: String
        /// Choosing it puts the cursor in a text field: `choose` needs `text`.
        public var field: Bool
        /// It can carry text (Tab to amend).
        public var amend: Bool

        public var id: Int { n }

        public init(n: Int, label: String, field: Bool = false, amend: Bool = false) {
            self.n = n
            self.label = label
            self.field = field
            self.amend = amend
        }
    }

    public var id: String
    /// `<Session.ask>.<page hash>`; absent for a menu.
    public var ask: String?
    public var kind: Kind
    public var rows: [String]
    public var options: [Option]
    /// The options are checkboxes, answered on the computer.
    public var several: Bool
    /// The entry it is about, when exactly one fits.
    public var entry: Int?
    /// The folder trust dialog.
    public var trust: Bool

    public init(id: String, ask: String? = nil, kind: Kind, rows: [String] = [], options: [Option] = [],
                several: Bool = false, entry: Int? = nil, trust: Bool = false) {
        self.id = id
        self.ask = ask
        self.kind = kind
        self.rows = rows
        self.options = options
        self.several = several
        self.entry = entry
        self.trust = trust
    }

    /// The phone can choose an option itself.
    public var isAnswerable: Bool {
        switch kind {
        case .permission, .plan, .question: !several && ask != nil && !options.isEmpty
        case .menu, .other: false
        }
    }

    /// The options that can carry feedback (Tab to amend): chosen with text, they say what to do differently.
    public var amendOptions: [Option] { options.filter(\.amend) }

    private enum Key: String, CodingKey {
        case id, ask, kind, rows, options, several, entry, trust
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id)
        ask = (try? c.decodeIfPresent(String.self, forKey: .ask)).flatMap { $0.isEmpty ? nil : $0 }
        kind = Kind(try c.decode(String.self, forKey: .kind))
        rows = (try? c.decodeIfPresent([String].self, forKey: .rows)) ?? []
        options = (try? c.decodeIfPresent(Lossy<Option>.self, forKey: .options))?.items ?? []
        several = (try? c.decodeIfPresent(Bool.self, forKey: .several)) ?? false
        entry = try? c.decodeIfPresent(Int.self, forKey: .entry)
        trust = (try? c.decodeIfPresent(Bool.self, forKey: .trust)) ?? false
    }
}

extension DialogScreen.Option: Decodable {
    private enum Key: String, CodingKey {
        case n, label, field, amend
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        n = try c.decode(Int.self, forKey: .n)
        label = try c.decode(String.self, forKey: .label)
        field = (try? c.decodeIfPresent(Bool.self, forKey: .field)) ?? false
        amend = (try? c.decodeIfPresent(Bool.self, forKey: .amend)) ?? false
    }
}

extension DeviceMessage {
    /// The most a `say` carries, in UTF-8 bytes.
    public static let sayLimitBytes = 16 * 1024
    /// The most the text of a `choose` carries, in UTF-8 bytes.
    public static let fieldLimitBytes = 4 * 1024

    /// A prompt as the host takes it: trimmed (a byte order mark too, as JavaScript's `trim` does), line endings and
    /// the line and paragraph separators as `\n`, control characters other than newline and tab dropped. Atelier's
    /// schema refuses the rest, and a refused message reads on the phone as one Atelier doesn't understand.
    public static func sayText(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
        let kept = String(String.UnicodeScalarView(normalized.unicodeScalars.filter {
            $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control
        }))
        return kept.trimmingCharacters(in: trimmed)
    }

    /// What JavaScript's `trim` takes off both ends: whitespace, line ends and the byte order mark.
    private static let trimmed = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))

    /// The text of a `choose` as the host takes it: one line (newlines and tabs become spaces, other control
    /// characters are dropped), trimmed.
    public static func fieldText(_ text: String) -> String {
        let spaced = String(String.UnicodeScalarView(text.unicodeScalars.compactMap { scalar in
            if ["\n", "\r", "\t", "\u{2028}", "\u{2029}"].contains(scalar) { return " " }
            return scalar.properties.generalCategory == .control ? nil : scalar
        }))
        return spaced.trimmingCharacters(in: trimmed)
    }
}
