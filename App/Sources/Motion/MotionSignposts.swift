import os

/// The moments that get an animation interval in Instruments' "Animation" track.
enum MotionMoment {
    case launch, enter, newSession, state, sheet, split, selector

    /// Signpost names must be literals.
    fileprivate var name: StaticString {
        switch self {
        case .launch: "launch"
        case .enter: "enter"
        case .newSession: "newSession"
        case .state: "state"
        case .sheet: "sheet"
        case .split: "split"
        case .selector: "selector"
        }
    }
}

private let signposter = OSSignposter(subsystem: "dev.useatelier.ios", category: "motion")

/// One moment's open animation interval. It ends once: when told, or when the last reference to it goes. A moment's
/// intervals share one name, so one begun again ends the one before first (`interval?.end()`, then the new one).
final class MotionInterval {
    private let moment: MotionMoment
    private var state: OSSignpostIntervalState?

    fileprivate init(_ moment: MotionMoment) {
        self.moment = moment
        state = signposter.beginAnimationInterval(moment.name)
    }

    func end() {
        if let state { signposter.endInterval(moment.name, state) }
        state = nil
    }

    deinit { end() }
}

enum MotionSignposts {
    /// Starts the moment's interval: it ends with `end()`, or when the interval is let go.
    static func interval(_ moment: MotionMoment) -> MotionInterval {
        MotionInterval(moment)
    }
}
