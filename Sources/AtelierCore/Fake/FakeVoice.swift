#if DEBUG
import Foundation

/// Voice mode on the fake computer (protocol §6.7), with the phone as its ears and mouth: the computer has the
/// phone's engine prepare and start, answers the start once it listens, hears each sentence, thinks, and has the phone
/// say the reply. A dropped channel pauses it; the phone's resume on a new channel goes on, and a phone away for longer
/// than `voiceAway` finds it ended.
@MainActor
final class FakeVoice {
    enum Waits { case ready, listening }

    /// The Claude session it talks with.
    let id: String
    let title: String
    /// The channel of the device that hears and speaks for it; nil while that device is away, or once the computer
    /// took the voice.
    weak var link: FakeHostLink?
    /// The device that has the voice; nil: the computer.
    var device: String? = FakeHost.voiceDevice
    var phase: VoiceView.Phase = .starting
    /// The person's choice: the microphone stays closed until they unmute (a hold opens it meanwhile).
    var muted = false
    var state: VoiceView.SessionState = .idle
    var you = ""
    var claude = ""
    var saying: Range<Int>?
    var dialog: VoiceView.Dialog?
    var firstRun = true
    var paused = false
    /// A notice for the next view only.
    var notice: String?
    /// The start or resume waiting for the device's engine: its request, the event it waits for, and whether it
    /// resumes.
    var opening: (rid: Int, waits: Waits, resume: Bool)?
    /// The first start was answered: the voice is on.
    var ready = false
    var holding = false
    /// The reply being said, by its id.
    var speaking: String?
    /// The last reply's number, for its id.
    var said = 0
    var cues = 0
    /// The first reply asked its permission already.
    var asked = false
    /// Counts the exchanges, so a reply a new one replaced, or a drop cut, says nothing.
    var turn = 0
    var away: Task<Void, Never>?
    var openTimeout: Task<Void, Never>?
    var takeover: Task<Void, Never>?

    init(id: String, title: String, link: FakeHostLink) {
        self.id = id
        self.title = title
        self.link = link
    }

    var view: VoiceView {
        VoiceView(phase: phase, id: id, title: title, muted: muted, state: state, you: you, claude: claude,
                  saying: saying, dialog: dialog, error: notice, firstRun: firstRun, device: device, paused: paused)
    }

    func cancelTimers() {
        away?.cancel()
        openTimeout?.cancel()
        takeover?.cancel()
    }
}

extension FakeHost {
    /// The phone's name as the fake computer knows it.
    static let voiceDevice = "iPhone"
    static let voiceLocale = "en-US"
    static let voiceWords = ["Claude", "Atelier"]
    static let voiceEnd = EndOfUtterance(min: 500, max: 1200, hang: 2500, trailing: ["and", "but", "so", "the", "to"])
    /// How long a start waits for the phone's engine to answer each step.
    static let voiceOpening: Duration = .seconds(15)
    static let voiceRate = 24_000
    /// What the fake computer says to a sentence.
    static let voiceReply = "Done. I read the sidebar first, and nothing else needed a change."
    static let voiceAllowed = "Done. npm test passed: 214 tests."
    static let voiceDenied = "Okay, I won't run it."

    /// The permission the first reply asks for, with `voiceAsks`.
    nonisolated static func voicePermission(_ number: Int) -> VoiceView.Dialog {
        VoiceView.Dialog(wait: "permission", title: "Bash", question: "npm test",
                         spoken: "Claude wants to run npm test. Allow it?",
                         options: [.init(n: 1, label: "Yes"), .init(n: 2, label: "Yes, and don't ask again for npm test"),
                                   .init(n: 3, label: "No", field: true)],
                         key: VoiceDialogKey(ask: "a-voice-\(number)", page: "p\(number)"))
    }

    /// `n` ms of a soft tone, as 16-bit mono PCM at 24 kHz: a cue, or a reply's audio with `voicePlays`.
    static func voiceTone(ms: Int, hz: Double = 660) -> Data {
        let count = voiceRate * ms / 1000
        var samples = [Int16](repeating: 0, count: count)
        for i in 0..<count {
            let fade = min(1, Double(min(i, count - i)) / 240)
            samples[i] = Int16(sin(Double(i) * 2 * .pi * hz / Double(voiceRate)) * 6000 * fade)
        }
        return samples.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private struct VoicePayload: Encodable {
        let t = "voice"
        let view: VoiceView
    }

    private struct SpeechPayload: Encodable {
        let t = "speech"
        let c: SpeechCommand
    }

    /// The view a channel gets after its first `state` while a voice is on (its notices were shown when they came).
    var voiceJSON: String? {
        guard let voice else { return nil }
        var view = voice.view
        view.error = nil
        return Self.encode(VoicePayload(view: view))
    }

    /// `voiceStart`, `voiceStop`, the controls and `speech` (protocol §6.2, §6.7).
    func receiveVoice(_ type: String, _ message: [String: Any], id: String, rid: Int?, link: FakeHostLink) {
        switch type {
        case "voiceStart":
            guard let rid else { return }
            startVoice(id, resume: message["resume"] as? Bool == true, rid: rid, link: link)
        case "speech":
            guard let event: SpeechEvent = Self.decodeVoice(message["e"]) else { return }
            heard(event, from: link)
        default:
            // Only the device that has the voice drives it.
            guard let voice, voice.link === link, voice.ready, !voice.paused else { return }
            switch type {
            case "voiceStop":
                endVoice(voice, note: nil)
            case "voiceMute":
                guard let muted = message["muted"] as? Bool else { return }
                voice.muted = muted
                speech(muted ? .mute(send: false) : .unmute, voice)
                voiceChanged()
            case "voiceHold":
                guard let on = message["on"] as? Bool else { return }
                hold(on, voice)
            case "voiceHush":
                if voice.speaking != nil { speech(.stopPlayback, voice) }
            case "voiceChoose":
                guard let n = message["n"] as? Int, let key: VoiceDialogKey = Self.decodeVoice(message["key"]) else {
                    return
                }
                choose(n, key: key, voice)
            default:
                break
            }
        }
    }

    private static func decodeVoice<T: Decodable>(_ value: Any?) -> T? {
        guard let value, let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Taking the voice

    private func startVoice(_ id: String, resume: Bool, rid: Int, link: FakeHostLink) {
        guard options.voice else { return refuse(rid, "invalid", "unsupported", link) }
        guard let session = sessions.first(where: { $0.id == id }) else {
            return refuse(rid, "not-found", "This session has ended.", link)
        }
        guard session.claude else { return refuse(rid, "invalid", "not-claude", link) }
        // The phone that has the voice, on a new channel (or resuming): it goes on as it was.
        if let voice, voice.id == id, voice.device == Self.voiceDevice, voice.ready {
            if voice.link === link, !voice.paused { return link.deliver(Self.json(["t": "ok", "rid": rid])) }
            return rejoin(voice, rid: rid, link: link)
        }
        // A resume never takes the voice: the one it had ended or went elsewhere.
        guard !resume else { return refuse(rid, "invalid", "gone", link) }
        if let old = voice {
            old.cancelTimers()
            if let oldLink = old.link, oldLink !== link { speech(.stop, to: oldLink) }
        }
        let voice = FakeVoice(id: id, title: session.title, link: link)
        self.voice = voice
        open(voice, rid: rid, resume: false, link: link)
        voiceChanged()
    }

    private func rejoin(_ voice: FakeVoice, rid: Int, link: FakeHostLink) {
        // The phone may still be there on its old channel (the new one came first): that microphone closes.
        if let old = voice.link, old !== link { speech(.stop, to: old) }
        voice.link = link
        voice.device = Self.voiceDevice
        voiceChanged()
        open(voice, rid: rid, resume: true, link: link)
    }

    private func open(_ voice: FakeVoice, rid: Int, resume: Bool, link: FakeHostLink) {
        voice.opening = (rid, .ready, resume)
        speech(.prepare(locale: Self.voiceLocale, words: Self.voiceWords), to: link)
        waitForEngine(voice, rid: rid)
    }

    /// The engine's next step must come within `voiceOpening`.
    private func waitForEngine(_ voice: FakeVoice, rid: Int) {
        voice.openTimeout?.cancel()
        voice.openTimeout = Task { [weak self, weak voice] in
            try? await Task.sleep(for: Self.voiceOpening)
            guard !Task.isCancelled, let self, let voice, voice.opening?.rid == rid else { return }
            self.openFailed(voice, "“\(Self.voiceDevice)” didn't answer.")
        }
    }

    private func opened(_ voice: FakeVoice) {
        guard let opening = voice.opening, let link = voice.link else { return }
        voice.opening = nil
        voice.openTimeout?.cancel()
        voice.away?.cancel()
        voice.away = nil
        link.deliver(Self.json(["t": "ok", "rid": opening.rid]))
        voice.ready = true
        voice.paused = false
        voice.phase = .listening
        if voice.muted {
            speech(.mute(send: false), voice)
        } else {
            voice.cues += 1
            speech(.play(id: "cue-\(voice.cues)", pcm: Self.voiceTone(ms: 120, hz: 880), rate: Self.voiceRate, cue: true),
                   voice)
        }
        voiceChanged()
        if !opening.resume, let after = options.voiceTakeover { takeOver(voice, after: after) }
    }

    /// The engine couldn't start: a first start ends, saying why; a resume leaves the voice away, waiting.
    private func openFailed(_ voice: FakeVoice, _ why: String) {
        guard let opening = voice.opening else { return }
        voice.opening = nil
        let link = voice.link
        if opening.resume {
            if let link { refuse(opening.rid, "invalid", "failed", link) }
            leave(voice)
        } else {
            endVoice(voice, note: "Voice mode could not start: \(why)")
            if let link { refuse(opening.rid, "invalid", "failed", link) }
        }
    }

    /// With `voiceTakeover`: the person at the computer starts voice mode there, `after` the phone took it.
    private func takeOver(_ voice: FakeVoice, after: Duration) {
        voice.takeover = Task { [weak self, weak voice] in
            try? await Task.sleep(for: after)
            guard !Task.isCancelled, let self, let voice, self.voice === voice, let link = voice.link else { return }
            self.speech(.stop, to: link)
            voice.link = nil
            voice.device = nil
            voice.speaking = nil
            voice.saying = nil
            voice.phase = .listening
            voice.notice = "Voice moved to this Mac."
            self.voiceChanged()
        }
    }

    // MARK: What the phone hears and says

    private func heard(_ event: SpeechEvent, from link: FakeHostLink) {
        guard let voice, voice.link === link else { return }
        switch event {
        case .ready:
            guard let opening = voice.opening, opening.waits == .ready else { return }
            voice.opening?.waits = .listening
            speech(.start(voiceProcessing: true, eou: Self.voiceEnd), voice)
            waitForEngine(voice, rid: opening.rid)
        case .listening:
            guard voice.opening?.waits == .listening else { return }
            opened(voice)
        case .assets(_, .installing, _):
            // A phone still downloading its speech model gets more time.
            if let opening = voice.opening { waitForEngine(voice, rid: opening.rid) }
        case .error(_, let text, let locale):
            if voice.opening != nil { return openFailed(voice, text) }
            if locale == nil { endVoice(voice, note: "Voice mode ended: \(text)") }
        case .speechStart:
            guard voice.ready, !voice.paused else { return }
            voice.phase = .hearing
            voiceChanged()
        case .volatile(let text):
            guard voice.ready, !voice.paused else { return }
            voice.you = text
            voice.phase = .hearing
            voiceChanged()
        case .utterance(let text, _, _):
            guard voice.ready, !voice.paused else { return }
            sentence(text, voice)
        case .played(let id):
            guard id == voice.speaking else { return }
            voice.speaking = nil
            voice.saying = nil
            voice.firstRun = false
            voice.phase = .listening
            voiceChanged()
        case .muted(let muted, .system):
            voice.muted = muted
            voiceChanged()
        default:
            break
        }
    }

    /// A sentence: the computer thinks, then says the reply (the first one asks a permission, with `voiceAsks`).
    private func sentence(_ text: String, _ voice: FakeVoice) {
        if voice.speaking != nil { speech(.stopPlayback, voice) }
        voice.turn += 1
        let turn = voice.turn
        voice.you = text
        voice.claude = ""
        voice.saying = nil
        voice.speaking = nil
        voice.phase = .thinking
        voice.state = .working
        voiceChanged()
        think(voice, turn: turn) { host, voice in
            if host.options.voiceAsks, !voice.asked {
                voice.asked = true
                let dialog = Self.voicePermission(host.nextVoiceAsk())
                voice.dialog = dialog
                voice.state = .dialog
                host.say(dialog.spoken ?? dialog.title, voice)
            } else {
                voice.state = .idle
                host.say(Self.voiceReply, voice)
            }
        }
    }

    private func choose(_ n: Int, key: VoiceDialogKey, _ voice: FakeVoice) {
        // A choice made for another dialog than the one shown types nothing.
        guard let dialog = voice.dialog, dialog.key == key, dialog.options.contains(where: { $0.n == n }) else { return }
        if voice.speaking != nil { speech(.stopPlayback, voice) }
        voice.turn += 1
        let turn = voice.turn
        voice.dialog = nil
        voice.speaking = nil
        voice.saying = nil
        voice.claude = ""
        voice.state = .working
        voice.phase = .thinking
        voiceChanged()
        think(voice, turn: turn) { host, voice in
            voice.state = .idle
            host.say(n == 3 ? Self.voiceDenied : Self.voiceAllowed, voice)
        }
    }

    private func hold(_ on: Bool, _ voice: FakeVoice) {
        guard on != voice.holding else { return }
        voice.holding = on
        if on {
            if voice.speaking != nil { speech(.stopPlayback, voice) }
            if voice.muted { speech(.unmute, voice) }
        } else if voice.muted {
            // The release sends what was said while held.
            speech(.mute(send: true), voice)
        }
    }

    private func think(_ voice: FakeVoice, turn: Int, _ then: @escaping @MainActor (FakeHost, FakeVoice) -> Void) {
        let lag = options.claudeLag
        Task { [weak self, weak voice] in
            try? await Task.sleep(for: lag)
            guard let self, let voice, self.voice === voice, voice.turn == turn, voice.link != nil, !voice.paused
            else { return }
            then(self, voice)
        }
    }

    /// The phone says `text`: in its own voice, or (`voicePlays`) as audio the computer made.
    private func say(_ text: String, _ voice: FakeVoice) {
        voice.said += 1
        let id = "r\(voice.said)"
        voice.claude = text
        voice.saying = 0..<text.utf16.count
        voice.speaking = id
        voice.phase = .speaking
        if options.voicePlays {
            speech(.play(id: id, pcm: Self.voiceTone(ms: 600), rate: Self.voiceRate, cue: false), voice)
            speech(.playEnd(id: id), voice)
        } else {
            speech(.say(id: id, text: text, voice: Self.voiceLocale), voice)
        }
        voiceChanged()
    }

    private func nextVoiceAsk() -> Int {
        let next = (askCounts["voice"] ?? 0) + 1
        askCounts["voice"] = next
        return next
    }

    // MARK: The connection, and the end

    /// A channel ended: if it had the voice, the voice pauses and waits for the phone to come back.
    func linkEnded(_ link: FakeHostLink) {
        guard let voice, voice.link === link else { return }
        if !voice.ready {
            return endVoice(voice, note: "Voice mode could not start: lost the connection to “\(Self.voiceDevice)”.")
        }
        voice.opening = nil
        voice.openTimeout?.cancel()
        leave(voice)
    }

    /// The voice lets go of the phone's channel: silent, what it was saying dropped, away until the phone resumes.
    private func leave(_ voice: FakeVoice) {
        voice.link = nil
        voice.turn += 1
        voice.speaking = nil
        voice.saying = nil
        voice.holding = false
        voice.paused = true
        voice.phase = .listening
        voiceChanged()
        guard voice.away == nil else { return }
        let away = options.voiceAway
        voice.away = Task { [weak self, weak voice] in
            try? await Task.sleep(for: away)
            guard !Task.isCancelled, let self, let voice, voice.paused else { return }
            self.endVoice(voice, note: "Voice mode ended: lost the connection to “\(Self.voiceDevice)”.")
        }
    }

    /// Voice mode ends: the phone's microphone closes, and every view shows it off, with `note` once.
    private func endVoice(_ voice: FakeVoice, note: String?) {
        guard self.voice === voice else { return }
        voice.cancelTimers()
        if let link = voice.link { speech(.stop, to: link) }
        self.voice = nil
        broadcast(Self.encode(VoicePayload(view: VoiceView(phase: .off, id: nil, title: voice.title, state: .ended,
                                                           error: note))))
    }

    /// The view to every channel; a notice goes once.
    private func voiceChanged() {
        guard let voice else { return }
        broadcast(Self.encode(VoicePayload(view: voice.view)))
        voice.notice = nil
    }

    private func speech(_ command: SpeechCommand, _ voice: FakeVoice) {
        guard let link = voice.link else { return }
        speech(command, to: link)
    }

    private func speech(_ command: SpeechCommand, to link: FakeHostLink) {
        link.deliver(Self.encode(SpeechPayload(c: command)))
    }
}
#endif
