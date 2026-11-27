import Foundation

/// What a session row says of its background work and its next wake-up, in the words of Atelier's sidebar row.
public enum RowLook {
    /// The work chip's counts: the host's, or from an older host the subagent count alone; nil when nothing runs.
    public static func work(_ session: Session) -> WorkCounts? {
        if let work = session.work, !work.isEmpty { return work }
        if let agents = session.agents, agents > 0 { return WorkCounts(agents: agents) }
        return nil
    }

    /// "2 agents · 1 shell · 1 monitor · 3 tasks": the kinds that run, in the desktop chip's order.
    public static func workFull(_ work: WorkCounts) -> String {
        let parts: [(Int, String, String)] = [
            (work.agents, "agent", "agents"), (work.shells, "shell", "shells"),
            (work.monitors, "monitor", "monitors"), (work.tasks, "task", "tasks"),
        ]
        return parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }.joined(separator: " · ")
    }

    /// Something runs in the session's background, or a wake-up is set: the conversation's background pill shows.
    public static func showsBackground(_ session: Session) -> Bool {
        work(session) != nil || session.scheduled != nil
    }

    /// The background pill in words, for VoiceOver: "In background: 2 agents, 1 shell. Wakes up at 18:30". Items past
    /// their cap still run but no longer count as work (the chip's grey dot), which the words say too.
    public static func backgroundWords(_ session: Session, now: Date, calendar: Calendar = .current) -> String {
        var sentences: [String] = []
        if let work = work(session) {
            let kinds = workFull(work).replacingOccurrences(of: " · ", with: ", ")
            sentences.append(work.idle ? "Still running, no longer counted as work: \(kinds)" : "In background: \(kinds)")
        }
        if let scheduled = session.scheduled {
            if let time = wakeTime(session, now: now, calendar: calendar) {
                sentences.append("Wakes up at \(time)")
            } else {
                sentences.append(scheduled == 1 ? "A wake-up is set" : "\(scheduled) wake-ups are set")
            }
        }
        return sentences.joined(separator: ". ")
    }

    /// The next wake-up's time on a 24-hour clock ("23:30"); nil when none has a time or it has already passed.
    public static func wakeTime(_ session: Session, now: Date, calendar: Calendar = .current) -> String? {
        guard let wakeAt = session.wakeAt else { return nil }
        let date = Date(timeIntervalSince1970: wakeAt / 1000)
        guard date > now else { return nil }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
