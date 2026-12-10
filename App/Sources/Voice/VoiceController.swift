import AtelierCore
import AVFAudio
import Observation
import SwiftUI

/// The ears and mouth this launch talks with: the phone's own, or (Debug, `-FakeSpeech`) a silent stand-in that never
/// touches the microphone.
struct VoiceEngines {
    /// Voice mode can run on this phone.
    var available: Bool
    var make: @MainActor () -> (any SpeechEngine)?
    /// Whether the microphone may be used, asking the first time.
    var microphone: @MainActor () async -> Bool

    static func current(_ options: LaunchOptions) -> VoiceEngines {
        #if DEBUG
        if let lines = options.fakeSpeech {
            let allowed = !options.fakeMicrophoneDenied
            return VoiceEngines(available: true, make: { FakeSpeechEngine(lines: lines) }, microphone: { allowed })
        }
        #endif
        if #available(iOS 26, *) {
            return VoiceEngines(available: VoiceEngine.isSupported, make: { VoiceEngine() },
                                microphone: { await Microphone.allowed() })
        }
        return VoiceEngines(available: false, make: { nil }, microphone: { await Microphone.allowed() })
    }
}

enum Microphone {
    /// Whether the microphone may be used: asked the first time (iOS shows its own prompt), then as the person set it.
    @MainActor static func allowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: true
        case .denied: false
        default: await AVAudioApplication.requestRecordPermission()
        }
    }
}

/// Voice mode on this phone: at most one voice at a time, started with Talk on a Claude session's screen and shown
/// full screen until it ends. Its end closes the screen and says why, once, over the session.
@MainActor
@Observable
final class VoiceController {
    /// The voice, from Talk until it ends.
    private(set) var session: VoiceSession?
    /// The voice screen is up.
    var shown = false
    /// The microphone was refused: the screen says so, and nothing started.
    private(set) var microphoneDenied = false
    /// The session's name, as listed when Talk was tapped: the screen's title until the computer's view comes.
    private(set) var title = ""
    /// The engine of the voice, for the blob's levels.
    private(set) var engine: (any SpeechEngine)?
    /// The ears and mouth this launch talks with.
    @ObservationIgnored let engines: VoiceEngines
    /// Says why a voice ended, over the session screen.
    @ObservationIgnored var announce: (String) -> Void = { _ in }

    init(engines: VoiceEngines) {
        self.engines = engines
    }

    /// A voice is on, from Talk until it ends: nothing else may take the microphone.
    var busy: Bool { session.map { $0.phase != .ended } ?? false }

    /// Talk shows on a Claude session of a computer that offers voice, on a phone that can run it.
    func offers(_ connection: ComputerConnection, _ session: Session) -> Bool {
        engines.available && connection.offersVoice && session.claude
    }

    /// Takes the voice to session `id`: the screen comes up at once, the voice starts once the microphone is allowed.
    /// The voice already on that session just shows again; one on another session ends first.
    func talk(on connection: ComputerConnection, id: String, title: String) {
        if let session, session.phase != .ended, session.id == id, session.connection === connection {
            shown = true
            return
        }
        session?.end()
        session = nil
        engine = nil
        microphoneDenied = false
        self.title = title
        shown = true
        Task { await begin(on: connection, id: id) }
    }

    private func begin(on connection: ComputerConnection, id: String) async {
        guard await engines.microphone() else {
            microphoneDenied = true
            return
        }
        // Closed while iOS asked, or another Talk came meanwhile.
        guard shown, session == nil, !microphoneDenied, let engine = engines.make() else { return }
        let voice = VoiceSession(connection: connection, id: id, engine: engine)
        self.engine = engine
        session = voice
        watch(voice)
        await voice.start()
    }

    func end() {
        guard let session else { return close() }
        session.end()
    }

    /// Closes the screen when no voice runs (the microphone refused, or before it started).
    func close() {
        guard session == nil else { return }
        shown = false
        microphoneDenied = false
    }

    private func watch(_ voice: VoiceSession) {
        withObservationTracking { _ = voice.phase } onChange: { [weak self, weak voice] in
            Task { @MainActor in
                guard let self, let voice, self.session === voice else { return }
                if voice.phase == .ended { self.ended(voice) } else { self.watch(voice) }
            }
        }
    }

    private func ended(_ voice: VoiceSession) {
        session = nil
        engine = nil
        shown = false
        if let notice = voice.notice ?? voice.view?.error { return announce(notice) }
        // The computer stops this phone's microphone as the voice moves or ends, and its view saying why can come a
        // moment after (views go out at most every 100 ms).
        Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self else { return }
                if let notice = voice.view?.error { return self.announce(notice) }
            }
        }
    }
}
