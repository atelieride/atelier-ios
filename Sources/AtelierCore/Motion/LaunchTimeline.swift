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
    /// A plate's paint turns into its surface's fill from this long after the plate leaves, for `paint`: done as
    /// it lands.
    public static let paintAt = 120
    public static let paint = 360
    /// The Λ's fade as the plates open onto a list.
    public static let lambdaFade = 160
    /// The longest the plates wait, once the screen is ready, for it to lay out what they land on (a list lays out
    /// its rows a frame after its state arrives); they go as soon as it has.
    public static let layoutWait = 60

    /// The plates leaf out front first: the delay of the nth to go.
    public static func leafDelay(order: Int) -> Int { order * leafStagger }

    /// The plates open back plate (top target) first.
    public static func openDelay(plate: Int) -> Int { plate * openStagger }

    public static func paintDelay(plate: Int) -> Int { openDelay(plate: plate) + paintAt }

    /// From the plates leaving the mark to the last one landing.
    public static var opening: Int { openDelay(plate: 2) + open }

    /// From the landing to the last part in place.
    public static var rising: Int { riseDelay(step: riseLastStep) + rise }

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
        case .open(let at): at + opening + rising
        case .fade(let at): at + fade
        }
    }
}
