import Foundation

/// What fills a Claude session's context, as Claude Code itself counts it (the same numbers as `/context`), from a
/// private copy of the session the computer analyses (protocol §6.2 `context`): names and token counts only. A part
/// missing or malformed reads as empty, never as a failed report.
public struct ContextReport: Sendable, Equatable, Decodable {
    public struct Row: Sendable, Equatable, Decodable {
        public let name: String
        public let tokens: Int
    }

    /// The five groups, in tokens.
    public struct Groups: Sendable, Equatable, Decodable {
        public var system = 0, messages = 0, mcp = 0, memory = 0, skills = 0

        init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            system = c.count(.system)
            messages = c.count(.messages)
            mcp = c.count(.mcp)
            memory = c.count(.memory)
            skills = c.count(.skills)
        }

        private enum CodingKeys: String, CodingKey { case system, messages, mcp, memory, skills }
    }

    /// A connected MCP server: what it costs now, how many of its tools are loaded, how many wait outside.
    public struct Server: Sendable, Equatable, Decodable {
        public let name: String
        public let scope: String?
        public let inContext: Int
        public let loaded: Int
        public let deferred: Int
        public let deferredTokens: Int

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            scope = try? c.decodeIfPresent(String.self, forKey: .scope)
            inContext = c.count(.inContext)
            loaded = c.count(.loaded)
            deferred = c.count(.deferred)
            deferredTokens = c.count(.deferredTokens)
        }

        private enum CodingKeys: String, CodingKey { case name, scope, inContext, loaded, deferred, deferredTokens }
    }

    /// A CLAUDE.md file or auto memory, by its file name; `type`: Project, User, Local, AutoMem, Managed.
    public struct MemoryFile: Sendable, Equatable, Decodable {
        public let name: String
        public let type: String
        public let tokens: Int
    }

    /// Skills or agents from one source (built-in, user, project, plugin…), counted together.
    public struct Skills: Sendable, Equatable, Decodable {
        public let kind: String
        public let source: String
        public let plugin: String?
        public let count: Int
        public let tokens: Int
    }

    /// Tool calls with their results (the five largest by tool), the prompts, the replies and the rest.
    public struct Messages: Sendable, Equatable, Decodable {
        public var tools: [Row] = []
        public var otherTools = 0, toolsTotal = 0, user = 0, assistant = 0, attachments = 0, other = 0

        init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tools = c.rows(.tools)
            otherTools = c.count(.otherTools)
            toolsTotal = c.count(.toolsTotal)
            user = c.count(.user)
            assistant = c.count(.assistant)
            attachments = c.count(.attachments)
            other = c.count(.other)
        }

        private enum CodingKeys: String, CodingKey {
            case tools, otherTools, toolsTotal, user, assistant, attachments, other
        }
    }

    /// When it was analysed, ms since 1970.
    public let at: Double
    public let model: String?
    public let total: Int
    public let max: Int
    /// The total where auto-compact runs; nil while it is off.
    public let autoCompactAt: Int?
    /// Kept free for auto-compact.
    public let buffer: Int
    public let free: Int
    /// The copy read the session's conversation; false: analysed without it, Messages not counted.
    public let resumed: Bool
    public let groups: Groups
    /// The System group's parts.
    public let system: [Row]
    /// MCP tools and built-in tools waiting outside the context until Claude searches for them.
    public let deferredMCP: Int
    public let deferredSystem: Int
    public let servers: [Server]
    /// Servers not connected: they cost nothing.
    public let offline: Int
    public let memory: [MemoryFile]
    public let skills: [Skills]
    public let messages: Messages

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = (try? c.decode(Double.self, forKey: .at)) ?? 0
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        total = c.count(.total)
        max = c.count(.max)
        autoCompactAt = try? c.decodeIfPresent(Int.self, forKey: .autoCompactAt)
        buffer = c.count(.buffer)
        free = c.count(.free)
        resumed = (try? c.decode(Bool.self, forKey: .resumed)) ?? true
        groups = (try? c.decode(Groups.self, forKey: .groups)) ?? Groups()
        system = c.rows(.system)
        let deferred = try? c.nestedContainer(keyedBy: DeferredKeys.self, forKey: .deferred)
        deferredMCP = deferred?.count(.mcp) ?? 0
        deferredSystem = deferred?.count(.system) ?? 0
        servers = (try? c.decodeIfPresent(Lossy<Server>.self, forKey: .servers))?.items ?? []
        offline = c.count(.offline)
        memory = (try? c.decodeIfPresent(Lossy<MemoryFile>.self, forKey: .memory))?.items ?? []
        skills = (try? c.decodeIfPresent(Lossy<Skills>.self, forKey: .skills))?.items ?? []
        messages = (try? c.decode(Messages.self, forKey: .messages)) ?? Messages()
    }

    private enum CodingKeys: String, CodingKey {
        case at, model, total, max, autoCompactAt, buffer, free, resumed, groups, system, deferred, servers, offline,
             memory, skills, messages
    }

    private enum DeferredKeys: String, CodingKey { case mcp, system }
}

/// How far the computer's analysis has gone (protocol §6.1 `contextStep`).
public struct ContextStep: Sendable, Equatable {
    public enum Phase: String, Sendable {
        /// The private copy of the session is starting.
        case start
        /// Its MCP servers are connecting, `connected` of `total`.
        case mcp
        /// Its tokens are being counted.
        case count
    }

    public let phase: Phase
    public let connected: Int?
    public let total: Int?

    public init(phase: Phase, connected: Int? = nil, total: Int? = nil) {
        self.phase = phase
        self.connected = connected
        self.total = total
    }
}

private extension KeyedDecodingContainer {
    /// A token count: a missing, negative or malformed one is 0.
    func count(_ key: Key) -> Int {
        Swift.max((try? decodeIfPresent(Int.self, forKey: key)) ?? 0, 0)
    }

    func rows(_ key: Key) -> [ContextReport.Row] {
        (try? decodeIfPresent(Lossy<ContextReport.Row>.self, forKey: key))?.items ?? []
    }
}
