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
    /// Under Reduce Motion: the colours' dissolve.
    static let dissolve: Double = 240

    static let waveEnd = waveDelay + wave
    static let ringFadeStart = waveDelay + ringDraw + ringHold
    static let ringEnd = ringFadeStart + ringFade

    /// From the cue's start to its last beat.
    static func length(_ cue: PlayingCue) -> Double {
        if cue.reduced { return dissolve }
        return switch cue.cue {
        case .done: max(waveEnd, ringEnd)
        case .waiting: breath * 2 * Double(breaths)
        }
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
/// list is back. A change is live only while the app is in front and the connection has stayed up since the last
/// state: the first state after a reconnect (back from the background, the computer back) holds what changed meanwhile,
/// and is recorded silently.
@MainActor
@Observable
final class StateCues {
    enum Viewer { case row, bar }

    @ObservationIgnored private var rows = CueBook()
    @ObservationIgnored private var bars = CueBook()
    @ObservationIgnored private weak var connection: ComputerConnection?
    @ObservationIgnored private var active = false
    /// The sessions last recorded.
    @ObservationIgnored private var seen: [Session]?
    /// When the connection had last stopped being online, as of its last state recorded since.
    @ObservationIgnored private var leftOnline: Date?

    /// Records the connection's sessions; `active`: the app is in front.
    func observe(_ connection: ComputerConnection, active: Bool) {
        if connection !== self.connection {
            // Another computer: its sessions are new to the books.
            rows = CueBook()
            bars = CueBook()
            self.connection = connection
            seen = nil
            leftOnline = connection.leftOnlineAt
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

    private func sync() {
        guard let connection else { return }
        let sessions = connection.sessions
        if sessions != seen {
            seen = sessions
            let live = active && connection.leftOnlineAt == leftOnline
            rows.observe(sessions, at: Date(), active: live)
            bars.observe(sessions, at: Date(), active: live)
        }
        // Once a state of the current connection has come, the changes after it are seen as they happen.
        if connection.status == .online, connection.hasFreshState { leftOnline = connection.leftOnlineAt }
    }
}

/// Feeds the state cues the selected computer's sessions as they change, the connection's comings and goings, and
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
            .onChange(of: connection?.hasFreshState) { feed() }
            .onChange(of: connection?.status == .online) { feed() }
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
    /// On a screen in front: the list not covered by a terminal; the bar whenever it is there.
    let inSight: Bool
    @Binding var playing: PlayingCue?
    @Environment(StateCues.self) private var cues: StateCues?
    @Environment(\.motionReduced) private var reduced
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .motionProbe("wave", active: playing?.waves ?? false)
            .motionProbe("ring-draw", active: playing?.drawsRing ?? false)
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
                claim(changed: false)
            }
            .onDisappear {
                appeared = false
                playing = nil
            }
            .onChange(of: state) { claim(changed: true) }
            .onChange(of: inSight) { claim(changed: false) }
    }

    /// A state change plays its cue; coming into sight, a row plays what it was owed, the bar drops it. Under Reduce
    /// Motion only a change seen as it happens has colours to dissolve.
    private func claim(changed: Bool) {
        guard appeared, inSight, let cues, let cue = cues.take(id, for: viewer) else { return }
        guard changed || (viewer == .row && !reduced) else { return }
        playing = PlayingCue(cue: cue, reduced: reduced)
    }

    /// The cue's beats, as one animation interval; then it is let go, unless another took its place.
    private func hold(_ cue: PlayingCue) async {
        let interval = MotionSignposts.interval(.state)
        try? await Task.sleep(for: .seconds(Motion.seconds(StateCueTiming.length(cue))))
        MotionSignposts.end(interval, .state)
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
