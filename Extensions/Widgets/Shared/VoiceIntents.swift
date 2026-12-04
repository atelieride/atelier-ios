import AppIntents
import AtelierCore
import Foundation

// The buttons of voice mode's Live Activity. Live Activity intents run in the app, which runs the voice: they reach it
// through `VoiceControls`. Not offered to Shortcuts: they only make sense on the Live Activity.

struct VoiceMuteIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mute Voice Mode"
    static let isDiscoverable = false

    @Parameter(title: "Muted")
    var muted: Bool

    init() {}

    init(muted: Bool) {
        self.muted = muted
    }

    func perform() async throws -> some IntentResult {
        let muted = muted
        await MainActor.run { VoiceControls.setMuted?(muted) }
        return .result()
    }
}

struct VoiceEndIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End Voice Mode"
    static let isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run { VoiceControls.end?() }
        return .result()
    }
}
