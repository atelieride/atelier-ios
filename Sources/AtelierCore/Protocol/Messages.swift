import Foundation

/// Host → device application messages (protocol §6.1). Unknown fields are ignored and unknown message types kept as
/// `.unknown`, so a newer host keeps working with this app.
public enum HostMessage: Sendable, Equatable {
    case welcome(host: HostInfo, room: String?)
    case denied(DenialReason)
    case state(projects: [Project], sessions: [Session])
    case snapshot(id: String, cols: Int, rows: Int, data: String)
    case output(id: String, data: String)
    case size(id: String, cols: Int, rows: Int)
    case exit(id: String)
    case ok(rid: Int)
    case created(rid: Int, id: String)
    /// `rid` is absent when the failed message had none (input to a terminal that isn't attached).
    case error(rid: Int?, code: ErrorCode, message: String)
    case bye(ByeReason)
    case unknown(type: String)

    public enum DenialReason: Sendable, Hashable {
        case declined, expired, unknownDevice, disabled
        case other(String)

        init(_ raw: String) {
            switch raw {
            case "declined": self = .declined
            case "expired": self = .expired
            case "unknown-device": self = .unknownDevice
            case "disabled": self = .disabled
            default: self = .other(raw)
            }
        }
    }

    public enum ByeReason: Sendable, Hashable {
        case revoked, disabled, quitting
        case other(String)

        init(_ raw: String) {
            switch raw {
            case "revoked": self = .revoked
            case "disabled": self = .disabled
            case "quitting": self = .quitting
            default: self = .other(raw)
            }
        }
    }

    public enum ErrorCode: Sendable, Hashable {
        case notFound, invalid, busy, failed
        case other(String)

        init(_ raw: String) {
            switch raw {
            case "not-found": self = .notFound
            case "invalid": self = .invalid
            case "busy": self = .busy
            case "failed": self = .failed
            default: self = .other(raw)
            }
        }
    }

    public static func decode(_ data: Data) throws -> HostMessage {
        try JSONDecoder().decode(HostMessage.self, from: data)
    }
}

extension HostMessage: Decodable {
    private enum Key: String, CodingKey {
        case t, host, room, reason, projects, sessions, id, cols, rows, data, rid, code, message
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let type = try c.decode(String.self, forKey: .t)
        switch type {
        case "welcome":
            self = .welcome(host: try c.decode(HostInfo.self, forKey: .host),
                            room: try c.decodeIfPresent(String.self, forKey: .room))
        case "denied":
            self = .denied(DenialReason(try c.decode(String.self, forKey: .reason)))
        case "state":
            self = .state(projects: try c.decode([Project].self, forKey: .projects),
                          sessions: try c.decode([Session].self, forKey: .sessions))
        case "snapshot":
            self = .snapshot(id: try c.decode(String.self, forKey: .id), cols: try c.decode(Int.self, forKey: .cols),
                             rows: try c.decode(Int.self, forKey: .rows), data: try c.decode(String.self, forKey: .data))
        case "out":
            self = .output(id: try c.decode(String.self, forKey: .id), data: try c.decode(String.self, forKey: .data))
        case "size":
            self = .size(id: try c.decode(String.self, forKey: .id), cols: try c.decode(Int.self, forKey: .cols),
                         rows: try c.decode(Int.self, forKey: .rows))
        case "exit":
            self = .exit(id: try c.decode(String.self, forKey: .id))
        case "ok":
            self = .ok(rid: try c.decode(Int.self, forKey: .rid))
        case "created":
            self = .created(rid: try c.decode(Int.self, forKey: .rid), id: try c.decode(String.self, forKey: .id))
        case "error":
            self = .error(rid: try c.decodeIfPresent(Int.self, forKey: .rid),
                          code: ErrorCode(try c.decode(String.self, forKey: .code)),
                          message: try c.decodeIfPresent(String.self, forKey: .message) ?? "")
        case "bye":
            self = .bye(ByeReason(try c.decode(String.self, forKey: .reason)))
        default:
            self = .unknown(type: type)
        }
    }
}

/// Device → host application messages (protocol §6.2).
public enum DeviceMessage: Sendable, Equatable {
    case attach(rid: Int, id: String, cols: Int, rows: Int)
    case detach(id: String)
    case input(id: String, data: String)
    case resize(id: String, cols: Int, rows: Int)
    case create(rid: Int, project: String, kind: SessionKind)

    /// The largest `data` of one `input` message, in UTF-8 bytes. JSON escaping grows a control character to six
    /// bytes (`\u001b`), so 8 KiB of input stays under the protocol's 64 KiB per message in every case.
    public static let inputChunkBytes = 8 * 1024

    /// Typed or pasted text as `input` messages, split between characters when long.
    public static func input(id: String, text: String) -> [DeviceMessage] {
        var messages: [DeviceMessage] = []
        var chunk = ""
        var chunkBytes = 0
        for character in text {
            let bytes = character.utf8.count
            if chunkBytes + bytes > inputChunkBytes, !chunk.isEmpty {
                messages.append(.input(id: id, data: chunk))
                chunk = ""
                chunkBytes = 0
            }
            chunk.append(character)
            chunkBytes += bytes
        }
        if !chunk.isEmpty { messages.append(.input(id: id, data: chunk)) }
        return messages
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// For logs: the message type only, never terminal content.
    public var type: String {
        switch self {
        case .attach: "attach"
        case .detach: "detach"
        case .input: "input"
        case .resize: "resize"
        case .create: "create"
        }
    }
}

extension DeviceMessage: Encodable {
    private enum Key: String, CodingKey { case t, rid, id, cols, rows, data, project, kind }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(type, forKey: .t)
        switch self {
        case .attach(let rid, let id, let cols, let rows):
            let size = TerminalSize(cols: cols, rows: rows).clamped
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            try c.encode(size.cols, forKey: .cols)
            try c.encode(size.rows, forKey: .rows)
        case .detach(let id):
            try c.encode(id, forKey: .id)
        case .input(let id, let data):
            try c.encode(id, forKey: .id)
            try c.encode(data, forKey: .data)
        case .resize(let id, let cols, let rows):
            let size = TerminalSize(cols: cols, rows: rows).clamped
            try c.encode(id, forKey: .id)
            try c.encode(size.cols, forKey: .cols)
            try c.encode(size.rows, forKey: .rows)
        case .create(let rid, let project, let kind):
            try c.encode(rid, forKey: .rid)
            try c.encode(project, forKey: .project)
            try c.encode(kind, forKey: .kind)
        }
    }
}
