import LocalAuthentication
import Observation
import SwiftUI

/// Face ID / passcode in front of the app once a computer is paired: at launch, and when it comes back after a minute
/// or more in the background. Before the first pairing (and after the last computer is unpaired) there is nothing to
/// protect, so nothing locks and the app switcher isn't covered. Without a device passcode iOS can't authenticate, so
/// the lock stays off (Settings says why). It also confirms each Allow or Deny given from outside the app (`confirm`).
@MainActor
@Observable
final class AppLock {
    static let enabledKey = "appLockEnabled"
    nonisolated static let relockAfter: TimeInterval = 60
    /// How long the Face ID that unlocked the app for an answer's link also confirms that answer.
    nonisolated static let confirmGrace: Duration = .seconds(10)
    /// What a prompt that failed (not a cancel) says on the lock screen.
    nonisolated static let failureMessage = "Couldn't unlock. Try again."
    /// What it says in the answer sheet, where nothing is being unlocked.
    nonisolated static let confirmFailureMessage = "Couldn't confirm it's you. Try again."

    /// Who answers the lock: the system's prompt, or a stand-in for UI tests.
    struct Authenticator: Sendable {
        /// Whether asking is possible at all (a device passcode is set).
        var isAvailable: @Sendable () -> Bool
        /// Asks; `automatic` when the lock screen asks by itself rather than on a tap of Unlock.
        var authenticate: @Sendable (_ reason: String, _ automatic: Bool) async -> Outcome

        static let system = Authenticator(isAvailable: { AppLock.systemCanAuthenticate },
                                          authenticate: { reason, _ in await AppLock.authenticate(reason: reason) })

        #if DEBUG
        /// UI tests: always available; cancels the lock screen's and the answer sheet's own asks (so they stay to be
        /// seen) and approves a tap on Unlock, Allow or Deny.
        static let standIn = Authenticator(isAvailable: { true },
                                           authenticate: { _, automatic in automatic ? .failure(nil) : .success })
        /// UI tests: as `standIn`, but a tap fails as a face that isn't recognised does.
        static let failingStandIn = Authenticator(isAvailable: { true }, authenticate: { _, automatic in
            .failure(automatic ? nil : AppLock.failureMessage)
        })
        #endif
    }

    private(set) var isLocked: Bool
    private(set) var isAuthenticating = false
    private(set) var lastError: String?
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { isLocked = false }
        }
    }
    /// Whether any computer is paired. Pairing the first one doesn't lock at once (the person is right there); the
    /// next launch or return from the background does. Unpairing the last one lifts the lock.
    var hasPairedComputer: Bool {
        didSet { if !hasPairedComputer { isLocked = false } }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let suppressed: Bool
    @ObservationIgnored private let authenticator: Authenticator
    @ObservationIgnored private let relockDelay: TimeInterval
    @ObservationIgnored private let confirmGrace: Duration
    @ObservationIgnored private var backgroundedAt: Date?
    /// When `unlock()` last succeeded, until a link claims it or a later unlock replaces it: a monotonic clock, so
    /// setting the time back doesn't stretch the grace.
    @ObservationIgnored private var unlockedAt: ContinuousClock.Instant?
    /// When an answer link claimed an unlock's Face ID, until the first confirmation uses it.
    @ObservationIgnored private var creditedAt: ContinuousClock.Instant?

    init(defaults: UserDefaults = .standard, suppressed: Bool, paired: Bool, authenticator: Authenticator = .system,
         relockAfter: TimeInterval = AppLock.relockAfter, confirmGrace: Duration = AppLock.confirmGrace) {
        self.defaults = defaults
        self.suppressed = suppressed
        self.authenticator = authenticator
        relockDelay = relockAfter
        self.confirmGrace = confirmGrace
        hasPairedComputer = paired
        let enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        isEnabled = enabled
        isLocked = enabled && !suppressed && paired && authenticator.isAvailable()
    }

    /// Whether the lock can ask on this device (Settings greys its toggle out otherwise).
    var canAuthenticate: Bool { authenticator.isAvailable() }

    /// Whether the privacy cover hides the app while it isn't active (the app switcher): only once there are
    /// sessions to hide, whether or not the lock is on.
    var coversWhenInactive: Bool { hasPairedComputer }

    /// Whether a link from outside the app may act now: the lock is open, and the app isn't on its way back from the
    /// background with the relock still undecided. A widget's tap reaches the app while it is still inactive, before
    /// `willEnterForeground` decides whether the lock comes back: until then the app counts as locked.
    var letsLinksAct: Bool { !isLocked && backgroundedAt == nil }

    /// Whether this device has a passcode (and so Face ID / Touch ID / passcode can be asked).
    nonisolated static var systemCanAuthenticate: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    static var methodName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return switch context.biometryType {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        default: "Passcode"
        }
    }

    /// The SF Symbol of the method `methodName` names.
    static var methodSymbol: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return switch context.biometryType {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "lock.fill"
        }
    }

    func didEnterBackground() {
        backgroundedAt = Date()
    }

    func willEnterForeground() {
        defer { backgroundedAt = nil }
        guard isEnabled, !suppressed, hasPairedComputer, authenticator.isAvailable(), let since = backgroundedAt,
              Date().timeIntervalSince(since) >= relockDelay else { return }
        isLocked = true
    }

    /// `automatic`: the lock screen asking by itself as it appears, not a tap on Unlock.
    func unlock(automatic: Bool = false) async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        lastError = nil
        let result = await authenticator.authenticate("Unlock Atelier to see your sessions.", automatic)
        isAuthenticating = false
        switch result {
        case .success:
            unlockedAt = .now
            creditedAt = nil
            withAnimation(Aurora.slow) { isLocked = false }
        case .failure(let message):
            lastError = message
        }
    }

    /// An answer link claims the Face ID of the unlock made for it. If the last unlock happened at or after `instant`
    /// (when the link arrived) and nothing used it yet, that Face ID confirms the link's answer, counted from now so
    /// a slow computer doesn't eat the grace. Any other unlock was given for something else (opening the app): it is
    /// dropped, and the answer asks its own Face ID.
    func claimUnlockCredit(forLinkArrivedAt instant: ContinuousClock.Instant) {
        defer { self.unlockedAt = nil }
        guard let unlockedAt, unlockedAt >= instant else {
            creditedAt = nil
            return
        }
        creditedAt = .now
    }

    /// Confirms an Allow or Deny given from outside the app (a widget's): one Face ID per answer, so this asks even
    /// while unlocked and with the lock turned off. Only the Face ID of an unlock that an answer link claimed
    /// (`claimUnlockCredit`: the unlock came after the link) counts, for the first confirmation after it and within
    /// 10 s; a bare `unlock()` confirms nothing. Without a device passcode iOS can't ask: a tap on the sheet is the
    /// confirmation, so the sheet's own ask as it appears confirms nothing. `automatic`: that ask, not a tap; no
    /// default, since a tap confirms by itself without a passcode. A failure carries what to say; a cancel (nil)
    /// says nothing.
    func confirm(_ reason: String, automatic: Bool) async -> Outcome {
        if let creditedAt {
            self.creditedAt = nil
            if ContinuousClock.now - creditedAt < confirmGrace { return .success }
        }
        guard authenticator.isAvailable() else { return automatic ? .failure(nil) : .success }
        switch await authenticator.authenticate(reason, automatic) {
        case .success: return .success
        case .failure(nil): return .failure(nil)
        // The prompt's own words are about unlocking.
        case .failure: return .failure(Self.confirmFailureMessage)
        }
    }

    /// `failure(nil)`: cancelled, nothing to say.
    enum Outcome: Sendable, Equatable {
        case success
        case failure(String?)
    }

    /// The system prompt. The context lives and dies here, off the main actor's state.
    private nonisolated static func authenticate(reason: String) async -> Outcome {
        await withCheckedContinuation { continuation in
            // Kept alive by the reply block until the prompt ends; only that block touches it afterwards.
            nonisolated(unsafe) let context = LAContext()
            context.localizedFallbackTitle = "Use Passcode"
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
                withExtendedLifetime(context) {}
                if success {
                    continuation.resume(returning: .success)
                } else if let error = error as? LAError, error.code == .userCancel || error.code == .appCancel
                            || error.code == .systemCancel {
                    continuation.resume(returning: .failure(nil))
                } else {
                    continuation.resume(returning: .failure(AppLock.failureMessage))
                }
            }
        }
    }
}

extension View {
    /// The lock over this view while the app is locked, else the app switcher's cover while the app isn't active (the
    /// lock comes first). The app's root wears them, and so does a screen presented over it for long (voice mode's),
    /// which sits above the root's.
    func lockCovers() -> some View { modifier(LockCovers()) }
}

private struct LockCovers: ViewModifier {
    @Environment(AppLock.self) private var lock
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .overlay {
                if lock.isLocked {
                    LockScreen().transition(.opacity)
                } else if scenePhase != .active, lock.coversWhenInactive {
                    PrivacyCover().transition(.opacity)
                }
            }
            .animation(Aurora.medium, value: lock.isLocked)
            .animation(Aurora.medium, value: scenePhase)
    }
}

/// What the app switcher and a locked app show: no sessions, no terminal content.
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            AuroraBackground()
            BrandMark(size: 84)
        }
        .accessibilityIdentifier("privacy-cover")
    }
}

struct LockScreen: View {
    @Environment(AppLock.self) private var lock

    var body: some View {
        ZStack {
            AuroraBackground()
            VStack(spacing: 18) {
                Spacer()
                BrandMark(size: 84)
                    .launchMark(.lock)
                Text("Atelier is locked")
                    .font(AuroraFont.ui(24, .semibold, relativeTo: .title2))
                    .foregroundStyle(Aurora.text)
                    .launchRise(step: 1)
                Text("Your sessions stay private until you unlock.")
                    .font(AuroraFont.ui(16, relativeTo: .body))
                    .foregroundStyle(Aurora.text3)
                    .launchRise(step: 2)
                if let error = lock.lastError {
                    Text(error)
                        .font(AuroraFont.ui(15, relativeTo: .footnote))
                        .foregroundStyle(Aurora.textError)
                        .launchRise(step: 3)
                }
                Spacer()
                Button {
                    Task { await lock.unlock() }
                } label: {
                    Label("Unlock with \(AppLock.methodName)", systemImage: AppLock.methodSymbol)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(lock.isAuthenticating)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .launchRise(step: 4)
            }
        }
        // The launch reveals the lock screen on its own: the app beneath rises only once unlocked.
        .environment(\.launchLayer, .lock)
        // Asked at once, whatever the launch is doing.
        .task { await lock.unlock(automatic: true) }
        .accessibilityIdentifier("lock-screen")
    }
}
