import AtelierCore
import Observation
import SwiftUI
import UIKit
import UserNotifications

/// The app's side of push notifications (protocol §7): the permission, asked once after the first pairing with an
/// explanation first; the device token, handed to the model, which registers it with each computer on every
/// connection; a tap, which opens that computer's session; Allow or Deny on a permission request, which opens that
/// session under the Face ID confirmation of that very request; and no banner for the session already on screen.
@MainActor
@Observable
final class Notifications: NSObject {
    static let askedKey = "notificationsAsked"

    private(set) var status: UNAuthorizationStatus = .notDetermined
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private weak var router: Router?
    @ObservationIgnored private var enabled = true
    /// A tap or an action that arrived before the model was ready (the app launched by it).
    @ObservationIgnored private var pendingResponse: (userInfo: [AnyHashable: Any], action: String)?
    /// The model's: a fake host's launch starts from scratch.
    @ObservationIgnored private var defaults = UserDefaults.standard

    /// Whether to explain and ask: never asked, and the system hasn't been answered either.
    var shouldAsk: Bool {
        enabled && status == .notDetermined && !defaults.bool(forKey: Self.askedKey)
    }

    /// The center's delegate is set at launch, so a tap that launches the app is heard; Allow and Deny are known
    /// before any notice needs them.
    func installDelegate() {
        UNUserNotificationCenter.current().delegate = self
        PushInbox.registerCategories()
    }

    func attach(model: AppModel, router: Router, enabled: Bool) {
        self.model = model
        self.router = router
        self.enabled = enabled
        defaults = model.environment.defaults
        refresh()
        if let pendingResponse {
            self.pendingResponse = nil
            respond(pendingResponse.userInfo, action: pendingResponse.action)
        }
    }

    /// Reads the permission again (it may have changed in Settings) and registers when allowed.
    func refresh() {
        guard enabled else { return }
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            apply(settings.authorizationStatus)
        }
    }

    private func apply(_ status: UNAuthorizationStatus) {
        self.status = status
        switch status {
        case .authorized, .provisional, .ephemeral:
            model?.setPushAuthorization(.allowed)
            UIApplication.shared.registerForRemoteNotifications()
        case .denied:
            model?.setPushAuthorization(.denied)
        default:
            model?.setPushAuthorization(.undecided)
        }
    }

    /// "Turn on notifications": the system's own question.
    func request() async {
        defaults.set(true, forKey: Self.askedKey)
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        apply(settings.authorizationStatus)
    }

    /// "Not now": not asked again; Settings can still turn them on.
    func decline() {
        defaults.set(true, forKey: Self.askedKey)
    }

    func didRegister(token: Data?) {
        model?.setPushToken(token)
    }

    // MARK: Delivered notifications

    private func route(_ userInfo: [AnyHashable: Any]) -> PushInbox.Route? {
        PushInbox.route(userInfo, keys: model?.environment.pushKeys)
    }

    /// What the person did with a notification: Allow or Deny follows the answer of the request it carries, which
    /// the app confirms with Face ID before anything goes; anything else is a tap.
    func respond(_ userInfo: [AnyHashable: Any], action: String) {
        guard let model, let router else {
            pendingResponse = (userInfo, action)
            return
        }
        if let link = PushInbox.answerLink(userInfo, action: action, keys: model.environment.pushKeys) {
            router.followNotificationAnswer(link, model: model)
        } else {
            open(userInfo)
        }
    }

    /// A tap: that computer's session, on screen.
    private func open(_ userInfo: [AnyHashable: Any]) {
        guard let model, let router else { return }
        guard let route = route(userInfo), model.connections[route.computer] != nil else { return }
        model.select(route.computer)
        router.sheet = nil
        router.openSession(route.terminal)
    }

    /// The session the notification is about is the one on screen: no banner.
    private func isOnScreen(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let model, let router, let route = route(userInfo) else { return false }
        return UIApplication.shared.applicationState == .active && model.selectedComputerID == route.computer
            && router.openSessionID == route.terminal
    }
}

extension Notifications: UNUserNotificationCenterDelegate {
    // The completion-handler forms, answered on the main thread: UIKit asserts when the async forms complete on
    // another one (a tap on a notification crashed the app).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Read only on the main actor; the delivered notification isn't touched again.
        nonisolated(unsafe) let userInfo = notification.request.content.userInfo
        nonisolated(unsafe) let complete = completionHandler
        DispatchQueue.main.async {
            let options: UNNotificationPresentationOptions = MainActor.assumeIsolated {
                self.isOnScreen(userInfo) ? [] : [.banner, .list, .sound]
            }
            complete(options)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        nonisolated(unsafe) let userInfo = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        nonisolated(unsafe) let complete = completionHandler
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.respond(userInfo, action: action) }
            complete()
        }
    }
}

/// UIKit's callbacks the SwiftUI app needs: the push token, and the notification center's delegate set at launch.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    let notifications = Notifications()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        notifications.installDelegate()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        notifications.didRegister(token: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        notifications.didRegister(token: nil)
    }
}

// MARK: Asking

/// Before the system's question: what notifications bring, and that their content stays private.
struct NotificationIntro: View {
    @Environment(Notifications.self) private var notifications
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false
    @State private var appeared = false

    var body: some View {
        ZStack {
            AuroraBackground()
            ScrollView {
                VStack(spacing: 0) {
                    NoticePreview()
                        .padding(.top, 36)
                        .scaleEffect(appeared ? 1 : 0.94)
                        .opacity(appeared ? 1 : 0)
                    Text("Know when a session needs you")
                        .font(AuroraFont.ui(27, .semibold, relativeTo: .title))
                        .foregroundStyle(Aurora.text)
                        .multilineTextAlignment(.center)
                        .padding(.top, 30)
                    Text("Atelier can tell this \(UIDevice.current.model) when a session waits for you, finishes or stops, while you're away from your computer.")
                        .font(AuroraFont.ui(17, relativeTo: .body))
                        .foregroundStyle(Aurora.text3)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                    Label("What they say is encrypted for this \(UIDevice.current.model): neither the relay nor Apple can read it.",
                          systemImage: "lock.fill")
                        .font(AuroraFont.ui(14, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text4)
                        .multilineTextAlignment(.center)
                        .padding(.top, 18)
                    Spacer(minLength: 28)
                }
                .padding(.horizontal, 26)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    Button {
                        asking = true
                        Task {
                            await notifications.request()
                            dismiss()
                        }
                    } label: {
                        Label("Turn On Notifications", systemImage: "bell.badge.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(asking)
                    .accessibilityIdentifier("notifications-allow")
                    Button("Not Now") {
                        notifications.decline()
                        dismiss()
                    }
                    .buttonStyle(QuietButtonStyle())
                    .accessibilityIdentifier("notifications-later")
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 10)
                .frame(maxWidth: 520)
            }
        }
        .interactiveDismissDisabled()
        .onAppear { withAnimation(Aurora.slow.delay(0.1)) { appeared = true } }
    }
}

/// A notification as it will look: the app's mark, a session waiting, its project.
private struct NoticePreview: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image("Mark")
                .resizable()
                .scaledToFit()
                .frame(width: 26, height: 26)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Aurora.bg0))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Refactor the sidebar")
                        .font(AuroraFont.ui(15, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Aurora.text)
                    Spacer()
                    Text("now")
                        .font(AuroraFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Aurora.text4)
                }
                Text("aurora-web")
                    .font(AuroraFont.ui(14, .medium, relativeTo: .footnote))
                    .foregroundStyle(Aurora.text2)
                Text("Needs permission · Bash npm test")
                    .font(AuroraFont.ui(14, relativeTo: .footnote))
                    .foregroundStyle(Aurora.waiting)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Aurora.bgFloat))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Aurora.lineStrong, lineWidth: 1))
        .shadow(color: Aurora.brand.opacity(0.25), radius: 24, y: 12)
        .frame(maxWidth: 360)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A notification: Refactor the sidebar, aurora-web, needs permission")
    }
}
