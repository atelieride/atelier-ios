import ActivityKit
import Foundation

/// Voice mode's Live Activity, on the Lock Screen and in the Dynamic Island while a voice runs: the session's name, what
/// the voice does, the last line it said, and Mute and End.
public struct VoiceActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public enum Mode: String, Codable, Hashable, Sendable {
            case starting, listening, hearing, thinking, speaking, working, needs, muted, reconnecting
        }

        public var mode: Mode
        public var muted: Bool
        /// What the voice has said of its reply so far, its end kept when long.
        public var line: String

        public init(mode: Mode, muted: Bool, line: String) {
            self.mode = mode
            self.muted = muted
            self.line = line
        }
    }

    /// The session's name.
    public var title: String

    public init(title: String) {
        self.title = title
    }
}

public enum VoiceActivity {
    /// About two lines of the Lock Screen's text.
    public static let lineLimit = 110

    /// The Live Activity's state for the computer's view and this phone's voice session, by the voice screen's rules.
    public static func content(_ view: VoiceView?, phase: VoiceSession.Phase) -> VoiceActivityAttributes.ContentState {
        let paused = phase == .paused || view?.paused == true
        let shown = paused ? .reconnecting : mode(VoiceLook.blob(view, phase: phase))
        return .init(mode: shown, muted: view?.muted ?? false, line: line(view))
    }

    private static func mode(_ blob: VoiceLook.Blob) -> VoiceActivityAttributes.ContentState.Mode {
        switch blob {
        case .starting: .starting
        case .listening: .listening
        case .hearing: .hearing
        case .thinking: .thinking
        case .speaking: .speaking
        case .working: .working
        case .needs: .needs
        case .muted: .muted
        }
    }

    /// The reply up to the clause being said (all of it once said), its last `lineLimit` characters cut at a word.
    static func line(_ view: VoiceView?) -> String {
        guard let view, !view.claude.isEmpty else { return "" }
        let units = Array(view.claude.utf16)
        let end = min(view.saying?.upperBound ?? units.count, units.count)
        let said = String(decoding: units[..<end], as: UTF16.self).trimmingCharacters(in: .whitespaces)
        guard said.count > lineLimit else { return said }
        let tail = said.suffix(lineLimit)
        guard let space = tail.firstIndex(of: " ") else { return "…" + String(tail) }
        return "…" + String(tail[tail.index(after: space)...])
    }
}
