import SwiftUI
import os

/// Sheets in depth: while one is up below full height, the screen behind recedes a little from its top edge, and the
/// sheet's first rows rise in one after another once it has arrived.
enum SheetTiming {
    /// How far the screen behind shrinks, and how long it takes to do so.
    static let recede: CGFloat = 0.975
    static let recedeDuration: Double = 300
    /// A row's rise, and the gap between one row's start and the next's.
    static let distance: CGFloat = 6
    static let rise: Double = 180
    static let stagger: Double = 22
    /// Only a sheet's first rows rise; the rest are simply there.
    static let rows = 6
    /// From the sheet's appearance to the first row's rise: the system's presentation.
    static let arrival: Double = 300

    /// When the row at `step` starts rising, counted from the sheet's appearance.
    static func delay(_ step: Int) -> Double { arrival + Double(step) * stagger }
}

/// One presented sheet: when it appeared, how many of its rows are still rising, and its signpost interval.
@MainActor
@Observable
final class SheetArrival {
    @ObservationIgnored let start = ContinuousClock.now
    @ObservationIgnored var signpost: OSSignpostIntervalState?
    /// Rows that have been given a turn and haven't finished rising.
    private(set) var rising = 0

    func began() { rising += 1 }
    func ended() { rising = max(0, rising - 1) }
}

extension EnvironmentValues {
    /// The sheet a view is in, for its rows' cascade; none outside a sheet.
    @Entry var sheetArrival: SheetArrival?
}

private struct SheetDepth: ViewModifier {
    let detents: [PresentationDetent]
    @Environment(Router.self) private var router
    @Environment(\.motionReduced) private var reduced
    @State private var detent: PresentationDetent
    @State private var arrival = SheetArrival()

    init(detents: [PresentationDetent]) {
        self.detents = detents
        _detent = State(initialValue: detents.first ?? .large)
    }

    /// The sheet is up with the app still showing above it.
    private var below: Bool { detent != .large }

    func body(content: Content) -> some View {
        content
            .presentationDetents(Set(detents), selection: $detent)
            .environment(\.sheetArrival, arrival)
            .motionProbe("depth", active: router.sheetDepth && !reduced)
            .motionProbe("cascade", active: arrival.rising > 0)
            .onAppear {
                arrival.signpost = MotionSignposts.interval(.sheet)
                report(animated: true)
            }
            .onChange(of: detent) { report(animated: true) }
            .onDisappear {
                if let state = arrival.signpost { MotionSignposts.end(state, .sheet) }
                // The app returns with the sheet, not after a glide.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { router.sheetDepth = false }
            }
    }

    private func report(animated: Bool) {
        guard router.sheetDepth != below else { return }
        withAnimation(Motion.standard(SheetTiming.recedeDuration)) { router.sheetDepth = below }
    }
}

/// A sheet's row that rises 6 pt into place, 180 ms, `step` × 22 ms after the one before and the first once the sheet
/// has arrived. A row that appears after its turn is over is simply there; Reduce Motion shows it at once.
private struct SheetCascade: ViewModifier {
    let step: Int
    @Environment(\.sheetArrival) private var sheet
    @Environment(\.motionReduced) private var reduced
    @State private var risen = false

    func body(content: Content) -> some View {
        let shown = risen || sheet == nil || reduced || step >= SheetTiming.rows
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : SheetTiming.distance)
            .onAppear(perform: rise)
    }

    private func rise() {
        guard let sheet, !reduced, !risen, step < SheetTiming.rows else { return }
        let elapsed = Self.seconds(ContinuousClock.now - sheet.start)
        let wait = Motion.seconds(SheetTiming.delay(step)) - elapsed
        let total = wait + Motion.seconds(SheetTiming.rise)
        guard total > 0 else {
            risen = true
            return
        }
        sheet.began()
        withAnimation(Motion.standard(SheetTiming.rise).delay(max(wait, 0))) { risen = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(total))
            sheet.ended()
        }
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}

/// The sessions screen, receding behind a sheet that leaves it showing.
private struct RecedesBehindSheets: ViewModifier {
    @Environment(Router.self) private var router
    @Environment(\.motionReduced) private var reduced

    func body(content: Content) -> some View {
        // The animation comes from whoever flips `sheetDepth` (a transaction), so a sheet's dismissal can go back at once.
        content.scaleEffect(router.sheetDepth && !reduced ? SheetTiming.recede : 1, anchor: .top)
    }
}

extension View {
    /// A sheet's content: tracks its detent (`detents` are what it offers, the first the one it opens at) and reports
    /// to the router whether the app still shows above it. Replaces `presentationDetents`.
    func sheetDepth(detents: [PresentationDetent]) -> some View {
        modifier(SheetDepth(detents: detents))
    }

    /// A row among a sheet's first: rises 6 pt into place once the sheet has arrived (180 ms, `step` × 22 ms later).
    func sheetCascade(step: Int) -> some View {
        modifier(SheetCascade(step: step))
    }

    /// The screen behind sheets: shrinks to 0.975 from its top edge while one is up below full height.
    func recedesBehindSheets() -> some View {
        modifier(RecedesBehindSheets())
    }
}
