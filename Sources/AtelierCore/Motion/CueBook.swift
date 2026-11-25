import Foundation

/// The state animation a session row owes.
public enum StateCue: Equatable, Sendable {
    /// The row's session finished and has not been looked at.
    case done
    /// The row's session started waiting for the user.
    case waiting
}

/// Decides which session rows owe a state cue and keeps an owed cue until its row is on screen.
///
/// Feed it every list of sessions; a row that appears later asks `take` for what it owes.
public struct CueBook: Sendable {
    /// Seconds a cue stays owed after the change that caused it.
    public static let expiry: TimeInterval = 120

    private struct Entry: Sendable {
        var state: SessionState
        var cue: (cue: StateCue, at: Date)?
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    /// Records the sessions' states. A change seen while `active` (seen as it happens) may owe a cue; one seen
    /// otherwise (the app away, the first state after a reconnect) is recorded silently. Either way a session whose
    /// state moved on loses the cue it still owed; the others keep theirs, so a short absence doesn't wipe them.
    public mutating func observe(_ sessions: [Session], at now: Date, active: Bool) {
        var next: [String: Entry] = [:]
        for session in sessions {
            // First sight of a session only records its state.
            guard var entry = entries[session.id] else {
                next[session.id] = Entry(state: session.state, cue: nil)
                continue
            }
            let previous = entry.state
            entry.state = session.state
            if previous != session.state {
                // The state moved on: a cue owed for the old one is stale; a change seen live may owe its own.
                entry.cue = nil
                switch session.state {
                case .done where active && previous == .running && session.unread:
                    entry.cue = (.done, now)
                case .waiting where active:
                    entry.cue = (.waiting, now)
                default:
                    break
                }
            }
            next[session.id] = entry
        }
        // Sessions that are gone lose their record and cue.
        entries = next
    }

    /// The live cue for a session, once: taking it (or finding it expired) removes it.
    public mutating func take(_ id: String, at now: Date) -> StateCue? {
        guard let pending = entries[id]?.cue else { return nil }
        entries[id]?.cue = nil
        return now.timeIntervalSince(pending.at) <= Self.expiry ? pending.cue : nil
    }
}
