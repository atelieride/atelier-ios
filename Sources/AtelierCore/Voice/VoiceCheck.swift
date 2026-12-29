import Foundation
import Observation

/// The phone's ears and mouth on their own, with no computer (the Debug voice check): the recognizer and the end of
/// utterance hear a sentence, the system voice says back what they heard, and each turn is timed from the end of the
/// speech. It shows what only a real iPhone can: talking over the voice, the phone locked, an AirPods stem press, the
/// route and whether echo cancellation is on.
@MainActor
@Observable
public final class VoiceCheck {
    public enum Phase: Sendable, Equatable {
        case idle
        /// Getting the recognizer ready and the microphone open.
        case preparing
        case listening
        case ended
    }

    /// One sentence heard, and how long each step took, in ms from the end of the speech.
    public struct Turn: Identifiable, Sendable, Equatable {
        public let id: Int
        public let text: String
        /// Until the utterance came: the end-of-utterance wait and the words settling.
        public let waited: Double
        /// How long the words took to settle, as the engine says.
        public let settled: Double
        /// Until the voice began saying it back; nil until then, and for an echo.
        public internal(set) var replied: Double?
        /// Heard with the app in the background: the phone locked, or another app in front.
        public let background: Bool
        /// The words are the voice's own reply: the microphone heard the speakers.
        public let echo: Bool
    }

    /// One line of what happened, `seconds` after the start; `id` counts the lines from the first.
    public struct Line: Identifiable, Sendable, Equatable {
        public let id: Int
        public let seconds: Double
        public let text: String
    }

    public static let logLimit = 50

    public private(set) var phase: Phase = .idle
    /// The words of the sentence being heard, or the last one.
    public private(set) var heard = ""
    /// The voice is saying something back.
    public private(set) var speaking = false
    /// The microphone in use, as the engine names it.
    public private(set) var microphone: String?
    /// Echo cancellation: on, off (half duplex), or not known yet.
    public private(set) var voiceProcessing: Bool?
    /// Who closed the microphone, while it is closed.
    public private(set) var mutedBy: SpeechMuteSource?
    /// The speech model on its way, in words; nil once it is there.
    public private(set) var model: String?
    /// The last error the engine reported.
    public private(set) var problem: String?
    /// The newest first.
    public private(set) var turns: [Turn] = []
    /// The oldest first, the newest `logLimit` kept.
    public private(set) var log: [Line] = []

    @ObservationIgnored public let locale: String
    @ObservationIgnored private let engine: any SpeechEngine
    @ObservationIgnored private let now: () -> Double
    @ObservationIgnored private let background: () -> Bool
    @ObservationIgnored private var started: Double = 0
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var lines = 0
    /// The end of the speech of each reply still to start, by its id.
    @ObservationIgnored private var replies: [String: (turn: Int, speechEnd: Double)] = [:]
    /// The words of the last replies, the one that may still play and the one before: their trace is not the person.
    @ObservationIgnored private var said: [Set<String>] = []
    /// When the voice last stopped, in ms.
    @ObservationIgnored private var stoppedAt: Double?
    /// Whether the sound being heard began over the voice, or as it stopped; nil when none was reported.
    @ObservationIgnored private var beganOverVoice: Bool?
    /// A sound that began this soon after the voice stopped, in ms, can still be its trace (the events' own delays).
    static let echoOnset: Double = 300
    /// Words that came this soon after it stopped, in ms, can be too, when their sound's start is unknown.
    static let echoTail: Double = 1000

    /// `now`: the engine's clock, in ms (`speechEnd` is on it). `background`: whether the app is in the background.
    public init(engine: any SpeechEngine, locale: String, now: @escaping () -> Double = Endpoint.now,
                background: @escaping () -> Bool) {
        self.engine = engine
        self.locale = locale
        self.now = now
        self.background = background
    }

    /// The end of utterance the computer's voice mode starts the microphone with, for `locale`.
    public static func endOfUtterance(_ locale: String) -> EndOfUtterance {
        EndOfUtterance(min: 500, max: 800, hang: 2500, trailing: italian(locale) ? hangingItalian : hangingEnglish)
    }

    public func start() {
        guard phase == .idle else { return }
        phase = .preparing
        started = now()
        engine.onEvent = { [weak self] in self?.event($0) }
        send(.prepare(locale: locale, words: ["Claude", "Atelier"]))
    }

    public func setMuted(_ muted: Bool) {
        guard phase == .preparing || phase == .listening else { return }
        send(muted ? .mute(send: false) : .unmute)
    }

    public func stop() {
        guard phase != .ended else { return }
        send(.stop)
        phase = .ended
        speaking = false
        engine.onEvent = nil
        engine.shutDown()
    }

    // MARK: The engine

    private func event(_ event: SpeechEvent) {
        guard phase != .ended else { return }
        if case .volatile = event {} else { note(Self.describe(event)) }
        switch event {
        case .ready:
            send(.start(voiceProcessing: true, eou: Self.endOfUtterance(locale)))
        case .listening:
            phase = .listening
        case .mic(let device, _, let processing):
            microphone = device
            voiceProcessing = processing
        case .speechStart:
            heard = ""
            beganOverVoice = overTheVoice(within: Self.echoOnset)
        case .volatile(let text):
            heard = text
        case .utterance(let text, let speechEnd, let finalizeMs):
            heard = text
            utterance(text, speechEnd: speechEnd, settled: finalizeMs)
        case .playing(let id):
            speaking = true
            guard let reply = replies.removeValue(forKey: id),
                  let index = turns.firstIndex(where: { $0.id == reply.turn }) else { return }
            turns[index].replied = now() - reply.speechEnd
        case .played:
            speaking = false
            stoppedAt = now()
        case .muted(let muted, let by):
            mutedBy = muted ? by : nil
        case .assets(_, let state, let progress):
            model = state == .installing ? "Downloading the speech model… \(Int(((progress ?? 0) * 100).rounded()))%" : nil
        case .error(_, let text, _):
            problem = text
        case .stopped, .voices:
            break
        }
    }

    private func utterance(_ text: String, speechEnd: Double, settled: Double) {
        count += 1
        let overVoice = beganOverVoice ?? overTheVoice(within: Self.echoTail)
        beganOverVoice = nil
        let echo = Self.isEcho(text) || (overVoice && Self.onlyTheVoice(text, said: said))
        turns.insert(Turn(id: count, text: text, waited: now() - speechEnd, settled: settled, replied: nil,
                          background: background(), echo: echo), at: 0)
        // Saying an echo back would have the voice answer itself for ever.
        guard !echo else { return }
        let id = "check-\(count)"
        replies[id] = (count, speechEnd)
        let reply = (Self.italian(locale) ? "Ho sentito: " : "I heard: ") + text
        said = said.suffix(1) + [Set(Self.words(reply))]
        send(.say(id: id, text: reply, voice: ""))
    }

    /// Whether the voice speaks now, or stopped within `ms`.
    private func overTheVoice(within ms: Double) -> Bool {
        speaking || stoppedAt.map { now() - $0 <= ms } ?? false
    }

    private func send(_ command: SpeechCommand) {
        note(Self.describe(command))
        engine.handle(command)
    }

    private func note(_ text: String) {
        lines += 1
        log.append(Line(id: lines, seconds: ((now() - started) / 100).rounded() / 10, text: text))
        if log.count > Self.logLimit { log.removeFirst(log.count - Self.logLimit) }
    }

    // MARK: Words

    private static func italian(_ locale: String) -> Bool { locale.lowercased().hasPrefix("it") }

    /// Whether `text` is the voice's own "I heard: …" (in either language), the punctuation aside.
    static func isEcho(_ text: String) -> Bool {
        let letters = text.lowercased().unicodeScalars.map { CharacterSet.letters.contains($0) ? Character($0) : " " }
        let words = String(letters).split(separator: " ").joined(separator: " ")
        return words.hasPrefix("ho sentito") || words.hasPrefix("i heard")
    }

    /// Whether `text` holds only words the voice said lately. The echo canceller leaves a trace of the voice (a first
    /// syllable, a loud one), and the recognizer makes a word or two of it. The computer's voice mode tells it the same
    /// way.
    static func onlyTheVoice(_ text: String, said: [Set<String>]) -> Bool {
        let heard = words(text)
        return !heard.isEmpty && heard.allSatisfy { word in said.contains { $0.contains(word) } }
    }

    /// The words of `text` in lower case, apostrophes and punctuation aside.
    static func words(_ text: String) -> [String] {
        text.lowercased().replacing(/['’]/, with: "").split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func describe(_ command: SpeechCommand) -> String {
        switch command {
        case .prepare(let locale, _): "prepare \(locale)"
        case .say(let id, _, _): "say \(id)"
        default: command.type
        }
    }

    static func describe(_ event: SpeechEvent) -> String {
        switch event {
        case .ready(let locale): "ready \(locale)"
        case .mic(let device, let rate, let processing):
            "mic \(device), \(Int(rate)) Hz, voice processing \(processing.map { $0 ? "on" : "off" } ?? "unknown")"
        case .stopped(let cancelled): cancelled ? "stopped (cancelled)" : "stopped"
        case .assets(let locale, let state, let progress):
            "assets \(locale) \(state.rawValue)" + (progress.map { " \(Int(($0 * 100).rounded()))%" } ?? "")
        case .utterance(let text, _, let finalizeMs): "utterance “\(text)”, settled in \(Int(finalizeMs)) ms"
        case .playing(let id): "playing \(id)"
        case .played(let id): "played \(id)"
        case .muted(let muted, let by): "\(muted ? "muted" : "unmuted") by \(by.rawValue)"
        case .voices(let list): "voices \(list.count)"
        case .error(let code, let text, _): "error \(code.rawValue): \(text)"
        default: event.type
        }
    }

    /// The words after which a pause is a person thinking how to go on, as Atelier on the computer sends them.
    static let hangingItalian = [
        "e", "ed", "o", "oppure", "ma", "che", "quindi", "cioè", "tipo", "se", "quando", "mentre",
        "di", "del", "dello", "della", "dei", "degli", "delle", "a", "al", "allo", "alla", "ai", "agli", "alle",
        "da", "dal", "dallo", "dalla", "dalle", "in", "nel", "nello", "nella", "nei", "negli", "nelle",
        "con", "col", "sul", "sullo", "sulla", "sui", "sugli", "sulle", "per", "tra",
        "il", "lo", "la", "i", "gli", "le", "un", "uno", "una", "mi", "ti", "ci", "vi", "non",
    ]
    static let hangingEnglish = [
        "and", "or", "but", "because", "if", "when", "while", "than", "the", "a", "an", "to", "of", "for", "from",
        "with", "into", "my", "your", "our", "their", "its",
    ]
}
