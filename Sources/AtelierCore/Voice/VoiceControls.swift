import Foundation

/// What the Live Activity's Mute and End do. The app sets them while it can run a voice; the buttons' intents run in
/// the app's process and call them.
@MainActor
public enum VoiceControls {
    public static var setMuted: ((Bool) -> Void)?
    public static var end: (() -> Void)?
}
