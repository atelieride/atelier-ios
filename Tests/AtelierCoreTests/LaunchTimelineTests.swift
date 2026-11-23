import Foundation
import Testing
@testable import AtelierCore

@Suite("Launch timeline")
struct LaunchTimelineTests {
    @Test func opensAfterTheMarkWhenTheMacIsQuick() { #expect(LaunchTimeline.exit(readyAt: 250) == .open(at: 600)) }
    @Test func holdsUntilTheMacAnswers() { #expect(LaunchTimeline.exit(readyAt: 2100) == .open(at: 2100)) }
    @Test func fadesAtTheCap() {
        #expect(LaunchTimeline.exit(readyAt: nil) == .fade(at: 3000))
        #expect(LaunchTimeline.exit(readyAt: 3001) == .fade(at: 3000))
    }
    @Test func riseStepsStopAtTheEighth() {
        #expect(LaunchTimeline.riseDelay(step: 0) == 60 && LaunchTimeline.riseDelay(step: 3) == 114)
        #expect(LaunchTimeline.riseDelay(step: 12) == LaunchTimeline.riseDelay(step: 7))
    }
    @Test func quickLaunchLastsAboutASecondAndAHalf() { #expect(LaunchTimeline.end(readyAt: 0) == 1646) }
    @Test func fadedLaunchEndsWithItsFade() { #expect(LaunchTimeline.end(readyAt: nil) == 3240) }
}
