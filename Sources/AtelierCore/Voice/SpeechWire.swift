import Foundation

/// What the computer's voice mode tells this phone's ears and mouth to do: the commands of Atelier's speech helper
/// (protocol §6.7), carried in `speech` messages while this phone has the voice. They read as strictly as the helper
/// reads them: a command with a field it doesn't know, a value out of bounds, or a kind a phone never gets (the
/// helper's own life, dictation) is no command at all.
public enum SpeechCommand: Sendable, Equatable {
    /// Get the recognizer ready for `locale`, listening for `words` (names, the project's terms).
    case prepare(locale: String, words: [String])
    /// Open the microphone for voice mode: with echo cancellation or without (half duplex), and when an utterance
    /// ends.
    case start(voiceProcessing: Bool, eou: EndOfUtterance)
    /// Other words to listen for, while listening.
    case context(words: [String])
    case stop
    case cancel
    /// Closes the microphone for real while playback goes on; `send`: the sentence in progress goes out first (the
    /// release of hold-to-talk), otherwise its words are dropped.
    case mute(send: Bool)
    case unmute
    /// 16-bit signed little-endian mono PCM at `rate` for the speakers, part of reply `id`; `cue`: a short sound that
    /// plays at once on a lane of its own, over the voice.
    case play(id: String, pcm: Data, rate: Int, cue: Bool)
    /// Reply `id` has had all its audio.
    case playEnd(id: String)
    /// Silences the voice at once (a cue plays to its end).
    case stopPlayback
    /// `text` in the system voice, after what is queued (`voice`: a voice's id, empty for the default).
    case say(id: String, text: String, voice: String)
    /// The system voices there are, as one `voices` event.
    case voices

    /// The wire type.
    public var type: String {
        switch self {
        case .prepare: "prepare"
        case .start: "start"
        case .context: "context"
        case .stop: "stop"
        case .cancel: "cancel"
        case .mute: "mute"
        case .unmute: "unmute"
        case .play: "play"
        case .playEnd: "playEnd"
        case .stopPlayback: "stopPlayback"
        case .say: "say"
        case .voices: "voices"
        }
    }
}

/// When the silence after speech ends an utterance, in ms: `min` after words that end a sentence or a question,
/// `hang` after words that stop on one of `trailing` (a conjunction, a preposition, an article: the person is
/// thinking of how to go on), `max` otherwise.
public struct EndOfUtterance: Sendable, Equatable {
    public var min: Int
    public var max: Int
    public var hang: Int?
    public var trailing: [String]?

    public init(min: Int, max: Int, hang: Int? = nil, trailing: [String]? = nil) {
        self.min = min
        self.max = max
        self.hang = hang
        self.trailing = trailing
    }
}

/// What this phone's ears and mouth did, as the speech helper reports it (protocol §6.7). Levels never cross the
/// relay: the phone draws its own.
public enum SpeechEvent: Sendable, Equatable {
    /// The recognizer is ready for `locale`.
    case ready(locale: String)
    /// The microphone is open and heard.
    case listening
    /// The microphone in use, its rate, and whether echo cancellation is on.
    case mic(device: String, rate: Double, voiceProcessing: Bool?)
    /// The words of the utterance in progress, as they come.
    case volatile(text: String)
    /// The capture ended (`cancelled`: by `cancel`).
    case stopped(cancelled: Bool)
    /// The speech model of `locale`: there, to download, impossible, or on its way (`progress` 0…1).
    case assets(locale: String, state: SpeechAssetState, progress: Double?)
    /// Speech began: the person is talking.
    case speechStart
    /// One spoken sentence, its words settled; `speechEnd` is when the speech ended (ms, the phone's own clock), and
    /// `finalizeMs` how long the words took to settle after that.
    case utterance(text: String, speechEnd: Double, finalizeMs: Double)
    case playing(id: String)
    case played(id: String)
    /// The microphone closed or opened again, by the app's command or by the system (a gesture, a call).
    case muted(Bool, by: SpeechMuteSource)
    case voices([SpeechVoice])
    /// Something failed; `locale` when it answers a `prepare` for that language.
    case error(code: SpeechErrorCode, text: String, locale: String?)

    public var type: String {
        switch self {
        case .ready: "ready"
        case .listening: "listening"
        case .mic: "mic"
        case .volatile: "volatile"
        case .stopped: "stopped"
        case .assets: "assets"
        case .speechStart: "speechStart"
        case .utterance: "utterance"
        case .playing: "playing"
        case .played: "played"
        case .muted: "muted"
        case .voices: "voices"
        case .error: "error"
        }
    }
}

public enum SpeechAssetState: String, Sendable, Codable {
    case installed, supported, unsupported, installing
}

public enum SpeechMuteSource: String, Sendable, Codable {
    case app, system
}

public enum SpeechErrorCode: String, Sendable, Codable {
    case micDenied = "mic-denied"
    case micLost = "mic-lost"
    case localeUnsupported = "locale-unsupported"
    case assetsMissing = "assets-missing"
    case busy
    case `internal`
}

public struct SpeechVoice: Sendable, Hashable, Codable {
    public var id: String
    public var name: String
    public var lang: String

    public init(id: String, name: String, lang: String) {
        self.id = id
        self.name = name
        self.lang = lang
    }
}

/// The helper protocol's bounds, as the computer checks them. Lengths count UTF-16 code units, as JavaScript does.
enum SpeechBounds {
    static let words = 100
    static let word = 100
    static let locale = 1...35
    static let id = 1...100
    /// A `play`'s base64, in characters.
    static let pcm = 64 * 1024
    static let text = 8000
    static let errorText = 500
    static let voice = 200
    static let rates: Set<Int> = [16000, 22050, 24000, 44100]
    static let silence = 50...5000
    static let hang = 50...8000
    static let trailingWords = 200
    static let trailingWord = 1...24

    static func length(_ s: String) -> Int { s.utf16.count }

    /// `text` cut to `limit` UTF-16 code units, between characters.
    static func cut(_ text: String, _ limit: Int) -> String {
        guard length(text) > limit else { return text }
        var out = ""
        for character in text {
            if length(out) + character.utf16.count > limit { break }
            out.append(character)
        }
        return out
    }

    /// A trailing word: lowercase letters and apostrophes, 1 to 24 of them.
    static func isTrailing(_ word: String) -> Bool {
        trailingWord.contains(word.unicodeScalars.count)
            && word.unicodeScalars.allSatisfy { $0 == "'" || $0.properties.generalCategory == .lowercaseLetter }
    }
}

/// Any key, so a reader sees every field a message has, the ones it doesn't know included.
struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init(_ stringValue: String) { self.stringValue = stringValue }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension SpeechCommand: Codable {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        func refuse(_ why: String) -> DecodingError {
            .dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: why))
        }
        /// The command has these fields and no others.
        func only(_ fields: Set<String>) throws {
            let extra = Set(c.allKeys.map(\.stringValue)).subtracting(fields).subtracting(["t"])
            if !extra.isEmpty { throw refuse("unknown fields \(extra.sorted())") }
        }
        func string(_ key: String, _ bounds: ClosedRange<Int>) throws -> String {
            let s = try c.decode(String.self, forKey: AnyKey(key))
            guard bounds.contains(SpeechBounds.length(s)) else { throw refuse("\(key) out of bounds") }
            return s
        }
        func words() throws -> [String] {
            let words = try c.decode([String].self, forKey: AnyKey("words"))
            guard words.count <= SpeechBounds.words, words.allSatisfy({ SpeechBounds.length($0) <= SpeechBounds.word }) else {
                throw refuse("words out of bounds")
            }
            return words
        }
        /// An optional field that may only be `true`.
        func onlyTrue(_ key: String) throws -> Bool {
            switch try c.decodeIfPresent(Bool.self, forKey: AnyKey(key)) {
            case nil: return false
            case true?: return true
            case false?: throw refuse("\(key) may only be true")
            }
        }
        let type = try c.decode(String.self, forKey: AnyKey("t"))
        switch type {
        case "prepare":
            try only(["locale", "words"])
            self = .prepare(locale: try string("locale", SpeechBounds.locale), words: try words())
        case "start":
            try only(["mode", "voiceProcessing", "eou"])
            guard try c.decodeIfPresent(String.self, forKey: AnyKey("mode")) == "voice" else {
                throw refuse("a phone only starts in voice mode")
            }
            self = .start(voiceProcessing: try c.decode(Bool.self, forKey: AnyKey("voiceProcessing")),
                          eou: try c.decode(EndOfUtterance.self, forKey: AnyKey("eou")))
        case "context":
            try only(["words"])
            self = .context(words: try words())
        case "stop", "cancel", "unmute", "stopPlayback", "voices":
            try only([])
            switch type {
            case "stop": self = .stop
            case "cancel": self = .cancel
            case "unmute": self = .unmute
            case "stopPlayback": self = .stopPlayback
            default: self = .voices
            }
        case "mute":
            try only(["send"])
            self = .mute(send: try onlyTrue("send"))
        case "play":
            try only(["id", "pcm", "rate", "cue"])
            let base64 = try string("pcm", 1...SpeechBounds.pcm)
            guard let pcm = Data(base64Encoded: base64) else { throw refuse("pcm is not base64") }
            let rate = try c.decode(Int.self, forKey: AnyKey("rate"))
            guard SpeechBounds.rates.contains(rate) else { throw refuse("rate \(rate)") }
            self = .play(id: try string("id", SpeechBounds.id), pcm: pcm, rate: rate, cue: try onlyTrue("cue"))
        case "playEnd":
            try only(["id"])
            self = .playEnd(id: try string("id", SpeechBounds.id))
        case "say":
            try only(["id", "text", "voice"])
            self = .say(id: try string("id", SpeechBounds.id), text: try string("text", 1...SpeechBounds.text),
                        voice: try string("voice", 0...SpeechBounds.voice))
        default:
            throw refuse("not a phone voice command: \(type)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(type, forKey: AnyKey("t"))
        switch self {
        case .prepare(let locale, let words):
            try c.encode(locale, forKey: AnyKey("locale"))
            try c.encode(words, forKey: AnyKey("words"))
        case .start(let voiceProcessing, let eou):
            try c.encode("voice", forKey: AnyKey("mode"))
            try c.encode(voiceProcessing, forKey: AnyKey("voiceProcessing"))
            try c.encode(eou, forKey: AnyKey("eou"))
        case .context(let words):
            try c.encode(words, forKey: AnyKey("words"))
        case .mute(let send):
            if send { try c.encode(true, forKey: AnyKey("send")) }
        case .play(let id, let pcm, let rate, let cue):
            try c.encode(id, forKey: AnyKey("id"))
            try c.encode(pcm.base64EncodedString(), forKey: AnyKey("pcm"))
            try c.encode(rate, forKey: AnyKey("rate"))
            if cue { try c.encode(true, forKey: AnyKey("cue")) }
        case .playEnd(let id):
            try c.encode(id, forKey: AnyKey("id"))
        case .say(let id, let text, let voice):
            try c.encode(id, forKey: AnyKey("id"))
            try c.encode(text, forKey: AnyKey("text"))
            try c.encode(voice, forKey: AnyKey("voice"))
        case .stop, .cancel, .unmute, .stopPlayback, .voices:
            break
        }
    }
}

extension EndOfUtterance: Codable {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        func refuse(_ why: String) -> DecodingError {
            .dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: why))
        }
        let extra = Set(c.allKeys.map(\.stringValue)).subtracting(["min", "max", "hang", "trailing"])
        guard extra.isEmpty else { throw refuse("unknown fields \(extra.sorted())") }
        min = try c.decode(Int.self, forKey: AnyKey("min"))
        max = try c.decode(Int.self, forKey: AnyKey("max"))
        hang = try c.decodeIfPresent(Int.self, forKey: AnyKey("hang"))
        trailing = try c.decodeIfPresent([String].self, forKey: AnyKey("trailing"))
        guard SpeechBounds.silence.contains(min), SpeechBounds.silence.contains(max), min <= max else {
            throw refuse("min and max out of bounds")
        }
        if let hang, !SpeechBounds.hang.contains(hang) || hang < max { throw refuse("hang out of bounds") }
        if let trailing, trailing.count > SpeechBounds.trailingWords || !trailing.allSatisfy(SpeechBounds.isTrailing) {
            throw refuse("trailing words out of bounds")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(min, forKey: AnyKey("min"))
        try c.encode(max, forKey: AnyKey("max"))
        try c.encodeIfPresent(hang, forKey: AnyKey("hang"))
        try c.encodeIfPresent(trailing, forKey: AnyKey("trailing"))
    }
}

extension SpeechEvent: Codable {
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        func s(_ key: String) throws -> String { try c.decode(String.self, forKey: AnyKey(key)) }
        let type = try s("t")
        switch type {
        case "ready": self = .ready(locale: try s("locale"))
        case "listening": self = .listening
        case "mic":
            self = .mic(device: try s("device"), rate: try c.decode(Double.self, forKey: AnyKey("rate")),
                        voiceProcessing: try c.decodeIfPresent(Bool.self, forKey: AnyKey("voiceProcessing")))
        case "volatile": self = .volatile(text: try s("text"))
        case "stopped": self = .stopped(cancelled: try c.decode(Bool.self, forKey: AnyKey("cancelled")))
        case "assets":
            self = .assets(locale: try s("locale"), state: try c.decode(SpeechAssetState.self, forKey: AnyKey("state")),
                           progress: try c.decodeIfPresent(Double.self, forKey: AnyKey("progress")))
        case "speechStart": self = .speechStart
        case "utterance":
            self = .utterance(text: try s("text"), speechEnd: try c.decode(Double.self, forKey: AnyKey("speechEnd")),
                              finalizeMs: try c.decode(Double.self, forKey: AnyKey("finalizeMs")))
        case "playing": self = .playing(id: try s("id"))
        case "played": self = .played(id: try s("id"))
        case "muted":
            self = .muted(try c.decode(Bool.self, forKey: AnyKey("muted")),
                          by: try c.decode(SpeechMuteSource.self, forKey: AnyKey("by")))
        case "voices": self = .voices(try c.decode([SpeechVoice].self, forKey: AnyKey("list")))
        case "error":
            self = .error(code: try c.decode(SpeechErrorCode.self, forKey: AnyKey("code")), text: try s("text"),
                          locale: try c.decodeIfPresent(String.self, forKey: AnyKey("locale")))
        default:
            throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath,
                                                                    debugDescription: "unknown speech event \(type)"))
        }
    }

    /// Texts are cut to the protocol's bounds, so the computer never refuses an event for its length.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(type, forKey: AnyKey("t"))
        switch self {
        case .ready(let locale):
            try c.encode(locale, forKey: AnyKey("locale"))
        case .mic(let device, let rate, let voiceProcessing):
            try c.encode(SpeechBounds.cut(device, SpeechBounds.voice), forKey: AnyKey("device"))
            try c.encode(rate, forKey: AnyKey("rate"))
            try c.encodeIfPresent(voiceProcessing, forKey: AnyKey("voiceProcessing"))
        case .volatile(let text):
            try c.encode(SpeechBounds.cut(text, SpeechBounds.text), forKey: AnyKey("text"))
        case .stopped(let cancelled):
            try c.encode(cancelled, forKey: AnyKey("cancelled"))
        case .assets(let locale, let state, let progress):
            try c.encode(locale, forKey: AnyKey("locale"))
            try c.encode(state, forKey: AnyKey("state"))
            try c.encodeIfPresent(progress.map { Swift.min(1, Swift.max(0, $0)) }, forKey: AnyKey("progress"))
        case .utterance(let text, let speechEnd, let finalizeMs):
            try c.encode(SpeechBounds.cut(text, SpeechBounds.text), forKey: AnyKey("text"))
            try c.encode(Swift.max(0, speechEnd), forKey: AnyKey("speechEnd"))
            try c.encode(Swift.max(0, finalizeMs), forKey: AnyKey("finalizeMs"))
        case .playing(let id), .played(let id):
            try c.encode(id, forKey: AnyKey("id"))
        case .muted(let muted, let by):
            try c.encode(muted, forKey: AnyKey("muted"))
            try c.encode(by, forKey: AnyKey("by"))
        case .voices(let list):
            try c.encode(list, forKey: AnyKey("list"))
        case .error(let code, let text, let locale):
            try c.encode(code, forKey: AnyKey("code"))
            try c.encode(SpeechBounds.cut(text, SpeechBounds.errorText), forKey: AnyKey("text"))
            try c.encodeIfPresent(locale, forKey: AnyKey("locale"))
        case .listening, .speechStart:
            break
        }
    }
}
