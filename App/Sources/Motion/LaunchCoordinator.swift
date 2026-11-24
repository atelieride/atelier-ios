import AtelierCore
import Observation
import os
import SwiftUI

/// Which screen a part of the window belongs to, for the launch's reveal: the app's own screens, or the lock screen
/// laid over them (revealed first when the launch lands on it, the app only once unlocked).
enum LaunchLayer: Hashable {
    case app, lock
}

/// What a surface looks like, so a plate landing on it can take its paint: the corner radius (`.infinity` for a
/// capsule), the fills from bottom to top (`maxFills` at most: a fill and a tint over it), and its hairline.
struct LaunchSurfaceLook {
    static let maxFills = 2

    var radius: CGFloat
    var fills: [Color]
    var stroke: Color?
    var dash: [CGFloat] = []

    /// The radius a rect of this surface really gets: a capsule's is half its height.
    func radius(for rect: CGRect) -> CGFloat {
        min(radius, min(rect.width, rect.height) / 2)
    }
}

/// The opening animation, from the mark to the app. It starts with the first frame, holds the mark still until the
/// screen beneath is ready (or the cap passes), then opens the plates onto the first surfaces on screen (or gathers
/// them onto the Welcome or lock screen's mark) and lets the screen's parts rise. A tap skips it; any navigation
/// cuts it; it plays once per process.
@MainActor
@Observable
final class LaunchCoordinator {
    enum Phase { case mark, hold, open, landing, done }
    enum MarkKind { case welcome, lock }
    /// The screen beneath the overlay.
    enum Destination: Equatable { case list, welcome, lock }

    struct Surface {
        var id: String
        var frame: CGRect
        var look: LaunchSurfaceLook
    }

    /// How the launch leaves the mark.
    enum Ending {
        /// The plates open onto these surfaces, back plate to front plate.
        case plates([Surface])
        /// The plates and the Λ gather onto a screen's own mark.
        case gather(CGRect)
        /// The overlay dissolves onto the screen: the Mac hasn't answered, there is nowhere to land, or motion is
        /// reduced.
        case fade
    }

    private(set) var phase: Phase
    private(set) var ending: Ending?
    /// The surfaces the plates landed on: their backgrounds stay still while their content rises.
    private(set) var landedOn: Set<String> = []
    /// The layers revealed so far, and whether their parts rise into place or simply show.
    private(set) var reveals: [LaunchLayer: Bool] = [:] {
        didSet {
            for (layer, rises) in reveals where rises && oldValue[layer] != true { revealedAt[layer] = .now }
        }
    }
    /// When each layer began to rise: every part's turn counts from it, including parts laid out later.
    @ObservationIgnored private var revealedAt: [LaunchLayer: ContinuousClock.Instant] = [:]

    /// The window in global coordinates, as the overlay measures it.
    @ObservationIgnored var window: CGRect = .zero
    @ObservationIgnored private var surfaces: [String: Surface] = [:]
    /// Each surface's frame by part: a surface drawn across several list rows (an activity's band, a part behind
    /// each of its rows) registers every part, and its frame is their union.
    @ObservationIgnored private var parts: [String: [String: CGRect]] = [:]
    @ObservationIgnored private var marks: [MarkKind: CGRect] = [:]
    @ObservationIgnored private var destination: Destination = .list
    @ObservationIgnored private var isReady = false
    /// Milliseconds of the timeline (slowed by `Motion.scale`) at the first ready moment.
    @ObservationIgnored private var readyAt: Int?
    @ObservationIgnored private var locked = false
    @ObservationIgnored private var started: ContinuousClock.Instant?
    @ObservationIgnored private var markDone = false
    @ObservationIgnored private var reduced = false
    /// Ready, but what the plates land on isn't laid out yet: waiting for it to register (or `layoutWait`).
    @ObservationIgnored private var awaitingLayout = false
    @ObservationIgnored private var layoutWaited = false
    @ObservationIgnored private var layoutCheck = false
    /// The plates are on their way and a surface came, went or moved: once the rest of this layout pass has
    /// registered too, they re-aim.
    @ObservationIgnored private var reaimPending = false
    /// Milliseconds of the timeline when the plates left the mark.
    @ObservationIgnored private var openedAt = 0
    /// The app layer waits for the lock to open: the plates landed on the lock screen.
    @ObservationIgnored private var appWaitsForUnlock = false
    /// The lock opened after such a landing and the app layer is rising: its own timer ends that rise.
    @ObservationIgnored private var unlockRising = false
    @ObservationIgnored private var signpost: OSSignpostIntervalState? {
        didSet { if signing != (signpost != nil) { signing = signpost != nil } }
    }
    /// Whether its signpost interval is open, for UI tests (`motion-signpost-launch`).
    private(set) var signing = false
    @ObservationIgnored private var timers: [Task<Void, Never>] = []

    /// Debug only (`-LaunchPlacementLag`): how late every part hears of the landing, to prove none waits forever.
    @ObservationIgnored let placementLag: Duration

    /// `plays`: whether the launch plays at all in this process; without it everything is shown at once.
    init(plays: Bool, placementLag: Duration = .zero) {
        phase = plays ? .mark : .done
        self.placementLag = placementLag
        if !plays { reveals = [.app: false, .lock: false] }
    }

    // MARK: What the overlay and the screens report

    /// The overlay's first frame: the timeline starts. Reduced motion shows the mark still and every part at once.
    func start(reduced: Bool) {
        guard phase == .mark, started == nil else { return }
        self.reduced = reduced
        started = .now
        startSignpost()
        if reduced { reveals = [.app: false, .lock: false] }
        after(LaunchTimeline.markDone) { [weak self] in
            guard let self else { return }
            markDone = true
            if phase == .mark { phase = .hold }
            advance()
            // Still waiting for the Mac: the finished mark holds still, and nothing is signed until it goes.
            if phase == .hold { stopSignpost() }
        }
        after(LaunchTimeline.cap) { [weak self] in self?.advance() }
    }

    /// The screen beneath: which one, whether it's ready (the list has its first state, or it needs no wait), and
    /// whether the lock is up.
    func update(destination: Destination, ready: Bool, locked: Bool) {
        self.destination = destination
        self.locked = locked
        if ready != isReady {
            isReady = ready
            readyAt = ready ? elapsed : nil
        }
        if !locked { lockOpened() }
        advance()
    }

    /// The screen beneath is ready, as it is now.
    func ready() {
        update(destination: destination, ready: true, locked: locked)
    }

    /// The lock opened: the app's parts rise if the launch left them waiting under the lock screen, then the layer
    /// shows plainly.
    func lockOpened() {
        locked = false
        guard appWaitsForUnlock else { return }
        appWaitsForUnlock = false
        unlockRising = true
        reveals[.app] = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Motion.seconds(Double(LaunchTimeline.rising))))
            guard let self, unlockRising else { return }
            unlockRising = false
            reveals[.app] = false
        }
    }

    /// Whether surfaces and marks still matter: the plates haven't chosen where to go yet.
    var isCollecting: Bool {
        (phase == .mark || phase == .hold) && !reduced
    }

    /// Whether a surface's frame is still wanted: while the plates choose, and while they fly (a surface laid out
    /// late, the usage a moment after the sessions, can still take one).
    func tracks(_ id: String) -> Bool {
        isCollecting || isFlyingToSurfaces
    }

    private var isFlyingToSurfaces: Bool {
        guard phase == .open, case .plates? = ending else { return false }
        return true
    }

    /// A surface, or one `part` of a surface drawn across several list rows, laid out at `frame` in the window.
    func registerSurface(_ id: String, part: String = "", frame: CGRect, look: LaunchSurfaceLook) {
        guard isCollecting || isFlyingToSurfaces else { return }
        parts[id, default: [:]][part] = frame
        surfaces[id] = Surface(id: id, frame: Self.union(parts[id] ?? [:]), look: look)
        if isFlyingToSurfaces { scheduleReaim() }
        if awaitingLayout { checkLayout() }
    }

    private static func union(_ parts: [String: CGRect]) -> CGRect {
        parts.values.reduce(CGRect.null) { $0.union($1) }
    }

    private func scheduleReaim() {
        guard !reaimPending else { return }
        reaimPending = true
        Task { @MainActor [weak self] in
            self?.reaimPending = false
            self?.reaim()
        }
    }

    /// While the plates fly, the surfaces changed (one laid out late above them, one gone, one moved): they go to
    /// the topmost three as they are now, still landing on time.
    private func reaim() {
        guard isFlyingToSurfaces, case .plates(let current)? = ending, case .plates(let targets)? = landing() else {
            return
        }
        let same = current.map(\.id) == targets.map(\.id) && current.map(\.frame) == targets.map(\.frame)
        guard !same else { return }
        landedOn = Set(targets.map(\.id))
        let left = max(LaunchTimeline.opening - (elapsed - openedAt), 0)
        withAnimation(Motion.standard(Double(left))) { ending = .plates(targets) }
    }

    /// A surface (or one part of it) left the screen.
    func unregisterSurface(_ id: String, part: String = "") {
        parts[id]?[part] = nil
        if let rest = parts[id], !rest.isEmpty {
            surfaces[id]?.frame = Self.union(rest)
        } else {
            parts[id] = nil
            surfaces[id] = nil
        }
        if isFlyingToSurfaces { scheduleReaim() }
    }

    func registerMark(_ kind: MarkKind, frame: CGRect) {
        guard isCollecting else { return }
        marks[kind] = frame
        if awaitingLayout { checkLayout() }
    }

    /// Something registered while the plates wait for the screen to lay out: once the rest of this layout pass has
    /// registered too, they choose.
    private func checkLayout() {
        guard !layoutCheck else { return }
        layoutCheck = true
        Task { @MainActor [weak self] in
            self?.layoutCheck = false
            self?.advance()
        }
    }

    /// A tap on the overlay: the app as it is, at once.
    func skip() {
        end()
    }

    /// Navigation during the launch (a link, a notification, a session opened): it ends at once.
    func cut() {
        end()
    }

    // MARK: What the parts read

    /// Whether the parts of a layer are still hidden (they sit under the overlay, 6 pt low).
    func hides(_ layer: LaunchLayer) -> Bool {
        reveals[layer] == nil
    }

    /// How long a part of the layer still waits for its turn to rise, counted from when the layer began to rise;
    /// nil when it doesn't wait (the layer is hidden, shows at once, or the turn has come).
    func untilRise(_ layer: LaunchLayer, step: Int) -> Duration? {
        guard reveals[layer] == true, let start = revealedAt[layer] else { return nil }
        let turn = start + .seconds(Motion.seconds(Double(LaunchTimeline.riseDelay(step: step))))
        let left = turn - .now
        return left > .zero ? left : nil
    }

    /// Whether a part that hasn't come into place yet stays hidden: its layer is, or its turn hasn't come.
    func holdsHidden(_ layer: LaunchLayer, step: Int) -> Bool {
        hides(layer) || untilRise(layer, step: step) != nil
    }

    /// The rise itself, once a part's turn has come.
    var riseAnimation: Animation {
        Motion.standard(Double(LaunchTimeline.rise))
    }

    // MARK: The timeline

    /// Milliseconds of the timeline since the first frame.
    private var elapsed: Int {
        guard let started else { return 0 }
        let real = ContinuousClock.now - started
        let ms = Double(real.components.seconds) * 1000 + Double(real.components.attoseconds) / 1e15
        // Rounded: a timer that sleeps exactly to a moment of the timeline finds it reached.
        return Int((ms / Motion.scale).rounded())
    }

    private func after(_ ms: Int, _ action: @escaping @MainActor () -> Void) {
        timers.append(Task { @MainActor in
            try? await Task.sleep(for: .seconds(Motion.seconds(Double(ms))))
            guard !Task.isCancelled else { return }
            action()
        })
    }

    /// Leaves the mark when the timeline says so: open once the mark is done and the screen is ready, or fade at
    /// the cap.
    private func advance() {
        guard phase == .hold, markDone else { return }
        switch LaunchTimeline.exit(readyAt: isReady ? readyAt : nil) {
        case .open(let at) where elapsed >= at:
            if !reduced, landing() == nil, !layoutWaited {
                // Ready, but nothing to land on is laid out yet: a list lays out its rows the frame after its state
                // arrives. The plates go as soon as it registers, or after `layoutWait` (then they fade).
                if !awaitingLayout {
                    awaitingLayout = true
                    after(LaunchTimeline.layoutWait) { [weak self] in
                        self?.layoutWaited = true
                        self?.advance()
                    }
                }
                return
            }
            open()
        case .fade(let at) where elapsed >= at:
            fade()
        default:
            break
        }
    }

    private func open() {
        guard !reduced, let ending = landing() else { return fade() }
        startSignpost()
        self.ending = ending
        if case .plates(let targets) = ending { landedOn = Set(targets.map(\.id)) }
        openedAt = elapsed
        phase = .open
        after(LaunchTimeline.opening) { [weak self] in self?.land() }
    }

    /// Where the plates go: the mark of the Welcome or lock screen, or the three topmost surfaces in the window.
    private func landing() -> Ending? {
        switch destination {
        case .welcome, .lock:
            guard let mark = marks[destination == .lock ? .lock : .welcome], window.intersects(mark) else { return nil }
            return .gather(mark)
        case .list:
            let visible = surfaces.values.filter { !$0.frame.isEmpty && window.intersects($0.frame) }
            // One target per plate (only their number matters here).
            let frames = MarkGeometry.targets(surfaces: visible.map(\.frame), plates: MarkGeometry.plates(in: .zero))
            let targets = frames.compactMap { frame in visible.first { $0.frame == frame } }
            return targets.count == frames.count && !targets.isEmpty ? .plates(targets) : nil
        }
    }

    /// The plates are on their surfaces: the overlay goes and the parts rise.
    private func land() {
        guard phase == .open else { return }
        phase = .landing
        if case .gather = ending, destination == .lock, locked {
            reveals[.lock] = true
            appWaitsForUnlock = true
        } else {
            reveals = [.app: true, .lock: reveals[.lock] ?? false]
        }
        after(LaunchTimeline.rising) { [weak self] in self?.finish() }
    }

    private func fade() {
        startSignpost()
        ending = .fade
        phase = .open
        reveal()
        after(LaunchTimeline.fade) { [weak self] in self?.finish() }
    }

    /// Every part still hidden shows at once, but the app waiting under the lock screen.
    private func reveal() {
        if reveals[.app] == nil, !appWaitsForUnlock { reveals[.app] = false }
        if reveals[.lock] == nil { reveals[.lock] = false }
    }

    /// Every turn has passed: the layers show plainly (no part counts time any more), but the app still waiting
    /// under the lock screen, or rising since it opened (that rise runs to its end on its own timer).
    private func finish() {
        guard phase != .done else { return }
        var plain = reveals
        plain[.lock] = false
        if !appWaitsForUnlock, !unlockRising { plain[.app] = false }
        reveals = plain
        phase = .done
        stop()
    }

    /// Skip or cut: every part shows at once, even those still waiting for their turn to rise.
    private func end() {
        guard phase != .done else { return }
        appWaitsForUnlock = false
        unlockRising = false
        reveals = [.app: false, .lock: false]
        phase = .done
        stop()
    }

    private func stop() {
        timers.forEach { $0.cancel() }
        timers = []
        stopSignpost()
    }

    /// The launch's motion is signed (the mark drawing itself, then the plates opening or the mark fading, and the
    /// parts rising), never the mark holding still while the launch waits for the Mac.
    private func startSignpost() {
        if signpost == nil { signpost = MotionSignposts.interval(.launch) }
    }

    private func stopSignpost() {
        if let signpost { MotionSignposts.end(signpost, .launch) }
        signpost = nil
    }
}
