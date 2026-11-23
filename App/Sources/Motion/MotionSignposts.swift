import os

/// The moments that get an animation interval in Instruments' "Animation" track.
enum MotionMoment: String {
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

enum MotionSignposts {
    private static let signposter = OSSignposter(subsystem: "dev.useatelier.ios", category: "motion")

    /// Starts the moment's interval; pass the result to `end`.
    static func interval(_ moment: MotionMoment) -> OSSignpostIntervalState {
        signposter.beginAnimationInterval(moment.name)
    }

    static func end(_ state: OSSignpostIntervalState, _ moment: MotionMoment) {
        signposter.endInterval(moment.name, state)
    }
}
