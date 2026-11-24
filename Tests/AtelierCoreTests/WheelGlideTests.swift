import Foundation
import Testing
@testable import AtelierCore

@Suite("Scrolling a program that tracks the mouse: finger travel as wheel notches, and the glide after a flick")
struct WheelGlideTests {
    @Test("One notch per whole line of travel; the rest of a line waits for the next move")
    func wholeLines() {
        var lines = WheelLines()
        #expect(lines.take(40, lineHeight: 16) == 2)
        #expect(lines.take(10, lineHeight: 16) == 1)
        #expect(lines.take(5, lineHeight: 16) == 0)
        #expect(lines.take(-20, lineHeight: 16) == -1)
    }

    @Test("Turning back drops what was left over in the other direction")
    func directionChange() {
        var lines = WheelLines()
        #expect(lines.take(10, lineHeight: 16) == 0)
        #expect(lines.take(-10, lineHeight: 16) == 0)
        #expect(lines.take(-6, lineHeight: 16) == -1)
    }

    @Test("A reset forgets the rest of a line; a line height of zero gives nothing")
    func resetAndZeroHeight() {
        var lines = WheelLines()
        #expect(lines.take(12, lineHeight: 16) == 0)
        lines.reset()
        #expect(lines.take(12, lineHeight: 16) == 0)
        #expect(lines.take(100, lineHeight: 0) == 0)
    }

    @Test("A glide travels as far as a list does after the same flick, slowing all the way")
    func glideDistance() {
        // UIScrollView's normal deceleration keeps 0.998 of the speed each millisecond: a flick at 1000 pt/s
        // glides 1000 / 1000 / -ln(0.998) ≈ 499.5 pt.
        let glide = Glide(velocity: 1000)
        #expect(abs(glide.distance - 499.5) < 0.5)
        #expect(glide.travel(at: 0) == 0)
        let steps = stride(from: 0.0, through: 3, by: 1.0 / 60).map { glide.travel(at: $0) }
        let moves = zip(steps.dropFirst(), steps).map { $0 - $1 }
        #expect(moves.allSatisfy { $0 >= 0 })
        #expect(zip(moves.dropFirst(), moves).allSatisfy { $0 <= $1 })
        #expect(abs(glide.travel(at: 60) - glide.distance) < 0.001)
    }

    @Test("A glide ends once less than the rest is left to travel; upward and downward glides mirror")
    func glideEnd() {
        let glide = Glide(velocity: -2000)
        #expect(glide.distance < 0)
        let end = glide.duration(rest: 8)
        #expect(end > 0)
        #expect(abs(abs(glide.distance - glide.travel(at: end)) - 8) < 0.01)
        #expect(abs(Glide(velocity: 2000).distance + glide.distance) < 0.001)
        #expect(Glide(velocity: 0).duration(rest: 8) == 0)
        #expect(Glide(velocity: 5).duration(rest: 8) == 0)
    }
}
