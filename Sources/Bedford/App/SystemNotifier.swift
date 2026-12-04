import AppKit
import UserNotifications

/// The system's notification center. A notice is one line with no sound, and a click hands back what it was about.
@MainActor
final class SystemNotifier: NSObject, Notifier, UNUserNotificationCenterDelegate {
    private let center: UNUserNotificationCenter
    var onOpen: (@MainActor (String) -> Void)?

    /// Nil outside an app bundle. Asking for the center with no bundle identifier ends the process, and no catch stops it.
    static func make(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> SystemNotifier? {
        bundleIdentifier == nil ? nil : SystemNotifier()
    }

    private override init() {
        center = .current()
        super.init()
        center.delegate = self
    }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .badge])) ?? false
    }

    func post(_ announcement: Announcement) {
        let content = UNMutableNotificationContent()
        content.title = announcement.text
        content.threadIdentifier = announcement.target
        content.userInfo = ["target": announcement.target]
        center.add(UNNotificationRequest(identifier: announcement.id, content: content, trigger: nil))
    }

    func withdraw(_ ids: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let target = response.notification.request.content.userInfo["target"] as? String else { return }
        await MainActor.run { onOpen?(target) }
    }

    // The model posts only when the window is away, so a notice shows even with Bedford in front and no window.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
