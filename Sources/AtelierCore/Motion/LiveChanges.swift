import Foundation

/// Tells whether a change of the sessions was seen as it happened: with the app in front, in the same online period as
/// the state before it. The first state of a new period (back from the background, the computer back) holds what
/// changed while the computer was out of reach, so its changes are not live. Live changes say which sessions moved to
/// another section, for their rows to show the move.
public struct LiveChanges: Sendable {
    public struct Change: Equatable, Sendable {
        /// Seen as it happened.
        public let live: Bool
        /// Sessions already there before that are now in another section, with that section; only for a live change.
        public let moves: [String: SessionSection]

        public init(live: Bool, moves: [String: SessionSection]) {
            self.live = live
            self.moves = moves
        }
    }

    private var sessions: [Session]?
    private var period: Int?

    public init() {}

    /// The sessions now, as of a state of the online period `period` (`ComputerConnection.statePeriod`); `active`: the
    /// app is in front. Nil when they haven't changed; the period is noted all the same, so a first state that brings
    /// nothing new still makes the next change of its period live.
    public mutating func update(_ sessions: [Session], period: Int?, active: Bool) -> Change? {
        defer { self.period = period }
        guard sessions != self.sessions else { return nil }
        let previous = self.sessions
        self.sessions = sessions
        guard let previous, active, period == self.period else { return Change(live: false, moves: [:]) }
        let before = Dictionary(previous.map { ($0.id, $0.section) }, uniquingKeysWith: { first, _ in first })
        var moves: [String: SessionSection] = [:]
        for session in sessions {
            if let section = before[session.id], section != session.section { moves[session.id] = session.section }
        }
        return Change(live: true, moves: moves)
    }
}
