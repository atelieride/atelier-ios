import AtelierCore
import SwiftUI
import os

/// How long the highlight takes to reach a new choice, and how long what is below arrives; a dissolve under Reduce Motion.
private enum LiquidTiming {
    static let stretch: Double = 420
    static let arrive: Double = 300
    static let distance: CGFloat = 14
    static let dissolve: Double = 180
}

/// The standard curve as a function, to read where a move that runs on a linear clock is on its way.
private let standardCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.2, y: 0.8),
                                             endControlPoint: UnitPoint(x: 0.2, y: 1))

/// A view drawn from a clock that runs 0 → 1 once per move. The clock is the animatable value, so the content is
/// redrawn every frame of the move and rests wherever the clock does.
private struct Clocked<Content: View>: View, Animatable {
    var clock: Double
    let content: (Double) -> Content

    nonisolated var animatableData: Double {
        get { clock }
        set { clock = newValue }
    }

    var body: some View { content(clock) }
}

/// Runs a move's clock: parked at 0 at once (so the first frame shows the start, never the end), then linear to 1
/// from the next turn of the run loop. `startedAt` is when it set off, to read where it is part way.
@MainActor
private struct MoveClock {
    var value = 1.0
    private(set) var startedAt = ContinuousClock.now
    private(set) var seconds = 0.0

    /// How far along the move is, 0…1 (1 when none is running).
    func progress(at now: ContinuousClock.Instant = .now) -> Double {
        guard seconds > 0 else { return 1 }
        let elapsed = now - startedAt
        return min(1, (Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18) / seconds)
    }

    mutating func park(for seconds: Double) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { value = 0 }
        self.seconds = seconds
        startedAt = .now
    }

    static func run(_ seconds: Double, set: @escaping @MainActor (Double) -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                withAnimation(.linear(duration: seconds)) { set(1) }
            }
        }
    }
}

/// A piece of the old highlight still fading out under Reduce Motion.
private struct Leaver: Sendable {
    var span: Span
    var alpha: Double
}

/// A row of two or more segments (equal in width) with a lit highlight behind the chosen one. When the selection
/// changes, whoever changed it, the highlight stretches over both segments, then catches up with the new one; a
/// change during the move leaves from where the highlight is. Under Reduce Motion the old highlight dissolves into
/// the new.
struct LiquidSegmented<Value: Hashable>: View {
    typealias Segment = (value: Value, title: String, symbol: String, id: String)

    @Binding var selection: Value
    let segments: [Segment]
    @Environment(\.motionReduced) private var reduced
    /// Where the current move starts and ends, in segments (x: position, width: 1 for one segment).
    @State private var from: Span
    @State private var to: Span
    /// Under Reduce Motion: what is fading out.
    @State private var leavers: [Leaver] = []
    @State private var clock = MoveClock()
    @State private var moving = false
    @State private var settle: Task<Void, Never>?
    @State private var signpost: OSSignpostIntervalState?

    init(selection: Binding<Value>, segments: [Segment]) {
        _selection = selection
        self.segments = segments
        let at = Span(x: Double(segments.firstIndex { $0.value == selection.wrappedValue } ?? 0), width: 1)
        _from = State(initialValue: at)
        _to = State(initialValue: at)
    }

    private let gap: CGFloat = 4

    var body: some View {
        HStack(spacing: gap) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                button(segment)
            }
        }
        .background { highlight }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: Aurora.radius + 2, style: .continuous).fill(Aurora.bg2))
        .overlay(RoundedRectangle(cornerRadius: Aurora.radius + 2, style: .continuous).strokeBorder(Aurora.line, lineWidth: 1))
        .motionProbe("stretch", active: moving && !reduced)
        .motionProbe("dissolve", active: moving && reduced)
        .accessibilityElement(children: .contain)
        .onChange(of: selection) { _, new in move(to: new) }
    }

    // MARK: The highlight

    private var seconds: Double { Motion.seconds(reduced ? LiquidTiming.dissolve : LiquidTiming.stretch) }

    private var highlight: some View {
        GeometryReader { proxy in
            let layer = HighlightLayer(from: from, to: to, leavers: leavers, count: segments.count, gap: gap,
                                       reduced: reduced, size: proxy.size)
            Clocked(clock: clock.value) { layer.at($0) }
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    // MARK: Choosing

    private func button(_ segment: Segment) -> some View {
        let selected = segment.value == selection
        return Button { selection = segment.value } label: {
            Label(segment.title, systemImage: segment.symbol)
                .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(selected ? .white : Aurora.text3)
                .animation(Motion.standard(reduced ? LiquidTiming.dissolve : LiquidTiming.stretch), value: selected)
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(segment.id)
    }

    /// The selection changed: the highlight sets off from where it is now.
    private func move(to value: Value) {
        guard let target = segments.firstIndex(where: { $0.value == value }) else { return }
        let end = Span(x: Double(target), width: 1)
        guard end != to else { return }
        let progress = clock.progress()
        if reduced {
            // What was on its way in and what was on its way out both keep fading from their present strength.
            var fading = leavers.map { Leaver(span: $0.span, alpha: $0.alpha * (1 - progress)) }
            fading.append(Leaver(span: to, alpha: progress))
            leavers = fading.filter { $0.alpha > 0.01 }
            from = to
        } else {
            from = HighlightLayer.span(from: from, to: to, at: standardCurve.value(at: progress))
        }
        to = end
        clock.park(for: seconds)
        MoveClock.run(seconds) { clock.value = $0 }

        moving = true
        if signpost == nil { signpost = MotionSignposts.interval(.selector) }
        settle?.cancel()
        settle = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            moving = false
            if let state = signpost { MotionSignposts.end(state, .selector) }
            signpost = nil
            // Rest on the end, so a later move starts from it.
            from = to
            leavers = []
        }
    }
}

/// The highlight at a point of a move.
private struct HighlightLayer: Sendable {
    let from: Span
    let to: Span
    let leavers: [Leaver]
    let count: Int
    let gap: CGFloat
    let reduced: Bool
    let size: CGSize

    @ViewBuilder
    func at(_ clock: Double) -> some View {
        ZStack(alignment: .topLeading) {
            if reduced {
                ForEach(Array(leavers.enumerated()), id: \.offset) { _, leaver in
                    pill(Self.place(leaver.span, in: size.width, gap: gap, count: count)).opacity(leaver.alpha * (1 - clock))
                }
                pill(Self.place(to, in: size.width, gap: gap, count: count)).opacity(clock)
            } else {
                pill(Self.place(Self.span(from: from, to: to, at: standardCurve.value(at: clock)),
                                in: size.width, gap: gap, count: count))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func pill(_ frame: (x: CGFloat, width: CGFloat)) -> some View {
        RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
            .fill(LinearGradient(colors: [Aurora.violet.opacity(0.55), Aurora.pink.opacity(0.38)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(RoundedRectangle(cornerRadius: Aurora.radius, style: .continuous)
                .strokeBorder(Aurora.violetSoft.opacity(0.45), lineWidth: 1))
            .shadow(color: Aurora.pink.opacity(0.35), radius: 8, y: 3)
            .frame(width: frame.width, height: size.height)
            .offset(x: frame.x)
    }

    /// Where the highlight is part way (`progress` 0…1) through a move: it grows to cover both ends by the midpoint,
    /// then settles on the end.
    static func span(from: Span, to: Span, at progress: Double) -> Span {
        let legs = SelectorStretch.spans(from: from, to: to)
        let mid = SelectorStretch.midpoint
        let (a, b, t) = progress < mid ? (legs[0], legs[1], progress / mid) : (legs[1], legs[2], (progress - mid) / (1 - mid))
        return Span(x: a.x + (b.x - a.x) * t, width: a.width + (b.width - a.width) * t)
    }

    /// A span counted in segments, as points in a row `total` wide.
    static func place(_ span: Span, in total: CGFloat, gap: CGFloat, count: Int) -> (x: CGFloat, width: CGFloat) {
        let each = (total - gap * CGFloat(count - 1)) / CGFloat(max(count, 1))
        return (CGFloat(span.x) * (each + gap), CGFloat(span.width) * each + CGFloat(span.width - 1) * gap)
    }
}

/// What sits below a selector: arrives from the side of the new choice as one block, 14 pt and a fade (a dissolve
/// under Reduce Motion), each time `selection` changes. A change mid-arrival carries on from where the block is.
private struct ArrivesFromChosenSide<Value: Hashable>: ViewModifier {
    let selection: Value
    let order: [Value]
    @Environment(\.motionReduced) private var reduced
    @State private var clock = MoveClock()
    /// Where the block set off from: its offset and opacity when the latest arrival began.
    @State private var startOffset: CGFloat = 0
    @State private var startOpacity = 1.0

    func body(content: Content) -> some View {
        let offset = startOffset, opacity = startOpacity, still = reduced
        return Clocked(clock: clock.value) { linear in
            let eased = standardCurve.value(at: linear)
            return content
                .offset(x: still ? 0 : offset * (1 - eased))
                .opacity(opacity + (1 - opacity) * eased)
        }
        .onChange(of: selection) { old, new in
            let before = order.firstIndex(of: old) ?? 0, after = order.firstIndex(of: new) ?? 0
            let seconds = Motion.seconds(reduced ? LiquidTiming.dissolve : LiquidTiming.arrive)
            let progress = clock.progress()
            if progress < 1 {
                let eased = standardCurve.value(at: progress)
                startOffset *= 1 - eased
                startOpacity += (1 - startOpacity) * eased
            } else {
                startOffset = (after >= before ? 1 : -1) * LiquidTiming.distance
                startOpacity = 0
            }
            clock.park(for: seconds)
            MoveClock.run(seconds) { clock.value = $0 }
        }
    }
}

extension View {
    /// Makes this the content below a `LiquidSegmented`: when `selection` changes it arrives from the chosen side.
    func arrivesFromChosenSide<Value: Hashable>(selection: Value, order: [Value]) -> some View {
        modifier(ArrivesFromChosenSide(selection: selection, order: order))
    }
}
