import AtelierCore
import SwiftUI

/// Above the composer, what still runs in the session's background and its next wake-up: a session whose turn is over
/// can keep working (a test run, a subagent), or wake up later on its own. Its own row in the bottom stack, never over
/// the conversation or its jump pills.
struct BackgroundPill: View {
    let session: Session

    var body: some View {
        BackgroundChips(session: session, id: "conversation-background")
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A session's background work and next wake-up as the sessions list's chips show them, read by VoiceOver in words.
/// The conversation's pill and the live terminal's bar show them.
struct BackgroundChips: View {
    let session: Session
    let id: String

    var body: some View {
        // Drawn again when the wake-up falls due, as the sessions list's row is: a time that has passed leaves even if
        // nothing else changes (the computer asleep sends no new one).
        let wake = session.wakeAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        TimelineView(MomentsSchedule(moments: wake.map { [$0] } ?? [], every: 60)) { timeline in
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
