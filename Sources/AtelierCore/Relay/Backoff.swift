import Foundation

/// Reconnect delays: exponential, capped, with "equal jitter" (a random point in the upper half) so many phones
/// don't reconnect in step after a relay restart.
public struct Backoff: Sendable, Equatable {
    public var base: Double
    public var cap: Double

    public init(base: Double = 0.5, cap: Double = 30) {
        self.base = base
        self.cap = cap
    }

    /// Seconds before attempt `attempt` (0-based); `random` in 0…1.
    public func delay(attempt: Int, random: Double) -> Double {
        let full = min(cap, base * pow(2, Double(min(max(attempt, 0), 64))))
        return full / 2 + min(max(random, 0), 1) * full / 2
    }

    public func delay(attempt: Int) -> Double {
        delay(attempt: attempt, random: Double.random(in: 0...1))
    }
}
