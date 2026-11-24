import AtelierCore
import os
import SwiftUI

/// A new session's spark, in milliseconds before `Motion.scale`. The two waits before it (the sheet going, the new
/// row showing) are the system's and the computer's, so they are durations that never scale.
enum SparkTiming {
    /// The dot, and its flight from the "+" to the new row's avatar.
    static let dot: CGFloat = 7
    static let flight: Double = 560
    /// The last share of the way, over which the dot shrinks away.
    static let shrink: Double = 0.2
    /// The ring the dot leaves: a hairline from the dot's size to 66 pt, fading, from 520 ms into the flight; the
    /// terminal opens as it starts.
    static let ringFrom: CGFloat = 7
    static let ringTo: CGFloat = 66
    static let ringLine: CGFloat = 1.5
    static let ringStart: Double = 520
    static let ring: Double = 480
    /// Beside the list, the terminal column opens in a circle once the dot has landed.
    static let circle: Double = 620
    /// Under Reduce Motion, the new row's fade.
    static let fade: Double = 240
    /// The sheet's dismissal, before anything moves.
    static let sheetGone: Duration = .milliseconds(350)
    /// How long after the creation the new row's avatar may take to show on screen; later, no spark.
    static let rowWait: Duration = .milliseconds(600)

    /// From the flight's start: when the ring ends, and when the circle has opened.
    static let ringEnd = ringStart + ring
    static let circleEnd = flight + circle
}

/// A new session arriving from the New session sheet: once the sheet has gone and the new row's avatar shows on
/// screen, a dot flies there from the "+" that opened the sheet, a ring spreads where it lands, and the terminal opens
/// as the ring starts (beside the list, in a circle). Rows, "+" buttons and the layer over the screen report to it;
/// what they report for later only (the frames of the "+" buttons, the window) is kept out of observation, so it
/// redraws nothing.
@MainActor
@Observable
final class SparkCoordinator {
    struct Flight: Equatable {
        let session: String
        /// Where the dot sets off, in the window: the middle of a "+".
        let from: CGPoint
        fileprivate let id = UUID()
    }

    /// Beside the list: the session whose terminal opens in a circle, from the column's leading edge at `y` (in the
    /// window), the height of the avatar the dot landed on.
    struct Opening: Equatable {
        let session: String
        let y: CGFloat
    }

    /// The new session whose avatar is awaited, then flown to: its avatar reports its frame meanwhile.
    private(set) var awaited: String?
    /// The dot on its way.
    private(set) var flight: Flight?
    /// The awaited avatar's frame in the window, as last laid out.
    private(set) var target: CGRect?
    /// The session whose avatar spreads the ring.
    private(set) var ringing: String?
    private(set) var opening: Opening?
    /// Under Reduce Motion: the new session, whose row stays hidden while the sheet goes, then fades in (`faded`)
    /// as its terminal opens.
    private(set) var fading: String?
    private(set) var faded = false

    /// The window, as the layer over the screen last laid out.
    @ObservationIgnored var window: CGRect = .null
    /// The "+" buttons' frames in the window, by identifier.
    @ObservationIgnored private var origins: [String: CGRect] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var signpost: OSSignpostIntervalState?

    /// The toolbar's "+": where a dot sets off when the "+" that opened the sheet is unknown or gone from the screen.
    static let toolbarPlus = "new-session"

    /// A "+" reports where it is (`.null` once it has gone).
    func origin(_ id: String, frame: CGRect) {
        origins[id] = frame.isNull ? nil : frame
    }

    /// Where a "+" is now, if it is laid out.
    func origin(of id: String) -> CGRect? { origins[id] }

    /// The awaited avatar reports where it is. A row gone meanwhile (`.null`) keeps its last place: the dot still
    /// lands where the row was.
    func avatar(_ id: String, frame: CGRect) {
        guard id == awaited, !frame.isNull, target != frame else { return }
        target = frame
    }

    /// Whether `id` is the session whose arrival is under way.
    func isArriving(_ id: String) -> Bool { id == awaited }

    /// Session `id` has just been created from the sheet. Once the sheet has gone and the new row's avatar shows on
    /// screen (within 600 ms of now) and `inSight` says the list is there to see, the dot flies from `origin` (the
    /// "+" that opened the sheet; the toolbar's when that one is gone) and the terminal opens as the ring starts. No
    /// avatar in time: the terminal opens at once. Reduce Motion (`reduced`): the terminal opens once the sheet has
    /// gone, and the row, hidden until then, fades in with it. `open` opens it, told whether the spark played.
    func arrive(_ id: String, from origin: CGRect?, reduced: Bool, inSight: @escaping () -> Bool,
                open: @escaping (_ sparked: Bool) -> Void) {
        cancel()
        let created = ContinuousClock.now
        if reduced {
            fading = id
        } else {
            awaited = id
        }
        task = Task { [weak self] in
            try? await Task.sleep(for: SparkTiming.sheetGone)
            guard let self, !Task.isCancelled else { return }
            if reduced {
                withAnimation(Motion.standard(SparkTiming.fade)) { self.faded = true }
                open(false)
                guard await self.wait(until: SparkTiming.fade, from: 0) else { return }
                self.finish()
                return
            }
            // The row arrives with the computer's next state, usually before the sheet has gone.
            while self.landing == nil, ContinuousClock.now - created < SparkTiming.rowWait {
                try? await Task.sleep(for: .milliseconds(20))
                guard !Task.isCancelled else { return }
            }
            guard let to = self.landing, let from = self.start(from: origin), inSight() else {
                self.finish()
                open(false)
                return
            }
            await self.fly(id, from: from, to: to, open: open)
        }
    }

    /// Stops whatever is under way at once: nothing of it stays on screen, and the terminal it was to open doesn't.
    func cancel() {
        task?.cancel()
        task = nil
        finish()
    }

    /// The flight and what follows it, timed from the dot's start.
    private func fly(_ id: String, from: CGPoint, to: CGRect, open: (Bool) -> Void) async {
        signpost = MotionSignposts.interval(.newSession)
        flight = Flight(session: id, from: from)
        guard await wait(until: SparkTiming.ringStart, from: 0) else { return }
        ringing = id
        opening = Opening(session: id, y: (target ?? to).midY)
        open(true)
        guard await wait(until: SparkTiming.flight, from: SparkTiming.ringStart) else { return }
        flight = nil
        guard await wait(until: SparkTiming.ringEnd, from: SparkTiming.flight) else { return }
        ringing = nil
        guard await wait(until: SparkTiming.circleEnd, from: SparkTiming.ringEnd) else { return }
        finish()
    }

    /// Sleeps from one moment of the flight to the next (scaled); false once cancelled.
    private func wait(until moment: Double, from now: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(Motion.seconds(moment - now)))
        return !Task.isCancelled
    }

    /// The awaited avatar's frame, if its middle is in the window.
    private var landing: CGRect? {
        guard let target, window.contains(CGPoint(x: target.midX, y: target.midY)) else { return nil }
        return target
    }

    /// The middle of the first "+" on screen: the one that opened the sheet, else the toolbar's.
    private func start(from origin: CGRect?) -> CGPoint? {
        [origin, origins[Self.toolbarPlus]].compactMap { $0 }
            .map { CGPoint(x: $0.midX, y: $0.midY) }
            .first { window.contains($0) }
    }

    private func finish() {
        if awaited != nil { awaited = nil }
        if flight != nil { flight = nil }
        if target != nil { target = nil }
        if ringing != nil { ringing = nil }
        if opening != nil { opening = nil }
        if fading != nil { fading = nil }
        if faded { faded = false }
        if let signpost { MotionSignposts.end(signpost, .newSession) }
        signpost = nil
    }
}

// MARK: The dot

/// Over the sessions screen: the dot on its way from the "+" to the new row, following the row should it move.
/// Untouchable, and nothing at all at rest.
struct SparkLayer: View {
    let spark: SparkCoordinator

    var body: some View {
        GeometryReader { proxy in
            if let flight = spark.flight, let target = spark.target {
                let origin = proxy.frame(in: .global).origin
                SparkDot(from: CGPoint(x: flight.from.x - origin.x, y: flight.from.y - origin.y),
                         to: CGPoint(x: target.midX - origin.x, y: target.midY - origin.y))
                    .id(flight.id)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { spark.window = $0 }
    }
}

/// The dot: 7 pt of solid violet along the spark's arc, slow at both ends, shrinking away as it lands. No glow, no
/// trail.
private struct SparkDot: View {
    let from: CGPoint
    let to: CGPoint
    @State private var progress = 0.0

    var body: some View {
        SparkDotAt(points: SparkArc.points(from: from, to: to), progress: progress)
            .onAppear { withAnimation(Motion.inOut(SparkTiming.flight)) { progress = 1 } }
    }
}

/// The dot part way along the arc: between its points, by the share of the way flown.
private struct SparkDotAt: View, Animatable {
    var points: [CGPoint]
    var progress: Double

    // A plain value only: SwiftUI interpolates it off the view's actor.
    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let size = SparkTiming.dot * min(1, max(0, (1 - progress) / SparkTiming.shrink))
        Circle()
            .fill(Aurora.violet)
            .frame(width: size, height: size)
            .motionProbe("spark")
            .position(Self.point(on: points, at: progress))
    }

    /// The point a share `t` of the way along the polyline through `points` (equal steps between them).
    static func point(on points: [CGPoint], at t: Double) -> CGPoint {
        guard points.count > 1 else { return points.first ?? .zero }
        let along = min(max(t, 0), 1) * Double(points.count - 1)
        let i = min(Int(along), points.count - 2)
        let f = CGFloat(along - Double(i))
        let a = points[i], b = points[i + 1]
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }
}

// MARK: Where it leaves and lands

/// A "+" that opens the New session sheet: its frame in the window is kept, as where a dot would set off.
private struct SparkOrigin: ViewModifier {
    let id: String
    @Environment(SparkCoordinator.self) private var spark: SparkCoordinator?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                spark?.origin(id, frame: frame)
            }
            .onDisappear { spark?.origin(id, frame: .null) }
    }
}

/// A row's avatar: while its session is the one arriving it reports where it is, and the ring spreads on it.
private struct SparkTarget: ViewModifier {
    let id: String
    @Environment(SparkCoordinator.self) private var spark: SparkCoordinator?

    func body(content: Content) -> some View {
        content
            .background {
                if let spark, spark.isArriving(id) {
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            spark.avatar(id, frame: frame)
                        }
                }
            }
            .overlay {
                if spark?.ringing == id { SparkRing() }
            }
    }
}

/// The ring the dot leaves: a hairline that spreads from the dot's size to 66 pt and fades. Its frame grows (never a
/// scale), so the line stays 1.5 pt.
private struct SparkRing: View {
    @State private var spread = false

    var body: some View {
        let size = spread ? SparkTiming.ringTo : SparkTiming.ringFrom
        Circle()
            .strokeBorder(Aurora.violetSoft, lineWidth: SparkTiming.ringLine)
            .frame(width: size, height: size)
            .opacity(spread ? 0 : 1)
            .allowsHitTesting(false)
            .onAppear { withAnimation(Motion.standard(SparkTiming.ring)) { spread = true } }
    }
}

/// A session row: under Reduce Motion the new session's is hidden while the sheet goes, then fades in. The ring's
/// probe sits on it too (the avatar is out of accessibility's sight).
private struct SparkArrival: ViewModifier {
    let id: String
    @Environment(SparkCoordinator.self) private var spark: SparkCoordinator?

    func body(content: Content) -> some View {
        let fading = spark?.fading == id
        content
            .opacity(fading && spark?.faded == false ? 0 : 1)
            .motionProbe("arrive", active: fading)
            .motionProbe("ring", active: spark?.ringing == id)
    }
}

extension View {
    /// A "+" that opens New session (`id`, its accessibility identifier): where a new session's dot sets off.
    func sparkOrigin(_ id: String) -> some View {
        modifier(SparkOrigin(id: id))
    }

    /// A session row's avatar or tile: where a new session's dot lands and its ring spreads.
    func sparkTarget(_ id: String) -> some View {
        modifier(SparkTarget(id: id))
    }

    /// A session row: under Reduce Motion the new session's fades into its place.
    func sparkArrival(_ id: String) -> some View {
        modifier(SparkArrival(id: id))
    }
}

// MARK: The circle beside the list

/// Beside the list, a new session's terminal opening in a circle: `cover`, what the column showed before (the
/// placeholder, or nothing), lies over the terminal but for a circle that grows from the column's leading edge at `y`
/// (in the window), held closed until the dot has landed. The caller removes it once `opened`: the terminal is
/// clipped by nothing afterwards, and never resized.
struct SparkCircle<Cover: View>: View {
    let y: CGFloat
    let opened: () -> Void
    @ViewBuilder let cover: Cover
    @State private var open = false

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let center = CGPoint(x: 0, y: y - frame.minY)
            // Past the farthest corner, with room for what the column draws beyond its safe area.
            let far = hypot(frame.width, max(center.y, frame.height - center.y)) + 80
            cover
                .accessibilityHidden(true)
                .mask { CircleHole(center: center, radius: open ? far : 0).fill(style: FillStyle(eoFill: true)) }
            // The probe marks the circle's center.
            Color.clear
                .frame(width: 8, height: 8)
                .motionProbe("circle")
                .position(center)
        }
        .allowsHitTesting(false)
        .onAppear {
            // Closed while the dot lands (it opens with the ring, 40 ms before the dot is down).
            let hold = Motion.seconds(SparkTiming.flight - SparkTiming.ringStart)
            withAnimation(Motion.inOut(SparkTiming.circle).delay(hold)) { open = true } completion: { opened() }
        }
    }
}

/// Everything but a circle: the cover with the terminal showing through.
private struct CircleHole: Shape {
    var center: CGPoint
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -2000, dy: -2000))
        path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        return path
    }
}
