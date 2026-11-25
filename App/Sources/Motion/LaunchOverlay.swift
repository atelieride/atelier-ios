import AtelierCore
import SwiftUI

/// The launch over the whole window: the mark's three plates leaf out and its Λ draws itself, the mark holds still
/// while the phone reaches the Mac, then the plates open onto the first surfaces on screen (or gather onto the
/// screen's own mark). Nothing of the app shows before they land: the overlay, backdrop included, goes at the
/// landing. Drawn in the window's coordinates, where surfaces register.
struct LaunchOverlay: View {
    /// The screen beneath and whether it's ready, as the app sees it.
    let destination: LaunchCoordinator.Destination
    let ready: Bool
    let locked: Bool
    let router: Router

    @Environment(LaunchCoordinator.self) private var launch
    @Environment(\.motionReduced) private var reduced
    @Environment(\.scenePhase) private var scenePhase

    private enum Stage { case hidden, home, landed }

    /// Each plate, back to front: tucked under the front one, in the mark, or on its target.
    @State private var stages: [Stage] = [.hidden, .hidden, .hidden]
    /// Each plate's paint has turned into its surface's fill.
    @State private var painted = [false, false, false]
    @State private var drawn = false
    @State private var lambdaGone = false
    @State private var faded = false

    /// The mark's side, centered in the window.
    private static let markSide: CGFloat = 96

    var body: some View {
        GeometryReader { proxy in
            let window = proxy.frame(in: .global)
            let mark = CGRect(x: (window.width - Self.markSide) / 2, y: (window.height - Self.markSide) / 2,
                              width: Self.markSide, height: Self.markSide)
            ZStack {
                if case .plates(let surfaces)? = launch.ending, launch.phase == .open || launch.phase == .landing {
                    // Where each plate lands, for UI tests to compare with the surfaces once they're shown: there
                    // until the parts have risen, so the targets the plates last flew to are read beside them.
                    ForEach(surfaces.indices, id: \.self) { i in
                        let target = surfaces[i].frame.offsetBy(dx: -window.minX, dy: -window.minY)
                        Color.clear
                            .frame(width: target.width, height: target.height)
                            .motionProbe("launch-target-\(i)")
                            .position(x: target.midX, y: target.midY)
                    }
                }
                if launch.phase != .landing {
                    Aurora.bg0
                    ForEach(0..<3, id: \.self) { plate($0, mark: mark, origin: window.origin) }
                    lambda(mark: mark, origin: window.origin)
                    if reduced {
                        // The still mark, for UI tests.
                        Color.clear
                            .frame(width: mark.width, height: mark.height)
                            .motionProbe("launch-still")
                            .position(x: mark.midX, y: mark.midY)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onAppear { launch.window = window }
            .onChange(of: window) { _, frame in launch.window = frame }
        }
        .ignoresSafeArea()
        .opacity(faded ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { launch.skip() }
        .allowsHitTesting(launch.phase != .landing)
        .motionProbe("launch", active: !reduced)
        // While the plates open or gather: UI tests time their slow-motion shots from it.
        .motionProbe("launch-opening", active: launch.phase == .open && !isFading)
        // From the landing until every part has risen; on a point, not over the app beneath that answers taps now.
        .cornerProbe("launch-landing", active: launch.phase == .landing)
        .motionProbe("signpost-launch", active: launch.signing)
        .onAppear(perform: begin)
        .onChange(of: launch.phase) { _, phase in
            if phase == .open { leave() }
        }
        .onChange(of: LaunchState(destination: destination, ready: ready, locked: locked), initial: true) { _, now in
            launch.update(destination: now.destination, ready: now.ready, locked: now.locked)
        }
        // Any navigation ends the launch: a link, a notification, a session or a sheet opened.
        .onChange(of: router.openSessionID) { launch.cut() }
        .onChange(of: router.sheet?.id) { launch.cut() }
        .onChange(of: router.pairingAnother) { launch.cut() }
        .onChange(of: router.onboardingPath) { launch.cut() }
        .onChange(of: router.alert) { launch.cut() }
        // Gone to the background mid-launch, the app comes back as it is: the launch neither carries on nor replays.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { launch.cut() }
        }
    }

    private var isFading: Bool {
        if case .fade? = launch.ending { return true }
        return false
    }

    private struct LaunchState: Equatable {
        let destination: LaunchCoordinator.Destination
        let ready: Bool
        let locked: Bool
    }

    // MARK: Drawing

    /// One plate: the brand paint spanning the mark, on the plate's rounded rect; on its way to a surface, the
    /// paint fades into the surface's own fills and hairline. Every layer is the plate's size.
    @ViewBuilder
    private func plate(_ i: Int, mark: CGRect, origin: CGPoint) -> some View {
        let place = place(i, mark: mark, origin: origin)
        let radius = place.look?.radius(for: place.rect) ?? place.rect.width * MarkGeometry.roundness
        let shape = PlateShape(rect: place.rect, radius: radius)
        let look = place.look
        ZStack {
            PlatePaint(rect: place.rect, radius: radius, mark: place.paintMark)
                .opacity(stages[i] == .hidden || painted[i] ? 0 : MarkGeometry.opacities[i])
            // Always there (clear until the plate has a surface), so they fly with the plate from where it is
            // instead of appearing at the target.
            ZStack {
                ForEach(0..<LaunchSurfaceLook.maxFills, id: \.self) { k in
                    shape.fill(look.flatMap { k < $0.fills.count ? $0.fills[k] : nil } ?? .clear)
                }
                shape.strokeBorder(look?.stroke ?? .clear, style: StrokeStyle(lineWidth: 1, dash: look?.dash ?? []))
            }
            .opacity(painted[i] ? 1 : 0)
        }
    }

    /// Where plate `i` is: its rect, the mark its paint spans, and the surface whose look it takes on landing.
    private func place(_ i: Int, mark: CGRect, origin: CGPoint) -> (rect: CGRect, paintMark: CGRect,
                                                                     look: LaunchSurfaceLook?) {
        let home = MarkGeometry.plates(in: mark)
        switch stages[i] {
        case .hidden:
            // Tucked under the front plate, a little smaller.
            let front = home[2]
            return (front.insetBy(dx: front.width * 0.07, dy: front.height * 0.07), mark, nil)
        case .home:
            return (home[i], mark, nil)
        case .landed:
            switch launch.ending {
            case .gather(let target)?:
                let target = target.offsetBy(dx: -origin.x, dy: -origin.y)
                return (MarkGeometry.plates(in: target)[i], target, nil)
            case .plates(let surfaces)?:
                let surface = surfaces[i]
                return (surface.frame.offsetBy(dx: -origin.x, dy: -origin.y), mark, surface.look)
            default:
                return (home[i], mark, nil)
            }
        }
    }

    private func lambda(mark: CGRect, origin: CGPoint) -> some View {
        var lambdaMark = mark
        if case .gather(let target)? = launch.ending, stages[2] == .landed {
            lambdaMark = target.offsetBy(dx: -origin.x, dy: -origin.y)
        }
        return LambdaShape(mark: lambdaMark, drawn: drawn ? 1 : 0)
            .fill(.white)
            .opacity(lambdaGone ? 0 : 1)
    }

    // MARK: Timeline

    /// The first frame: the plates leaf out from under the front one, front first, and the Λ draws itself; with
    /// motion reduced the mark is there complete and still.
    private func begin() {
        launch.start(reduced: reduced)
        if reduced {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                stages = [.home, .home, .home]
                drawn = true
            }
            return
        }
        for (order, i) in [2, 1, 0].enumerated() {
            withAnimation(Motion.soft(Double(LaunchTimeline.leaf))
                .delay(Motion.seconds(Double(LaunchTimeline.leafDelay(order: order))))) {
                stages[i] = .home
            }
        }
        withAnimation(Motion.inOut(Double(LaunchTimeline.draw)).delay(Motion.seconds(Double(LaunchTimeline.drawStart)))) {
            drawn = true
        }
    }

    /// The mark leaves: the overlay dissolves, or the plates open (40 ms apart, top target first); on a list the
    /// paint turns into the surfaces' fills and the Λ fades, on a mark the Λ goes with the front plate.
    private func leave() {
        guard let ending = launch.ending else { return }
        if case .fade = ending {
            withAnimation(Motion.standard(Double(LaunchTimeline.fade))) { faded = true }
            return
        }
        for i in 0..<3 {
            let delay = Motion.seconds(Double(LaunchTimeline.openDelay(plate: i)))
            withAnimation(Motion.inOut(Double(LaunchTimeline.open)).delay(delay)) { stages[i] = .landed }
        }
        if case .plates = ending {
            withAnimation(Motion.standard(Double(LaunchTimeline.lambdaFade))) { lambdaGone = true }
            for i in 0..<3 {
                let delay = Motion.seconds(Double(LaunchTimeline.paintDelay(plate: i)))
                withAnimation(Motion.standard(Double(LaunchTimeline.paint)).delay(delay)) { painted[i] = true }
            }
        }
    }
}

/// The brand gradient (violet to pink at 135°) spanning `mark` and holding its end colours beyond it, painted on
/// one plate: sized to the plate, its ends placed where the mark's corners are. Animatable, so the ends follow the
/// plate and the mark frame by frame as they move.
private struct PlatePaint: View, Animatable {
    var rect: CGRect
    var radius: CGFloat
    var mark: CGRect

    // Plain values only: SwiftUI interpolates them off the view's actor.
    nonisolated var animatableData: AnimatablePair<AnimatablePair<CGRect.AnimatableData, CGFloat>,
                                                   CGRect.AnimatableData> {
        get { AnimatablePair(AnimatablePair(rect.animatableData, radius), mark.animatableData) }
        set {
            rect.animatableData = newValue.first.first
            radius = newValue.first.second
            mark.animatableData = newValue.second
        }
    }

    var body: some View {
        LinearGradient(colors: [Aurora.violet, Aurora.pink], startPoint: unit(x: mark.minX, y: mark.minY),
                       endPoint: unit(x: mark.maxX, y: mark.maxY))
            .clipShape(RoundedRectangle(cornerRadius: max(0, min(radius, min(rect.width, rect.height) / 2)),
                                        style: .continuous))
            .frame(width: max(rect.width, 0), height: max(rect.height, 0))
            .position(x: rect.midX, y: rect.midY)
    }

    /// A point of the window as a unit point of the plate (outside 0…1 when it lies beyond the plate).
    private func unit(x: CGFloat, y: CGFloat) -> UnitPoint {
        UnitPoint(x: rect.width > 0 ? (x - rect.minX) / rect.width : 0,
                  y: rect.height > 0 ? (y - rect.minY) / rect.height : 0)
    }
}

/// A rounded rect at an absolute rect: its rect and corner radius animate together.
struct PlateShape: InsettableShape {
    var rect: CGRect
    var radius: CGFloat
    var inset: CGFloat = 0

    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { AnimatablePair(rect.animatableData, radius) }
        set {
            rect.animatableData = newValue.first
            radius = newValue.second
        }
    }

    func path(in _: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        guard r.width > 0, r.height > 0 else { return Path() }
        let corner = max(0, min(radius - inset, min(r.width, r.height) / 2))
        return Path(roundedRect: r, cornerRadius: corner, style: .continuous)
    }

    func inset(by amount: CGFloat) -> PlateShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}

/// The Λ's one stroke through the mark's three points (left foot, apex, right foot), drawn up to `drawn`: the
/// outline of a round-capped stroke whose width follows the mark's size (3.6 on its 72-point grid), to be filled.
struct LambdaShape: Shape {
    var mark: CGRect
    /// How much of the stroke is drawn, 0 to 1. Nothing at all at 0: a round cap would leave a dot.
    var drawn: CGFloat

    private static let width: CGFloat = 3.6 / 72

    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { AnimatablePair(mark.animatableData, drawn) }
        set {
            mark.animatableData = newValue.first
            drawn = newValue.second
        }
    }

    func path(in _: CGRect) -> Path {
        guard drawn > 0 else { return Path() }
        var path = Path()
        path.addLines(MarkGeometry.lambda(in: mark))
        let line = drawn < 1 ? path.trimmedPath(from: 0, to: drawn) : path
        return line.strokedPath(StrokeStyle(lineWidth: mark.width * Self.width, lineCap: .round, lineJoin: .round))
    }
}
