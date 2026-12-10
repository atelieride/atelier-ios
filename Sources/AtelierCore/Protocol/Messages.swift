import Foundation

/// Host → device application messages (protocol §6.1). Unknown fields are ignored and unknown message types kept as
/// `.unknown`, so a newer host keeps working with this app.
public enum HostMessage: Sendable, Equatable {
    case welcome(host: HostInfo, room: String?)
    case denied(DenialReason)
    /// `features`: nil from a computer older than them.
    case state(projects: [Project], sessions: [Session], resumables: [Resumable], features: HostFeatures? = nil)
    /// A project's sidebar arrangement; nil while Atelier has never shown it with iPhone access on.
    case layout(project: String, layout: Layout?)
    case usage(accounts: [Account])
    /// How Atelier looks on the computer: its theme, terminals and every theme's colors (absent from earlier hosts).
    case look(ComputerLook)
    case snapshot(id: String, cols: Int, rows: Int, data: String)
    case output(id: String, data: String)
    case size(id: String, cols: Int, rows: Int)
    case exit(id: String)
    /// `image`: the reference to an image the computer now keeps, answering `image` (protocol §6.2).
    case ok(rid: Int, image: String? = nil)
    case created(rid: Int, id: String)
    /// `rid` is absent when the failed message had none (input to a terminal that isn't attached).
    case error(rid: Int?, code: ErrorCode, message: String)
    case bye(ByeReason)
    /// A page of a followed conversation, or the entries added or changed since (§6.6).
    case chat(ChatUpdate)
    /// The dialog at the bottom of a session's screen, answering `readDialog`.
    case dialog(rid: Int, screen: DialogScreen)
    /// How far an `analyzeContext` has gone, then its answer: what fills the session's context.
    case contextStep(rid: Int, id: String, step: ContextStep)
    case context(rid: Int, id: String, report: ContextReport)
    /// A project's changed files, answering `listChanges`.
    case changes(rid: Int, list: ChangeList)
    /// One changed file's diff, answering `readDiff`.
    case diff(rid: Int, diff: FileDiff)
    /// Voice mode as the computer shows it, wherever it runs; nil once it is off (§6.7).
    case voice(VoiceView?)
    /// What this phone's ears and mouth are to do, while it has the voice (§6.7).
    case speech(SpeechCommand)
    /// A message type this version doesn't know, or a voice message it can't read (a speech command a phone must
    /// refuse is no command: it never ends the link).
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
        case t, host, room, reason, projects, sessions, resumables, project, layout, accounts, id, cols, rows, data,
             rid, code, message, features, image, phase, connected, total, report, view, c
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
                          sessions: try c.decode([Session].self, forKey: .sessions),
                          resumables: (try? c.decodeIfPresent(Lossy<Resumable>.self, forKey: .resumables))?.items ?? [],
                          features: try? c.decodeIfPresent(HostFeatures.self, forKey: .features))
        case "layout":
            // A layout this version can't read at all counts as none: the project shows as one group.
            self = .layout(project: try c.decode(String.self, forKey: .project),
                           layout: try? c.decodeIfPresent(Layout.self, forKey: .layout))
        case "usage":
            self = .usage(accounts: (try? c.decodeIfPresent(Lossy<Account>.self, forKey: .accounts))?.items ?? [])
        case "look":
            // The message's own fields are the look's.
            self = .look(try ComputerLook(from: decoder))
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
            self = .ok(rid: try c.decode(Int.self, forKey: .rid),
                       image: try? c.decodeIfPresent(String.self, forKey: .image))
        case "created":
            self = .created(rid: try c.decode(Int.self, forKey: .rid), id: try c.decode(String.self, forKey: .id))
        case "error":
            self = .error(rid: try c.decodeIfPresent(Int.self, forKey: .rid),
                          code: ErrorCode(try c.decode(String.self, forKey: .code)),
                          message: try c.decodeIfPresent(String.self, forKey: .message) ?? "")
        case "bye":
            self = .bye(ByeReason(try c.decode(String.self, forKey: .reason)))
        case "chat":
            self = .chat(try ChatUpdate(from: decoder))
        case "dialog":
            self = .dialog(rid: try c.decode(Int.self, forKey: .rid), screen: try DialogScreen(from: decoder))
        case "contextStep":
            // A phase this version doesn't know shows as the copy still starting.
            let phase = (try? c.decode(String.self, forKey: .phase)).flatMap(ContextStep.Phase.init(rawValue:))
            self = .contextStep(rid: try c.decode(Int.self, forKey: .rid), id: try c.decode(String.self, forKey: .id),
                                step: ContextStep(phase: phase ?? .start,
                                                  connected: try? c.decodeIfPresent(Int.self, forKey: .connected),
                                                  total: try? c.decodeIfPresent(Int.self, forKey: .total)))
        case "context":
            self = .context(rid: try c.decode(Int.self, forKey: .rid), id: try c.decode(String.self, forKey: .id),
                            report: try c.decode(ContextReport.self, forKey: .report))
        case "voice":
            if let view = try? c.decodeIfPresent(VoiceView.self, forKey: .view) {
                self = .voice(view)
            } else if (try? c.decodeNil(forKey: .view)) == true {
                self = .voice(nil)
            } else {
                self = .unknown(type: type)
            }
        case "speech":
            self = (try? c.decode(SpeechCommand.self, forKey: .c)).map(HostMessage.speech) ?? .unknown(type: type)
        case "changes":
            // The message's own fields are the list's.
            self = .changes(rid: try c.decode(Int.self, forKey: .rid), list: try ChangeList(from: decoder))
        case "diff":
            self = .diff(rid: try c.decode(Int.self, forKey: .rid), diff: try FileDiff(from: decoder))
        default:
            self = .unknown(type: type)
        }
    }
}

/// Device → host application messages (protocol §6.2).
public enum DeviceMessage: Sendable, Equatable {
    /// `fit`: a Claude session an Atelier window shows keeps the window's size; the device shows it fitted. Sent only
    /// to a host that answered `follow`.
    case attach(rid: Int, id: String, cols: Int, rows: Int, fit: Bool = false)
    case detach(id: String)
    case input(id: String, data: String)
    case resize(id: String, cols: Int, rows: Int)
    case create(rid: Int, project: String, kind: SessionKind, place: String? = nil, account: String? = nil)
    case answer(rid: Int, id: String, wait: String, choice: PermissionChoice)
    /// `""` gives back the automatic name.
    case rename(rid: Int, id: String, name: String)
    case close(rid: Int, id: String)
    case resume(rid: Int, id: String)
    case dismiss(rid: Int, id: String)
    /// nil unregisters this device.
    case push(rid: Int, registration: PushRegistration?)
    /// This device forgets the computer: the computer removes it too, answers `ok`, then says `bye` `revoked`.
    case unpair(rid: Int)
    /// A new workspace in a project, only where Atelier has workspaces on; nil (or blank) takes Atelier's default name
    /// ("Workspace N").
    case workspace(rid: Int, project: String, name: String? = nil)
    /// A new activity in a workspace, only while Atelier has activities on; nil (or blank) takes "New activity".
    case activity(rid: Int, project: String, workspace: String, name: String? = nil)
    /// Renames a workspace or an activity (1…60 characters).
    case renamePlace(rid: Int, project: String, place: String, name: String)
    /// Moves a session, terminal or resumable into a workspace or activity of its own project.
    case move(rid: Int, id: String, place: String)
    /// Closes a workspace or an activity as its Close… does on the computer: what is in it moves to the workspace
    /// above (an activity's: to its workspace), or stops.
    case closePlace(rid: Int, project: String, place: String, sessions: PlaceClosing = .move)
    /// Opens a listed project's window on the computer (one already open comes to the front).
    case openWindow(rid: Int, project: String)
    /// Closes a project's window on the computer. `sessions` answers the computer's question about what is still
    /// busy in it; nil lets the computer do what its setting says.
    case closeWindow(rid: Int, project: String, sessions: WindowClosing? = nil)
    /// Receive a Claude session's conversation; `before` asks for the page older than that entry.
    case follow(rid: Int, id: String, before: Int? = nil)
    case unfollow(id: String)
    /// Types a prompt into Claude's prompt on the computer and sends it; `images` are references from `image`
    /// answers, pasted before the text in this order.
    case say(rid: Int, id: String, text: String, images: [String] = [])
    /// Interrupts Claude (Esc) while it works.
    case stop(rid: Int, id: String)
    /// Closes the menu at the bottom of the session's screen.
    case escape(rid: Int, id: String)
    /// Reads the dialog at the bottom of the session's screen (wire type `dialog`).
    case readDialog(rid: Int, id: String)
    /// Chooses option `n` of the dialog shown under `ask`; `label` guards against a dialog that changed.
    case choose(rid: Int, id: String, ask: String, n: Int, label: String, text: String? = nil)
    /// Hands the computer an image for a terminal, for a `say` or a `paste` of it: `data` is its bytes in base64url.
    case image(rid: Int, id: String, kind: ImageKind, data: String)
    /// Pastes an image the computer keeps into an attached terminal, as Atelier's own Paste does.
    case paste(rid: Int, id: String, image: String)
    /// Asks what fills a Claude session's context (wire type `context`): `contextStep`s while the computer analyses a
    /// private copy of it, then `context`.
    case analyzeContext(rid: Int, id: String)
    /// Takes the voice to a Claude session, with this phone as its ears and mouth (§6.7); `resume`: the same voice,
    /// back after this phone's connection dropped.
    case voiceStart(rid: Int, id: String, resume: Bool = false)
    /// Ends the voice this phone has.
    case voiceStop
    case voiceMute(Bool)
    /// Hold to talk: the microphone opens while held, even muted.
    case voiceHold(Bool)
    /// Stops the voice mid-sentence, as a tap on the computer's voice view does.
    case voiceHush
    /// Chooses option `n` of the dialog the voice view shows under `key`.
    case voiceChoose(n: Int, key: VoiceDialogKey)
    /// What this phone's ears and mouth did.
    case speech(SpeechEvent)
    /// Asks for a project's changed files (wire type `changes`); a project without an open window is refused.
    case listChanges(rid: Int, project: String)
    /// Asks for one changed file's diff (wire type `diff`), named by the `key` a `changes` gave.
    case readDiff(rid: Int, project: String, key: String)

    /// The longest name `rename`, `renamePlace`, `workspace` and `activity` take. Counted in UTF-16 code units, as the
    /// host's JavaScript counts a string's length, so a name the host accepts is never cut there.
    public static let nameLimit = 60

    /// A name cut to `nameLimit`, between characters.
    static func limitedName(_ name: String) -> String {
        var out = ""
        for character in name {
            if out.utf16.count + character.utf16.count > nameLimit { break }
            out.append(character)
        }
        return out
    }

    /// A new place's name as sent: trimmed and cut to `nameLimit`; nil when blank, so the host picks its default.
    static func placeName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return limitedName(trimmed)
    }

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
        case .answer: "answer"
        case .rename: "rename"
        case .close: "close"
        case .resume: "resume"
        case .dismiss: "dismiss"
        case .push: "push"
        case .unpair: "unpair"
        case .workspace: "workspace"
        case .activity: "activity"
        case .renamePlace: "renamePlace"
        case .move: "move"
        case .closePlace: "closePlace"
        case .openWindow: "openWindow"
        case .closeWindow: "closeWindow"
        case .follow: "follow"
        case .unfollow: "unfollow"
        case .say: "say"
        case .stop: "stop"
        case .escape: "escape"
        case .readDialog: "dialog"
        case .choose: "choose"
        case .image: "image"
        case .paste: "paste"
        case .analyzeContext: "context"
        case .voiceStart: "voiceStart"
        case .voiceStop: "voiceStop"
        case .voiceMute: "voiceMute"
        case .voiceHold: "voiceHold"
        case .voiceHush: "voiceHush"
        case .voiceChoose: "voiceChoose"
        case .speech: "speech"
        case .listChanges: "changes"
        case .readDiff: "diff"
        }
    }
}

/// What happens to the rows of a workspace or an activity that closes.
public enum PlaceClosing: String, Sendable, Hashable, Encodable {
    /// They go to the workspace above (an activity's: to its workspace). Nothing stops.
    case move
    /// Its sessions and terminals stop; its Claude sessions wait under Resume.
    case stop
}

/// What happens to what is still busy in a window that closes.
public enum WindowClosing: String, Sendable, Hashable, Encodable {
    /// It keeps running on the computer with the window closed.
    case keep
    /// It stops; its Claude sessions wait under Resume.
    case stop
}

/// What `push` registers (protocol §6.2, §7).
public struct PushRegistration: Sendable, Hashable {
    /// The APNs device token, hex.
    public var token: String
    public var environment: PushEnvironment
    /// The device's push key for this host, base64url.
    public var key: String

    public init(token: String, environment: PushEnvironment, key: String) {
        self.token = token
        self.environment = environment
        self.key = key
    }
}

extension DeviceMessage: Encodable {
    private enum Key: String, CodingKey {
        case t, rid, id, cols, rows, data, project, kind, place, account, wait, choice, name, token, env, key, workspace,
             sessions, fit, before, text, ask, n, label, images, image, type, resume, muted, on, e
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(type, forKey: .t)
        switch self {
        case .attach(let rid, let id, let cols, let rows, let fit):
            let size = TerminalSize(cols: cols, rows: rows).clamped
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            try c.encode(size.cols, forKey: .cols)
            try c.encode(size.rows, forKey: .rows)
            // Sent only when true: the host refuses `fit: false`.
            if fit { try c.encode(true, forKey: .fit) }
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
        case .create(let rid, let project, let kind, let place, let account):
            try c.encode(rid, forKey: .rid)
            try c.encode(project, forKey: .project)
            try c.encode(kind, forKey: .kind)
            try c.encodeIfPresent(place, forKey: .place)
            // An account applies to Claude sessions only.
            if kind == .claude { try c.encodeIfPresent(account, forKey: .account) }
        case .answer(let rid, let id, let wait, let choice):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            try c.encode(wait, forKey: .wait)
            try c.encode(choice, forKey: .choice)
        case .rename(let rid, let id, let name):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            try c.encode(Self.limitedName(name), forKey: .name)
        case .close(let rid, let id), .resume(let rid, let id), .dismiss(let rid, let id):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
        case .unpair(let rid):
            try c.encode(rid, forKey: .rid)
        case .push(let rid, let registration):
            try c.encode(rid, forKey: .rid)
            if let registration {
                try c.encode(registration.token, forKey: .token)
                try c.encode(registration.environment, forKey: .env)
                try c.encode(registration.key, forKey: .key)
            } else {
                try c.encodeNil(forKey: .token)
            }
        case .workspace(let rid, let project, let name):
            try c.encode(rid, forKey: .rid)
            try c.encode(project, forKey: .project)
            try c.encodeIfPresent(Self.placeName(name), forKey: .name)
        case .activity(let rid, let project, let workspace, let name):
            try c.encode(rid, forKey: .rid)
            try c.encode(project, forKey: .project)
            try c.encode(workspace, forKey: .workspace)
            try c.encodeIfPresent(Self.placeName(name), forKey: .name)
        case .renamePlace(let rid, let project, let place, let name):
            try c.encode(rid, forKey: .rid)
            try c.encode(project, forKey: .project)
            try c.encode(place, forKey: .place)
            try c.encode(Self.limitedName(name.trimmingCharacters(in: .whitespacesAndNewlines)), forKey: .name)
        case .move(let rid, let id, let place):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            try c.encode(place, forKey: .place)
        case .closePlace(let rid, let project, let place, let sessions):
            try c.encode(rid, forKey: .rid)
            try c.encode(project, forKey: .project)
            try c.encode(place, forKey: .place)
            try c.encode(sessions, forKey: .sessions)
        case .openWindow(let rid, let project):
            try c.encode(rid, forKey: .rid)
            try c.encode(project, forKey: .project)
        case .closeWindow(let rid, let project, let sessions):
            try c.encode(rid, forKey: .rid)
            try c.encode(project, forKey: .project)
            try c.encodeIfPresent(sessions, forKey: .sessions)
        case .follow(let rid, let id, let before):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            try c.encodeIfPresent(before, forKey: .before)
        case .unfollow(let id):
            try c.encode(id, forKey: .id)
        case .say(let rid, let id, let text, let images):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            try c.encode(text, forKey: .text)
            // Left out without images: the `say` an Atelier from before images knows.
            if !images.isEmpty { try c.encode(images, forKey: .images) }
        case .stop(let rid, let id), .escape(let rid, let id), .readDialog(let rid, let id),
             .analyzeContext(let rid, let id):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
        case .listChanges(let rid, let project):
            try c.encode(rid, forKey: .rid)
            try c.encode(project, forKey: .project)
        case .readDiff(let rid, let project, let key):
            try c.encode(rid, forKey: .rid)
            try c.encode(project, forKey: .project)
            try c.encode(key, forKey: .key)
        case .choose(let rid, let id, let ask, let n, let label, let text):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            try c.encode(ask, forKey: .ask)
            try c.encode(n, forKey: .n)
            try c.encode(label, forKey: .label)
            try c.encodeIfPresent(text, forKey: .text)
        case .image(let rid, let id, let kind, let data):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            try c.encode(kind, forKey: .type)
            try c.encode(data, forKey: .data)
        case .paste(let rid, let id, let image):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            try c.encode(image, forKey: .image)
        case .voiceStart(let rid, let id, let resume):
            try c.encode(rid, forKey: .rid)
            try c.encode(id, forKey: .id)
            // Sent only when true: the computer refuses `resume: false`.
            if resume { try c.encode(true, forKey: .resume) }
        case .voiceStop, .voiceHush:
            break
        case .voiceMute(let muted):
            try c.encode(muted, forKey: .muted)
        case .voiceHold(let on):
            try c.encode(on, forKey: .on)
        case .voiceChoose(let n, let key):
            try c.encode(n, forKey: .n)
            try c.encode(key, forKey: .key)
        case .speech(let event):
            try c.encode(event, forKey: .e)
        }
    }
}
