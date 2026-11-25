import SwiftUI

/// The app's animation vocabulary: four curves, durations in milliseconds scaled by one factor, and the Reduce
/// Motion gate. Views ask here instead of writing their own numbers.
enum Motion {
    /// Multiplies every duration. Set once at launch (Debug's `-MotionScale`, to slow animations down for a closer
    /// look or speed them up for tests); 1 in a Release build.
    nonisolated(unsafe) static var scale: Double = 1

    /// The default: a quick start that settles gently.
    static func standard(_ ms: Double) -> Animation {
        .timingCurve(0.2, 0.8, 0.2, 1, duration: seconds(ms))
    }

    /// The standard curve as a function, to read where a standard move (or one on a linear clock) is part way.
    static let standardCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.2, y: 0.8),
                                                endControlPoint: UnitPoint(x: 0.2, y: 1))

    /// A small overshoot that settles back.
    static func soft(_ ms: Double) -> Animation {
        .timingCurve(softCurve, duration: seconds(ms))
    }

    /// The soft spring's curve, also to read where a soft animation is part way.
    static let softCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.3, y: 1.3),
                                            endControlPoint: UnitPoint(x: 0.5, y: 1))

    /// A larger overshoot, for the one moment that earns it.
    static func elastic(_ ms: Double) -> Animation {
        .timingCurve(0.3, 1.7, 0.45, 1, duration: seconds(ms))
    }

    /// Slow at both ends, for things that cross the screen.
    static func inOut(_ ms: Double) -> Animation {
        .timingCurve(0.7, 0, 0.2, 1, duration: seconds(ms))
    }

    /// A duration in milliseconds as scaled seconds.
    static func seconds(_ ms: Double) -> Double { ms * scale / 1000 }
}

extension Duration {
    /// The duration in seconds, fractions included: how far a moment timed on the clock has gone.
    var inSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

private struct MotionReducedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether motion is reduced: the system's Reduce Motion, or Debug's `-ReduceMotion YES`. Set at the root.
    /// Animations then use opacity only.
    var motionReduced: Bool {
        get { self[MotionReducedKey.self] }
        set { self[MotionReducedKey.self] = newValue }
    }
}

/// Whether the opening animation plays: a setting, on by default. A launch argument can override it for one launch
/// without changing what is stored.
enum LaunchAnimationSetting {
    static let key = "launchAnimation"

    static func isOn(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    static func set(_ on: Bool, in defaults: UserDefaults) {
        defaults.set(on, forKey: key)
    }
}
