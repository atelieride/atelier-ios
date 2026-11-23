import Foundation
import Testing
@testable import Atelier

@Suite("Widget parts: the short times widgets show")
struct WidgetPartsTests {
    static let now = Date(timeIntervalSince1970: 1_763_900_000)

    /// Milliseconds `seconds` before `now`.
    static func ago(_ seconds: Double) -> Double { (now.timeIntervalSince1970 - seconds) * 1000 }

    @Test func shortTimes() {
        #expect(WidgetTime.short(Self.ago(0), at: Self.now) == "now")
        #expect(WidgetTime.short(Self.ago(59), at: Self.now) == "now")
        #expect(WidgetTime.short(Self.ago(60), at: Self.now) == "1m")
        #expect(WidgetTime.short(Self.ago(2 * 60 + 30), at: Self.now) == "2m")
        #expect(WidgetTime.short(Self.ago(59 * 60 + 59), at: Self.now) == "59m")
        #expect(WidgetTime.short(Self.ago(3600), at: Self.now) == "1h")
        #expect(WidgetTime.short(Self.ago(23 * 3600 + 59 * 60), at: Self.now) == "23h")
        #expect(WidgetTime.short(Self.ago(3 * 86_400), at: Self.now) == "3d")
        // A clock a little ahead of the phone's: still "now", never a negative time.
        #expect(WidgetTime.short(Self.ago(-90), at: Self.now) == "now")
    }

    @Test func updatedLine() {
        #expect(WidgetTime.updated(Self.now.addingTimeInterval(-25 * 60), at: Self.now) == "Updated 25m ago")
        #expect(WidgetTime.updated(Self.now.addingTimeInterval(-2 * 3600), at: Self.now) == "Updated 2h ago")
    }
}
