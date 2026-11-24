import AtelierCore
import os
import SwiftUI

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

/// A row of two or more segments with a lit highlight behind the chosen one. Choosing another stretches the highlight
/// over both segments, then lets it catch up with the new one; a tap during the move leaves from where it is. Under
/// Reduce Motion the old highlight dissolves into the new.
struct LiquidSegmented<Value: Hashable>: View {
    typealias Segment = (value: Value, title: String, symbol: String, id: String)

    @Binding var selection: Value
    let segments: [Segment]
    @Environment(\.motionReduced) private var reduced
    /// Where the current move started and ends, in segments (x: position, width: 1 for one segment).
    @State private var from: Span
    @State private var to: Span
    @State private var startedAt = ContinuousClock.now
    /// Counts the moves; each one restarts the highlight's clock.
    @State private var moves = 0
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
        .accessibilityElement(children: .contain)
    }

    // MARK: The highlight

    private var duration: Double { Motion.seconds(reduced ? LiquidTiming.dissolve : LiquidTiming.stretch) }

    /// The highlight, drawn from one clock that runs 0 → 1 per move (idle it rests at 1).
    private var highlight: some View {
        GeometryReader { proxy in
            let layer = HighlightLayer(from: from, to: to, count: segments.count, gap: gap, reduced: reduced,
                                       size: proxy.size)
            Color.clear
                .keyframeAnimator(initialValue: 1.0, trigger: moves) { _, clock in
                    layer.at(clock)
                } keyframes: { _ in
                    KeyframeTrack {
                        MoveKeyframe(0.0)
                        LinearKeyframe(1.0, duration: max(duration, 0.001))
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    // MARK: Choosing

    private func button(_ segment: Segment) -> some View {
        let selected = segment.value == selection
        return Button { choose(segment.value) } label: {
            Label(segment.title, systemImage: segment.symbol)
                .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(selected ? .white : Aurora.text3)
                .animation(.linear(duration: duration), value: selected)
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(segment.id)
    }

    private func choose(_ value: Value) {
        guard value != selection, let target = segments.firstIndex(where: { $0.value == value }) else { return }
        // A move in progress hands over where the highlight is now.
        let elapsed = ContinuousClock.now - startedAt
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        let progress = duration > 0 ? min(1, seconds / duration) : 1
        from = reduced ? to : HighlightLayer.span(from: from, to: to, at: standardCurve.value(at: progress))
        to = Span(x: Double(target), width: 1)
        startedAt = .now
        moves += 1
        selection = value

        moving = true
        if signpost == nil { signpost = MotionSignposts.interval(.selector) }
        settle?.cancel()
        settle = Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            moving = false
            if let state = signpost { MotionSignposts.end(state, .selector) }
            signpost = nil
            // Rest on the end, so a later move starts from it.
            from = to
        }
    }
}

/// The highlight at a point of a move.
private struct HighlightLayer: Sendable {
    let from: Span
    let to: Span
    let count: Int
    let gap: CGFloat
    let reduced: Bool
    let size: CGSize

    @ViewBuilder
    func at(_ clock: Double) -> some View {
        ZStack(alignment: .topLeading) {
            if reduced {
                pill(Self.place(from, in: size.width, gap: gap, count: count)).opacity(1 - clock)
                pill(Self.place(to, in: size.width, gap: gap, count: count)).opacity(clock)
            } else {
                pill(Self.place(HighlightLayer.span(from: from, to: to, at: standardCurve.value(at: clock)),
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
/// under Reduce Motion), each time `selection` changes.
private struct ArrivesFromChosenSide<Value: Hashable>: ViewModifier {
    let selection: Value
    let order: [Value]
    @Environment(\.motionReduced) private var reduced
    @State private var arrivals = 0
    @State private var side: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: 1.0, trigger: arrivals) { view, clock in
                let eased = standardCurve.value(at: clock)
                view
                    .offset(x: reduced ? 0 : side * LiquidTiming.distance * (1 - eased))
                    .opacity(eased)
            } keyframes: { _ in
                KeyframeTrack {
                    MoveKeyframe(0.0)
                    LinearKeyframe(1.0, duration: max(Motion.seconds(reduced ? LiquidTiming.dissolve : LiquidTiming.arrive), 0.001))
                }
            }
            .onChange(of: selection) { old, new in
                let before = order.firstIndex(of: old) ?? 0, after = order.firstIndex(of: new) ?? 0
                side = after >= before ? 1 : -1
                arrivals += 1
            }
    }
}

extension View {
    /// Makes this the content below a `LiquidSegmented`: when `selection` changes it arrives from the chosen side.
    func arrivesFromChosenSide<Value: Hashable>(selection: Value, order: [Value]) -> some View {
        modifier(ArrivesFromChosenSide(selection: selection, order: order))
    }
}
