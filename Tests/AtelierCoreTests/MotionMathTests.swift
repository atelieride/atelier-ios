import Foundation
import Testing
@testable import AtelierCore

@Suite("Motion math")
struct MotionMathTests {
    @Test func platesFollowTheMark() {
        let p = MarkGeometry.plates(in: CGRect(x: 0, y: 0, width: 72, height: 72))
        #expect(p == [CGRect(x: 4, y: 22, width: 40, height: 40), CGRect(x: 16, y: 16, width: 40, height: 40),
                      CGRect(x: 28, y: 10, width: 40, height: 40)])
        #expect(MarkGeometry.plates(in: CGRect(x: 10, y: 0, width: 144, height: 144))[0] == CGRect(x: 18, y: 44, width: 80, height: 80))
    }
    @Test func lambdaIsTheMarksStroke() {
        #expect(MarkGeometry.lambda(in: CGRect(x: 0, y: 0, width: 72, height: 72)) == [CGPoint(x: 40, y: 40), CGPoint(x: 48, y: 20), CGPoint(x: 56, y: 40)])
    }
    @Test func platesLandTopToBottomBackPlatesShareTheFirst() {
        let plates = MarkGeometry.plates(in: CGRect(x: 0, y: 0, width: 72, height: 72))
        let a = CGRect(x: 0, y: 300, width: 10, height: 10), b = CGRect(x: 0, y: 100, width: 10, height: 10)
        #expect(MarkGeometry.targets(surfaces: [a, b], plates: plates) == [b, b, a])
        #expect(MarkGeometry.targets(surfaces: [], plates: plates).isEmpty)
    }
    @Test func arcStartsAndEndsOnItsPointsAndBowsBelow() {
        let pts = SparkArc.points(from: CGPoint(x: 350, y: 80), to: CGPoint(x: 60, y: 520))
        #expect(pts.count == 13 && pts.first == CGPoint(x: 350, y: 80) && pts.last == CGPoint(x: 60, y: 520))
        #expect(pts[6].x > 200 && pts[6].y > 300)  // control point (338, 546)
    }
    @Test("an arc asked for no steps still runs from its start to its end, with no point lost to a division by 0")
    func arcWithNoSteps() {
        let from = CGPoint(x: 350, y: 80), to = CGPoint(x: 60, y: 520)
        #expect(SparkArc.points(from: from, to: to, steps: 0) == [from, to])
    }
    @Test func stretchCoversBothThenLands() {
        #expect(SelectorStretch.spans(from: Span(x: 4, width: 173), to: Span(x: 181, width: 173))
                == [Span(x: 4, width: 173), Span(x: 4, width: 350), Span(x: 181, width: 173)])
        #expect(SelectorStretch.spans(from: Span(x: 181, width: 173), to: Span(x: 4, width: 173))[1] == Span(x: 4, width: 350))
    }
}
