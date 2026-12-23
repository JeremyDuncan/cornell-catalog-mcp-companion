import UserNotifications

/// macOS notifications about the AI agent. The app shows the same thing in its window, so nothing is
/// lost if the user turns these off.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    // Notifications need an app bundle: without one (swift run) the call would crash
    private let center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()

    override init() {
        super.init()
        center?.delegate = self
    }

    func post(title: String, body: String) {
        guard let center else { return }
        Task {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            // One identifier, so "ready" replaces "not available"
            try? await center.add(UNNotificationRequest(identifier: "agent-status", content: content, trigger: nil))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
