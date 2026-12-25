import Foundation
import UserNotifications
import os

@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private let logger = Logger(subsystem: "com.samuellastrina.caffeinatemenubar", category: "notifications")

    /// Called with the number of seconds when the user picks an Extend action.
    var onExtend: ((Int) -> Void)?

    private static let endingSoonID = "session-ending-soon"
    private static let extendActions: [(id: String, title: String, seconds: Int)] = [
        ("extend-30", "Extend 30 Minutes", 30 * 60),
        ("extend-60", "Extend 1 Hour", 60 * 60),
    ]

    /// Must run before launch finishes so clicks on actions reach us.
    func registerActions() {
        center.delegate = self
        let actions = Self.extendActions.map {
            UNNotificationAction(identifier: $0.id, title: $0.title)
        }
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.endingSoonID, actions: actions, intentIdentifiers: []),
        ])
    }

    /// Best-effort authorization request. Repeat calls are cheap — the system
    /// only shows the prompt the first time. If the user denies we silently
    /// skip future notifications.
    func requestAuthorizationIfNeeded() {
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, error in
            if let error {
                self?.logger.error("notification authorization request failed: \(error.localizedDescription, privacy: .public)")
                return
            }
            self?.logger.info("notification authorization \(granted ? "granted" : "denied", privacy: .public)")
        }
    }

    func notifySessionEnded(_ end: SessionEnd) {
        let content = UNMutableNotificationContent()
        content.title = "Caffeinate session ended"
        content.body = Self.endedMessage(for: end)
        content.sound = .default
        post(content, id: UUID().uuidString)
    }

    func notifyEndingSoon() {
        let content = UNMutableNotificationContent()
        content.title = "Caffeinate session ending soon"
        content.body = "Your Mac can sleep again in about 5 minutes."
        content.categoryIdentifier = Self.endingSoonID
        post(content, id: Self.endingSoonID)
    }

    /// Removes the warning once it's out of date (session extended or over).
    func clearEndingSoon() {
        center.removeDeliveredNotifications(withIdentifiers: [Self.endingSoonID])
    }

    static func endedMessage(for end: SessionEnd) -> String {
        switch end.reason {
        case .finished:
            let args = end.config.flags.arguments.joined(separator: " ")
            return "Stopped \(args). Your Mac is free to sleep again."
        case .batteryLow(let percent):
            return "Battery is at \(percent)%. Your Mac is free to sleep again."
        case .unplugged:
            return "Your Mac was unplugged, so it's free to sleep again."
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let match = Self.extendActions.first(where: { $0.id == action }) {
                    self.onExtend?(match.seconds)
                }
            }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    private func post(_ content: UNNotificationContent, id: String) {
        let request = UNNotificationRequest(
            identifier: id,
            content: content,
            trigger: nil
        )
        center.add(request) { [weak self] error in
            if let error {
                self?.logger.error("failed to post notification: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
