import LocalAuthentication
import Observation
import SwiftUI

/// Face ID / passcode in front of the app once a computer is paired: at launch, and when it comes back after a minute
/// or more in the background. Before the first pairing (and after the last computer is unpaired) there is nothing to
/// protect, so nothing locks and the app switcher isn't covered. Without a device passcode iOS can't authenticate, so
/// the lock stays off (Settings says why).
@MainActor
@Observable
final class AppLock {
    static let enabledKey = "appLockEnabled"
    nonisolated static let relockAfter: TimeInterval = 60

    /// Who answers the lock: the system's prompt, or a stand-in for UI tests.
    struct Authenticator: Sendable {
        /// Whether asking is possible at all (a device passcode is set).
        var isAvailable: @Sendable () -> Bool
        /// Asks; `automatic` when the lock screen asks by itself rather than on a tap of Unlock.
        var authenticate: @Sendable (_ reason: String, _ automatic: Bool) async -> Outcome

        static let system = Authenticator(isAvailable: { AppLock.systemCanAuthenticate },
                                          authenticate: { reason, _ in await AppLock.authenticate(reason: reason) })

        #if DEBUG
        /// UI tests: always available; cancels the lock screen's own ask (so the lock screen stays to be seen) and
        /// approves a tap on Unlock.
        static let standIn = Authenticator(isAvailable: { true },
                                           authenticate: { _, automatic in automatic ? .failure(nil) : .success })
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
    @ObservationIgnored private var backgroundedAt: Date?

    init(defaults: UserDefaults = .standard, suppressed: Bool, paired: Bool, authenticator: Authenticator = .system,
         relockAfter: TimeInterval = AppLock.relockAfter) {
        self.defaults = defaults
        self.suppressed = suppressed
        self.authenticator = authenticator
        relockDelay = relockAfter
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
            withAnimation(Aurora.slow) { isLocked = false }
        case .failure(let message):
            lastError = message
        }
    }

    enum Outcome: Sendable {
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
                    continuation.resume(returning: .failure("Couldn't unlock. Try again."))
                }
            }
        }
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
                Text("Atelier is locked")
                    .font(AuroraFont.ui(24, .semibold, relativeTo: .title2))
                    .foregroundStyle(Aurora.text)
                Text("Your sessions stay private until you unlock.")
                    .font(AuroraFont.ui(16, relativeTo: .body))
                    .foregroundStyle(Aurora.text3)
                if let error = lock.lastError {
                    Text(error)
                        .font(AuroraFont.ui(15, relativeTo: .footnote))
                        .foregroundStyle(Aurora.textError)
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
            }
        }
        .task { await lock.unlock(automatic: true) }
        .accessibilityIdentifier("lock-screen")
    }
}
