import SwiftUI

/// Entering a session: the timings of the parts that rise into place and of the card that lets go on return, in
/// milliseconds before `Motion.scale`.
enum EnterTiming {
    /// How far below its place a part starts.
    static let distance: CGFloat = 6
    /// A part's rise.
    static let rise: Double = 280
    /// Between one part's start and the next's.
    static let stagger: Double = 18
    /// From the entry to the first part's rise: on a phone the push's first 200 ms; beside the list, where nothing
    /// is pushed, none.
    static let pushLead: Double = 200
    static let columnLead: Double = 0
    /// The selection's glide from one card to the next, beside the terminal; the pill's hand-over to the card's own
    /// fill as it lands; the crossfade that replaces the glide under Reduce Motion.
    static let glide: Double = 380
    static let handOff: Double = 160
    static let crossfade: Double = 240
    /// Back on the list, how long the card you came from keeps its fill, then how long it takes to let it go.
    static let lingerHold: Double = 300
    static let lingerFade: Double = 320

    /// When the part at `step` starts rising, counted from the entry.
    static func delay(_ step: Int, lead: Double = pushLead) -> Double { lead + Double(step) * stagger }

    /// When the part at `step` is in place, counted from the entry.
    static func end(_ step: Int, lead: Double = pushLead) -> Double { delay(step, lead: lead) + rise }
}

extension EnvironmentValues {
    /// When the screen began entering: the parts that rise with `enterRise` count their turns from it. Without it,
    /// each counts from its own appearance.
    @Entry var enterStart: ContinuousClock.Instant?
}

/// A part of a screen that is entering: hidden 6 pt low, it rises into place at its turn (opacity only under
/// Reduce Motion). A part that appears once its turn is over (a row the session grows later) is simply there.
/// Offset and opacity only: its layout, and the size of anything inside it, never change.
private struct EnterRise: ViewModifier {
    let step: Int
    var lead = EnterTiming.pushLead
    /// Off, the view stays as it is (the same view either way, so switching never rebuilds it).
    var active = true
    @Environment(\.enterStart) private var start
    @Environment(\.motionReduced) private var reduced
    @State private var risen = false

    func body(content: Content) -> some View {
        let shown = risen || !active
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduced ? 0 : EnterTiming.distance)
            .onAppear(perform: rise)
    }

    private func rise() {
        guard active, !risen else { return }
        let elapsed = start.map { Self.seconds(ContinuousClock.now - $0) } ?? 0
        let wait = Motion.seconds(EnterTiming.delay(step, lead: lead)) - elapsed
        guard wait + Motion.seconds(EnterTiming.rise) > 0 else {
            risen = true
            return
        }
        withAnimation(Motion.standard(EnterTiming.rise).delay(max(wait, 0))) { risen = true }
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}

extension View {
    /// Rises 6 pt into place as its screen enters: 280 ms, `step` 18 ms after the one before, the first `lead` ms
    /// after the entry (`enterStart`, else this view's appearance): 200 by default, the push's first moments.
    func enterRise(step: Int, lead: Double = EnterTiming.pushLead) -> some View {
        modifier(EnterRise(step: step, lead: lead))
    }

    /// `enterRise(step:)` where `rises`; the view as it is otherwise.
    func enterRise(step: Int, lead: Double = EnterTiming.pushLead, if rises: Bool) -> some View {
        modifier(EnterRise(step: step, lead: lead, active: rises))
    }
}
