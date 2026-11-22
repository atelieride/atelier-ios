import AtelierCore
import SwiftUI

@main
struct AtelierApp: App {
    @State private var model: AppModel?
    @State private var lock: AppLock?
    @State private var router = Router()
    @Environment(\.scenePhase) private var scenePhase
    private let options = LaunchOptions.current()

    var body: some Scene {
        WindowGroup {
            Group {
                if options.isUnitTestHost {
                    // Hosting the unit tests: no UI, no Keychain reads, no connection.
                    Aurora.bg0.ignoresSafeArea()
                } else if let model, let lock {
                    RootView()
                        .environment(model)
                        .environment(lock)
                        .environment(router)
                        .onOpenURL { router.open($0, model: model) }
                } else {
                    Aurora.bg0.ignoresSafeArea()
                        .onAppear(perform: boot)
                }
            }
            .preferredColorScheme(.dark)
            .tint(Aurora.violet)
        }
        .onChange(of: scenePhase) { _, phase in
            guard let model, let lock else { return }
            switch phase {
            case .active:
                lock.willEnterForeground()
                model.setActive(true)
            case .background:
                lock.didEnterBackground()
                model.setActive(false)
            default:
                break
            }
        }
    }

    private func boot() {
        let model = AppServices.makeModel(options)
        lock = AppLock(suppressed: options.disableAppLock)
        router.showsOnboarding = model.computers.isEmpty
        self.model = model
        model.startSelected()
    }
}

/// Where the app is: onboarding or sessions, the stacks' paths, sheets and alerts.
@MainActor
@Observable
final class Router {
    enum PairingRoute: Hashable {
        case scanner
        case enterCode
        case pairing
    }

    enum SessionsRoute: Hashable {
        case terminal(String)
    }

    enum Sheet: String, Identifiable {
        case newSession, settings
        var id: String { rawValue }
    }

    /// No computer yet (or the last one was unpaired): the onboarding stack is the root.
    var showsOnboarding = true
    var onboardingPath: [PairingRoute] = []
    var sessionsPath: [SessionsRoute] = []
    var sheet: Sheet?
    var newSessionProject: String?
    /// Pairing another computer, over the sessions.
    var pairingAnother = false
    var pairingAnotherPath: [PairingRoute] = []
    var alert: String?

    /// An `atelier://pair` link opened from outside (the camera app, `simctl openurl`).
    func open(_ url: URL, model: AppModel) {
        do {
            let invite = try PairingInvite.parse(url, policy: model.environment.relayPolicy)
            model.beginPairing(PairingRequest(invite: invite))
            sheet = nil
            if showsOnboarding {
                onboardingPath = [.pairing]
            } else {
                pairingAnotherPath = [.pairing]
                pairingAnother = true
            }
        } catch {
            alert = error.message
        }
    }

    func openTerminal(_ id: String) {
        sessionsPath = [.terminal(id)]
    }

    func pairingFinished(model: AppModel) {
        model.endPairing()
        withAnimation(Aurora.slow) {
            showsOnboarding = false
            pairingAnother = false
        }
        onboardingPath = []
        pairingAnotherPath = []
        sessionsPath = []
    }
}

extension PairingInvite.ParseError {
    var message: String {
        switch self {
        case .notAPairingLink: "That isn't an Atelier pairing code."
        case .unsupportedVersion: "This pairing code needs a newer version of the app."
        case .ambiguous, .invalidCode, .invalidHostKey: "That pairing code is damaged. Show a fresh one on your computer."
        case .invalidRelay(.insecure): "This pairing code uses a relay without encryption (http), which this build doesn't allow."
        case .invalidRelay: "This pairing code names a relay that isn't valid."
        }
    }
}
