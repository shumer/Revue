import Foundation
import GitHubAPI
import RevueCore
import UserNotifications

/// What a clicked banner asks the window to show.
struct NotificationTarget: Equatable, Sendable {
    let account: UUID
    /// Nil for the review queue as a whole.
    let ref: PullRequestRef?
}

/// Shows review requests as system notifications and reports which one was clicked.
/// What to say is decided in `ReviewRequests`; this only talks to the system.
@MainActor
@Observable
final class ReviewRequestNotifier: NSObject, UNUserNotificationCenterDelegate {
    /// Set by a click on a banner, cleared by the window once it showed the target.
    var opened: NotificationTarget?
    /// The owner turned notifications for Revue off in System Settings.
    private(set) var isDenied = false
    private(set) var error: (any Error)?

    /// Nil without an app bundle, where the notification center is not available.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    func start() {
        center?.delegate = self
    }

    func post(_ news: [ReviewRequestNews]) async {
        guard let center, !news.isEmpty else { return }
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                isDenied = true
                return
            }
            isDenied = false
            for message in news.flatMap(ReviewRequests.messages(for:)) {
                let content = UNMutableNotificationContent()
                content.title = message.title
                content.subtitle = message.subtitle
                content.body = message.body
                content.sound = .default
                var info = ["account": message.account.uuidString]
                if let ref = message.ref {
                    info["repository"] = ref.repository
                    info["number"] = String(ref.number)
                }
                content.userInfo = info
                try await center.add(UNNotificationRequest(identifier: message.id, content: content, trigger: nil))
            }
            error = nil
        } catch {
            self.error = error
        }
    }

    /// A banner is shown even when Revue is in front: the queue may not be the screen that is open.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let account = (info["account"] as? String).flatMap(UUID.init(uuidString:)) else { return }
        var ref: PullRequestRef?
        if let repository = info["repository"] as? String, let number = (info["number"] as? String).flatMap(Int.init) {
            ref = PullRequestRef(repository: repository, number: number)
        }
        let target = NotificationTarget(account: account, ref: ref)
        await MainActor.run { opened = target }
    }
}
