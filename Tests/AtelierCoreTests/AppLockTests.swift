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
}
