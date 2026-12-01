import Foundation
import PromptBoardKit
import UserNotifications

@MainActor
final class RunAlertNotifier: NSObject, UNUserNotificationCenterDelegate {
    private let isBundled = Bundle.main.bundleIdentifier != nil

    override init() {
        super.init()
        guard isBundled else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert]) { @Sendable _, _ in }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner]
    }

    func post(_ alerts: [RunAlert]) {
        for alert in alerts {
            guard isBundled else {
                NSLog("%@", "PromptBoardDebug banner \(alert.kind) \(alert.title) · \(alert.body)")
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            let request = UNNotificationRequest(identifier: "\(alert.runID)-\(alert.kind)", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
    }
}
