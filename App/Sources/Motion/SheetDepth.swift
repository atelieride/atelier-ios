import SwiftUI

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

    /// Whether a sheet up at `detent` leaves the app showing above it, and so recedes it: below full height, as a
    /// bottom sheet. `presenter`: the width of the screen that presents it; a wide one (an iPad, an unfolded Duo)
    /// presents a form sheet, compact inside (`sheetWidth`, its own) but floating over the app, which stays put.
    /// `vertical`: the sheet's own height class; compact, a phone on its side, where the sheet covers the screen.
    static func recedes(detent: PresentationDetent, presenter: UserInterfaceSizeClass?,
                        sheetWidth: UserInterfaceSizeClass?, vertical: UserInterfaceSizeClass?) -> Bool {
        detent != .large && (presenter ?? sheetWidth) == .compact && vertical == .regular
    }
}

/// One presented sheet: when it appeared, how many of its rows are still rising, and the signpost interval of its
/// arrival (the system's presentation, the app receding, the rows rising) until its last row is in. Only that motion is
/// signed, so the hitch time ratio isn't diluted by the sheet's time at rest. The way back is the system's dismissal,
/// with the app back to full size at once: nothing of ours moves, nothing is signed.
@MainActor
@Observable
final class SheetArrival {
    @ObservationIgnored let start = ContinuousClock.now
    /// Rows that have been given a turn and haven't finished rising.
    private(set) var rising = 0
    /// Whether the arrival's signpost interval is open, for UI tests (`motion-signpost-sheet`).
    private(set) var signing = false
    @ObservationIgnored private var signpost: MotionInterval? {
        didSet { if signing != (signpost != nil) { signing = signpost != nil } }
    }

    func began() { rising += 1 }

    func ended() {
        rising = max(0, rising - 1)
        // The last rising row is in: the arrival is over.
        if rising == 0 { arrived() }
    }

    /// The sheet appeared: its arrival starts. With no row to rise (Reduce Motion, a sheet with no cascade) it ends
    /// with the system's presentation and the recede.
    func arrive() {
        arrived()
        signpost = MotionSignposts.interval(.sheet)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Motion.seconds(max(SheetTiming.arrival, SheetTiming.recedeDuration))))
            guard let self, rising == 0 else { return }
            arrived()
        }
    }

    /// The arrival is over, or the sheet has gone before it was.
    func arrived() {
        signpost?.end()
        signpost = nil
    }
}

extension EnvironmentValues {
    /// The sheet a view is in, for its rows' cascade; none outside a sheet.
    @Entry var sheetArrival: SheetArrival?
    /// The width of the screen that presents the sheets below, which a sheet's own size class doesn't tell: set by
    /// the sessions screen. Unknown elsewhere, where the sheet's own width decides.
    @Entry var sheetPresenterWidth: UserInterfaceSizeClass?
}

private struct SheetDepth: ViewModifier {
    let detents: [PresentationDetent]
    @Environment(Router.self) private var router
    @Environment(\.isPresented) private var isPresented
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.sheetPresenterWidth) private var presenter
    @State private var detent: PresentationDetent
    @State private var arrival = SheetArrival()
    @State private var token = UUID()

    init(detents: [PresentationDetent]) {
        self.detents = detents
        _detent = State(initialValue: detents.first ?? .large)
    }

    /// The sheet is up as a bottom sheet with the app still showing above it: not full height, and not a form sheet
    /// or full-screen cover (a wide screen, or a phone on its side).
    private var receding: Bool {
        isPresented
            && SheetTiming.recedes(detent: detent, presenter: presenter, sheetWidth: horizontal, vertical: vertical)
    }

    func body(content: Content) -> some View {
        content
            .presentationDetents(Set(detents), selection: $detent)
            .environment(\.sheetArrival, arrival)
            // Probes on a point in a corner, not over the sheet people tap.
            .cornerProbe("cascade", active: arrival.rising > 0)
            .cornerProbe("signpost-sheet", active: arrival.signing, alignment: .topTrailing)
            .onAppear {
                arrival.arrive()
                router.setReceding(token, receding, animated: true)
            }
            .onChange(of: receding) { _, now in router.setReceding(token, now, animated: now || isPresented) }
            // The offered heights changed (a name sheet's notes, a move sheet's places): keep the selection among them.
            .onChange(of: detents) { _, offered in
                if !offered.contains(detent) { detent = offered.first ?? .large }
            }
            .onDisappear {
                arrival.arrived()
                router.setReceding(token, false, animated: false)
            }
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
        let shown = risen || reduced || step >= SheetTiming.rows || isLate
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : SheetTiming.distance)
            .onAppear(perform: rise)
    }

    /// Whether this row's turn is already over (it was made after the cascade): it is simply there, with no frame
    /// hidden first. A row outside any sheet has no turn.
    private var isLate: Bool {
        guard let sheet else { return true }
        let elapsed = (ContinuousClock.now - sheet.start).inSeconds
        return elapsed >= Motion.seconds(SheetTiming.delay(step) + SheetTiming.rise)
    }

    private func rise() {
        guard let sheet, !reduced, !risen, step < SheetTiming.rows else { return }
        let elapsed = (ContinuousClock.now - sheet.start).inSeconds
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
}

/// The sessions screen, receding behind a sheet that leaves it showing.
private struct RecedesBehindSheets: ViewModifier {
    @Environment(Router.self) private var router
    @Environment(\.motionReduced) private var reduced

    func body(content: Content) -> some View {
        // The animation comes from whoever flips `sheetDepth` (a transaction), so a sheet's dismissal can go back at once.
        let receded = router.sheetDepth && !reduced
        return content
            .scaleEffect(receded ? SheetTiming.recede : 1, anchor: .top)
            .motionProbe("depth", active: receded)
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
