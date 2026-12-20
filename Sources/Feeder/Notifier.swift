import AppKit
import FeederCore
import UserNotifications

/// Posts macOS notifications for new feed items: one notification per source per refresh.
/// Only works from the bundled app (UNUserNotificationCenter needs a bundle id); otherwise it does nothing.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func setUp() {
        guard let center else { return }
        center.delegate = self
        if AppModel.shared.notificationsEnabled { requestAuthorization() }
    }

    func requestAuthorization() {
        center?.requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error { NSLog("Feeder: notification authorization failed: \(error)") }
            else if !granted { NSLog("Feeder: notifications not allowed in System Settings") }
        }
    }

    func post(source: FeedSource, newItems: [FeedItem]) {
        guard let center, !newItems.isEmpty else { return }
        let titles = newItems.map { ReleaseTitle.display($0.title) }
        let content = UNMutableNotificationContent()
        content.title = "\(source.displayProvider) · \(source.displayCategory)"
        content.subtitle = newItems.count == 1 ? source.name : "\(source.name): \(newItems.count) new"
        content.body = newItems.count == 1 ? titles[0] : titles.prefix(3).joined(separator: "\n")
            + (newItems.count > 3 ? "\n+\(newItems.count - 3) more" : "")
        content.sound = .default
        content.threadIdentifier = source.id.uuidString
        if newItems.count == 1, let link = newItems[0].link {
            content.userInfo = ["link": link.absoluteString, "itemID": newItems[0].id]
        }
        let req = UNNotificationRequest(identifier: "\(source.id.uuidString)-\(UUID().uuidString)", content: content, trigger: nil)
        center.add(req) { error in
            if let error { NSLog("Feeder: could not post notification: \(error)") }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    /// Click: a single item opens in the browser (and is marked read); a batch opens the widget.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let link = (info["link"] as? String).flatMap(URL.init(string:))
        let itemID = info["itemID"] as? String
        Task { @MainActor in
            if let link {
                NSWorkspace.shared.open(link)
                if let itemID { AppModel.shared.markRead(itemID: itemID) }
            } else {
                AppDelegate.shared?.showWidget()
            }
            completionHandler()
        }
    }
}
