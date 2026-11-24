import Foundation

/// Finger travel as the wheel notches a program that tracks the mouse scrolls by (full-screen Claude Code redraws
/// one line per notch): one notch per whole line, the rest of a line kept for the next move. Positive travel is the
/// finger moving down the screen, back toward earlier lines: the wheel up.
public struct WheelLines: Sendable {
    private var rest: Double = 0

    public init() {}

    /// Whole lines for this travel (positive: up, toward earlier lines).
    public mutating func take(_ travel: Double, lineHeight: Double) -> Int {
        guard lineHeight > 0 else { return 0 }
        // Turning back drops what was left over the other way, as a list stops before it reverses.
        if rest != 0, travel != 0, (rest > 0) != (travel > 0) { rest = 0 }
        let total = rest + travel / lineHeight
        let lines = Int(total.rounded(.towardZero))
        rest = total - Double(lines)
        return lines
    }

    public mutating func reset() {
        rest = 0
    }
}

/// The glide after a flick, with the deceleration of a list (UIScrollView's normal rate): the speed at the lift keeps
/// 0.998 of itself each millisecond, so the travel eases out to rest.
public struct Glide: Sendable {
    /// UIScrollView.DecelerationRate.normal: the speed kept per millisecond.
    public static let rate = 0.998
    /// Points per second at the lift; positive is down the screen.
    public let velocity: Double

    public init(velocity: Double) {
        self.velocity = velocity
    }

    /// The whole glide's travel: the speed in points per millisecond times 1 / -ln(rate).
    public var distance: Double {
        velocity / 1000 / -log(Self.rate)
    }

    /// The travel from the lift to `elapsed` seconds after it.
    public func travel(at elapsed: Double) -> Double {
        distance * (1 - pow(Self.rate, max(elapsed, 0) * 1000))
    }

    /// When less than `rest` points are left to travel, in seconds from the lift (0: the glide is shorter than that).
    public func duration(rest: Double) -> Double {
        let whole = abs(distance)
        guard rest > 0, whole > rest else { return 0 }
        // Left after t ms: whole × rate^t.
        return log(rest / whole) / log(Self.rate) / 1000
    }
}
