import AtelierCore
import SwiftUI

/// A session's state cues, in milliseconds before `Motion.scale`.
enum StateCueTiming {
    /// A row changing section fades in at its new place.
    static let move: Double = 320
    /// Done: once the row has moved, the wave sets off and crosses it; the avatar's ring draws itself meanwhile,
    /// holds until the wave has gone, then fades (done rows carry no ring at rest).
    static let waveDelay: Double = 300
    static let wave: Double = 820
    /// The wave's band, as a share of the row's width, and its tint.
    static let waveWidth: CGFloat = 0.6
    static let waveTint: Double = 0.15
    static let ringDraw: Double = 420
    static let ringHold: Double = 400
    static let ringFade: Double = 300
    /// Waiting: the amber ring breathes twice, down to `breathLow` and back, each way this long; then it rests.
    static let breath: Double = 1100
    static let breaths = 2
    static let breathLow: Double = 0.3
    /// Where a state dot stands for the avatar (the session bar on a phone), each of its two breaths is one pulse.
    static let dotPulse: Double = 1600
    /// Under Reduce Motion: the colours' dissolve.
    static let dissolve: Double = 240

    static let waveEnd = waveDelay + wave
    static let ringFadeStart = waveDelay + ringDraw + ringHold
    static let ringEnd = ringFadeStart + ringFade

    /// From the cue's start to its last beat. `onDot`: a state dot stands for the avatar (the session bar on a phone):
    /// it breathes instead of the ring, and there is no ring to draw, so a finished session's cue ends with its wave.
    static func length(_ cue: PlayingCue, onDot: Bool = false) -> Double {
        if cue.reduced { return dissolve }
        return switch cue.cue {
        case .done: onDot ? waveEnd : max(waveEnd, ringEnd)
        case .waiting: onDot ? dotPulse * Double(breaths) : breath * 2 * Double(breaths)
        }
    }

    /// From the cue's start to its first movement: a finished session's wave and ring wait for the row's move.
    static func lead(_ cue: PlayingCue) -> Double {
        cue.waves ? waveDelay : 0
    }
}

/// A state cue taken from the book, playing where its session is shown.
struct PlayingCue: Equatable {
    let cue: StateCue
    /// Reduce Motion: the colours dissolve, nothing moves.
    let reduced: Bool
    /// Each cue played is new, even the same one again.
    let id = UUID()

    var waves: Bool { cue == .done && !reduced }
    var drawsRing: Bool { cue == .done && !reduced }
    var breathes: Bool { cue == .waiting && !reduced }
}

/// The state cues the selected computer's sessions owe, kept until each is seen. One book for the list's rows, one
/// for the session bar: a session finishing under its open terminal gets the bar's wave then, and its row's when the
/// list is back. Only changes seen as they happened owe cues, and show their rows' moves (`LiveChanges`): with the app
/// in front, in the same online period as the state before; a short absence records what changed silently and keeps
/// the cues still owed for the rest.
@MainActor
@Observable
final class StateCues {
    enum Viewer { case row, bar }

    @ObservationIgnored private var rows = CueBook()
    @ObservationIgnored private var bars = CueBook()
    @ObservationIgnored private var changes = LiveChanges()
    @ObservationIgnored private weak var connection: ComputerConnection?
    @ObservationIgnored private var active = false
    /// The sessions the last change moved to another section, if it was seen as it happened.
    @ObservationIgnored private var moves: [String: SessionSection] = [:]

    /// Records the connection's sessions; `active`: the app is in front.
    func observe(_ connection: ComputerConnection, active: Bool) {
        if connection !== self.connection {
            // Another computer: its sessions are new to the books.
            rows = CueBook()
            bars = CueBook()
            changes = LiveChanges()
            moves = [:]
            self.connection = connection
        }
        self.active = active
        sync()
    }

    /// The cue owed to a session where `viewer` shows it, once. The books catch up with the connection first, so a
    /// view that hears of a change before the books do still gets its cue.
    func take(_ id: String, for viewer: Viewer = .row) -> StateCue? {
        sync()
        return viewer == .row ? rows.take(id, at: Date()) : bars.take(id, at: Date())
    }

    /// Whether a cue is on the book for the session where `viewer` shows it, without taking it: a view coming into
    /// sight asks first, so the many with nothing owed do nothing more. It catches up with the connection first too.
    func owes(_ id: String, for viewer: Viewer = .row) -> Bool {
        sync()
        return viewer == .row ? rows.owes(id) : bars.owes(id)
    }

    /// Whether the session's move to `section` was seen as it happened, for its row to show it. Asked while the row
    /// is drawn, so it catches up with the connection first too.
    func movedLive(_ id: String, to section: SessionSection) -> Bool {
        sync()
        return moves[id] == section
    }

    private func sync() {
        guard let connection else { return }
        let sessions = connection.sessions
        guard let change = changes.update(sessions, period: connection.statePeriod, active: active) else { return }
        rows.observe(sessions, at: Date(), active: change.live)
        bars.observe(sessions, at: Date(), active: change.live)
        moves = change.moves
    }
}

/// Feeds the state cues the selected computer's sessions as they change, the online period of its states, and
/// whether the app is in front. Draws nothing.
struct StateCuesFeed: View {
    let cues: StateCues
    let connection: ComputerConnection?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: connection?.sessions, initial: true) { feed() }
            .onChange(of: connection?.statePeriod) { feed() }
            .onChange(of: phase) { feed() }
    }

    private func feed() {
        guard let connection else { return }
        cues.observe(connection, active: phase == .active)
    }
}

/// Where a session's state cues play (a list row, the session bar). It takes the cue owed to the session when the
/// session's state changes while it is in sight; a row also takes it when it comes into sight (scrolled to, the list
/// back from a terminal), the bar only drops what was owed before it was there. The cue is `playing` for its beats,
/// then let go; the view draws it. Nothing runs between cues.
struct StateCueStage: ViewModifier {
    let id: String
    let state: SessionState
    let viewer: StateCues.Viewer
    /// Seen: the list not covered by a terminal, a sheet or the lock; the bar unless a sheet or the lock covers it.
    let inSight: Bool
    /// A state dot stands for the avatar (the session bar on a phone): it breathes instead, and no ring is drawn.
    var onDot = false
    @Binding var playing: PlayingCue?
    @Environment(StateCues.self) private var cues: StateCues?
    @Environment(\.motionReduced) private var reduced
    @State private var appeared = false
    /// `inSight` as of now, for a claim decided a turn later.
    @State private var sight = false

    func body(content: Content) -> some View {
        content
            .motionProbe("wave", active: playing?.waves ?? false)
            .motionProbe("ring-draw", active: !onDot && playing?.drawsRing == true)
            .motionProbe("breath", active: playing?.breathes ?? false)
            .motionProbe("state-dissolve", active: playing?.reduced ?? false)
            // Only a view playing a cue keeps a timer.
            .background {
                if let playing {
                    Color.clear.task(id: playing.id) { await hold(playing) }
                }
            }
            .onAppear {
                appeared = true
                sight = inSight
                claim(changed: false)
            }
            .onDisappear {
                appeared = false
                playing = nil
            }
            .onChange(of: state) { claim(changed: true) }
            .onChange(of: inSight) { _, now in
                sight = now
                claim(changed: false)
            }
    }

    /// A state change plays its cue; coming into sight, a row plays what it was owed, the bar drops it. Under Reduce
    /// Motion only a change seen as it happens has colours to dissolve. Decided a turn later, and only if the view is
    /// still there and in sight: one that only passes by (a row the list shows a moment while it scrolls, a screen
    /// on its way out) leaves the cue owed.
    private func claim(changed: Bool) {
        // Coming into sight with nothing owed (most rows, as the list scrolls), there is nothing to decide.
        guard changed || cues?.owes(id, for: viewer) == true else { return }
        let reduced = reduced
        Task { @MainActor in
            guard appeared, sight, let cues, let cue = cues.take(id, for: viewer) else { return }
            guard changed || (viewer == .row && !reduced) else { return }
            playing = PlayingCue(cue: cue, reduced: reduced)
        }
    }

    /// The cue's beats, then it is let go, unless another took its place. Its animation interval covers what moves:
    /// a finished session's starts once the lead-in is over.
    private func hold(_ cue: PlayingCue) async {
        let lead = StateCueTiming.lead(cue)
        try? await Task.sleep(for: .seconds(Motion.seconds(lead)))
        guard !Task.isCancelled else { return }
        let interval = MotionSignposts.interval(.state)
        try? await Task.sleep(for: .seconds(Motion.seconds(StateCueTiming.length(cue, onDot: onDot) - lead)))
        interval.end()
        guard !Task.isCancelled, playing?.id == cue.id else { return }
        playing = nil
    }
}

/// A finished session's wave: a flat band of done green with soft edges, as tall as its row, crossing it left to
/// right and fading, inside the row's clip. It plays once, from its appearance.
struct StateWave: View {
    @State private var crossed = false
    @State private var faded = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width * StateCueTiming.waveWidth
            Rectangle()
                .fill(Aurora.done.opacity(StateCueTiming.waveTint))
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.35),
                                           .init(color: .black, location: 0.65), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                }
                .frame(width: width)
                .offset(x: crossed ? proxy.size.width : -width)
                .opacity(faded ? 0 : 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            let start = Motion.seconds(StateCueTiming.waveDelay)
            withAnimation(Motion.inOut(StateCueTiming.wave).delay(start)) { crossed = true }
            // It fades over its second half, as it leaves.
            let half = StateCueTiming.wave / 2
            withAnimation(Motion.inOut(half).delay(start + Motion.seconds(half))) { faded = true }
        }
    }
}
