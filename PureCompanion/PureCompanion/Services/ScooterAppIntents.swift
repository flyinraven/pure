import Foundation
import AppIntents

struct LockScooterIntent: AppIntent {
    static var title: LocalizedStringResource = "Lock Pure Scooter"
    static var description = IntentDescription("Locks your Pure Air 6 Ultra via Bluetooth.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let coordinator = AppCoordinator.shared, coordinator.ble.canSendControl else {
            return .result(dialog: "Pure Air 6 Ultra is not connected. Open Pure Companion near your scooter.")
        }
        coordinator.toggleLockManually(toLocked: true)
        return .result(dialog: "Locked Pure Air 6 Ultra.")
    }
}

struct UnlockScooterIntent: AppIntent {
    static var title: LocalizedStringResource = "Unlock Pure Scooter"
    static var description = IntentDescription("Unlocks your Pure Air 6 Ultra via Bluetooth.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let coordinator = AppCoordinator.shared, coordinator.ble.canSendControl else {
            return .result(dialog: "Pure Air 6 Ultra is not connected. Open Pure Companion near your scooter.")
        }
        coordinator.toggleLockManually(toLocked: false)
        return .result(dialog: "Unlocked Pure Air 6 Ultra.")
    }
}

struct ScooterBatteryIntent: AppIntent {
    static var title: LocalizedStringResource = "Check Pure Scooter Battery"
    static var description = IntentDescription("Reads battery percentage and estimated range from your Pure Air 6 Ultra.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let coordinator = AppCoordinator.shared, coordinator.ble.connectionPhase == .ready else {
            return .result(dialog: "Pure Air 6 Ultra is currently disconnected.")
        }
        let pct = coordinator.battery.truePercent
        let range = Int(coordinator.battery.estimatedRangeKm.rounded())
        let status = coordinator.ble.baseParams.isLocked ? "locked" : "unlocked"
        return .result(dialog: "Your Pure Air 6 Ultra is at \(pct)% (\(range) km estimated range) and \(status).")
    }
}

struct PureShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LockScooterIntent(),
            phrases: [
                "Lock my scooter with \(.applicationName)",
                "Lock Pure scooter with \(.applicationName)"
            ],
            shortTitle: "Lock Scooter",
            systemImageName: "lock.fill"
        )
        AppShortcut(
            intent: UnlockScooterIntent(),
            phrases: [
                "Unlock my scooter with \(.applicationName)",
                "Unlock Pure scooter with \(.applicationName)"
            ],
            shortTitle: "Unlock Scooter",
            systemImageName: "lock.open.fill"
        )
        AppShortcut(
            intent: ScooterBatteryIntent(),
            phrases: [
                "Check scooter battery in \(.applicationName)",
                "How much battery on my Pure scooter in \(.applicationName)"
            ],
            shortTitle: "Scooter Battery",
            systemImageName: "battery.100percent"
        )
    }
}
