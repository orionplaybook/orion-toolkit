import AppKit
import OrionKit
import UserNotifications

/// Shows Mac notifications, and says which tool one was about when it is clicked.
@MainActor protocol Notifying: AnyObject {
    var opened: ((String) -> Void)? { get set }
    /// Whether macOS shows them; asks the person the first time.
    func allowed() async -> Bool
    func show(_ message: ActivityNews.Message, tool: String)
}

@MainActor final class Notifier: NSObject, Notifying, UNUserNotificationCenterDelegate {
    var opened: ((String) -> Void)?
    private var center: UNUserNotificationCenter { .current() }

    /// None for a test copy, or outside an app, where macOS has no notifications.
    static func forThisCopy() -> Notifier? { AppIdentity.isReal() && Bundle.main.bundleURL.pathExtension == "app" ? Notifier() : nil }

    override init() {
        super.init()
        center.delegate = self  // before the app has launched, or a click that opens it is lost
    }

    func allowed() async -> Bool { (try? await center.requestAuthorization(options: [.alert])) == true }

    func show(_ message: ActivityNews.Message, tool: String) {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.userInfo = ["tool": tool]
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Also while the app is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let tool = response.notification.request.content.userInfo["tool"] as? String else { return }
        await MainActor.run { opened?(tool) }
    }

    static func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") { NSWorkspace.shared.open(url) }
    }
}
