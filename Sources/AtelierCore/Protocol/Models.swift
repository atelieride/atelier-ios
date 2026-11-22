import Foundation

/// A project the host lists (protocol §6.1). `id` is opaque: the device never sees paths.
public struct Project: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// The project's window color, 1…8 (Aurora's `--ws-1…8`); nil when project colors are off.
    public var color: Int?
    /// Whether its window is open.
    public var open: Bool

    public init(id: String, name: String, color: Int?, open: Bool) {
        self.id = id
        self.name = name
        self.color = color
        self.open = open
    }

    private enum CodingKeys: String, CodingKey { case id, name, color, open }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        // A color this version doesn't know is no color.
        let raw = try? c.decodeIfPresent(Int.self, forKey: .color)
        color = raw.flatMap { (1...8).contains($0) ? $0 : nil }
        open = try c.decodeIfPresent(Bool.self, forKey: .open) ?? false
    }
}

/// What Atelier shows for a session.
public enum SessionState: Sendable, Hashable, Codable {
    case idle, running, waiting, done, error
    /// A state this version doesn't know; shown as neutral.
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "idle": self = .idle
        case "running": self = .running
        case "waiting": self = .waiting
        case "done": self = .done
        case "error": self = .error
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .idle: "idle"
        case .running: "running"
        case .waiting: "waiting"
        case .done: "done"
        case .error: "error"
        case .unknown(let value): value
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum WaitingFor: Sendable, Hashable, Codable {
    case permission, question
    case other(String)

    public init(from decoder: any Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "permission": self = .permission
        case "question": self = .question
        case let other: self = .other(other)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .permission: try container.encode("permission")
        case .question: try container.encode("question")
        case .other(let value): try container.encode(value)
        }
    }
}

/// A terminal Atelier shows in a listed project (protocol §6.1).
public struct Session: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var project: String
    public var title: String
    /// A Claude Code session, as opposed to a plain terminal.
    public var claude: Bool
    public var state: SessionState
    /// Present only while waiting.
    public var waitingFor: WaitingFor?
    /// Milliseconds since 1970.
    public var createdAt: Double

    public init(id: String, project: String, title: String, claude: Bool, state: SessionState,
                waitingFor: WaitingFor? = nil, createdAt: Double) {
        self.id = id
        self.project = project
        self.title = title
        self.claude = claude
        self.state = state
        self.waitingFor = waitingFor
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey { case id, project, title, claude, state, waitingFor, createdAt }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        project = try c.decode(String.self, forKey: .project)
        title = try c.decode(String.self, forKey: .title)
        claude = try c.decodeIfPresent(Bool.self, forKey: .claude) ?? false
        state = try c.decode(SessionState.self, forKey: .state)
        waitingFor = try? c.decodeIfPresent(WaitingFor.self, forKey: .waitingFor)
        createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    }
}

/// `welcome.host`.
public struct HostInfo: Codable, Sendable, Hashable {
    public var name: String
    public var platform: String?

    public init(name: String, platform: String?) {
        self.name = name
        self.platform = platform
    }
}

/// What `create` starts (protocol §6.2).
public enum SessionKind: String, Codable, Sendable, Hashable, CaseIterable {
    case claude
    case terminal
}

public struct TerminalSize: Sendable, Hashable, Codable, CustomStringConvertible {
    public var cols: Int
    public var rows: Int

    public init(cols: Int, rows: Int) {
        self.cols = cols
        self.rows = rows
    }

    /// The protocol's range for both, 2…1000.
    public var clamped: TerminalSize {
        TerminalSize(cols: min(max(cols, 2), 1000), rows: min(max(rows, 2), 1000))
    }

    public var description: String { "\(cols)×\(rows)" }
}
