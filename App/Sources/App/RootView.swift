import AtelierCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppLock.self) private var lock
    @Environment(Router.self) private var router
    @Environment(Notifications.self) private var notifications
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var router = router
        ZStack {
            if router.showsOnboarding {
                PairingStack(path: $router.onboardingPath, isModal: false)
                    .transition(.opacity)
            } else {
                SessionsStack()
                    .transition(.opacity)
            }
        }
        .animation(Aurora.slow, value: router.showsOnboarding)
        .fullScreenCover(isPresented: $router.pairingAnother, onDismiss: {
            if case .paired? = model.pairing?.phase {} else { model.endPairing() }
            router.pairingAnotherPath = []
        }) {
            PairingStack(path: $router.pairingAnotherPath, isModal: true)
                .environment(model)
                .environment(router)
                .environment(notifications)
        }
        .sheet(isPresented: $router.notificationIntro) {
            NotificationIntro()
                .environment(notifications)
                .presentationBackground(Aurora.bg0)
        }
        .alert("Can't pair", isPresented: Binding(get: { router.alert != nil }, set: { if !$0 { router.alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(router.alert ?? "")
        }
        .overlay {
            // The lock comes first; the cover hides everything from the app switcher.
            if lock.isLocked {
                LockScreen().transition(.opacity)
            } else if scenePhase != .active {
                PrivacyCover().transition(.opacity)
            }
        }
        .animation(Aurora.medium, value: lock.isLocked)
        .animation(Aurora.medium, value: scenePhase)
        .onChange(of: model.computers.isEmpty) { _, empty in
            if empty {
                router.sessionsPath = []
                router.sheet = nil
                router.showsOnboarding = true
            }
        }
    }
}
