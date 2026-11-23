import AtelierCore
import Foundation
import SwiftUI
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

@Suite("Widget taps: where each one leads in the app")
struct WidgetTapsTests {
    static let now = WidgetPartsTests.now
    static var sample: WidgetSnapshot { WidgetFixtures.sample(at: now) }

    @Test("the Sessions widget's + and New ask which project, as the app's own + does")
    func sessionsNewAsksForTheProject() {
        #expect(AtelierLink.parse(sessionsNewSessionLink(Self.sample))
            == .new(computer: WidgetFixtures.computerID, project: "", kind: .claude, account: nil))
        // With no project listed yet, the same: the app's sheet says what it can.
        var empty = Self.sample
        empty.projects = []
        #expect(AtelierLink.parse(sessionsNewSessionLink(empty))
            == .new(computer: WidgetFixtures.computerID, project: "", kind: .claude, account: nil))
    }

    @Test("a Claude usage widget opens the app's usage, not the waiting list")
    func usageOpensTheUsage() {
        #expect(AtelierLink.parse(usageLink(Self.sample)) == .usage(computer: WidgetFixtures.computerID))
    }

    @Test("usage colors follow the app's: the brand below 80%, amber from 80%, rose from 95%")
    func usageTones() {
        func tone(_ pct: Double) -> Color? {
            UsageWindow(label: "5h", window: Account.Window(pct: pct, resetsAt: 0), date: Self.now).tone
        }
        #expect(tone(34) == nil)
        #expect(tone(80) == Aurora.waiting)
        #expect(tone(94) == Aurora.waiting)
        #expect(tone(95) == Aurora.error)
        #expect(tone(100) == Aurora.error)
        #expect(UsageWindow(label: "7d", window: nil, date: Self.now).tone == nil)
    }
}
