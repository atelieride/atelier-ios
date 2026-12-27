// The audio engine voice mode runs on: the microphone's tap and the player nodes for the voice and its cues, in one
// engine, so voice processing's echo canceller hears what plays.
import AVFAudio
import os

let voiceLog = Logger(subsystem: "dev.useatelier.ios", category: "voice")

/// The audio engine, one for everything that touches the audio hardware: the microphone's tap and the player nodes
/// that play the computer's voice and its cues. Voice processing's echo canceller works only when the sound it must
/// remove goes through the same engine as the microphone, so capture and playback share this one.
///
/// What the engine is built from is `wantInput` (the tap), `voiceProcessing` and `wantOutput` (the player nodes);
/// `apply()` builds it when that changed and leaves a running engine alone otherwise. An engine with no input and no
/// output is not kept at all.
///
/// A mute closes the microphone for real (the system's microphone indicator goes off), which an engine that keeps
/// running cannot do: its input stays open for as long as it runs, tap or not, and with voice processing the input and
/// output are one unit. So muting rebuilds the engine without an input, output-only (a short gap in what plays, which
/// playback covers by playing its unfinished buffers again); unmuting rebuilds it with the input.
@available(iOS 26, *)
@MainActor
final class VoiceAudioHost {
    /// The rate the player nodes play at and the mixer takes: chunks at any rate are converted to it.
    nonisolated static let playRate = 48_000.0
    static let playFormat = AVAudioFormat(standardFormatWithSampleRate: playRate, channels: 1)!

    private(set) var player = AVAudioPlayerNode()
    /// The cues' node, next to the voice's: a cue plays at once over a reply, and the echo canceller hears it too.
    private(set) var cuePlayer = AVAudioPlayerNode()
    /// Called when the nodes were made again (`mediaReset`), before the engine is built with them.
    var nodesRenewed: (@MainActor () -> Void)?
    /// Called when the engine could not be recovered.
    var lost: (@MainActor (String) -> Void)?
    /// Called each time an engine with the player nodes has started, so playback can resume on it.
    var outputStarted: (@MainActor () -> Void)?
    /// Called after each change of the engine wanted (`voiceProcessingOn` may differ from before: the owner compares).
    var voiceProcessingChanged: (@MainActor () -> Void)?
    /// Makes the audio session ready, before an engine is built.
    var prepareSession: (@MainActor () throws -> Void)?
    /// A call or Siri has the audio: nothing is built until it gives it back.
    private(set) var interrupted = false

    private(set) var engine: AVAudioEngine?
    private var observer: (any NSObjectProtocol)?
    private var feed: VoiceFeed?
    private var wantInput = false
    private var wantOutput = false
    private var voiceProcessing = false
    /// The input refused voice processing during this capture: it runs without it, and later rebuilds don't ask again.
    private var voiceProcessingRefused = false
    /// An engine with voice processing could not be built while the route was still changing: the microphone runs
    /// without it for a moment, until `reask` asks for it again.
    private var voiceProcessingWaiting = false
    private var asks = VoiceProcessingAsks()
    private var reask: Task<Void, Never>?
    /// The engine built again once the route has had time to settle, after a change too soon after the last rebuild.
    private var laterRebuild: Task<Void, Never>?
    private var built: Built?
    /// Counts the engines built: a configuration change is about the engine it was posted for, and one about an engine
    /// replaced since is ignored.
    private var builds = 0
    /// When a configuration change last rebuilt the engine: a new engine can move the route once more (a headset
    /// changing profile as its microphone opens), and that change builds it again only once the route has settled.
    private var changeRebuilt: ContinuousClock.Instant?
    private var inputRate = 0.0

    struct Built: Equatable {
        var input: Bool
        var voiceProcessing: Bool
        var output: Bool
    }

    /// Opens the microphone into `feed`. Returns the device's name and the input's sample rate.
    func openInput(_ feed: VoiceFeed, voiceProcessing: Bool) throws -> (device: String, rate: Double) {
        guard !interrupted else { throw VoiceCaptureError(description: "a call or Siri has the microphone") }
        self.feed = feed
        wantInput = true
        self.voiceProcessing = voiceProcessing
        voiceProcessingRefused = false
        voiceProcessingWaiting = false
        asks = VoiceProcessingAsks()
        reask?.cancel()
        reask = nil
        do {
            try apply()
        } catch {
            closeInput()
            throw error
        }
        return (Self.inputName, inputRate)
    }

    /// Whether the microphone's audio goes through the echo canceller whenever it is open: asked for, not refused, and
    /// not waiting to be asked for again.
    var voiceProcessingOn: Bool { voiceProcessing && !voiceProcessingRefused && !voiceProcessingWaiting }

    /// The microphone the engine takes now and the input's sample rate; nil while it takes none.
    var currentInput: (device: String, rate: Double)? {
        guard built?.input == true, inputRate > 0 else { return nil }
        return (Self.inputName, inputRate)
    }

    /// The microphone of the audio route in use: the iPhone's own, a headset's.
    static var inputName: String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "iPhone Microphone"
    }

    /// Closes the microphone and forgets its feed; the player nodes, if wanted, keep playing.
    func closeInput() {
        wantInput = false
        feed = nil
        try? apply()
    }

    /// A mute: the microphone really closed, the feed kept for `resumeInput`.
    func suspendInput() throws {
        guard wantInput else { return }
        wantInput = false
        try apply()
    }

    /// An unmute: the microphone open again, into the feed it had.
    func resumeInput() throws {
        guard !wantInput, feed != nil else { return }
        wantInput = true
        do {
            try apply()
        } catch {
            wantInput = false
            throw error
        }
    }

    /// The player nodes will be needed: the next engine built has them, so the microphone's engine carries the voice
    /// from the start. Nothing is built yet.
    func reserveOutput() {
        wantOutput = true
    }

    /// When a scheduled buffer counts as heard: played back through the device, latency included.
    var completionType: AVAudioPlayerNodeCompletionCallbackType { .dataPlayedBack }

    var isOutputOpen: Bool { built?.output == true }
    /// The engine with the player nodes is running. The system stops it when the route changes rate or a headset
    /// switches profile, and says so only after: meanwhile it is not.
    var isOutputRunning: Bool { built?.output == true && engine?.isRunning == true }

    /// Makes sure an engine with the player nodes runs.
    func openOutput() throws {
        wantOutput = true
        try apply()
    }

    /// The player nodes are no longer wanted, without touching the running engine: the next change of the
    /// microphone's state builds without them.
    func dropOutputWish() {
        wantOutput = false
    }

    /// The player nodes are no longer needed: an engine that only played stops.
    func closeOutput() {
        wantOutput = false
        try? apply()
    }

    /// A call or Siri took the audio: the system stopped the engine, which goes; nothing is built until
    /// `endInterruption`.
    func interrupt() {
        interrupted = true
        teardown()
    }

    /// The audio session is this app's again, or this throws and the interruption goes on (another app's audio still
    /// has it, or the system won't give it back yet).
    func endInterruption() throws {
        try prepareSession?()
        interrupted = false
    }

    /// The system's media services restarted: every audio object from before is dead, the player nodes and the
    /// converters included, and an interruption under way ended with them. They are made again, then the engine is
    /// built from nothing.
    func mediaReset() throws {
        teardown()
        interrupted = false
        player = AVAudioPlayerNode()
        cuePlayer = AVAudioPlayerNode()
        feed?.renew()
        nodesRenewed?()
        try apply()
    }

    /// Builds again what is wanted, from nothing: after an interruption.
    func rebuild() throws {
        teardown()
        try apply()
    }

    /// Stops everything.
    func shutdown() {
        wantInput = false
        wantOutput = false
        feed = nil
        reask?.cancel()
        reask = nil
        laterRebuild?.cancel()
        laterRebuild = nil
        teardown()
    }

    private func apply() throws {
        defer { voiceProcessingChanged?() }
        guard wantInput || wantOutput, !interrupted else {
            teardown()
            return
        }
        let target = Built(input: wantInput, voiceProcessing: wantInput && voiceProcessingOn, output: wantOutput)
        if built == target, engine != nil { return }
        teardown()
        try prepareSession?()
        do {
            try build(target)
            if target.voiceProcessing { asks.built() }
        } catch {
            teardown()
            // Without voice processing the microphone still listens, in half duplex: for good when the input refused
            // it, for a moment when the route was still changing under the engine.
            guard target.voiceProcessing else { throw error }
            let why = String(describing: error)
            switch asks.failed(refusedByInput: error is VoiceProcessingRefusal) {
            case .refused:
                voiceLog.error("voice processing refused, the microphone opens without it: \(why, privacy: .public)")
                voiceProcessingRefused = true
            case .askAgain(let pause):
                voiceLog.error("voice processing not ready, asked again soon: \(why, privacy: .public)")
                voiceProcessingWaiting = true
                askAgain(after: pause)
            }
            var plain = target
            plain.voiceProcessing = false
            do {
                try build(plain)
            } catch {
                teardown()
                throw error
            }
        }
        if built?.output == true { outputStarted?() }
    }

    private func build(_ target: Built) throws {
        let engine = AVAudioEngine()
        self.engine = engine
        builds += 1
        let current = builds
        // Recorded first: whatever fails below, teardown knows what was attached.
        built = target
        inputRate = 0
        if target.input, let feed {
            let input = engine.inputNode
            if target.voiceProcessing {
                do {
                    try input.setVoiceProcessingEnabled(true)
                } catch {
                    throw VoiceProcessingRefusal(error: error)
                }
                // As little ducking of other audio playing meanwhile as the system allows.
                input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false,
                                                                             duckingLevel: .min)
            }
            inputRate = try installTap(on: engine, feed)
        }
        if target.output {
            for node in [player, cuePlayer] {
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: Self.playFormat)
            }
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconfigure(build: current) }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            throw VoiceCaptureError(description: target.input
                ? "the microphone did not start: \(error.localizedDescription)"
                : "the audio output did not start: \(error.localizedDescription)")
        }
    }

    private func teardown() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let engine {
            engine.stop()
            if built?.input == true { engine.inputNode.removeTap(onBus: 0) }
            if built?.output == true {
                for node in [player, cuePlayer] where node.engine === engine {
                    node.stop()
                    engine.detach(node)
                }
            }
        }
        engine = nil
        built = nil
    }

    private func installTap(on engine: AVAudioEngine, _ feed: VoiceFeed) throws -> Double {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw VoiceCaptureError(description: "no microphone")
        }
        voiceLog.info("the microphone gives \(format.sampleRate) Hz in \(format.channelCount) channels")
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tap(feed))
        return format.sampleRate
    }

    /// The tap's block, made outside the main actor: it runs on an audio thread.
    private nonisolated static func tap(_ feed: VoiceFeed) -> AVAudioNodeTapBlock {
        { buffer, _ in feed.push(buffer) }
    }

    /// The route changed under the engine (a headset connected or gone, AirPods switching profile and rate as their
    /// microphone opens) and the engine stopped. With voice processing on, input and output are one unit set up when
    /// the engine is made, so the engine is built again on the new route, the way a start builds it (a change within
    /// 2 s of the last rebuild waits for the route to settle first); so is one whose input refused voice processing,
    /// which asks for it again (the device that refused it may be gone). Otherwise the tap is installed again with the new format (the feed makes a new converter) and the engine
    /// restarted. A change about an engine already replaced (by a mute, an unmute) is not about this one.
    private func reconfigure(build: Int) {
        guard build == builds, let engine, let built else { return }
        let askRefused = built.input && voiceProcessing && voiceProcessingRefused
        let verdict = RouteChange.verdict(rebuilds: built.voiceProcessing || askRefused,
                                          sinceRebuild: changeRebuilt.map { ContinuousClock.now - $0 })
        if case .rebuildAfter(let wait) = verdict {
            voiceLog.info("audio route changed again: the engine is built again once it settles")
            rebuildLater(after: wait)
            return
        }
        let rebuild = verdict == .rebuild
        voiceLog.info("audio route changed: the engine is \(rebuild ? "built again" : "restarted", privacy: .public)")
        if rebuild {
            changeRebuilt = ContinuousClock.now
            if askRefused {
                voiceProcessingRefused = false
                asks = VoiceProcessingAsks()
            }
            do {
                teardown()
                try apply()
            } catch {
                teardown()
                lost?(built.input ? "the microphone stopped: \(error)" : "the audio output stopped: \(error)")
            }
            return
        }
        do {
            if built.input, let feed {
                engine.inputNode.removeTap(onBus: 0)
                inputRate = try installTap(on: engine, feed)
            }
            engine.prepare()
            try engine.start()
            if built.output { outputStarted?() }
        } catch {
            teardown()
            lost?(built.input ? "the microphone stopped: \(error)" : "the audio output stopped: \(error)")
        }
    }

    /// Builds the engine again after `wait`, for the route as it is then: one change after another (a headset switching
    /// profile as the new engine opens its microphone) builds once every `RouteChange.spacing`.
    private func rebuildLater(after wait: Duration) {
        guard laterRebuild == nil else { return }
        laterRebuild = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.rebuildNow()
        }
    }

    private func rebuildNow() {
        laterRebuild = nil
        guard let built, engine != nil, !interrupted else { return }
        voiceLog.info("the engine is built again on the settled route")
        changeRebuilt = ContinuousClock.now
        do {
            teardown()
            try apply()
        } catch {
            teardown()
            lost?(built.input ? "the microphone stopped: \(error)" : "the audio output stopped: \(error)")
        }
    }

    /// Asks for voice processing again after `pause`, with an engine built afresh, once the route has had time to
    /// settle. A mute or a call meanwhile leaves it to the engine that opens the microphone next.
    private func askAgain(after pause: Duration) {
        reask?.cancel()
        reask = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.reaskVoiceProcessing()
        }
    }

    private func reaskVoiceProcessing() {
        reask = nil
        guard voiceProcessingWaiting else { return }
        voiceProcessingWaiting = false
        guard wantInput, engine != nil, !interrupted else { return }
        voiceLog.info("voice processing asked for again")
        do {
            teardown()
            try apply()
        } catch {
            teardown()
            lost?("the microphone stopped: \(error)")
        }
    }
}

/// What a change of the audio route does to the engine. With voice processing on, input and output are one unit set
/// up when the engine is made: such an engine is built again, never restarted in place (a restart can find an input
/// with no format yet, right after the change). A change soon after the last rebuild waits for the route to settle.
enum RouteChange {
    enum Verdict: Equatable {
        case rebuild
        case rebuildAfter(Duration)
        case restart
    }

    static let spacing: Duration = .seconds(2)

    static func verdict(rebuilds: Bool, sinceRebuild: Duration?) -> Verdict {
        guard rebuilds else { return .restart }
        guard let since = sinceRebuild, since < spacing else { return .rebuild }
        return .rebuildAfter(spacing - since)
    }
}

/// Enabling voice processing on the input threw: the input refuses it.
struct VoiceProcessingRefusal: Error, CustomStringConvertible {
    let error: any Error
    var description: String { "voice processing refused: \(error.localizedDescription)" }
}

/// What becomes of voice processing for a capture when an engine that asked for it could not be built. An input that
/// refuses it (enabling it throws) refuses it for the rest of the capture. Any other failure comes from the route still
/// changing under the engine: right after a start the system reconfigures the audio once more, and an engine built
/// meanwhile can find an input with no format yet. Then the capture goes on without it for a moment and asks again, a
/// few times, before it does without.
struct VoiceProcessingAsks {
    enum Verdict: Equatable {
        case askAgain(after: Duration)
        case refused
    }

    /// How long the route is given to settle before voice processing is asked for again.
    static let pause: Duration = .milliseconds(500)
    /// How many times in a row it is asked for again.
    static let times = 3

    private var failures = 0

    mutating func failed(refusedByInput: Bool) -> Verdict {
        if refusedByInput { return .refused }
        failures += 1
        return failures > Self.times ? .refused : .askAgain(after: Self.pause)
    }

    /// An engine with voice processing was built: a later failure starts the count over.
    mutating func built() {
        failures = 0
    }
}
