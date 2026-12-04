#if DEBUG
import Foundation

/// Ears and mouth with no microphone and no speakers (Debug builds only): it answers the computer's commands as the
/// phone's engine does, and "hears" the sentences it is given, word by word, so tests and demos talk to a computer
/// without a sound.
@MainActor
public final class FakeSpeechEngine: SpeechEngine {
    public var onEvent: ((SpeechEvent) -> Void)?
    /// Everything the computer had it do, in order.
    public private(set) var handled: [SpeechCommand] = []
    public private(set) var suspended = 0
    public private(set) var shutDowns = 0
    /// The microphone is open: started, and not stopped or suspended since.
    public private(set) var listening = false
    /// Closed by the computer's `mute`, open again on `unmute`.
    public private(set) var muted = false

    /// The sentences still to say, one each time it listens again after a reply (the first once it starts).
    private var lines: [String]
    private let pace: Duration
    private var said: Set<String> = []
    private var cues: Set<String> = []
    private var playback: [String: Task<Void, Never>] = [:]
    private var hearing: Task<Void, Never>?
    private var over = false
    private let born = ContinuousClock.now

    /// `lines`: what the person says, in turn. `pace`: the gap between the engine's steps (and between words).
    public init(lines: [String] = [], pace: Duration = .milliseconds(120)) {
        self.lines = lines
        self.pace = pace
    }

    public func handle(_ command: SpeechCommand) {
        guard !over else { return }
        handled.append(command)
        switch command {
        case .prepare(let locale, _):
            later(pace) { $0.emit(.ready(locale: locale)) }
        case .start(let voiceProcessing, _):
            later(pace) { engine in
                engine.listening = true
                engine.emit(.mic(device: "iPhone Microphone", rate: 48_000, voiceProcessing: voiceProcessing))
                engine.emit(.listening)
                engine.hearNext()
            }
        case .stop, .cancel:
            listening = false
            hearing?.cancel()
            stopPlayback(cues: true)
            emit(.stopped(cancelled: command == .cancel))
        case .mute:
            muted = true
            hearing?.cancel()
            emit(.muted(true, by: .app))
        case .unmute:
            muted = false
            emit(.muted(false, by: .app))
        case .play(let id, let pcm, let rate, let cue):
            if !said.contains(id) {
                said.insert(id)
                emit(.playing(id: id))
            }
            // A cue has no end of its own: it is over once its sound is.
            if cue {
                cues.insert(id)
                finishPlaying(id, after: .milliseconds(pcm.count / 2 * 1000 / max(rate, 1)))
            }
        case .playEnd(let id):
            finishPlaying(id, after: pace * 2)
        case .stopPlayback:
            stopPlayback()
        case .say(let id, let text, _):
            said.insert(id)
            later(pace) { $0.emit(.playing(id: id)) }
            finishPlaying(id, after: pace + .milliseconds(min(3000, max(300, text.count * 30))))
        case .context:
            break
        case .voices:
            emit(.voices([SpeechVoice(id: "en-US.samantha", name: "Samantha", lang: "en-US")]))
        }
    }

    public func suspend() {
        suspended += 1
        listening = false
        hearing?.cancel()
        stopPlayback(cues: true)
    }

    public func shutDown() {
        shutDowns += 1
        over = true
        listening = false
        hearing?.cancel()
        for task in playback.values { task.cancel() }
        playback = [:]
    }

    /// The person says `text` now: speech starts, the words come one by one, then the sentence.
    public func hear(_ text: String) {
        guard listening, !muted, !over else { return }
        hearing?.cancel()
        let words = text.split(separator: " ").map(String.init)
        hearing = Task { [weak self, pace] in
            guard let self else { return }
            self.emit(.speechStart)
            for count in 1...max(words.count, 1) {
                try? await Task.sleep(for: pace)
                guard !Task.isCancelled else { return }
                self.emit(.volatile(text: words.prefix(count).joined(separator: " ")))
            }
            try? await Task.sleep(for: pace)
            guard !Task.isCancelled else { return }
            let ms = (ContinuousClock.now - self.born).components
            let speechEnd = Double(ms.seconds) * 1000 + Double(ms.attoseconds) / 1e15
            self.emit(.utterance(text: text, speechEnd: speechEnd, finalizeMs: 30))
        }
    }

    private func hearNext() {
        guard !lines.isEmpty, listening, !muted else { return }
        let line = lines.removeFirst()
        later(pace * 3) { $0.hear(line) }
    }

    private func finishPlaying(_ id: String, after: Duration) {
        playback[id]?.cancel()
        playback[id] = Task { [weak self] in
            try? await Task.sleep(for: after)
            guard !Task.isCancelled, let self else { return }
            self.playback[id] = nil
            self.emit(.played(id: id))
            if !self.cues.contains(id) { self.hearNext() }
        }
    }

    /// Silences the voice: each reply cut is `played` now; a cue plays to its end unless everything stops.
    private func stopPlayback(cues all: Bool = false) {
        for (id, task) in playback where all || !cues.contains(id) {
            task.cancel()
            playback[id] = nil
            emit(.played(id: id))
        }
    }

    private func later(_ delay: Duration, _ step: @escaping @MainActor (FakeSpeechEngine) -> Void) {
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !self.over else { return }
            step(self)
        }
    }

    private func emit(_ event: SpeechEvent) {
        guard !over else { return }
        onEvent?(event)
    }
}
#endif
