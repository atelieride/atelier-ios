import Foundation

/// Voice mode as the computer shows it, wherever it runs (protocol §6.7 `VoiceView`): on this phone, on another one, or
/// on the computer itself. Every paired device gets it, so each can say where the voice is. Read leniently, as the
/// rest of the computer's state: a field this version doesn't know is ignored, one it can't read takes its default.
public struct VoiceView: Sendable, Equatable {
    public enum Phase: String, Sendable, Codable {
        case off, starting, listening, hearing, thinking, speaking
    }

    /// What the session is doing.
    public enum SessionState: String, Sendable, Codable {
        case working, idle, dialog, ended
    }

    /// The open permission or question, to answer by its option's number.
    public struct Dialog: Sendable, Equatable {
        public struct Option: Sendable, Equatable {
            public var n: Int
            public var label: String
            /// Choosing it asks for words (what to do instead).
            public var field: Bool

            public init(n: Int, label: String, field: Bool = false) {
                self.n = n
                self.label = label
                self.field = field
            }
        }

        /// `permission`, `plan`, `question` or `menu`.
        public var wait: String
        /// What the dialog is about: its header and each line of what it asks about.
        public var title: String
        /// The request's own question, a line apart from the title.
        public var question: String?
        /// The request as the voice reads it out.
        public var spoken: String?
        public var options: [Option]
        /// Several options may be chosen.
        public var several: Bool
        /// Names the dialog this view showed, for `voiceChoose`.
        public var key: VoiceDialogKey

        public init(wait: String, title: String, question: String? = nil, spoken: String? = nil, options: [Option],
                    several: Bool = false, key: VoiceDialogKey) {
            self.wait = wait
            self.title = title
            self.question = question
            self.spoken = spoken
            self.options = options
            self.several = several
            self.key = key
        }
    }

    public var phase: Phase
    /// The terminal of the Claude session the voice talks to; nil once it ended.
    public var id: String?
    /// The session's name.
    public var title: String
    public var muted: Bool
    public var state: SessionState
    /// The person's words of this exchange, live while they speak.
    public var you: String
    /// What the voice said, is saying and is about to say in this exchange.
    public var claude: String
    /// While the voice reads `claude` out: the clause it is saying now, in UTF-16 offsets into `claude` (empty
    /// between clauses). Absent once all of it has been heard.
    public var saying: Range<Int>?
    public var dialog: Dialog?
    /// A one-time notice: why voice mode ended on its own, that it moved, that something failed.
    public var error: String?
    /// Nothing said yet in this conversation: the screen shows its hints.
    public var firstRun: Bool
    /// The microphone has no echo canceller: the person interrupts the voice by tapping, not by talking over it.
    public var halfDuplex: Bool
    /// The computer's own voice took over in this exchange.
    public var fellBack: Bool
    /// The name of the paired device that hears and speaks for this conversation; nil when it is the computer.
    public var device: String?
    /// That device's connection dropped: the voice is silent and waits for it, for a while.
    public var paused: Bool

    public init(phase: Phase, id: String?, title: String, muted: Bool = false, state: SessionState = .idle, you: String = "",
                claude: String = "", saying: Range<Int>? = nil, dialog: Dialog? = nil, error: String? = nil,
                firstRun: Bool = false, halfDuplex: Bool = false, fellBack: Bool = false, device: String? = nil,
                paused: Bool = false) {
        self.phase = phase
        self.id = id
        self.title = title
        self.muted = muted
        self.state = state
        self.you = you
        self.claude = claude
        self.saying = saying
        self.dialog = dialog
        self.error = error
        self.firstRun = firstRun
        self.halfDuplex = halfDuplex
        self.fellBack = fellBack
        self.device = device
        self.paused = paused
    }
}

/// Which dialog a voice view showed: the wait it belongs to (nil when no hook wait explains it) and its page.
public struct VoiceDialogKey: Sendable, Hashable {
    public var ask: String?
    public var page: String

    public init(ask: String?, page: String) {
        self.ask = ask
        self.page = page
    }
}

extension VoiceDialogKey: Codable {
    private enum Key: String, CodingKey { case ask, page }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        ask = try c.decodeIfPresent(String.self, forKey: .ask)
        page = try c.decode(String.self, forKey: .page)
    }

    /// `ask` goes out as null when there is none: the computer wants the field.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        if let ask { try c.encode(ask, forKey: .ask) } else { try c.encodeNil(forKey: .ask) }
        try c.encode(page, forKey: .page)
    }
}

extension VoiceView: Codable {
    private enum Key: String, CodingKey {
        case phase, id, title, muted, state, you, claude, saying, dialog, error, firstRun, halfDuplex, fellBack, device,
             paused
    }

    private struct Saying: Codable {
        var from: Int
        var to: Int
    }

    private struct Device: Codable {
        var name: String
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        // A phase or a state this version doesn't know shows as listening, and as idle.
        phase = (try? c.decode(String.self, forKey: .phase)).flatMap(Phase.init(rawValue:)) ?? .listening
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        muted = (try? c.decodeIfPresent(Bool.self, forKey: .muted)) ?? false
        state = (try? c.decode(String.self, forKey: .state)).flatMap(SessionState.init(rawValue:)) ?? .idle
        you = (try? c.decodeIfPresent(String.self, forKey: .you)) ?? ""
        claude = (try? c.decodeIfPresent(String.self, forKey: .claude)) ?? ""
        // Within the words, whatever the computer says: the caption is drawn from it.
        let length = claude.utf16.count
        saying = (try? c.decodeIfPresent(Saying.self, forKey: .saying)).flatMap {
            0 <= $0.from && $0.from <= $0.to ? min($0.from, length)..<min($0.to, length) : nil
        }
        dialog = try? c.decodeIfPresent(Dialog.self, forKey: .dialog)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
        firstRun = (try? c.decodeIfPresent(Bool.self, forKey: .firstRun)) ?? false
        halfDuplex = (try? c.decodeIfPresent(Bool.self, forKey: .halfDuplex)) ?? false
        fellBack = (try? c.decodeIfPresent(Bool.self, forKey: .fellBack)) ?? false
        device = (try? c.decodeIfPresent(Device.self, forKey: .device))?.name
        paused = (try? c.decodeIfPresent(Bool.self, forKey: .paused)) ?? false
    }

    /// As the computer writes it: the optional marks only when on.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(phase, forKey: .phase)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(muted, forKey: .muted)
        try c.encode(state, forKey: .state)
        try c.encode(you, forKey: .you)
        try c.encode(claude, forKey: .claude)
        try c.encodeIfPresent(saying.map { Saying(from: $0.lowerBound, to: $0.upperBound) }, forKey: .saying)
        try c.encode(dialog, forKey: .dialog)
        try c.encode(error, forKey: .error)
        try c.encode(firstRun, forKey: .firstRun)
        if halfDuplex { try c.encode(true, forKey: .halfDuplex) }
        if fellBack { try c.encode(true, forKey: .fellBack) }
        try c.encodeIfPresent(device.map(Device.init(name:)), forKey: .device)
        if paused { try c.encode(true, forKey: .paused) }
    }
}

extension VoiceView.Dialog: Codable {
    private enum Key: String, CodingKey { case wait, title, question, spoken, options, several, key }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        wait = try c.decode(String.self, forKey: .wait)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        question = try? c.decodeIfPresent(String.self, forKey: .question)
        spoken = try? c.decodeIfPresent(String.self, forKey: .spoken)
        options = (try? c.decodeIfPresent(Lossy<Option>.self, forKey: .options))?.items ?? []
        several = (try? c.decodeIfPresent(Bool.self, forKey: .several)) ?? false
        key = try c.decode(VoiceDialogKey.self, forKey: .key)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(wait, forKey: .wait)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(question, forKey: .question)
        try c.encodeIfPresent(spoken, forKey: .spoken)
        try c.encode(options, forKey: .options)
        try c.encode(several, forKey: .several)
        try c.encode(key, forKey: .key)
    }
}

extension VoiceView.Dialog.Option: Codable {
    private enum Key: String, CodingKey { case n, label, field }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        n = try c.decode(Int.self, forKey: .n)
        label = try c.decode(String.self, forKey: .label)
        field = (try? c.decodeIfPresent(Bool.self, forKey: .field)) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(n, forKey: .n)
        try c.encode(label, forKey: .label)
        if field { try c.encode(true, forKey: .field) }
    }
}
