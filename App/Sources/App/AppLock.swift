import LocalAuthentication
import Observation
import SwiftUI

/// Face ID / passcode in front of the app: at launch, and when it comes back after a minute or more in the
/// background. Without a device passcode iOS can't authenticate, so the lock stays off (Settings says why).
@MainActor
@Observable
final class AppLock {
    static let enabledKey = "appLockEnabled"
    static let relockAfter: TimeInterval = 60

    private(set) var isLocked: Bool
    private(set) var isAuthenticating = false
    private(set) var lastError: String?
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { isLocked = false }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let suppressed: Bool
    @ObservationIgnored private var backgroundedAt: Date?

    init(defaults: UserDefaults = .standard, suppressed: Bool) {
        self.defaults = defaults
        self.suppressed = suppressed
        let enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        isEnabled = enabled
        isLocked = enabled && !suppressed && Self.canAuthenticate
    }

    /// Whether this device has a passcode (and so Face ID / Touch ID / passcode can be asked).
    static var canAuthenticate: Bool {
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
        guard isEnabled, !suppressed, Self.canAuthenticate, let since = backgroundedAt,
              Date().timeIntervalSince(since) >= Self.relockAfter else { return }
        isLocked = true
    }

    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        lastError = nil
        let result = await Self.authenticate(reason: "Unlock Atelier to see your sessions.")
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
        .task { await lock.unlock() }
        .accessibilityIdentifier("lock-screen")
    }
}
