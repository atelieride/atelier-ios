import AtelierCore
import SwiftUI
import WidgetKit

@main
struct AtelierApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel?
    @State private var lock: AppLock?
    /// Keeps the widgets' snapshot current; nil without an App Group container.
    @State private var widgets: WidgetFeed?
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
                        .environment(delegate.notifications)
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
                delegate.notifications.refresh()
            case .background:
                lock.didEnterBackground()
                model.setActive(false)
                // What the person sees next is the Home Screen: its widgets get the latest, dated now.
                widgets?.flush()
            default:
                break
            }
        }
    }

    private func boot() {
        let model = AppServices.makeModel(options)
        // The model's defaults: the fake host's are wiped at each launch, so a UI test's toggle never outlives it.
        lock = AppLock(defaults: model.environment.defaults, suppressed: options.disableAppLock,
                       paired: !model.computers.isEmpty, authenticator: options.authenticator,
                       relockAfter: options.relockAfter)
        router.showsOnboarding = model.computers.isEmpty
        self.model = model
        delegate.notifications.attach(model: model, router: router, enabled: !options.disableNotifications)
        if let store = AppServices.widgetStore(options) {
            let widgets = WidgetFeed(model: model, store: store) {
                WidgetCenter.shared.reloadAllTimelines()
                ControlCenter.shared.reloadAllControls()
            }
            widgets.start()
            self.widgets = widgets
        }
        model.startSelected()
    }
}

/// Where the app is: onboarding or sessions, the open terminal, sheets and alerts, and which groups are folded.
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

    enum Sheet: Identifiable {
        case newSession(NewSessionTarget)
        case settings
        /// Every account's limits; the account the screen shows is marked.
        case usage(String?)

        var id: String {
            switch self {
            case .newSession: "new-session"
            case .settings: "settings"
            case .usage: "usage"
            }
        }
    }

    /// No computer yet (or the last one was unpaired): the onboarding stack is the root.
    var showsOnboarding = true
    var onboardingPath: [PairingRoute] = []
    /// The terminal on screen: pushed on a phone, beside the list on a wide screen.
    var openSessionID: String?
    var sheet: Sheet?
    /// Pairing another computer, over the sessions.
    var pairingAnother = false
    var pairingAnotherPath: [PairingRoute] = []
    var alert: String?
    /// The explanation before asking for notification permission, after the first pairing.
    var notificationIntro = false
    /// Groups the person folded or opened on this device, by computer, project and place; the others start as the
    /// layout says.
    var folds: [String: Bool] = [:]

    /// The phone's stack: the list, then the open terminal.
    var sessionsPath: [SessionsRoute] {
        get { openSessionID.map { [.terminal($0)] } ?? [] }
        set {
            if case .terminal(let id)? = newValue.last { openSessionID = id } else { openSessionID = nil }
        }
    }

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
        openSessionID = id
    }

    func pairingFinished(model: AppModel, firstComputer: Bool, askNotifications: Bool) {
        model.endPairing()
        withAnimation(Aurora.slow) {
            showsOnboarding = false
            pairingAnother = false
        }
        onboardingPath = []
        pairingAnotherPath = []
        openSessionID = nil
        if firstComputer, askNotifications {
            Task {
                // After the pairing screen has gone.
                try? await Task.sleep(for: .milliseconds(700))
                notificationIntro = true
            }
        }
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
