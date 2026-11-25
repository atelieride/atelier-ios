import SwiftUI

/// A session row's selection box. On a phone the row lights at the tap (`Router.lingering`), stays lit through the
/// push, and back on the list keeps it a moment, then lets it go. Beside the terminal the fill is the split
/// view's selection, given as `split`.
struct LingeringSelection<Row: View>: View {
    let id: String
    let split: RowSelection.Fill?
    @ViewBuilder let row: (RowSelection.Fill) -> Row
    @Environment(Router.self) private var router
    @State private var lettingGo = false

    private enum Phase { case none, held, back }

    private var phase: Phase {
        guard split == nil, router.lingering == id else { return .none }
        return router.listIsBack ? .back : .held
    }

    var body: some View {
        let phase = phase
        let fill = split ?? (phase == .none ? .unlit : lettingGo ? .fading : .lit)
        row(fill)
            .motionProbe("linger", active: phase == .back)
            // Each lit row, so tests can count them.
            .motionProbe("lit", active: fill == .lit)
            // Only the row letting go keeps a timer.
            .background { if phase == .back { Color.clear.task { await letGo() } } }
            // Entered again, it is lit again at once; another session opened, it is unlit at once.
            .onChange(of: phase) { _, phase in if phase != .back { lettingGo = false } }
            // Scrolled away or closed while letting go, it has let go: it doesn't light up when it comes back.
            .onDisappear { if self.phase == .back { router.lingering = nil } }
    }

    /// Back on the list: held, then faded; then the router lets the row go. Meanwhile the router knows the row is on
    /// screen letting go by itself.
    private func letGo() async {
        router.lettingGo = id
        defer { if router.lettingGo == id { router.lettingGo = nil } }
        try? await Task.sleep(for: .seconds(Motion.seconds(EnterTiming.lingerHold)))
        guard !Task.isCancelled else { return }
        withAnimation(Motion.standard(EnterTiming.lingerFade)) { lettingGo = true }
        try? await Task.sleep(for: .seconds(Motion.seconds(EnterTiming.lingerFade)))
        guard !Task.isCancelled, router.lingering == id else { return }
        router.lingering = nil
    }
}
