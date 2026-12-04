import AtelierCore
import UserNotifications
import WidgetKit

/// Opens what a computer sealed for this device (protocol §7): finds the push key the notification names in the
/// keychain group it shares with the app, and shows the notice's title, project and text, threaded by project; a
/// permission request its row can answer gets Allow and Deny, which open the app on that request's confirmation. When
/// it can't open it (a key this device forgot, an altered payload), the relay's generic text stays.
final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttempt: UNMutableNotificationContent?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        self.contentHandler = contentHandler
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        bestAttempt = content
        let keys = KeychainPushKeyStore(accessGroup: SharedGroup.identifier)
        if let opened = PushInbox.open(request.content.userInfo, keys: keys) {
            content.title = opened.notice.title
            content.subtitle = opened.notice.subtitle
            content.body = opened.notice.body
            content.threadIdentifier = opened.threadIdentifier
            content.userInfo.merge(opened.routeInfo) { _, new in new }
            if let category = opened.categoryIdentifier {
                PushInbox.registerCategories()
                content.categoryIdentifier = category
            }
            // Keeps the widgets and the Needs you control current while the app is closed; a failure here never costs
            // the notification.
            if let store = WidgetStore.shared,
               (try? store.patch(with: opened.notice, from: opened.computer, now: Date())) == true {
                WidgetCenter.shared.reloadAllTimelines()
                ControlCenter.shared.reloadAllControls()
            }
        }
        contentHandler(content)
        self.contentHandler = nil
    }

    /// Out of time: whatever was ready, else the generic text.
    override func serviceExtensionTimeWillExpire() {
        if let contentHandler, let bestAttempt { contentHandler(bestAttempt) }
        contentHandler = nil
    }
}
