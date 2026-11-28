import Foundation
import ActivityKit

struct ScooterActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var batteryPercent: Int
        var estimatedRangeKm: Double
        var speedKmh: Double
        var isLocked: Bool
        var isCharging: Bool
        var modeCode: String
        var targetChargePercent: Int
    }

    var scooterName: String
}
