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
    @Test func platesLeafFrontFirstAndOpenTopTargetFirst() {
        #expect((0..<3).map(LaunchTimeline.leafDelay(order:)) == [0, 70, 140])
        #expect((0..<3).map(LaunchTimeline.openDelay(plate:)) == [0, 40, 80])
        #expect(LaunchTimeline.opening == 560)
    }
    @Test func eachPlatesPaintTurnsIntoItsSurfaceByTheTimeItLands() {
        #expect(LaunchTimeline.paintAt == 120 && LaunchTimeline.paint == 360)
        for plate in 0..<3 {
            #expect(LaunchTimeline.paintDelay(plate: plate) == 120 + 40 * plate)
            #expect(LaunchTimeline.paintDelay(plate: plate) + LaunchTimeline.paint
                    == LaunchTimeline.openDelay(plate: plate) + LaunchTimeline.open)
        }
    }
    @Test func theLambdaFadesEarlyInTheOpening() {
        #expect(LaunchTimeline.lambdaFade == 160 && LaunchTimeline.lambdaFade < LaunchTimeline.paintAt + LaunchTimeline.paint)
    }
    @Test func thePartsRiseWithinHalfASecond() { #expect(LaunchTimeline.rising == 486) }
    @Test func theLayoutWaitIsAFewFramesAtMost() { #expect(LaunchTimeline.layoutWait == 60) }
    @Test func quickLaunchLastsAboutASecondAndAHalf() {
        #expect(LaunchTimeline.end(readyAt: 0) == 1646)
        #expect(LaunchTimeline.end(readyAt: 0) == LaunchTimeline.markDone + LaunchTimeline.opening + LaunchTimeline.rising)
    }
    @Test func fadedLaunchEndsWithItsFade() { #expect(LaunchTimeline.end(readyAt: nil) == 3240) }
}
