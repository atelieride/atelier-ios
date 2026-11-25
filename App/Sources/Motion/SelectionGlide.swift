import SwiftUI

/// Beside the terminal, the selection on its way from one row to another: one pill drawn over the list from the two
/// rows' frames as they are (so it follows a scroll), handing over to the new row's own box as it lands. A `List`
/// hosts its rows in separate cells, so neither row's own box can travel to the other.
@MainActor
@Observable
final class SelectionGlide {
    struct Flight: Hashable {
        let from: String
        let to: String
        /// Where the pill sets off when it leaves from another pill's place rather than from the row `from`.
        let start: CGRect?
        fileprivate let id = UUID()
    }

    private(set) var flight: Flight?
    /// The window frames of a flight's two rows, while it is on: the pill follows them should the list scroll.
    private(set) var frames: [String: CGRect] = [:]
    /// The window frame of the row with the selection, where the next flight leaves from: kept out of observation,
    /// so a list scrolling at rest redraws nothing.
    @ObservationIgnored private var resting: [String: CGRect] = [:]
    @ObservationIgnored private var startedAt: ContinuousClock.Instant?
    @ObservationIgnored private var interval: MotionInterval?

    /// Whether a row reports its frame: the one with the selection (where the next flight leaves from) and the two
    /// of a flight.
    func tracks(_ id: String, owner: String?) -> Bool {
        id == owner || id == flight?.from || id == flight?.to
    }

    /// A row's frame in the window, or `.null` once it no longer takes part. Only a flight's rows are observed.
    func report(_ id: String, frame: CGRect) {
        let frame: CGRect? = frame.isNull ? nil : frame
        resting[id] = frame
        guard id == flight?.from || id == flight?.to else { return }
        if frames[id] != frame { frames[id] = frame }
    }

    /// Flies from the row with the selection to the one tapped, or from where the pill is if one is on its way (so
    /// nothing jumps). Nothing flies when the first row's place isn't known (it isn't on screen): the new row
    /// simply takes the box.
    func fly(from: String, to: String) {
        let start = flight.flatMap(place)
        end()
        guard start != nil || resting[from] != nil else {
            flight = nil
            frames = [:]
            return
        }
        interval = MotionSignposts.interval(.enter)
        startedAt = .now
        let flight = Flight(from: from, to: to, start: start)
        // The two rows' places as last reported; they are observed from now on, for the pill to follow them.
        frames = [from: resting[from], to: resting[to]].compactMapValues { $0 }
        self.flight = flight
        // Should the pill never land (the list gone meanwhile), the row still gets its box.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Motion.seconds(EnterTiming.glide + 400)))
            self?.land(flight)
        }
    }

    /// The pill has arrived: the row takes over with its own box.
    func land(_ flight: Flight) {
        guard self.flight == flight else { return }
        withAnimation(Motion.standard(EnterTiming.handOff)) { self.flight = nil }
        frames = [:]
        end()
    }

    /// The selection moved on another way: the flight stops at once.
    func cancel() {
        flight = nil
        frames = [:]
        end()
    }

    private func end() {
        interval?.end()
        interval = nil
    }

    /// Where a flight's pill is now: the soft curve at the time flown, between where it left and the row it flies
    /// to (as the pill draws it).
    private func place(of flight: Flight) -> CGRect? {
        guard let startedAt, let from = flight.start ?? frames[flight.from] else { return nil }
        let progress = min(max((ContinuousClock.now - startedAt).inSeconds / Motion.seconds(EnterTiming.glide), 0), 1)
        return interpolate(from, frames[flight.to] ?? from, Motion.softCurve.value(at: progress))
    }
}

/// The rectangle part way from `a` to `b` (past `b` beyond 1).
private func interpolate(_ a: CGRect, _ b: CGRect, _ t: Double) -> CGRect {
    let t = CGFloat(t)
    return CGRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
                  width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
}

/// The pill over the list while a flight is on, clipped to the list.
struct SelectionGlideOverlay: View {
    let glide: SelectionGlide

    var body: some View {
        GeometryReader { proxy in
            if let flight = glide.flight, let from = flight.start ?? glide.frames[flight.from] {
                let origin = proxy.frame(in: .global).origin
                // Until the row it flies to has reported its place (a layout pass later), it holds still.
                let to = glide.frames[flight.to] ?? from
                let start = from.offsetBy(dx: -origin.x, dy: -origin.y)
                GlidePill(from: start, to: to.offsetBy(dx: -origin.x, dy: -origin.y)) {
                    glide.land(flight)
                }
                .id(flight)
                .transition(.opacity)
                // The probe marks where the flight left from, so tests can tell where a pill set off.
                Color.clear
                    .frame(width: start.width, height: start.height)
                    .motionProbe("glide")
                    .position(x: start.midX, y: start.midY)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

/// The selection's box, from one row to the other on the soft spring: the very box a selected row wears.
private struct GlidePill: View {
    let from: CGRect
    let to: CGRect
    let landed: () -> Void
    @State private var progress = 0.0

    var body: some View {
        GlideBox(from: from, to: to, progress: progress)
            .onAppear {
                withAnimation(Motion.soft(EnterTiming.glide)) { progress = 1 } completion: { landed() }
            }
    }
}

/// The selection's box at the rect part way between two rows (past the second on the spring's overshoot). Drawn as
/// a box of that size, so its wash spans it as it spans a row.
private struct GlideBox: View, Animatable {
    var from: CGRect
    var to: CGRect
    var progress: Double

    // A plain value only: SwiftUI interpolates it off the view's actor.
    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let rect = interpolate(from, to, progress)
        SelectionBox()
            .frame(width: max(rect.width, 0), height: max(rect.height, 0))
            .position(x: rect.midX, y: rect.midY)
    }
}
