// The computer's voice on this phone: PCM chunks it streams, or the phone's own system voice, played on the shared
// audio engine's player node, and short cues on a second node of the same engine. The engine is the one the microphone
// uses (VoiceAudioHost), so voice processing's echo canceller hears what plays.
import AtelierCore
import AVFAudio
import Foundation

/// The loudness of what the voice's player node puts out, in windows of 1/15 s, for the blob. Taps run on an audio
/// thread, so it is behind a lock; nothing is measured unless a reply is playing.
@available(iOS 26, *)
final class VoicePlaybackMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private var sum: Float = 0
    private var count = 0
    private let levels: VoiceLevels

    init(levels: VoiceLevels) {
        self.levels = levels
    }

    func setActive(_ on: Bool) {
        lock.withLock {
            active = on
            sum = 0
            count = 0
        }
    }

    func push(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard active, let samples = buffer.floatChannelData?[0] else { return }
        let window = max(1, Int(buffer.format.sampleRate / VoiceFeed.windowsPerSecond))
        for i in 0..<Int(buffer.frameLength) {
            sum += samples[i] * samples[i]
            count += 1
            if count >= window {
                levels.put(Double(10 * log10(max(sum / Float(count), 1e-16))), from: .playback)
                sum = 0
                count = 0
            }
        }
    }
}

/// A buffer from another thread, handed to the main actor: a copy, since the thread that gave it may reuse it.
struct VoiceHandoff: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer

    init?(copying given: AVAudioPCMBuffer) {
        guard let copy = AVAudioPCMBuffer(pcmFormat: given.format, frameCapacity: given.frameLength) else { return nil }
        copy.frameLength = given.frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: given.audioBufferList))
        let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (from, to) in zip(source, target) {
            guard let data = from.mData, let into = to.mData else { continue }
            memcpy(into, data, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        buffer = copy
    }
}

@available(iOS 26, *)
@MainActor
final class VoicePlayback {
    /// One spoken reply (or one cue): the chunks of one `id`, in the order they came.
    private struct Stream {
        let id: String
        var announced = false
        var ended = false
        /// Chunks scheduled and not yet heard.
        var outstanding = 0
        /// What the lane's converters still held of it once it ended has been put on the node.
        var drained = false
    }

    /// A chunk scheduled on a node, kept until it has been heard: an engine rebuilt under it (a mute, a route change)
    /// plays it again from its start.
    private struct Chunk {
        let seq: Int
        let id: String
        let buffer: AVAudioPCMBuffer
    }

    private enum LaneKind: Sendable { case voice, cue }

    /// A player node and what it plays, strictly in order: a stream's chunks go on the node only once every stream
    /// before it has ended (all its chunks are there), so two replies never mix, even when the second one's audio
    /// comes first (two system-voice sentences render at the same time).
    @MainActor
    private final class Lane {
        let kind: LaneKind
        /// The host's node for this lane, new after the system's media services restarted.
        var node: AVAudioPlayerNode
        var streams: [Stream] = []
        var pending: [Chunk] = []
        /// Chunks that came for a stream still waiting for the ones before it, at their own format (converted when they
        /// go on the node, so a converter's filter runs through the audio in the order it plays).
        var held: [String: [AVAudioPCMBuffer]] = [:]
        /// Counts silencings and engine restarts: completions of chunks scheduled before are ignored.
        var epoch = 0
        /// A converter per source format, kept so its filter carries from chunk to chunk.
        var converters: [String: AVAudioConverter] = [:]

        init(_ kind: LaneKind, node: AVAudioPlayerNode) {
            self.kind = kind
            self.node = node
        }
    }

    private let host: VoiceAudioHost
    private let outlet: SpeechOutlet
    private let meter: VoicePlaybackMeter
    /// Replies, one after the other.
    private let voice: Lane
    /// Cues (a mute, an unmute, the start and the end): heard at once, over a reply that plays.
    private let cues: Lane
    /// Counts silencings of the voice only: a speech being rendered goes on through engine restarts and ends at a
    /// `stopPlayback`.
    private var speechToken = 0
    private var seq = 0
    /// The odd byte a chunk ended on, kept for the next chunk of the same id (a sample is two bytes).
    private var carry: [String: UInt8] = [:]
    private var synths: [String: AVSpeechSynthesizer] = [:]
    /// Buffers each `say` under way has given so far: its watchdog ends one that gives none for `sayStall`.
    private var saying: [String: Int] = [:]
    /// Where each `say` under way hands its buffers over, finished when the say ends.
    private var sinks: [String: AsyncStream<VoiceHandoff?>.Continuation] = [:]
    /// Replies this phone silenced on its own (a call, the connection dropped) while the computer was still sending
    /// them: what comes after for them is not played, and their `played` went out once.
    private var cut: Set<String> = []
    /// The system's voices as `pick` weighs them, read once: listing them takes tens of milliseconds.
    private var candidates: [Candidate]?
    /// A `say` whose next buffer doesn't come within this ends with what it gave: the replies after it go on.
    var sayStall: Duration = .seconds(10)
    /// Lists the system's voices (tests count the calls).
    var listVoices: () -> [Candidate] = VoicePlayback.systemCandidates
    /// Told the frames of each chunk put on a node, by stream (tests add up a reply's audio).
    var scheduled: ((String, AVAudioFrameCount) -> Void)?
    private var tapped = false
    private var voiceBusy = false
    /// Voice mode keeps the engine up between replies: the microphone's echo canceller needs it running.
    var keepOutput = false
    /// Told when a reply starts to be played (or waited on) and when none is left: a capture without an echo canceller
    /// stops hearing meanwhile.
    var onVoiceBusy: ((Bool) -> Void)?
    /// Told at the same moments, for whoever draws the level of who has the floor.
    var onFloor: (() -> Void)?

    init(host: VoiceAudioHost, outlet: SpeechOutlet, levels: VoiceLevels) {
        self.host = host
        self.outlet = outlet
        meter = VoicePlaybackMeter(levels: levels)
        voice = Lane(.voice, node: host.player)
        cues = Lane(.cue, node: host.cuePlayer)
        host.outputStarted = { [weak self] in self?.engineStarted() }
        host.nodesRenewed = { [weak self] in self?.nodesRenewed() }
    }

    /// Nothing is queued or playing.
    var isIdle: Bool { voice.streams.isEmpty && cues.streams.isEmpty }
    /// A reply is playing (cues aside): what a capture without the echo canceller must not hear.
    var voicePlaying: Bool { !voice.streams.isEmpty }

    /// Voice mode ends: the reply stops at once, a cue that plays (the computer's stop cue) is heard to its end, for at
    /// most `limit`, then everything stops.
    func finish(within limit: Duration) async {
        silence(voice)
        let deadline = ContinuousClock.now + limit
        while !cues.streams.isEmpty, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        stop()
    }

    /// `locale`: the language voice mode was prepared for, whose voice a `say` with no voice of its own speaks in.
    func handle(_ command: SpeechCommand, locale: String?) {
        switch command {
        case .play(let id, let pcm, let rate, let cue): play(cue ? cues : voice, id: id, pcm: pcm, rate: rate)
        case .playEnd(let id): end(id)
        case .stopPlayback: silence(voice)
        case .say(let id, let text, let name): say(id: id, text: text, voice: name, locale: locale)
        case .voices: outlet.send(.voices(Self.voices()))
        default: break
        }
    }

    // MARK: Voices

    /// The phone's system voices, each once, as many as fit one event of a reasonable size (a few hundred voices are
    /// about 40 KB).
    static func voices() -> [SpeechVoice] {
        var seen = Set<String>()
        var list = AVSpeechSynthesisVoice.speechVoices().compactMap { voice -> SpeechVoice? in
            guard !voice.identifier.isEmpty, voice.identifier.utf16.count <= 200,
                  seen.insert(voice.identifier).inserted else { return nil }
            return SpeechVoice(id: voice.identifier, name: voice.name, lang: voice.language)
        }
        while !list.isEmpty, let data = try? JSONEncoder().encode(SpeechEvent.voices(list)), data.count > 48_000 {
            list.removeLast(max(1, list.count / 10))
        }
        return list
    }

    /// A system voice as `pick` weighs it.
    struct Candidate: Equatable {
        var id: String
        var language: String
        /// Higher is better: premium, then enhanced, then the default quality.
        var rank: Int
    }

    /// The voice a `say` speaks with: the one named, when this phone has it; for a language (`it-IT`), that
    /// language's best voice; empty or unknown, the best voice of the language voice mode was prepared for.
    static func voice(named name: String, prepared: String?, among all: [Candidate]) -> AVSpeechSynthesisVoice? {
        if !name.isEmpty, let named = AVSpeechSynthesisVoice(identifier: name) { return named }
        if let id = pick(name, prepared: prepared, among: all), let voice = AVSpeechSynthesisVoice(identifier: id) {
            return voice
        }
        return AVSpeechSynthesisVoice(language: prepared)
    }

    /// The system's voices that can be anyone's default.
    nonisolated static func systemCandidates() -> [Candidate] {
        AVSpeechSynthesisVoice.speechVoices().compactMap { voice -> Candidate? in
            // Novelty voices (bells, whispers) and the person's own voice are never anyone's default.
            if !voice.voiceTraits.isDisjoint(with: [.isNoveltyVoice, .isPersonalVoice]) { return nil }
            let rank = switch voice.quality {
            case .premium: 3
            case .enhanced: 2
            default: 1
            }
            return Candidate(id: voice.identifier, language: voice.language, rank: rank)
        }
    }

    /// The id of the voice for `name` (a language, or an id this phone lacks) or else for `prepared`, among `voices`:
    /// the best of the language asked for, region included (`it-IT`), else of the language alone (`it`).
    static func pick(_ name: String, prepared: String?, among voices: [Candidate]) -> String? {
        for language in [name, prepared ?? ""] where !language.isEmpty {
            if let best = best(language, among: voices) { return best }
        }
        return nil
    }

    private static func best(_ language: String, among voices: [Candidate]) -> String? {
        func normal(_ s: String) -> String { s.replacingOccurrences(of: "_", with: "-").lowercased() }
        func base(_ s: String) -> String { String(normal(s).split(separator: "-").first ?? "") }
        let exact = voices.filter { normal($0.language) == normal(language) }
        let same = exact.isEmpty ? voices.filter { base($0.language) == base(language) } : exact
        return same.max { $0.rank < $1.rank }?.id
    }

    // MARK: Commands

    /// The 16-bit signed little-endian samples of `pcm` as floats, after the odd byte the chunk before ended on; and
    /// the odd byte this one ends on, for the next.
    static func samples(_ pcm: Data, after carry: UInt8?) -> (samples: [Float], carry: UInt8?) {
        var bytes = Data()
        if let carry { bytes.append(carry) }
        bytes.append(pcm)
        var odd: UInt8?
        if bytes.count % 2 == 1 { odd = bytes.removeLast() }
        let frames = bytes.count / 2
        let samples = bytes.withUnsafeBytes { raw in
            (0..<frames).map { i in
                Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768
            }
        }
        return (samples, odd)
    }

    private func play(_ lane: Lane, id: String, pcm: Data, rate: Int) {
        guard lane.kind == .cue || !cut.contains(id) else { return }
        ensureStream(lane, id)
        let (samples, odd) = Self.samples(pcm, after: carry.removeValue(forKey: id))
        if let odd { carry[id] = odd }
        guard !samples.isEmpty,
              let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 1,
                                         interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0]
        else { return }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        accept(lane, id: id, buffer)
    }

    private func end(_ id: String) {
        for lane in [voice, cues] {
            guard let i = lane.streams.firstIndex(where: { $0.id == id }) else { continue }
            lane.streams[i].ended = true
            release(lane)
            advance(lane)
            return
        }
    }

    /// Silences everything at once, cues included: the connection dropped, the audio went to a call, voice mode ended.
    func stop() {
        silence(voice)
        silence(cues)
    }

    /// Silences a lane at once: what plays, what is queued, and for the voice the system voice too. Every id that was
    /// known gets its `played` (and a `playing` first, if it never had one), so whoever waits on one is released.
    private func silence(_ lane: Lane) {
        lane.epoch += 1
        if lane.kind == .voice {
            speechToken += 1
            for synth in synths.values { synth.stopSpeaking(at: .immediate) }
            synths.removeAll()
            meter.setActive(false)
        }
        if host.isOutputOpen { lane.node.stop() }
        lane.pending.removeAll()
        lane.held.removeAll()
        // What a converter held of the audio cut is not the next stream's start.
        for converter in lane.converters.values { converter.reset() }
        let all = lane.streams
        lane.streams.removeAll()
        for s in all {
            if lane.kind == .voice { cut.insert(s.id) }
            saying.removeValue(forKey: s.id)
            sinks.removeValue(forKey: s.id)?.finish()
            carry.removeValue(forKey: s.id)
            if !s.announced { outlet.send(.playing(id: s.id)) }
            outlet.send(.played(id: s.id))
        }
        noteVoiceBusy()
        releaseIfIdle()
    }

    /// Speaks `text` with the system voice into the voice's node: AVSpeechSynthesizer renders to buffers instead of the
    /// speakers, and they are played like any chunk.
    private func say(id: String, text: String, voice name: String, locale: String?) {
        guard !cut.contains(id) else { return }
        ensureStream(voice, id)
        let utterance = AVSpeechUtterance(string: text)
        if candidates == nil { candidates = listVoices() }
        utterance.voice = Self.voice(named: name, prepared: locale, among: candidates ?? [])
        let synth = AVSpeechSynthesizer()
        synths[id] = synth
        saying[id] = 0
        let (buffers, sink) = AsyncStream<VoiceHandoff?>.makeStream()
        sinks[id] = sink
        synth.write(utterance, toBufferCallback: Self.speech(sink))
        let started = speechToken
        Task { [weak self] in
            for await item in buffers {
                guard let self, self.speechToken == started, let given = self.saying[id] else { return }
                if let item {
                    self.saying[id] = given + 1
                    self.accept(self.voice, id: id, item.buffer)
                } else {
                    self.sayOver(id)
                }
            }
        }
        // A render that stops giving buffers would hold every reply after it.
        let stall = sayStall
        Task { [weak self] in
            var seen = -1
            while true {
                try? await Task.sleep(for: stall)
                guard let self, self.speechToken == started, let given = self.saying[id] else { return }
                if given == seen {
                    voiceLog.error("a system voice stopped rendering: its reply ends there")
                    self.synths[id]?.stopSpeaking(at: .immediate)
                    self.sayOver(id)
                    return
                }
                seen = given
            }
        }
    }

    private func sayOver(_ id: String) {
        saying.removeValue(forKey: id)
        sinks.removeValue(forKey: id)?.finish()
        synths.removeValue(forKey: id)
        end(id)
    }

    // MARK: Queue

    private func ensureStream(_ lane: Lane, _ id: String) {
        guard !lane.streams.contains(where: { $0.id == id }) else { return }
        lane.streams.append(Stream(id: id))
        noteVoiceBusy()
    }

    /// A chunk of `id` at its own format: on the node now if every stream before it has ended, held until then
    /// otherwise. While a call or Siri has the audio nothing can play: the chunk is dropped, and its reply counts as
    /// heard once it ends.
    private func accept(_ lane: Lane, id: String, _ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0, lane.streams.contains(where: { $0.id == id }), !host.interrupted else { return }
        lane.held[id, default: []].append(buffer)
        release(lane)
    }

    /// Puts on the node the held chunks of every stream whose predecessors have all ended, in stream order.
    private func release(_ lane: Lane) {
        for stream in lane.streams {
            if let chunks = lane.held.removeValue(forKey: stream.id) {
                for buffer in chunks { schedule(lane, id: stream.id, converted(lane, buffer)) }
            }
            if !stream.ended { return }
            if !stream.drained, let i = lane.streams.firstIndex(where: { $0.id == stream.id }) {
                lane.streams[i].drained = true
                for tail in drained(lane) { schedule(lane, id: stream.id, tail) }
            }
        }
    }

    private func schedule(_ lane: Lane, id: String, _ buffer: AVAudioPCMBuffer?) {
        guard let buffer, buffer.frameLength > 0, let i = lane.streams.firstIndex(where: { $0.id == id }) else {
            return
        }
        do {
            try host.openOutput()
        } catch {
            outlet.send(.error(code: .internal, text: "\(error)", locale: nil))
            return
        }
        lane.streams[i].outstanding += 1
        scheduled?(id, buffer.frameLength)
        seq += 1
        let chunk = Chunk(seq: seq, id: id, buffer: buffer)
        lane.pending.append(chunk)
        enqueue(lane, chunk)
        announceHead(lane)
    }

    private func enqueue(_ lane: Lane, _ chunk: Chunk) {
        lane.node.scheduleBuffer(chunk.buffer, completionCallbackType: host.completionType,
                                 completionHandler: Self.completion(self, lane.kind, chunk.seq, lane.epoch))
        if !lane.node.isPlaying { lane.node.play() }
    }

    /// Handlers made outside the main actor: audio threads call them, and a closure written inside an isolated method
    /// would be checked to run on the main actor.
    private nonisolated static func completion(_ playback: VoicePlayback, _ kind: LaneKind, _ seq: Int, _ epoch: Int)
        -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
        { [weak playback] _ in
            Task { @MainActor in playback?.heard(kind, seq, epoch: epoch) }
        }
    }

    private nonisolated static func levelTap(_ meter: VoicePlaybackMeter) -> AVAudioNodeTapBlock {
        { buffer, _ in meter.push(buffer) }
    }

    nonisolated static func speech(_ sink: AsyncStream<VoiceHandoff?>.Continuation)
        -> @Sendable (AVAudioBuffer) -> Void {
        { buffer in
            // An empty buffer ends the speech.
            if let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 {
                if let copy = VoiceHandoff(copying: pcm) { sink.yield(copy) }
            } else {
                sink.yield(nil)
                sink.finish()
            }
        }
    }

    /// A chunk's completion. One that comes while the engine is stopped is no sign the chunk was heard: an engine the
    /// system stops (the route changing rate, a headset switching profile as its microphone opens or closes) hands back
    /// every chunk still scheduled, before it says it stopped. Those stay pending and play again once the engine runs;
    /// taken as heard, they would be skipped, words missing from the middle of a reply. A chunk heard just before such
    /// a stop may play twice.
    private func heard(_ kind: LaneKind, _ seq: Int, epoch: Int) {
        let lane = kind == .voice ? voice : cues
        guard epoch == lane.epoch, host.isOutputRunning,
              let at = lane.pending.firstIndex(where: { $0.seq == seq }) else { return }
        let chunk = lane.pending.remove(at: at)
        if let i = lane.streams.firstIndex(where: { $0.id == chunk.id }) { lane.streams[i].outstanding -= 1 }
        advance(lane)
    }

    /// The first stream's `playing`, once it has audio queued.
    private func announceHead(_ lane: Lane) {
        guard let head = lane.streams.first, !head.announced, head.outstanding > 0 else { return }
        lane.streams[0].announced = true
        if lane.kind == .voice { meter.setActive(true) }
        outlet.send(.playing(id: head.id))
    }

    /// Streams that have been heard to the end are done, in order; the next one starts.
    private func advance(_ lane: Lane) {
        while let head = lane.streams.first, head.ended, head.outstanding == 0, lane.held[head.id] == nil {
            lane.streams.removeFirst()
            if !head.announced { outlet.send(.playing(id: head.id)) }
            outlet.send(.played(id: head.id))
            carry.removeValue(forKey: head.id)
            announceHead(lane)
        }
        if lane.kind == .voice, lane.streams.isEmpty { meter.setActive(false) }
        noteVoiceBusy()
        releaseIfIdle()
    }

    private func noteVoiceBusy() {
        let busy = !voice.streams.isEmpty
        guard busy != voiceBusy else { return }
        voiceBusy = busy
        onVoiceBusy?(busy)
        onFloor?()
    }

    private func releaseIfIdle() {
        if isIdle, !keepOutput { host.closeOutput() }
    }

    /// The system's media services restarted and the host made its nodes again: the lanes play on the new ones, and
    /// their converters start afresh.
    private func nodesRenewed() {
        voice.node = host.player
        cues.node = host.cuePlayer
        tapped = false
        for lane in [voice, cues] { lane.converters.removeAll() }
    }

    /// A new engine with the player nodes is running: the level tap goes in, and what had not been heard plays again.
    private func engineStarted() {
        if tapped { voice.node.removeTap(onBus: 0) }
        voice.node.installTap(onBus: 0, bufferSize: 2048, format: nil, block: Self.levelTap(meter))
        tapped = true
        for lane in [voice, cues] {
            lane.epoch += 1
            // Whatever an earlier engine left queued on the node is dropped first, so no chunk plays twice.
            lane.node.stop()
            for chunk in lane.pending { enqueue(lane, chunk) }
        }
    }

    // MARK: Conversion

    /// `buffer` at the player's format, through the lane's converter for its exact format (rate, channels, sample type,
    /// layout): a converter made for one format can't take another.
    private func converted(_ lane: Lane, _ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let target = VoiceAudioHost.playFormat
        let format = buffer.format
        if format == target { return buffer }
        let key = "\(format.sampleRate)|\(format.channelCount)|\(format.commonFormat.rawValue)|\(format.isInterleaved)"
        if lane.converters[key] == nil { lane.converters[key] = AVAudioConverter(from: format, to: target) }
        guard let converter = lane.converters[key] else { return nil }
        let ratio = target.sampleRate / format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let result = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        let given = VoiceGiven(buffer)
        var error: NSError?
        let status = converter.convert(to: result, error: &error) { _, inputStatus in
            guard let b = given.take() else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            inputStatus.pointee = .haveData
            return b
        }
        return status == .error ? nil : result
    }

    /// What the lane's converters still hold, behind their filter, once a stream has given all its audio: its last
    /// milliseconds. Each converter then starts afresh for the next stream.
    private func drained(_ lane: Lane) -> [AVAudioPCMBuffer] {
        var tails: [AVAudioPCMBuffer] = []
        for converter in lane.converters.values {
            if let tail = AVAudioPCMBuffer(pcmFormat: VoiceAudioHost.playFormat, frameCapacity: 4096) {
                var error: NSError?
                let status = converter.convert(to: tail, error: &error) { _, inputStatus in
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                if status != .error, tail.frameLength > 0 { tails.append(tail) }
            }
            converter.reset()
        }
        return tails
    }
}
