// The phone's ears in voice mode: one SpeechTranscriber in one SpeechAnalyzer, prepared ahead with the microphone
// closed, so a start listens at once. The analyzer and its input stay up across captures; a capture only opens and
// closes the audio that flows into it. Each sentence is ended by the same rules as the computer's speech helper
// (Endpoint) and its words sorted by audio time (UtteranceBook), then sent as one `utterance`.
import AtelierCore
import AVFAudio
import CoreMedia
import Speech

@available(iOS 26, *)
@MainActor
final class VoiceRecognizer {
    /// Makes the source of a capture's audio: the microphone through the engine (with voice processing or not), or a
    /// file in tests.
    typealias MakeSource = @MainActor (VoiceAudioHost, Bool) -> any VoiceAudioSource

    private let outlet: SpeechOutlet
    private let levels: VoiceLevels
    private let host: VoiceAudioHost
    private let playback: VoicePlayback
    /// The system's input mute (an AirPods stem press), followed during a capture; none in tests.
    private let systemMute: (any VoiceSystemMute)?
    /// Whether captures need the microphone's permission (a file source doesn't).
    private let usesMicrophone: Bool
    private let makeSource: MakeSource
    /// Told when the microphone opens, closes, mutes or unmutes: whoever draws the level of who has the floor follows.
    var onFloor: (() -> Void)?

    /// The language the last prepare that succeeded asked for, as the computer named it.
    private(set) var preparedLocale: String?
    private var locale: Locale?
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var feed: VoiceFeed?
    private var results: Task<Void, Never>?
    /// Counts loads, so results from an analyzer already unloaded are ignored.
    private var generation = 0
    /// The context words the analyzer was given last, so one loaded in its place gets them too.
    private var words: [String] = []
    /// A finalize of this analyzer did not return in time: the last stretch of audio it heard may still be open in it,
    /// and a capture fed right after would get those words back at its start. It serves no other capture: the next
    /// prepare or start loads a new one (in the middle of a capture, `renew` already did).
    private var stale = false
    private var source: (any VoiceAudioSource)?
    private var capturing = false
    /// What a capture adds, while one runs.
    private var voice: Voice?
    /// Results that end at or before this time belong to words already sent or dropped.
    private var over: CMTime = .zero
    /// A new analyzer on its way to take the place of a stuck one, in the middle of a capture.
    private var renewal: Renewal?
    /// Voice mode is over on this phone: nothing loads or opens any more.
    private var shut = false
    /// The microphone was closed by a call or Siri, not by the person: the interruption's end opens it again.
    private var mutedByInterruption = false
    /// The system's mute as this capture knows it: the state the app last set on it, or the person's gesture taken
    /// since; off as a capture starts (`systemMuteAtStart`). A report that says the same changes nothing.
    private var systemState: Bool?
    /// Until when a report against `systemState` is a late one, not the person's gesture. The system reports the app's
    /// own states back as changes, late, and with AirPods also as the microphone opens, still the mute the app is about
    /// to lift. Taken for gestures, those reports would close the microphone an unmute just opened. While the
    /// microphone stays closed nothing is late: a report against the app's mute then is the person unmuting with the
    /// gesture.
    private var lateUntil: ContinuousClock.Instant?

    /// A capture: where utterances end, the words of the one in progress, and whether the microphone is closed by a
    /// mute. `capturing` stays true through a mute: it is a pause of the same capture.
    private final class Voice {
        let endpoint: Endpoint
        var tick: Task<Void, Never>?
        /// Which words belong to which utterance, by audio time.
        var book = UtteranceBook()
        var finalizing = false
        /// A drop asked while an utterance was being closed: the words heard up to then go once it is out.
        var dropThrough: CMTime?
        var muted = false
        /// Whether the echo canceller runs, as the capture last found it.
        var voiceProcessing = false
        /// What the computer is told of the microphone.
        var mic: MicReport?
        init(endpoint: Endpoint) { self.endpoint = endpoint }
    }

    /// A new analyzer being loaded, in the middle of a capture, to take the place of `old`, whose finalize did not
    /// return. Nothing waits for it but the end of an utterance: a mute, a stop or a cancel is answered meanwhile.
    private final class Renewal {
        let voice: Voice
        let old: SpeechAnalyzer
        /// Where the new analyzer starts hearing: the end of the words sent or dropped last, on the feed's timeline.
        var from: CMTime
        init(voice: Voice, old: SpeechAnalyzer, from: CMTime) {
            self.voice = voice
            self.old = old
            self.from = from
        }

        /// Words dropped or sent up to `end` are not heard again.
        func after(_ end: CMTime) {
            if CMTimeCompare(end, from) > 0 { from = end }
        }
    }

    /// How long the end of an utterance waits for its last words to settle once the analyzer has finalized.
    private static let settle: Duration = .milliseconds(400)
    /// How long a finalize may take before the recognizer goes on without it: one that never returns would keep a
    /// mute, a stop or the end of an utterance waiting for good.
    nonisolated static let finalizeBound: Duration = .seconds(2)
    /// How long a new analyzer's load may take, at a start or in the middle of a capture.
    static let loadBound: Duration = .seconds(10)
    /// How long a prepare's load may take: a cold model can take longer than a start may.
    static let prepareBound: Duration = .seconds(60)
    /// How much of the audio given lately a capture keeps: what came after the end of an utterance, through its
    /// finalize, the words' settling and a new analyzer's load, is heard again by the analyzer that takes the place of
    /// a stuck one.
    private static let replayWindow: Duration = finalizeBound + settle + loadBound + .seconds(1)
    /// How often a model's download reports its progress.
    private static let progressEvery: Duration = .milliseconds(500)
    /// How long after the app sets the system's mute, with the microphone open, a report against it is a late one.
    private static let echoWindow: Duration = .seconds(1)
    /// How long after the microphone opens again a report against the app's state is a late one: the route may take a
    /// moment to start (a headset switching profile as its microphone opens).
    private static let reopenEchoWindow: Duration = .seconds(2)

    init(outlet: SpeechOutlet, levels: VoiceLevels, host: VoiceAudioHost, playback: VoicePlayback,
         systemMute: (any VoiceSystemMute)?, usesMicrophone: Bool, makeSource: @escaping MakeSource) {
        self.outlet = outlet
        self.levels = levels
        self.host = host
        self.playback = playback
        self.systemMute = systemMute
        self.usesMicrophone = usesMicrophone
        self.makeSource = makeSource
        playback.onVoiceBusy = { [weak self] busy in self?.voiceBusy(busy) }
        host.lost = { [weak self] in self?.micLost($0) }
        host.voiceProcessingChanged = { [weak self] in self?.voiceProcessingChanged() }
    }

    /// The microphone is open and heard: captured, and not muted.
    var hearing: Bool { capturing && !(voice?.muted ?? true) }

    /// The one transcriber setup voice mode uses: live text as it is heard (volatile), quickly, plain text.
    nonisolated static func transcriber(for locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                          attributeOptions: [])
    }

    /// The language Apple recognizes for `requested` (equivalent identifiers included), if any.
    nonisolated static func supportedLocale(_ requested: String) async -> Locale? {
        guard SpeechTranscriber.isAvailable else { return nil }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: requested))
    }

    func handle(_ command: SpeechCommand) async {
        guard !shut else { return }
        switch command {
        case .prepare(let locale, let words): await prepare(locale, words: words)
        case .start(let voiceProcessing, let eou): await start(voiceProcessing: voiceProcessing, eou: eou)
        case .context(let words): await setContext(words)
        case .stop: await end(cancelled: false)
        case .cancel: await end(cancelled: true)
        case .mute(let send): await mute(true, by: .app, send: send)
        case .unmute: await mute(false, by: .app)
        case .play, .playEnd, .stopPlayback, .say, .voices: break
        }
    }

    // MARK: Preparing

    /// Loads the model for `requested` with `words` as contextual strings, downloading it first when the phone doesn't
    /// have it, and says `ready`. The microphone stays closed. A prepare that fails leaves nothing loaded, so a start
    /// can't go on in the language loaded before.
    func prepare(_ requested: String, words: [String]) async {
        if capturing {
            return outlet.send(.error(code: .busy, text: "voice mode is listening", locale: requested))
        }
        let supported = await Self.supportedLocale(requested)
        guard !shut else { return }
        // Same language as already loaded, by an analyzer still sound: only the words change.
        if let supported, analyzer != nil, !stale, locale?.identifier == supported.identifier {
            guard await setContext(words) else { return }
            preparedLocale = requested
            return outlet.send(.ready(locale: requested))
        }
        await unload()
        guard let locale = supported else {
            let text = "this iPhone has no speech model for \(requested)"
            return outlet.send(.error(code: .localeUnsupported, text: text, locale: requested))
        }
        guard await install(locale, requested: requested), !shut else { return }
        guard await load(locale, words: words, answering: requested, within: Self.prepareBound) else { return }
        preparedLocale = requested
        outlet.send(.ready(locale: requested))
    }

    /// Makes `locale`'s model this app's and downloads it when the phone doesn't have it yet, saying how far it is
    /// every half second: each report gives the computer's start more time. False, said, when it can't.
    private func install(_ locale: Locale, requested: String) async -> Bool {
        do {
            try await Self.reserve(locale)
        } catch {
            guard !shut else { return false }
            let text = "the speech model for \(requested) could not be reserved: \(error)"
            outlet.send(.error(code: .internal, text: text, locale: requested))
            return false
        }
        do {
            guard let request = try await AssetInventory.assetInstallationRequest(
                supporting: [Self.transcriber(for: locale)]) else { return true }
            guard !shut else { return false }
            let progress = request.progress
            let outlet = outlet
            outlet.send(.assets(locale: requested, state: .installing, progress: progress.fractionCompleted))
            let reporter = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.progressEvery)
                    if Task.isCancelled { return }
                    outlet.send(.assets(locale: requested, state: .installing, progress: progress.fractionCompleted))
                }
            }
            defer { reporter.cancel() }
            try await request.downloadAndInstall()
            reporter.cancel()
            guard !shut else { return false }
            outlet.send(.assets(locale: requested, state: .installed, progress: nil))
            return true
        } catch {
            guard !shut else { return false }
            let text = "the speech model for \(requested) was not installed: \(error)"
            outlet.send(.error(code: .assetsMissing, text: text, locale: requested))
            return false
        }
    }

    /// Reserves `locale`'s model for this app, which keeps it on the phone and usable. The system allows an app a few
    /// languages: when all are taken, one voice mode no longer speaks gives its place.
    private static func reserve(_ locale: Locale) async throws {
        do {
            try await AssetInventory.reserve(locale: locale)
        } catch {
            guard (error as? SFSpeechError)?.code == .tooManyAssetLocalesAllocated else { throw error }
            let id = locale.identifier(.bcp47)
            guard let other = await AssetInventory.reservedLocales.first(where: { $0.identifier(.bcp47) != id }) else {
                throw error
            }
            await AssetInventory.release(reservedLocale: other)
            try await AssetInventory.reserve(locale: locale)
        }
    }

    /// Loads a new analyzer for `locale` (nothing loaded before): its model, the words as context, its results
    /// followed. What fails is said as the answer to `requested`, the language a prepare asked for, or with no
    /// language named for a start; nothing stays loaded then, also when the load takes longer than `limit` (one that
    /// comes later is let go).
    private func load(_ locale: Locale, words: [String], answering requested: String?, within limit: Duration) async
        -> Bool {
        let name = requested ?? locale.identifier
        let made: Made
        switch await bounded(locale, words: words, requested: name, within: limit) {
        case .success(let m)?: made = m
        case .failure(let e)?:
            if !shut { outlet.send(.error(code: e.code, text: e.text, locale: requested)) }
            return false
        case nil:
            if !shut {
                outlet.send(.error(code: .internal, text: "the speech model for \(name) did not load within \(limit)",
                                   locale: requested))
            }
            return false
        }
        // Voice mode ended while it loaded: not wanted.
        guard !shut else {
            made.discard()
            return false
        }
        self.locale = locale
        self.words = words
        let levels = levels
        feed = VoiceFeed(format: made.format, input: made.input, levels: levels,
                         keep: Self.replayWindow) { [weak self] in
            let why = $0
            Task { @MainActor in self?.micLost(why) }
        }
        over = .zero
        follow(made)
        return true
    }

    /// An analyzer started, waiting for its input. Handed once from its load to whoever takes it: the recognizer, or
    /// the end of a load it no longer waits for, which lets it go.
    private struct Made: @unchecked Sendable {
        let analyzer: SpeechAnalyzer
        let transcriber: SpeechTranscriber
        let input: AsyncStream<AnalyzerInput>.Continuation
        let format: AVAudioFormat

        /// Not wanted: its input ends and the analyzer is ended, not waited for.
        func discard() {
            input.finish()
            let analyzer = analyzer
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private struct NotMade: Error {
        let code: SpeechErrorCode
        let text: String
    }

    /// Starts an analyzer for `locale`'s model, the words as context; nothing of it stays when it fails.
    private nonisolated static func make(_ locale: Locale, words: [String], requested: String) async
        -> Result<Made, NotMade> {
        let transcriber = transcriber(for: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            return .failure(NotMade(code: .internal, text: "no audio format for the speech model"))
        }
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        do {
            try await analyzer.setContext(context(words))
            try await analyzer.prepareToAnalyze(in: copy(format))
            try await analyzer.start(inputSequence: stream)
        } catch {
            input.finish()
            // Ended as one whose finalize did not return is: waited for at most as long, then left to end by itself.
            _ = await voiceWithin(finalizeBound) { await analyzer.cancelAndFinishNow() }
            return .failure(NotMade(code: modelMissing(error) ? .assetsMissing : .internal,
                                    text: "the recognizer did not start: \(error)"))
        }
        return .success(Made(analyzer: analyzer, transcriber: transcriber, input: input, format: format))
    }

    /// `make`, waited for at most `limit`: nil past it. The load runs on by itself; an analyzer it still makes is let
    /// go once it comes.
    private func bounded(_ locale: Locale, words: [String], requested: String, within limit: Duration) async
        -> Result<Made, NotMade>? {
        let made = await voiceWithin(limit, {
            await Self.make(locale, words: words, requested: requested)
        }, late: { made in
            if case .success(let made) = made { made.discard() }
        })
        if made == nil { voiceLog.error("a new analyzer did not load within \(limit, privacy: .public)") }
        return made
    }

    /// `made` is the analyzer from now on: its results are the ones read, those of any analyzer before it are ignored.
    private func follow(_ made: Made) {
        analyzer = made.analyzer
        input = made.input
        stale = false
        generation += 1
        let loaded = generation
        let transcriber = made.transcriber
        results = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self, self.generation == loaded else { return }
                    self.received(result)
                }
                // The stream ended on its own, with no error: the recognizer no longer listens, and a capture would
                // wait for words that never come. It is reported as a failure, which unloads it for the next prepare.
                guard let self, self.generation == loaded, !Task.isCancelled else { return }
                self.failed(ResultsEnded())
            } catch {
                guard let self, self.generation == loaded, !Task.isCancelled else { return }
                self.failed(error)
            }
        }
    }

    // MARK: A stuck analyzer

    /// In the middle of a capture, puts a new analyzer in the place of one whose finalize did not return: the stretch
    /// of audio still open in it would come back at the start of the next words, or take them with it. The new one
    /// first hears again what came after `from`, where the words just sent or dropped end, so nothing said meanwhile is
    /// lost or heard twice; its timeline starts there. The old one is let go.
    ///
    /// The load runs on its own: commands are answered meanwhile (a mute or a drop moves `from` past the words
    /// dropped, a stop or a cancel ends the capture and lets the new analyzer go once it comes); only the end of an
    /// utterance waits for it. A load that fails or takes longer than `loadBound` ends the capture with an error: the
    /// stuck analyzer can't be trusted to hear. It stays loaded, marked stale, and the next start replaces it.
    private func renew(_ v: Voice, from: CMTime) {
        if let renewal {
            renewal.after(from)
            return
        }
        guard capturing, voice === v, let feed, let locale, let old = analyzer else { return }
        let r = Renewal(voice: v, old: old, from: from)
        renewal = r
        let words = words
        Task { await self.renewed(r, feed: feed, locale: locale, words: words) }
    }

    private func renewed(_ r: Renewal, feed: VoiceFeed, locale: Locale, words: [String]) async {
        let loaded = await bounded(locale, words: words, requested: locale.identifier, within: Self.loadBound)
        // The capture ended meanwhile (it let the renewal go): the new analyzer is not wanted.
        guard renewal === r, !shut else {
            if case .success(let made)? = loaded { made.discard() }
            return
        }
        renewal = nil
        guard case .success(let made)? = loaded, made.format == feed.format else {
            if case .success(let made)? = loaded { made.discard() }
            let why = switch loaded {
            case nil: "a new analyzer did not load within \(Self.loadBound)"
            case .failure(let e)?: e.text
            case .success?: "the new analyzer takes another audio format"
            }
            return hearingLost("the recognizer stopped hearing: its finalize did not return, and \(why)")
        }
        results?.cancel()
        input?.finish()
        feed.retarget(made.input, from: r.from)
        follow(made)
        over = .zero
        r.voice.book = UtteranceBook()
        voiceLog.info("a new analyzer took the place of the one whose finalize did not return")
        let old = r.old
        Task { _ = await voiceWithin(Self.finalizeBound) { await old.cancelAndFinishNow() } }
        // Words the computer sent while the new one was loading went to the old one.
        if self.words != words { _ = await setContext(self.words) }
    }

    /// Waits for a new analyzer on its way, if any: at most `loadBound` and a moment.
    private func renewalOver() async {
        while renewal != nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// The capture can no longer hear: it ends, and the computer is told why (an error that names no language ends
    /// voice mode). The analyzer stays loaded and marked stale: the next start replaces it.
    private func hearingLost(_ why: String) {
        guard capturing, let feed else { return }
        voiceLog.error("\(why, privacy: .public)")
        closeCapture(feed)
        endCapture(at: feed.fedTime)
        outlet.send(.error(code: .internal, text: why, locale: nil))
    }

    // MARK: Capturing

    /// Opens the microphone into the prepared analyzer: `mic`, then `listening`, once it gives sound. The source is
    /// made only once the checks pass, so a refused start never touches the audio hardware.
    func start(voiceProcessing: Bool, eou: EndOfUtterance) async {
        if capturing {
            return outlet.send(.error(code: .busy, text: "voice mode is listening already", locale: nil))
        }
        // An analyzer whose finalize never came back is replaced before it hears anything more.
        if stale, let locale {
            let words = words
            // Only the analyzer is new: a `say` still speaks the language the computer prepared.
            let prepared = preparedLocale
            await unload()
            guard await load(locale, words: words, answering: nil, within: Self.loadBound) else { return }
            preparedLocale = prepared
        }
        guard !shut else { return }
        guard analyzer != nil, let feed else {
            return outlet.send(.error(code: .internal, text: "start before prepare", locale: nil))
        }
        // The app asks for the microphone itself, before it takes the voice: the engine never prompts.
        if usesMicrophone, AVAudioApplication.shared.recordPermission != .granted {
            return outlet.send(.error(code: .micDenied, text: "microphone access is not granted", locale: nil))
        }
        // The engine will carry the voice as well as the microphone, whatever order they come in.
        host.reserveOutput()
        playback.keepOutput = true
        let outlet = outlet
        let endpoint = Endpoint(min: eou.min, max: eou.max, hang: eou.hang, trailing: Set(eou.trailing ?? [])) {
            outlet.send(.speechStart)
        }
        feed.onEnergy { endpoint.window(db: $0) }
        let started = Voice(endpoint: endpoint)
        feed.open(keeping: true)
        let source = makeSource(host, voiceProcessing)
        do {
            let (device, rate) = try source.start(into: feed)
            self.source = source
            capturing = true
            voice = started
            mutedByInterruption = false
            // Without the echo canceller, voice mode listens in half duplex.
            started.voiceProcessing = source.voiceProcessing
            let mic = MicReport(device: device, rate: rate, voiceProcessing: source.voiceProcessing)
            started.mic = mic
            systemState = Self.systemMuteAtStart
            lateUntil = nil
            // The start cue plays as the microphone is announced: that waits for the microphone's sound, so a headset
            // still switching profile doesn't swallow the cue. A microphone that gives no audio at all is announced
            // anyway after a while.
            let number = feed.announceOnSound {
                outlet.send(mic.announce())
                outlet.send(.listening)
            }
            Task { [feed] in
                try? await Task.sleep(for: VoiceReadyGate.longest)
                feed.announceNow(number)
            }
            started.tick = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(40))
                    await self?.checkEnd()
                }
            }
            watchSystemMute()
            onFloor?()
        } catch {
            feed.close()
            feed.onEnergy(nil)
            releaseOutput()
            outlet.send(.error(code: .micLost, text: "\(error)", locale: nil))
        }
    }

    /// Ends the capture: the sentence in progress is dropped, never sent as a request. Answered `stopped` unless
    /// `quietly` (the connection dropped: nobody hears the answer). `keepingOutput`: the engine goes on running
    /// output-only, so the app keeps running with the phone locked until the voice resumes or ends.
    private func end(cancelled: Bool, quietly: Bool = false, keepingOutput: Bool = false) async {
        guard capturing, analyzer != nil, let feed else {
            if !quietly { outlet.send(.stopped(cancelled: cancelled)) }
            return
        }
        await settled(voice)
        if capturing {
            closeCapture(feed, keepingOutput: keepingOutput)
            endCapture(at: feed.fedTime)
        }
        if !quietly { outlet.send(.stopped(cancelled: cancelled)) }
        await finalizeUnlessStale(cancelled ? "cancel" : "stop")
    }

    /// The connection dropped: the microphone closes and the words in progress are dropped; the next start (once the
    /// voice resumes) opens it again.
    func suspend() async {
        await end(cancelled: true, quietly: true, keepingOutput: true)
    }

    /// After a capture's end, the analyzer finalizes what it heard, so none of it comes back in the next capture; one
    /// whose finalize already did not return is replaced at the next start instead.
    private func finalizeUnlessStale(_ why: String) async {
        guard let analyzer, !stale else { return }
        await finalize(analyzer, why)
    }

    /// Voice mode is over on this phone: the capture closes, the engine stops, the analyzer ends on its own.
    func shutDown() {
        shut = true
        if let feed, capturing { closeCapture(feed) }
        voice = nil
        renewal = nil
        host.shutdown()
        generation += 1
        results?.cancel()
        results = nil
        input?.finish()
        input = nil
        feed = nil
        locale = nil
        if let analyzer {
            self.analyzer = nil
            Task { _ = await voiceWithin(Self.finalizeBound) { await analyzer.cancelAndFinishNow() } }
        }
    }

    /// The analyzer finalizes what it heard so far, waited for at most `finalizeBound`: past it the recognizer goes on
    /// as if it had returned, and the analyzer is replaced: before the next capture, or, in the middle of a capture, by
    /// the step that waited (`renew`). The finalize runs on by itself; what it still yields comes too late to count
    /// twice: the step marked that audio as over (`over`, the utterance book's boundary) and a result about it is
    /// dropped. Whether it returned in time.
    @discardableResult
    private func finalize(_ analyzer: SpeechAnalyzer, _ why: String) async -> Bool {
        let inTime: Bool = await voiceWithin(Self.finalizeBound) { _ = try? await analyzer.finalize(through: nil) }
        guard !inTime else { return true }
        voiceLog.error(
            "finalize (\(why, privacy: .public)) did not return within \(Self.finalizeBound, privacy: .public)")
        if self.analyzer === analyzer { stale = true }
        return false
    }

    // MARK: Utterances

    private static func ms(since start: ContinuousClock.Instant) -> Double {
        let d = ContinuousClock.now - start
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    /// Gives the words of an utterance being closed a moment to settle, at most `settle`: volatile words still to
    /// become final, or the rest of words a final settled only in part. The book is read afresh each time: results go
    /// on arriving meanwhile.
    private static func waitForWords(_ book: () -> UtteranceBook) async {
        let deadline = ContinuousClock.now + settle
        repeat {
            try? await Task.sleep(for: .milliseconds(20))
        } while book().settling && ContinuousClock.now < deadline
    }

    /// Waits for an utterance being closed, or words being dropped: a command that ends or pauses the capture comes
    /// after it. Each is bounded (a finalize, the words' settling, a drop asked meanwhile), so this is too.
    private func settled(_ v: Voice?) async {
        guard let v else { return }
        while v.finalizing { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// Called every 40 ms during a capture: ends the utterance once its silence is long enough, or its words have
    /// stopped changing.
    private func checkEnd() async {
        // While a new analyzer is on its way, the words are its own to settle: the utterance ends once it hears them.
        guard let v = voice, !v.finalizing, renewal == nil, capturing, !v.muted else { return }
        let latest = v.book.pendingText.isEmpty ? v.book.lastFinalText : v.book.pendingText
        guard let speechEnd = v.endpoint.due(at: Endpoint.now(), endsSentence: Endpoint.endsSentence(latest),
                                             trailsOff: v.endpoint.trailsOff(latest),
                                             words: v.book.heardText) else { return }
        await endUtterance(v, speechEnd: speechEnd)
    }

    /// The utterance is over: the analyzer finalizes what it heard, the last words get a moment to settle, and the
    /// words go out as one `utterance`. Noise with no words ends silently. The analyzer carries on with whatever comes
    /// next.
    private func endUtterance(_ v: Voice, speechEnd: Double) async {
        guard renewal == nil, let analyzer, let feed, !v.finalizing else { return }
        v.finalizing = true
        // Speech that starts while this one settles is announced once this one is out.
        v.endpoint.hold()
        defer {
            v.finalizing = false
            v.endpoint.release()
        }
        v.endpoint.reset()
        let began = ContinuousClock.now
        let end = feed.fedTime
        // Where the silence began on the analyzer's timeline: the audio fed so far, less the silence waited since.
        let boundary = max(0, end.seconds - (Endpoint.now() - speechEnd) / 1000)
        let inTime = await finalize(analyzer, "utterance end")
        await Self.waitForWords { v.book }
        guard voice === v else { return }
        let text = v.book.close(boundary: boundary)
        over = end
        if !text.isEmpty {
            outlet.send(.utterance(text: text, speechEnd: speechEnd, finalizeMs: Self.ms(since: began)))
        }
        // The words sent may run past `end` (volatile words taken whole, over words said while the finalize was
        // awaited): the analyzer put in the stuck one's place hears what came after them.
        if !inTime {
            renew(v, from: CMTimeMaximum(end, CMTime(seconds: v.book.closedThrough, preferredTimescale: end.timescale)))
        }
        await dropsAsked(v)
    }

    // MARK: Muting

    /// Closes or reopens the microphone for real, with the capture still running: no `stopped`. A mute in the middle
    /// of an utterance drops its words, so a sentence cut by a mute never becomes a request; only `send` (the release
    /// of hold-to-talk) ends it and sends it first. An app's mute is set on the system too, so the system's gesture (an
    /// AirPods stem press) toggles from the app's state. Answered with `muted`, also when nothing changes: the app's
    /// unmute once the microphone gives sound again (within 2.5 s; sooner if the next mute or the stop closes it
    /// first), since a headset switching profile as it reopens loses what plays meanwhile and the computer plays its
    /// unmute cue on the answer. The system's own unmute is answered at once: the headset makes its own sound. A mute
    /// while the start's `mic` and `listening` still wait for the microphone's sound sends them first: the capture is
    /// on, only closed.
    private func mute(_ on: Bool, by who: SpeechMuteSource, send: Bool = false) async {
        guard capturing, let v = voice else { return outlet.send(.muted(on, by: who)) }
        await settled(v)
        if on, send, !v.muted {
            // The words go out settled by the analyzer that hears them: a new one on its way takes them over first.
            await renewalOver()
            await settled(v)
            if capturing, voice === v, v.endpoint.isSpeaking { await endUtterance(v, speechEnd: v.endpoint.speechEnd) }
        }
        guard capturing, voice === v, let feed, let source else { return outlet.send(.muted(on, by: who)) }
        // While a call or Siri has the audio the microphone can't open: the system keeps it closed, and the
        // interruption's end opens it. An interruption may end with no word: the person's unmute takes the audio back
        // when it can.
        if !on, v.muted, host.interrupted, !(who == .app && (try? host.endInterruption()) != nil) {
            mutedByInterruption = true
            return outlet.send(.muted(true, by: .system))
        }
        // The person's own mute: the interruption's end leaves it alone.
        if who == .app { mutedByInterruption = false }
        var waiting: Int?
        if v.muted != on {
            if on {
                feed.close(announcing: true)
                if !send { await dropUtterance(v) }
                do { try source.suspend() } catch { return micLost("the microphone did not close: \(error)") }
                v.muted = true
            } else {
                feed.open(keeping: true)
                do { try source.resume() } catch { return micLost("the microphone did not reopen: \(error)") }
                // The app's unmute is answered once the microphone gives sound, before that sound's first level.
                var answer: (@Sendable () -> Void)?
                if who == .app {
                    let outlet = outlet
                    answer = { outlet.send(.muted(false, by: .app)) }
                }
                waiting = feed.unmuted(answering: answer)
                v.muted = false
                lateFor(Self.reopenEchoWindow)
            }
            onFloor?()
        }
        if who == .app { setSystemMute(on) }
        guard let number = waiting else { return outlet.send(.muted(on, by: who)) }
        Task { [feed] in
            try? await Task.sleep(for: VoiceReadyGate.longest)
            feed.announceNow(number)
        }
    }

    /// A call or Siri took the audio: the microphone closes as the system's mute closes it, and the computer hears
    /// `muted` by the system. A microphone the person had muted stays theirs.
    func interruptionBegan() async {
        guard capturing, let v = voice else { return }
        await settled(v)
        guard capturing, voice === v, !v.muted else { return }
        mutedByInterruption = true
        await mute(true, by: .system)
    }

    /// The call or Siri gave the audio back. With `resume` a microphone the interruption closed opens again; without,
    /// it stays closed until the person unmutes. The engine comes back either way for what plays.
    func interruptionEnded(resume: Bool) async {
        do {
            try host.endInterruption()
        } catch {
            // Still another app's: the person's unmute, or the app back in front, tries again.
            let why = String(describing: error)
            voiceLog.error("the audio is not back after an interruption: \(why, privacy: .public)")
            return
        }
        if resume, mutedByInterruption, capturing, let v = voice, v.muted {
            mutedByInterruption = false
            await mute(false, by: .system)
            return
        }
        mutedByInterruption = false
        do {
            try host.rebuild()
        } catch {
            let why = String(describing: error)
            voiceLog.error("the audio did not come back after an interruption: \(why, privacy: .public)")
        }
    }

    /// Sets the system's mute to the app's. With the microphone open, reports against it are late ones for a moment;
    /// set while it is closed, they are once it opens again.
    private func setSystemMute(_ on: Bool) {
        guard let systemMute else { return }
        systemState = on
        if !(voice?.muted ?? true) { lateFor(Self.echoWindow) }
        systemMute.set(on)
    }

    /// Reports against the app's state are late ones for `window` from now, or longer if they already were.
    private func lateFor(_ window: Duration) {
        let until = ContinuousClock.now + window
        lateUntil = lateUntil.map { max($0, until) } ?? until
    }

    /// The system's mute changed: the person's gesture, unless it says what the capture already knows or comes against
    /// the app's state while reports are late ones. A late one is answered by setting the app's state on the system
    /// again, so the system and its headset show what the app does.
    private func systemMuted(_ muted: Bool) async {
        let open = voice.map { !$0.muted } ?? false
        switch Self.judge(muted, known: systemState, lateUntil: lateUntil, at: .now, open: open) {
        case .known:
            return
        case .late:
            if let known = systemState { systemMute?.set(known) }
        case .gesture:
            systemState = muted
            await mute(muted, by: .system)
        }
    }

    /// The system's mute as a capture knows it when it starts: off. A capture starts with the microphone open, and the
    /// app's mute on the system is lifted whenever one ends, so the report the system makes as a capture starts
    /// watching it, that its mute is off, says nothing new.
    static let systemMuteAtStart: Bool? = false

    /// What a report of the system's mute is to a capture.
    enum SystemMuteReport: Equatable {
        /// It says the state the capture already knows.
        case known
        /// It comes against the state the app set a moment ago, with the microphone open: the system catching up.
        case late
        /// The person's own gesture (an AirPods stem press).
        case gesture
    }

    /// What a report that the system's mute is `muted` is, given the state the capture knows (`known`), until when
    /// reports against it are late ones, and whether the microphone is open.
    nonisolated static func judge(_ muted: Bool, known: Bool?, lateUntil: ContinuousClock.Instant?,
                                  at now: ContinuousClock.Instant, open: Bool) -> SystemMuteReport {
        if muted == known { return .known }
        if known != nil, let lateUntil, now <= lateUntil, open { return .late }
        return .gesture
    }

    /// Drops the words of the utterance in progress: what the recognizer heard up to now, and what it has yet to say
    /// about that audio, never reaches an utterance.
    private func dropUtterance(_ v: Voice) async {
        guard voice === v, analyzer != nil, let feed else { return }
        let end = feed.fedTime
        // An utterance being closed goes out first: what was heard up to now is dropped once it is.
        if v.finalizing {
            v.dropThrough = CMTimeMaximum(v.dropThrough ?? end, end)
            return
        }
        v.finalizing = true
        defer { v.finalizing = false }
        await drop(v, through: end)
        await dropsAsked(v)
    }

    /// Drops asked while the capture's closing was held (a reply that started in half duplex, an echo canceller lost)
    /// apply once it is over, a new utterance's `speechStart` still held: the words they drop are never announced.
    /// They belong to their capture: once it has ended they end with it.
    private func dropsAsked(_ v: Voice) async {
        while voice === v, let through = v.dropThrough {
            v.dropThrough = nil
            await drop(v, through: through)
        }
    }

    /// Drops the words heard through `end`, with the capture's closing held (`finalizing`). Nothing for a capture that
    /// has ended: what it would set (`over`) is the next capture's by then.
    private func drop(_ v: Voice, through end: CMTime) async {
        guard voice === v, let analyzer else { return }
        v.endpoint.reset()
        _ = v.book.close(boundary: end.seconds)
        over = end
        // A new analyzer on its way starts after the words dropped; the stuck one is not asked to finalize again.
        if let renewal { return renewal.after(end) }
        if !(await finalize(analyzer, "words dropped")) { renew(v, from: end) }
    }

    /// Without an echo canceller the microphone would take the voice for the person: while a reply plays, the capture
    /// hears nothing (half duplex), and the words in progress when it starts are dropped.
    private func voiceBusy(_ busy: Bool) {
        guard capturing, let v = voice, let feed, let source, !source.voiceProcessing else { return }
        feed.gate(busy)
        if busy, !v.muted { Task { await self.dropUtterance(v) } }
    }

    /// The engine was built again and the echo canceller came or went with it (a headset that refuses it connected, or
    /// gone; the route still changing under an engine built right after a start): the computer is told with a new
    /// `mic`, naming the device in use now (before the start's announcement, that one says it), and the capture's ears
    /// follow the voice that plays now, as half duplex wants. A reply already playing is not heard from now on, and the
    /// words in progress are dropped, as when one starts.
    private func voiceProcessingChanged() {
        guard capturing, let v = voice, let feed, let source else { return }
        let on = source.voiceProcessing
        guard on != v.voiceProcessing else { return }
        v.voiceProcessing = on
        let now = source.current
        if let event = v.mic?.changed(device: now?.device, rate: now?.rate, voiceProcessing: on) { outlet.send(event) }
        let deaf = !on && playback.voicePlaying
        feed.gate(deaf)
        if deaf, !v.muted { Task { await self.dropUtterance(v) } }
    }

    /// The system's own input-mute gesture (an AirPods stem press) mutes and unmutes like the command does.
    private func watchSystemMute() {
        systemMute?.watch { [weak self] muted in
            Task { await self?.systemMuted(muted) }
        }
    }

    private func unwatchSystemMute() {
        systemMute?.unwatch()
    }

    // MARK: Context and results

    @discardableResult
    private func setContext(_ words: [String]) async -> Bool {
        guard let analyzer else { return true }
        do {
            try await analyzer.setContext(Self.context(words))
            self.words = words
            return true
        } catch {
            if !shut { outlet.send(.error(code: .internal, text: "the words were not taken: \(error)", locale: nil)) }
            return false
        }
    }

    /// Closes the capture. `keepingOutput`: the engine is rebuilt output-only and keeps running (the connection
    /// dropped and the voice may resume: a running engine keeps the app running with the phone locked); otherwise it
    /// goes once nothing plays.
    private func closeCapture(_ feed: VoiceFeed, keepingOutput: Bool = false) {
        capturing = false
        // A new analyzer still on its way is let go once it comes: the stale one stays, and the next start replaces it.
        renewal = nil
        mutedByInterruption = false
        if let voice {
            // `voice` stays until the capture's end so the last words still count as its own. The engine stops wanting
            // its player before the source closes, so closing the microphone is the one rebuild.
            voice.tick?.cancel()
            if keepingOutput {
                host.reserveOutput()
            } else {
                playback.keepOutput = false
                if playback.isIdle { host.dropOutputWish() }
            }
            if voice.muted { setSystemMute(false) }
            unwatchSystemMute()
            feed.gate(false)
        }
        source?.stop()
        source = nil
        feed.close()
        feed.onEnergy(nil)
        if voice != nil, !keepingOutput { releaseOutput() }
        onFloor?()
    }

    /// The engine no longer has to stay up for the voice: it goes once nothing plays.
    private func releaseOutput() {
        playback.keepOutput = false
        if playback.isIdle { host.closeOutput() }
    }

    private func endCapture(at end: CMTime) {
        voice = nil
        over = end
    }

    private func received(_ result: SpeechTranscriber.Result) {
        // Words heard after a capture's end belong to none.
        guard let voice else { return }
        if CMTimeCompare(over, .zero) > 0, CMTimeCompare(result.range.end, over) <= 0 { return }
        let text = String(result.text.characters)
        // Sorted into utterances by audio time (UtteranceBook).
        let (start, end) = (result.range.start.seconds, result.range.end.seconds)
        if result.isFinal {
            voice.book.final(text, start: start, end: end)
        } else {
            voice.book.volatile(text, start: start, end: end)
            outlet.send(.volatile(text: text))
        }
    }

    private struct ResultsEnded: Error, CustomStringConvertible {
        var description: String { "its results ended" }
    }

    /// The transcriber's results ended, in an error or on their own: capture closes and nothing stays loaded; the next
    /// prepare loads anew.
    private func failed(_ error: any Error) {
        if let feed, capturing { closeCapture(feed) }
        voice = nil
        generation += 1
        analyzer = nil
        feed = nil
        input?.finish()
        input = nil
        locale = nil
        guard !shut else { return }
        outlet.send(.error(code: .internal, text: "the recognizer stopped: \(error)", locale: nil))
    }

    /// The microphone went away for good mid-capture: capture closes, what wasn't sent is dropped, the computer is
    /// told why.
    private func micLost(_ why: String) {
        guard !shut else { return }
        guard capturing, let feed else {
            // The audio output alone (a voice playing, nothing listening): what was playing ends, so nobody waits on
            // it.
            if !playback.isIdle {
                outlet.send(.error(code: .internal, text: why, locale: nil))
                playback.stop()
            }
            return
        }
        closeCapture(feed)
        endCapture(at: feed.fedTime)
        outlet.send(.error(code: .micLost, text: why, locale: nil))
        if let analyzer, !stale { Task { await self.finalize(analyzer, "microphone lost") } }
    }

    /// Nothing loaded from now on. The analyzer's end is waited for as a finalize is, at most `finalizeBound`: one
    /// whose finalize never came back may not end either, and its results are no longer read anyway.
    private func unload() async {
        generation += 1
        results?.cancel()
        results = nil
        input?.finish()
        input = nil
        feed = nil
        locale = nil
        preparedLocale = nil
        stale = false
        if let analyzer {
            self.analyzer = nil
            _ = await voiceWithin(Self.finalizeBound) { await analyzer.cancelAndFinishNow() }
        }
    }

    /// The analyzer refused for lack of a model: removed by the system since the check, or not reserved for this app.
    private nonisolated static func modelMissing(_ error: any Error) -> Bool {
        guard let e = error as? SFSpeechError else { return false }
        return e.code == .noModel || e.code == .assetLocaleNotAllocated
    }

    /// The words as contextual strings: names and the project's terms the recognizer should expect.
    private nonisolated static func context(_ words: [String]) -> AnalysisContext {
        let context = AnalysisContext()
        context.contextualStrings[.general] = words
        return context
    }

    /// A format of its own for the analyzer's actor: the one kept here stays with the feed.
    private nonisolated static func copy(_ format: AVAudioFormat) -> AVAudioFormat {
        AVAudioFormat(streamDescription: format.streamDescription) ?? format
    }
}

/// Runs `work` on its own and waits for it at most `limit`: its value when it ended in time, nil past the limit. Then
/// the caller goes on and the work runs on by itself; its value, whenever it comes, resumes nothing (the first of the
/// two settles the wait) and goes to `late`, so what it made can be let go.
func voiceWithin<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async -> T,
                              late: @escaping @Sendable (T) async -> Void = { _ in }) async -> T? {
    await withCheckedContinuation { (done: CheckedContinuation<T?, Never>) in
        let wait = VoiceOnce(done)
        let timer = Task {
            do { try await Task.sleep(for: limit) } catch { return }
            wait.settle(nil)
        }
        Task {
            let value = await work()
            timer.cancel()
            if !wait.settle(value) { await late(value) }
        }
    }
}

/// `voiceWithin` for work with no value: true when it ended in time.
func voiceWithin(_ limit: Duration, _ work: @escaping @Sendable () async -> Void) async -> Bool {
    await voiceWithin(limit, { await work(); return true }) ?? false
}

/// A wait settled once, by whichever side comes first.
private final class VoiceOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<T?, Never>?
    init(_ waiting: CheckedContinuation<T?, Never>) { self.waiting = waiting }
    /// Whether this settled the wait (false: the other side had already).
    @discardableResult
    func settle(_ value: T?) -> Bool {
        let waiting: CheckedContinuation<T?, Never>? = lock.withLock {
            defer { self.waiting = nil }
            return self.waiting
        }
        waiting?.resume(returning: value)
        return waiting != nil
    }
}

/// The system's input mute for this app: the gesture that mutes (an AirPods stem press) and the state the system keeps.
@MainActor
protocol VoiceSystemMute: AnyObject {
    /// `changed` gets the new state, on the main actor, each time the system's mute changes.
    func watch(_ changed: @escaping @MainActor @Sendable (Bool) -> Void)
    func unwatch()
    /// Sets the state the system keeps, so its gesture toggles from where the app is.
    func set(_ muted: Bool)
}

/// The real one, through AVAudioApplication: the system zeroes the microphone's samples while it is muted, and says
/// each change.
@MainActor
final class VoiceAppInputMute: VoiceSystemMute {
    private var observer: (any NSObjectProtocol)?

    func watch(_ changed: @escaping @MainActor @Sendable (Bool) -> Void) {
        unwatch()
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioApplication.inputMuteStateChangeNotification, object: nil, queue: .main
        ) { note in
            guard let muted = note.userInfo?[AVAudioApplication.muteStateKey] as? Bool else { return }
            MainActor.assumeIsolated { changed(muted) }
        }
    }

    func unwatch() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    func set(_ muted: Bool) {
        try? AVAudioApplication.shared.setInputMuted(muted)
    }
}

/// What a capture tells the computer of its microphone in `mic`: the start announces it once it gives sound, and the
/// echo canceller coming or going later announces it again. The system reconfigures the audio once more right after a
/// start, and the engine built again then may differ from the one the start opened: a change before the announcement
/// only changes what that announcement says, so the computer never hears a state already gone. The announcement goes
/// out from an audio thread and changes come from the main actor, so the state is behind a lock.
final class MicReport: @unchecked Sendable {
    private let lock = NSLock()
    private var device: String
    private var rate: Double
    private var voiceProcessing: Bool
    private var announced = false

    init(device: String, rate: Double, voiceProcessing: Bool) {
        self.device = device
        self.rate = rate
        self.voiceProcessing = voiceProcessing
    }

    /// The start's announcement: the microphone as it is now.
    func announce() -> SpeechEvent {
        lock.withLock {
            announced = true
            return .mic(device: device, rate: rate, voiceProcessing: voiceProcessing)
        }
    }

    /// The engine was built again: the `mic` to send now, once the start has announced the microphone and only when the
    /// echo canceller came or went. `device` and `rate` are the ones in use now, nil when the source can't tell.
    func changed(device: String?, rate: Double?, voiceProcessing: Bool) -> SpeechEvent? {
        lock.withLock {
            if let device { self.device = device }
            if let rate { self.rate = rate }
            guard voiceProcessing != self.voiceProcessing else { return nil }
            self.voiceProcessing = voiceProcessing
            return announced ? .mic(device: self.device, rate: self.rate, voiceProcessing: voiceProcessing) : nil
        }
    }
}
