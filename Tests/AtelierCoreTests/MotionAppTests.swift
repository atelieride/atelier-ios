import Foundation
import SwiftUI
import Testing
@testable import Atelier
@testable import AtelierCore

/// The motion's decisions that live in the app: when a lit row lets go, what a new session's arrival signs, which
/// sheets recede the app, and where the launch reads its setting.
@MainActor
@Suite("The motion's decisions in the app")
struct MotionAppTests {
    /// A flag a closure can raise.
    final class Flag {
        var raised = false
    }

    /// Waits up to `timeout` for `condition`, checking every 20 ms.
    private func waitUntil(timeout: Duration = .seconds(3), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    // MARK: The row you came from

    @Test("back on the list, a lit row that isn't on screen to let go is let go once its hold and fade are over")
    func lingeringRowOffScreenIsLetGo() async throws {
        let router = Router()
        router.lingering = "s-polish"
        router.listCameBack(after: .milliseconds(50))
        try await Task.sleep(for: .milliseconds(300))
        #expect(router.lingering == nil, "the row stays lit, to light up whenever it comes back")
    }

    @Test("a lit row on screen lets go by itself: the router leaves it be")
    func lingeringRowOnScreenLetsGoItself() async throws {
        let router = Router()
        router.lingering = "s-polish"
        router.lettingGo = "s-polish"
        router.listCameBack(after: .milliseconds(50))
        try await Task.sleep(for: .milliseconds(300))
        #expect(router.lingering == "s-polish")
    }

    @Test("the row entered again before its time is up stays lit through the push")
    func lingeringRowEnteredAgainStaysLit() async throws {
        let router = Router()
        router.lingering = "s-polish"
        router.listCameBack(after: .milliseconds(50))
        router.openTerminal("s-polish")
        try await Task.sleep(for: .milliseconds(300))
        #expect(router.lingering == "s-polish")
    }

    // MARK: A new session's arrival

    @Test("on a phone, a new session that opens with no dot signs nothing: nothing of the app's own moves")
    func noSparkOnAPhoneIsNotSigned() async throws {
        let spark = SparkCoordinator()
        let opened = Flag()
        spark.arrive("s-new", from: nil, reduced: false, inSight: { false }) { _ in opened.raised = true }
        // The sheet's dismissal (350 ms), then the terminal opens.
        try await waitUntil { opened.raised }
        #expect(opened.raised, "the terminal never opened")
        #expect(!spark.signing, "signed while nothing of the app's moved")
        spark.cancel()
    }

    @Test("beside the list, the circle opening onto a new session's terminal with no dot is signed")
    func noSparkCircleIsSigned() async throws {
        let spark = SparkCoordinator()
        let opened = Flag()
        spark.arrive("s-new", from: nil, reduced: false, inSight: { true }) { _ in opened.raised = true }
        try await waitUntil { opened.raised }
        spark.circleOpens()
        #expect(spark.signing, "the circle opening isn't signed")
        spark.cancel()
        #expect(!spark.signing, "the interval outlived the moment")
    }

    // MARK: Sheets in depth

    @Test("a sheet below full height recedes the app only as a bottom sheet over a narrow screen")
    func sheetsRecedeOnlyAsBottomSheets() {
        #expect(SheetTiming.recedes(detent: .medium, presenter: .compact, sheetWidth: .compact, vertical: .regular))
        #expect(!SheetTiming.recedes(detent: .large, presenter: .compact, sheetWidth: .compact, vertical: .regular))
        // A phone on its side: the sheet covers the screen.
        #expect(!SheetTiming.recedes(detent: .medium, presenter: .compact, sheetWidth: .compact, vertical: .compact))
        // A wide screen (an iPad, an unfolded Duo) presents a form sheet: compact inside, floating over the app.
        #expect(!SheetTiming.recedes(detent: .medium, presenter: .regular, sheetWidth: .compact, vertical: .regular),
                "a form sheet receded the app")
    }

    // MARK: The launch's setting

    @Test("the launch reads its setting where Settings writes it: with the fake host, the host's own defaults")
    func launchSettingIsReadWhereItIsWritten() {
        var options = LaunchOptions()
        options.useFakeHost = true
        let model = AppServices.makeModel(options)
        let defaults = model.environment.defaults
        defer { defaults.removeObject(forKey: LaunchAnimationSetting.key) }
        LaunchAnimationSetting.set(false, in: defaults)
        #expect(!AppServices.playsLaunch(options), "the launch read its setting elsewhere than the toggle wrote it")
    }
}
