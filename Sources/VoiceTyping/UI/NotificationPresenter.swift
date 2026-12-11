import AppKit
import UserNotifications

/// Shows error details without stealing keyboard focus from the app the user
/// is dictating into: a macOS notification when allowed, otherwise nothing
/// beyond the overlay + the "Last error" menu item.
///
/// Permission to show notifications is asked the first time there is an
/// error worth showing, not at launch.
enum NotificationPresenter {
    static func showError(_ error: DictationError) {
        show(title: AppInfo.name, body: error.errorDescription ?? "")
    }

    static func show(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                post(title: title, body: body, to: center)
            case .notDetermined:
                center.requestAuthorization(options: [.alert]) { granted, _ in
                    if granted { post(title: title, body: body, to: center) }
                }
            default:
                break
            }
        }
    }

    private static func post(title: String, body: String, to center: UNUserNotificationCenter) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(request) { error in
            if let error { Logger.shared.debug("Notification failed: \(error.localizedDescription)") }
        }
    }
}
