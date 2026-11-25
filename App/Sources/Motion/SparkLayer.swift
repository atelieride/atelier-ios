import AtelierCore
import SwiftUI

/// A new session's spark, in milliseconds before `Motion.scale`. The wait before it (the sheet going) is the
/// system's, so it is a duration that never scales.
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
    /// Beside the list, the terminal column opens in a circle once the dot has landed (at once when none flew).
    static let circle: Double = 620
    /// Under Reduce Motion, the new row's fade.
    static let fade: Double = 240
    /// The sheet's dismissal: when the terminal opened before there was a spark, and when the spark is decided, so the
    /// terminal never opens later than it did.
    static let sheetGone: Duration = .milliseconds(350)

    /// From the flight's start: when the ring ends, and when the circle has opened.
    static let ringEnd = ringStart + ring
    static let circleEnd = flight + circle
}

/// A new session arriving from the New session sheet. When the sheet has gone, if the new row's avatar is on screen,
/// a dot flies there from the "+" that opened the sheet, a ring spreads where it lands, and the terminal opens as the
/// ring starts (beside the list, in a circle); otherwise the terminal opens then (beside the list, over the
/// placeholder, in a circle from the column's middle). Rows, "+" buttons and the layer over the screen report to it;
/// what they report for later only (the frames of the "+" buttons, the window, the list) is kept out of observation,
/// so it redraws nothing.
@MainActor
@Observable
final class SparkCoordinator {
    struct Flight: Equatable {
        let session: String
        /// Where the dot sets off, in the window: the middle of a "+".
        let from: CGPoint
        fileprivate let id = UUID()
    }

    /// Beside the list: the session whose terminal opens in a circle from the column's leading edge, at `y` in the
    /// window (the avatar the dot landed on), or at the column's middle when no dot flew (and then only over the
    /// placeholder).
    struct Opening: Equatable {
        let session: String
        let y: CGFloat?
        var sparked: Bool { y != nil }
    }

    /// The new session whose avatar may be flown to: its avatar reports its frame meanwhile.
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
    /// The list's visible part in the window, below its bar: a dot lands only on an avatar wholly inside it.
    @ObservationIgnored var list: CGRect = .null
    /// The "+" buttons' frames in the window, by identifier: a head's as it was pressed, the toolbar's as it is laid
    /// out; dropped when one goes.
    @ObservationIgnored private var origins: [String: CGRect] = [:]
    /// The session whose arrival is under way, from its creation until its moment has ended.
    @ObservationIgnored private(set) var pending: String?
    /// The arrival has opened its terminal.
    @ObservationIgnored private var opened = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var signpost: MotionInterval? {
        didSet { if signing != (signpost != nil) { signing = signpost != nil } }
    }
    /// Whether the arrival's signpost interval is open, for UI tests (`motion-signpost-new-session`).
    private(set) var signing = false

    /// The toolbar's "+": where a dot sets off when the "+" that opened the sheet is unknown or gone.
    static let toolbarPlus = "new-session"

    /// A "+" reports where it is (`.null` once it has gone).
    func origin(_ id: String, frame: CGRect) {
        origins[id] = frame.isNull ? nil : frame
    }

    /// The awaited avatar reports where it is. A row gone meanwhile (`.null`) keeps its last place: the dot still
    /// lands where the row was.
    func avatar(_ id: String, frame: CGRect) {
        guard id == awaited, !frame.isNull, target != frame else { return }
        target = frame
    }

    /// Whether `id`'s avatar is to report where it is.
    func isArriving(_ id: String) -> Bool { id == awaited }

    /// Session `id` has just been created from the sheet opened by the "+" `plus` (nil: the toolbar's, a link, a
    /// head's context menu). When the sheet has gone, if the list is in sight (`inSight`), a "+" is on screen and the
    /// new row's avatar is wholly in the list's visible part, the dot flies and the terminal opens as the ring starts;
    /// otherwise the terminal opens then. Reduce Motion (`reduced`): no dot; the terminal opens when the sheet has
    /// gone, and the row, hidden until then, fades in with it. `open` opens it, told whether the spark played.
    func arrive(_ id: String, from plus: String?, reduced: Bool, inSight: @escaping () -> Bool,
                open: @escaping (_ sparked: Bool) -> Void) {
        cancel()
        pending = id
        if reduced {
            fading = id
        } else if inSight(), start(from: plus) != nil {
            // A spark is possible: the avatar reports its place until the decision.
            awaited = id
        }
        let possible = awaited != nil
        task = Task { [weak self] in
            try? await Task.sleep(for: SparkTiming.sheetGone)
            guard let self, !Task.isCancelled else { return }
            if reduced {
                withAnimation(Motion.standard(SparkTiming.fade)) { self.faded = true }
                self.opens(open, sparked: false)
                guard await self.wait(until: SparkTiming.fade, from: 0) else { return }
                self.finish()
                return
            }
            // Decided now that the sheet has gone: the terminal never opens later than this.
            if possible, inSight(), let to = self.landing, let from = self.start(from: plus) {
                await self.fly(id, from: from, to: to, open: open)
            } else {
                await self.openWithoutSpark(id, open: open)
            }
        }
    }

    /// The router's open session became `id`. Another session than the arriving one (a row, a notification): the
    /// arrival gives way. The arriving one before the arrival opened it (its row tapped while the dot flies): the
    /// moment ends there, with nothing left to open.
    func terminalOpened(_ id: String) {
        guard let pending, !(id == pending && opened) else { return }
        cancel()
    }

    /// Beside the list, the column has begun to open in a circle onto the new session's terminal. With no dot before
    /// it, the circle is the moment's only motion of the app's own: signed from now until it has opened.
    func circleOpens() {
        guard pending != nil, signpost == nil else { return }
        signpost = MotionSignposts.interval(.newSession)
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
        opens(open, sparked: true)
        guard await wait(until: SparkTiming.flight, from: SparkTiming.ringStart) else { return }
        flight = nil
        guard await wait(until: SparkTiming.ringEnd, from: SparkTiming.flight) else { return }
        ringing = nil
        guard await wait(until: SparkTiming.circleEnd, from: SparkTiming.ringEnd) else { return }
        finish()
    }

    /// No dot: the terminal opens now; beside the list, over the placeholder, the column opens in a circle from its
    /// middle (signed by `circleOpens`). On a phone the system's push is all that moves: nothing is signed.
    private func openWithoutSpark(_ id: String, open: (Bool) -> Void) async {
        if awaited != nil { awaited = nil }
        if target != nil { target = nil }
        opening = Opening(session: id, y: nil)
        opens(open, sparked: false)
        guard await wait(until: SparkTiming.circle, from: 0) else { return }
        finish()
    }

    /// Opens the terminal, noting that the arrival did (its own opening never ends it).
    private func opens(_ open: (Bool) -> Void, sparked: Bool) {
        opened = true
        open(sparked)
    }

    /// Sleeps from one moment of the arrival to the next (scaled); false once cancelled.
    private func wait(until moment: Double, from now: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(Motion.seconds(moment - now)))
        return !Task.isCancelled
    }

    /// The awaited avatar's frame, if it lies wholly in the list's visible part (not under a bar).
    private var landing: CGRect? {
        guard let target, list.contains(target) else { return nil }
        return target
    }

    /// The middle of the first "+" on screen: the one that opened the sheet, else the toolbar's.
    private func start(from plus: String?) -> CGPoint? {
        [plus.flatMap { origins[$0] }, origins[Self.toolbarPlus]].compactMap { $0 }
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
        pending = nil
        opened = false
        signpost?.end()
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
        .cornerProbe("signpost-new-session", active: spark.signing)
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

/// The toolbar's "+": its frame in the window is kept (it moves only with the layout), as where a dot sets off when
/// the "+" that opened the sheet is unknown or gone.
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

/// A head's "+": dims while pressed, as the heads do, and as it is pressed keeps where it is, where the dot of a
/// session started from its menu sets off. Nothing is read otherwise, so scrolling the list costs nothing.
struct PlusButtonStyle: ButtonStyle {
    /// The "+"'s accessibility identifier.
    let id: String

    func makeBody(configuration: Configuration) -> some View {
        PlusPress(id: id, pressed: configuration.isPressed) { configuration.label }
    }
}

private struct PlusPress<Label: View>: View {
    let id: String
    let pressed: Bool
    @ViewBuilder let label: Label
    @Environment(SparkCoordinator.self) private var spark: SparkCoordinator?

    var body: some View {
        label
            .opacity(pressed ? 0.6 : 1)
            .animation(Aurora.fast, value: pressed)
            .background {
                if pressed {
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            spark?.origin(id, frame: frame)
                        }
                }
            }
            .onDisappear { spark?.origin(id, frame: .null) }
    }
}

/// A row's avatar: while its session's spark may fly, it reports where it is.
private struct SparkTarget: ViewModifier {
    let id: String
    @Environment(SparkCoordinator.self) private var spark: SparkCoordinator?

    func body(content: Content) -> some View {
        content.background {
            if let spark, spark.isArriving(id) {
                Color.clear
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        spark.avatar(id, frame: frame)
                    }
            }
        }
    }
}

/// The ring the dot leaves: a hairline that spreads from the dot's size to 66 pt and fades. Its frame grows (never a
/// scale), so the line stays 1.5 pt; its probe is the ring itself.
private struct SparkRing: View {
    @State private var spread = false

    var body: some View {
        let size = spread ? SparkTiming.ringTo : SparkTiming.ringFrom
        Circle()
            .strokeBorder(Aurora.violetSoft, lineWidth: SparkTiming.ringLine)
            .frame(width: size, height: size)
            .opacity(spread ? 0 : 1)
            .motionProbe("ring")
            .onAppear { withAnimation(Motion.standard(SparkTiming.ring)) { spread = true } }
    }
}

/// A session row: the ring spreads over it around its avatar (where the avatar reports itself, so it moves with the
/// row; drawn here, where accessibility sees its probe). Under Reduce Motion the new session's row is hidden while
/// the sheet goes, then fades in.
private struct SparkArrival: ViewModifier {
    let id: String
    @Environment(SparkCoordinator.self) private var spark: SparkCoordinator?

    func body(content: Content) -> some View {
        let fading = spark?.fading == id
        content
            .opacity(fading && spark?.faded == false ? 0 : 1)
            .overlay {
                if let spark, spark.ringing == id, let avatar = spark.target {
                    GeometryReader { proxy in
                        let origin = proxy.frame(in: .global).origin
                        SparkRing()
                            .position(x: avatar.midX - origin.x, y: avatar.midY - origin.y)
                    }
                    .allowsHitTesting(false)
                }
            }
            .motionProbe("arrive", active: fading)
    }
}

extension View {
    /// The toolbar's "+" (`id`, its accessibility identifier): where a new session's dot sets off by default.
    func sparkOrigin(_ id: String) -> some View {
        modifier(SparkOrigin(id: id))
    }

    /// A session row's avatar or tile: where a new session's dot lands.
    func sparkTarget(_ id: String) -> some View {
        modifier(SparkTarget(id: id))
    }

    /// A session row: the new session's ring, and its fade under Reduce Motion.
    func sparkArrival(_ id: String) -> some View {
        modifier(SparkArrival(id: id))
    }
}

// MARK: The circle beside the list

/// Beside the list, a new session's terminal opening in a circle: `cover`, what the column showed before (the
/// placeholder, or nothing), lies over the terminal but for a circle that grows from the column's leading edge at `y`
/// (in the window; nil: the column's middle), held closed while a dot lands (`hold`). The caller removes it once
/// `opened`: the terminal is clipped by nothing afterwards, and never resized.
struct SparkCircle<Cover: View>: View {
    let y: CGFloat?
    let hold: Bool
    let opened: () -> Void
    @ViewBuilder let cover: Cover
    @State private var open = false

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let center = CGPoint(x: 0, y: y.map { $0 - frame.minY } ?? frame.height / 2)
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
            // After a dot, closed while it lands (it opens with the ring, 40 ms before the dot is down).
            let delay = hold ? Motion.seconds(SparkTiming.flight - SparkTiming.ringStart) : 0
            withAnimation(Motion.inOut(SparkTiming.circle).delay(delay)) { open = true } completion: { opened() }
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
