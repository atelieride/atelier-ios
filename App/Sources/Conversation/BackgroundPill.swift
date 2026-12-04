import AtelierCore
import SwiftUI

/// A session's background work and next wake-up as the sessions list's chips show them, read by VoiceOver in words.
/// The conversation's bottom row (`BottomChips`) and the live terminal's bar show them. A button that lists what runs
/// once the computer sends the items one by one (an older Atelier sends only the counts).
struct BackgroundChips: View {
    let session: Session
    let id: String
    let open: () -> Void

    var body: some View {
        if session.background != nil {
            Button(action: open) { chips }
                .buttonStyle(ChipsButtonStyle())
                .accessibilityHint("Shows what runs, and since when")
                .accessibilityIdentifier(id)
        } else {
            chips
        }
    }

    private var chips: some View {
        // Drawn again when the wake-up falls due, as the sessions list's row is: a time that has passed leaves even if
        // nothing else changes (the computer asleep sends no new one).
        let wake = session.wakeAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        return TimelineView(MomentsSchedule(moments: wake.map { [$0] } ?? [], every: 60)) { timeline in
            // The time now: the schedule's date is when it last ticked, and a redraw for another reason keeps it.
            let now = max(timeline.date, Date())
            HStack(spacing: 6) {
                if let work = RowLook.work(session) {
                    // Words while they fit, then glyphs with counts, then the total alone (large text).
                    ViewThatFits(in: .horizontal) {
                        WorkChip(work: work, form: .full)
                        WorkChip(work: work, form: .compact)
                        WorkChip(work: work, form: .total)
                    }
                }
                if session.scheduled != nil {
                    WakeChip(time: RowLook.wakeTime(session, now: now))
                        .fixedSize()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(RowLook.backgroundWords(session, now: now))
            .accessibilityIdentifier(id)
        }
    }
}

/// Pressed, the chips dim; nothing shrinks or shifts.
struct ChipsButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
            .animation(Aurora.fast, value: configuration.isPressed)
    }
}
