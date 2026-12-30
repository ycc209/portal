import AppKit
import PortalCore
import UserNotifications

/// Shows a message when a page appears. A click on it opens the page.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: (_ pageID: String) -> Void = { _ in }

    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func isOff() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus != .authorized || settings.alertSetting != .enabled || settings.alertStyle == .none
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")!)
    }

    func tell(_ pages: [Page]) {
        // Several at once, for example after a restart, become one message.
        guard pages.count <= 3 else {
            return send(id: "many", title: "有 \(pages.count) 個新頁面", body: "點一下看是哪些", info: [:])
        }
        for page in pages {
            guard let link = page.links.first else { continue }
            send(id: page.id, title: page.title, body: "\(link.kind == .local ? "新的 localhost 頁面" : "新的 Tailscale 頁面")，點一下就打開",
                 info: ["page": page.id, "url": link.url])
        }
    }

    func remind(_ service: Service) {
        send(id: "idle-" + service.id.uuidString, title: service.title,
             body: "已有一段時間未從入口開啟。其他人或背景工作可能仍在使用。", info: [:])
    }

    private func send(id: String, title: String, body: String, info: [String: String]) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = info
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let page = info["page"] as? String, url = (info["url"] as? String).flatMap(URL.init(string:))
        await MainActor.run {
            if let page { onOpen(page) }
            if let url { NSWorkspace.shared.open(url) } else { NSApp.activate() }
        }
    }
}
