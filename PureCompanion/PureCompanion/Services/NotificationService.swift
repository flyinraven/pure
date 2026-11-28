import Foundation
import UserNotifications

@MainActor
final class NotificationService {
    static let shared = NotificationService()

    private init() {}

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func sendTargetChargeNotification(percent: Int, voltage: Double) {
        let content = UNMutableNotificationContent()
        content.title = "Pure Air 6 Ultra Charge Target Reached"
        content.body = String(format: "Battery reached %d%% (%.1f V). Unplug to preserve long-term cell health.", percent, voltage)
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "pure.charge.target.\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    func sendProximityNotification(locked: Bool) {
        let content = UNMutableNotificationContent()
        content.title = locked ? "Scooter Auto-Locked" : "Scooter Auto-Unlocked"
        content.body = locked
            ? "Walk-away threshold reached. Scooter locked and parked location pinned."
            : "Welcome back. Scooter unlocked and ready to ride."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "pure.proximity.\(locked ? "lock" : "unlock")",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
