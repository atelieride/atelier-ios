import Foundation
import Testing
@testable import Atelier

@MainActor
@Suite("The app lock: only once a computer is paired, at launch and after time in the background")
struct AppLockTests {
    /// A device with a passcode whose prompt answers `answer`.
    static func lock(paired: Bool, relockAfter: TimeInterval = 0, available: Bool = true,
                     answer: AppLock.Outcome = .success, suppressed: Bool = false,
                     defaults: UserDefaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!) -> AppLock {
        AppLock(defaults: defaults, suppressed: suppressed, paired: paired,
                authenticator: AppLock.Authenticator(isAvailable: { available }, authenticate: { _, _ in answer }),
                relockAfter: relockAfter)
    }

    /// Out to the background and back.
    static func leaveAndComeBack(_ lock: AppLock) {
        lock.didEnterBackground()
        lock.willEnterForeground()
    }

    @Test("before any pairing: no lock at launch, none on coming back, no privacy cover")
    func nothingToProtect() {
        let lock = Self.lock(paired: false)
        #expect(!lock.isLocked)
        #expect(!lock.coversWhenInactive)
        Self.leaveAndComeBack(lock)
        #expect(!lock.isLocked)
    }

    @Test("paired: locked at launch, covered in the app switcher")
    func lockedAtLaunch() {
        let lock = Self.lock(paired: true)
        #expect(lock.isLocked)
        #expect(lock.coversWhenInactive)
    }

    @Test("the first pairing doesn't lock at once; the next return from the background does")
    func firstPairing() {
        let lock = Self.lock(paired: false)
        lock.hasPairedComputer = true
        #expect(!lock.isLocked, "the person just paired: no prompt now")
        #expect(lock.coversWhenInactive)
        Self.leaveAndComeBack(lock)
        #expect(lock.isLocked)
    }

    @Test("a short trip to the background doesn't lock")
    func shortBackground() async {
        let lock = Self.lock(paired: true, relockAfter: 60)
        await lock.unlock()
        #expect(!lock.isLocked)
        Self.leaveAndComeBack(lock)
        #expect(!lock.isLocked)
    }

    @Test("unpairing the last computer lifts the lock and the cover, and nothing locks afterwards")
    func lastComputerUnpaired() {
        let lock = Self.lock(paired: true)
        #expect(lock.isLocked)
        lock.hasPairedComputer = false
        #expect(!lock.isLocked)
        #expect(!lock.coversWhenInactive)
        Self.leaveAndComeBack(lock)
        #expect(!lock.isLocked)
    }

    @Test("the Settings toggle: off unlocks and keeps it unlocked, on locks again on the next return")
    func toggle() async {
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let lock = Self.lock(paired: true, defaults: defaults)
        #expect(lock.canAuthenticate)
        await lock.unlock()
        lock.isEnabled = false
        Self.leaveAndComeBack(lock)
        #expect(!lock.isLocked)
        #expect(lock.coversWhenInactive, "the app switcher still never shows the sessions")
        // Remembered for the next launch.
        #expect(!Self.lock(paired: true, defaults: defaults).isLocked)
        lock.isEnabled = true
        Self.leaveAndComeBack(lock)
        #expect(lock.isLocked)
    }

    @Test("without a device passcode, or with the lock suppressed, nothing locks even when paired")
    func unavailable() {
        let noPasscode = Self.lock(paired: true, available: false)
        #expect(!noPasscode.isLocked)
        #expect(!noPasscode.canAuthenticate)
        Self.leaveAndComeBack(noPasscode)
        #expect(!noPasscode.isLocked)
        let suppressed = Self.lock(paired: true, suppressed: true)
        #expect(!suppressed.isLocked)
        Self.leaveAndComeBack(suppressed)
        #expect(!suppressed.isLocked)
    }

    @Test("a cancelled prompt keeps the lock without an error; a failed one says so")
    func unlockOutcomes() async {
        let cancelled = Self.lock(paired: true, answer: .failure(nil))
        await cancelled.unlock()
        #expect(cancelled.isLocked)
        #expect(cancelled.lastError == nil)
        let failed = Self.lock(paired: true, answer: .failure("Couldn't unlock. Try again."))
        await failed.unlock()
        #expect(failed.isLocked)
        #expect(failed.lastError == "Couldn't unlock. Try again.")
    }

    @Test("the stand-in for UI tests cancels the lock screen's own ask and approves a tap on Unlock")
    func standIn() async {
        let lock = AppLock(defaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!, suppressed: false,
                           paired: true, authenticator: .standIn, relockAfter: 0)
        #expect(lock.canAuthenticate)
        await lock.unlock(automatic: true)
        #expect(lock.isLocked)
        await lock.unlock()
        #expect(!lock.isLocked)
    }

    // MARK: Confirming an answer given from outside the app

    /// How many times the prompt came up.
    actor Asks {
        private(set) var count = 0
        func add() { count += 1 }
    }

    /// A device with a passcode whose prompt answers `answer`, counted in `asks`.
    static func counting(_ asks: Asks, paired: Bool = true, available: Bool = true,
                         answer: AppLock.Outcome = .success,
                         confirmGrace: Duration = AppLock.confirmGrace) -> AppLock {
        AppLock(defaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!, suppressed: false, paired: paired,
                authenticator: AppLock.Authenticator(isAvailable: { available }, authenticate: { _, _ in
                    await asks.add()
                    return answer
                }),
                relockAfter: 0, confirmGrace: confirmGrace)
    }

    static let reason = "Allow Bash npm test for Refactor the sidebar?"

    @Test("an answer from outside the app asks even while unlocked, and the prompt decides")
    func confirmAsksWhileUnlocked() async {
        let asks = Asks()
        let approving = Self.counting(asks, paired: false)
        #expect(!approving.isLocked)
        #expect(await approving.confirm(Self.reason, automatic: false) == .success)
        #expect(await asks.count == 1)
        let cancelling = Self.counting(asks, paired: false, answer: .failure(nil))
        #expect(await cancelling.confirm(Self.reason, automatic: false) == .failure(nil))
        #expect(await asks.count == 2)
    }

    @Test("a prompt that fails (not a cancel) says the sheet couldn't confirm it's you, not that it couldn't unlock")
    func confirmFailureSaysWhy() async {
        let asks = Asks()
        let lock = Self.counting(asks, paired: false, answer: .failure("Couldn't unlock. Try again."))
        #expect(await lock.confirm(Self.reason, automatic: false) == .failure("Couldn't confirm it's you. Try again."))
    }

    @Test("with the lock turned off in Settings it still asks")
    func confirmAsksWithTheLockOff() async {
        let asks = Asks()
        let lock = Self.counting(asks, answer: .failure(nil))
        lock.isEnabled = false
        #expect(await lock.confirm(Self.reason, automatic: false) == .failure(nil))
        #expect(await asks.count == 1)
    }

    @Test("a bare unlock confirms nothing: no link claimed it, so the answer asks its own Face ID")
    func bareUnlockConfirmsNothing() async {
        let asks = Asks()
        let lock = Self.counting(asks)
        await lock.unlock()
        #expect(await asks.count == 1)
        #expect(await lock.confirm(Self.reason, automatic: true) == .success)
        #expect(await asks.count == 2, "an unlock nobody claimed confirmed an answer")
    }

    @Test("an unlock made before the link arrived doesn't count for it")
    func unlockBeforeTheLinkDoesntCount() async {
        let asks = Asks()
        let lock = Self.counting(asks)
        await lock.unlock()
        // The link arrives after the unlock: the app was already open.
        lock.claimUnlockCredit(forLinkArrivedAt: ContinuousClock.now)
        #expect(await lock.confirm(Self.reason, automatic: true) == .success)
        #expect(await asks.count == 2, "an earlier unlock confirmed this link's answer")
    }

    @Test("the unlock made after the link arrived counts for that answer once, automatic or tapped, for a while only")
    func unlockAfterTheLinkCountsOnce() async {
        let asks = Asks()
        let lock = Self.counting(asks)
        let arrived = ContinuousClock.now
        await lock.unlock()
        lock.claimUnlockCredit(forLinkArrivedAt: arrived)
        #expect(await lock.confirm(Self.reason, automatic: true) == .success)
        #expect(await asks.count == 1, "asked again right after the unlock")
        // One Face ID per answer: the next one asks, automatic or tapped.
        #expect(await lock.confirm(Self.reason, automatic: true) == .success)
        #expect(await asks.count == 2, "the unlock counted twice")
        #expect(await lock.confirm(Self.reason, automatic: false) == .success)
        #expect(await asks.count == 3)
        // A tap right after the unlock uses it up as well.
        let tapped = Self.counting(asks)
        let tappedArrived = ContinuousClock.now
        await tapped.unlock()
        tapped.claimUnlockCredit(forLinkArrivedAt: tappedArrived)
        #expect(await tapped.confirm(Self.reason, automatic: false) == .success)
        #expect(await asks.count == 4)
        #expect(await tapped.confirm(Self.reason, automatic: false) == .success)
        #expect(await asks.count == 5)
        // Past the grace: asked again.
        let later = Self.counting(asks, confirmGrace: .zero)
        let laterArrived = ContinuousClock.now
        await later.unlock()
        later.claimUnlockCredit(forLinkArrivedAt: laterArrived)
        #expect(await later.confirm(Self.reason, automatic: false) == .success)
        #expect(await asks.count == 7)
        // A failed unlock counts for nothing.
        let failed = Self.counting(asks, answer: .failure(nil))
        let failedArrived = ContinuousClock.now
        await failed.unlock()
        failed.claimUnlockCredit(forLinkArrivedAt: failedArrived)
        #expect(await failed.confirm(Self.reason, automatic: false) == .failure(nil))
        #expect(await asks.count == 9)
    }

    @Test("the credit counts from the claim, only for an unlock made since the link arrived, and only while unused")
    func claimingTheCredit() async throws {
        let asks = Asks()
        let lock = Self.counting(asks, confirmGrace: .milliseconds(200))
        let before = ContinuousClock.now
        await lock.unlock()
        try await Task.sleep(for: .milliseconds(300))
        // A link that arrived after this unlock gets no credit, and the old unlock is dropped.
        lock.claimUnlockCredit(forLinkArrivedAt: ContinuousClock.now)
        lock.claimUnlockCredit(forLinkArrivedAt: before)
        #expect(await lock.confirm(Self.reason, automatic: true) == .success)
        #expect(await asks.count == 2, "a dropped unlock was claimed later")
        // One that arrived before it gets it, once, however long ago the unlock was.
        Self.leaveAndComeBack(lock)
        #expect(lock.isLocked)
        await lock.unlock()
        try await Task.sleep(for: .milliseconds(300))
        lock.claimUnlockCredit(forLinkArrivedAt: before)
        #expect(await lock.confirm(Self.reason, automatic: true) == .success)
        #expect(await asks.count == 3)
        lock.claimUnlockCredit(forLinkArrivedAt: before)
        #expect(await lock.confirm(Self.reason, automatic: true) == .success)
        #expect(await asks.count == 4, "a used credit was claimed again")
    }

    @Test("without a device passcode iOS can't ask: a tap on the sheet confirms, its own ask on appearing doesn't")
    func confirmWithoutAPasscode() async {
        let asks = Asks()
        let lock = Self.counting(asks, available: false, answer: .failure(nil))
        #expect(await lock.confirm(Self.reason, automatic: true) == .failure(nil))
        #expect(await lock.confirm(Self.reason, automatic: false) == .success)
        #expect(await asks.count == 0)
    }

    @Test("the stand-in cancels the answer sheet's own ask and approves a tap, as for the lock")
    func standInConfirms() async {
        let lock = AppLock(defaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!, suppressed: true,
                           paired: true, authenticator: .standIn, relockAfter: 0)
        #expect(await lock.confirm(Self.reason, automatic: true) == .failure(nil))
        #expect(await lock.confirm(Self.reason, automatic: false) == .success)
    }

    @Test("the failing stand-in cancels the sheet's own ask and fails a tap as the system's prompt does")
    func failingStandInConfirms() async {
        let lock = AppLock(defaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!, suppressed: true,
                           paired: true, authenticator: .failingStandIn, relockAfter: 0)
        #expect(await lock.confirm(Self.reason, automatic: true) == .failure(nil))
        #expect(await lock.confirm(Self.reason, automatic: false) == .failure("Couldn't confirm it's you. Try again."))
    }
}
