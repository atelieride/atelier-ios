import AtelierCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppLock.self) private var lock
    @Environment(Router.self) private var router
    @Environment(VoiceController.self) private var voice
    @Environment(Notifications.self) private var notifications
    @Environment(LaunchCoordinator.self) private var launch: LaunchCoordinator?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var router = router
        @Bindable var voice = voice
        ZStack {
            if router.showsOnboarding {
                PairingStack(path: $router.onboardingPath, isModal: false)
                    .transition(.opacity)
            } else {
                SessionsStack()
                    .transition(.opacity)
            }
        }
        // Voice mode over everything, until it ends: its end says why over the session it was on.
        .fullScreenCover(isPresented: $voice.shown) {
            VoiceScreen(controller: voice)
                .environment(router)
        }
        .onAppear {
            voice.announce = { [router] notice in
                router.announce(Toast(symbol: "waveform", tint: Aurora.text3, text: notice))
            }
        }
        .animation(Aurora.slow, value: router.showsOnboarding)
        .modifier(WhatsNewAtLaunch())
        .fullScreenCover(isPresented: $router.pairingAnother, onDismiss: {
            if case .paired? = model.pairing?.phase {} else { model.endPairing() }
            router.pairingAnotherPath = []
        }) {
            PairingStack(path: $router.pairingAnotherPath, isModal: true)
                .environment(model)
                .environment(router)
                .environment(notifications)
                .wornScheme()
        }
        .sheet(isPresented: $router.notificationIntro) {
            NotificationIntro()
                .environment(notifications)
                .presentationBackground(Aurora.bg0)
                .wornScheme()
        }
        .alert(router.alert?.title ?? "",
               isPresented: Binding(get: { router.alert != nil }, set: { if !$0 { router.alert = nil } }),
               presenting: router.alert) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
        .overlay {
            // The lock comes first; the cover hides the sessions from the app switcher (none before a pairing).
            if lock.isLocked {
                LockScreen().transition(.opacity)
            } else if scenePhase != .active, lock.coversWhenInactive {
                PrivacyCover().transition(.opacity)
            }
        }
        .animation(Aurora.medium, value: lock.isLocked)
        // Landed on the lock screen, the launch leaves the list to rise once unlocked.
        .onChange(of: lock.isLocked) { _, locked in
            if !locked { launch?.lockOpened() }
        }
        .animation(Aurora.medium, value: scenePhase)
        .onChange(of: model.computers.isEmpty) { _, empty in
            lock.hasPairedComputer = !empty
            if empty {
                router.sessionsPath = []
                router.sheet = nil
                router.showsOnboarding = true
            }
        }
    }
}
