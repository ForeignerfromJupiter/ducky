import Foundation
import UserNotifications

/// Posts the "switch devices for this call?" suggestion as a notification with Switch / Not now
/// buttons. Notifications never take focus, so they're safe mid-call. Permission is asked the
/// first time a suggestion is shown.
@MainActor
final class CallNotifier: NSObject, UNUserNotificationCenterDelegate {
    private static let category = "CALL_SWITCH"
    private static let switchAction = "SWITCH"
    private static let dismissAction = "NOT_NOW"
    private static let identifier = "call-switch-suggestion"

    var onSwitch: (() -> Void)?
    var onDismiss: (() -> Void)?
    private var askedForPermission = false
    /// Notices that may be on screen. nil until the first removal, which also clears one left by an
    /// earlier run; after that, removing something that isn't there does nothing.
    private var postedNotices: Set<String>?

    override init() {
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.category,
                actions: [
                    UNNotificationAction(identifier: Self.switchAction, title: "Switch"),
                    UNNotificationAction(identifier: Self.dismissAction, title: "Not now"),
                ],
                intentIdentifiers: []
            )
        ])
    }

    func postSuggestion(callApps: String, devices: String) {
        Task {
            let center = UNUserNotificationCenter.current()
            if !askedForPermission {
                askedForPermission = true
                _ = try? await center.requestAuthorization(options: [.alert])
            }
            let content = UNMutableNotificationContent()
            content.title = "On a call · \(callApps)"
            content.body = "Switch to \(devices) for this call?"
            content.categoryIdentifier = Self.category
            content.interruptionLevel = .timeSensitive
            try? await center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: nil))
        }
    }

    /// A plain notice (no buttons), replaced by a later one with the same id.
    func postNotice(id: String, title: String, body: String) {
        postedNotices = (postedNotices ?? []).union([id])
        Task {
            let center = UNUserNotificationCenter.current()
            if !askedForPermission {
                askedForPermission = true
                _ = try? await center.requestAuthorization(options: [.alert])
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    func removeNotice(id: String) {
        guard postedNotices?.contains(id) ?? true else { return }
        postedNotices = (postedNotices ?? []).subtracting([id])
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [id])
        center.removePendingNotificationRequests(withIdentifiers: [id])
    }

    func removeSuggestion() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        await MainActor.run {
            switch action {
            case Self.switchAction: onSwitch?()
            case Self.dismissAction, UNNotificationDismissActionIdentifier: onDismiss?()
            default: break // clicking the banner itself just leaves the choice open in the popover
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
