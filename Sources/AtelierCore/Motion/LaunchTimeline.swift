import Foundation

/// The launch animation's timings, in milliseconds from its start.
public enum LaunchTimeline {
    public static let leaf = 480
    public static let leafStagger = 70
    public static let drawStart = 240
    public static let draw = 360
    /// When the mark is complete.
    public static let markDone = 600
    public static let open = 480
    public static let openStagger = 40
    public static let fade = 240
    /// The longest the launch waits for the Mac before it fades out.
    public static let cap = 3000
    public static let riseAt = 60
    public static let riseStep = 18
    public static let rise = 300
    public static let riseLastStep = 7

    public enum Exit: Equatable {
        case open(at: Int)
        case fade(at: Int)
    }

    /// How the launch ends: it opens once the mark is done and the Mac has answered, or fades at the cap.
    public static func exit(readyAt: Int?) -> Exit {
        guard let readyAt, readyAt <= cap else { return .fade(at: cap) }
        return .open(at: max(readyAt, markDone))
    }

    /// Delay of the nth row's rise; rows past the last step rise together.
    public static func riseDelay(step: Int) -> Int {
        riseAt + min(max(step, 0), riseLastStep) * riseStep
    }

    /// When the whole launch is over.
    public static func end(readyAt: Int?) -> Int {
        switch exit(readyAt: readyAt) {
        case .open(let at): at + open + 2 * openStagger + riseAt + riseLastStep * riseStep + rise
        case .fade(let at): at + fade
        }
    }
}
