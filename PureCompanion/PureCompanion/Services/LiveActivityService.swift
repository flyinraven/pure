import Foundation
import ActivityKit

@MainActor
final class LiveActivityService {
    static let shared = LiveActivityService()

    private var currentActivity: Activity<ScooterActivityAttributes>?
    private var lastUpdateDate: Date = .distantPast

    private init() {}

    func sync(
        scooterName: String,
        isConnected: Bool,
        batteryPercent: Int,
        estimatedRangeKm: Double,
        speedKmh: Double,
        isLocked: Bool,
        isCharging: Bool,
        modeCode: String,
        targetChargePercent: Int
    ) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        guard isConnected else {
            endAll()
            return
        }

        let state = ScooterActivityAttributes.ContentState(
            batteryPercent: batteryPercent,
            estimatedRangeKm: estimatedRangeKm,
            speedKmh: speedKmh,
            isLocked: isLocked,
            isCharging: isCharging,
            modeCode: modeCode,
            targetChargePercent: targetChargePercent
        )

        if let activity = currentActivity {
            let now = Date()
            guard now.timeIntervalSince(lastUpdateDate) >= 2.0 else { return }
            lastUpdateDate = now
            Task {
                await activity.update(.init(state: state, staleDate: now.addingTimeInterval(30)))
            }
        } else {
            let attributes = ScooterActivityAttributes(scooterName: scooterName)
            do {
                let activity = try Activity.request(
                    attributes: attributes,
                    content: .init(state: state, staleDate: Date().addingTimeInterval(30)),
                    pushType: nil
                )
                currentActivity = activity
                lastUpdateDate = Date()
            } catch {
                // Live Activity unavailable or declined
            }
        }
    }

    func endAll() {
        guard let activity = currentActivity else { return }
        currentActivity = nil
        Task {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
