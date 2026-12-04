import Foundation

/// What the voice screen shows for the computer's view and this phone's own voice session: the blob's state, the chip,
/// the line between the buttons and the person's caption, by the same rules as the computer's voice view.
public enum VoiceLook {
    public enum Blob: Sendable, Equatable {
        case starting, listening, hearing, thinking, speaking, working, needs, muted
    }

    public struct Chip: Sendable, Equatable {
        public enum Tone: Sendable, Equatable { case starting, reconnecting, working, waiting, idle }
        public var tone: Tone
        public var text: String

        public init(tone: Tone, text: String) {
            self.tone = tone
            self.text = text
        }
    }

    public struct Hint: Sendable, Equatable {
        public var text: String
        /// A note about the microphone rather than a hint.
        public var note: Bool

        public init(text: String, note: Bool) {
            self.text = text
            self.note = note
        }
    }

    /// Nobody can talk yet: the voice gets ready, or waits for the connection.
    private static func gettingReady(_ view: VoiceView?, phase: VoiceSession.Phase) -> Bool {
        phase == .starting || phase == .paused || view == nil || view?.phase == .starting || view?.paused == true
    }

    /// One state per view. A dialog wins (the amber ring is what asks for the person), then the start (nothing may
    /// look like the blob that listens), then a closed microphone, then who has the floor: the voice, the brain, the
    /// person; at rest Claude's own work is the slow orbit, else it listens.
    public static func blob(_ view: VoiceView?, phase: VoiceSession.Phase) -> Blob {
        if let view, view.dialog != nil || view.state == .dialog { return .needs }
        guard let view, !gettingReady(view, phase: phase) else { return .starting }
        if view.muted { return .muted }
        switch view.phase {
        case .speaking: return .speaking
        case .thinking: return .thinking
        case .hearing: return .hearing
        default: return view.state == .working ? .working : .listening
        }
    }

    public static func chip(_ view: VoiceView?, phase: VoiceSession.Phase) -> Chip {
        if phase == .paused || view?.paused == true { return Chip(tone: .reconnecting, text: "Reconnecting…") }
        guard let view, !gettingReady(view, phase: phase) else { return Chip(tone: .starting, text: "Getting ready…") }
        switch view.state {
        case .working: return Chip(tone: .working, text: "Claude · working")
        case .dialog: return Chip(tone: .waiting, text: "Claude · waiting for you")
        case .ended: return Chip(tone: .idle, text: "Claude · session closed")
        case .idle: return Chip(tone: .idle, text: "Claude · idle")
        }
    }

    /// The line between the buttons: none while nobody can talk; muted, then a microphone that can't hear over the
    /// voice (what to do), then the first run's hint.
    public static func hint(_ view: VoiceView?, phase: VoiceSession.Phase) -> Hint? {
        guard let view, !gettingReady(view, phase: phase) else { return nil }
        if view.muted { return Hint(text: "Muted · hold Mute to talk", note: false) }
        if view.halfDuplex { return Hint(text: "Tap the voice to cut in", note: true) }
        if view.firstRun { return Hint(text: "Ask where it’s at · Tell it what to do · Say “stop”", note: false) }
        return nil
    }

    /// The person's caption: the words this phone hears as they come (no round trip), while the computer still
    /// listens; the computer's own once the sentence went up and it thinks or speaks.
    public static func you(_ view: VoiceView?, local: String) -> String {
        guard let view else { return local }
        switch view.phase {
        case .listening, .hearing, .starting, .off: return local.isEmpty ? view.you : local
        case .thinking, .speaking: return view.you
        }
    }

    /// The blob's level when the engine gives none: a soft pulse while the voice speaks or the person is heard, by
    /// time `t` in seconds, so the blob still shows who has the floor; nothing otherwise.
    public static func phaseLevel(_ blob: Blob, t: Double) -> Double {
        switch blob {
        case .speaking: 0.38 + 0.2 * sin(t * 7.3) * sin(t * 2.9 + 1)
        case .hearing: 0.28 + 0.14 * sin(t * 5.1 + 0.5)
        default: 0
        }
    }
}
