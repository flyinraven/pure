import ActivityKit
import WidgetKit
import SwiftUI

struct PureCompanionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScooterActivityAttributes.self) { context in
            let accent = context.state.isLocked ? Color.orange : Color.green
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(accent)
                            .frame(width: 8, height: 8)
                        Text(context.attributes.scooterName)
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        Text(context.state.isCharging ? "CHARGING" : (context.state.isLocked ? "LOCKED" : context.state.modeCode))
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accent.opacity(0.18)))
                            .foregroundStyle(accent)
                    }

                    if context.state.isCharging {
                        Text("Target \(context.state.targetChargePercent)% · \(Int(context.state.estimatedRangeKm.rounded())) km range")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        Text(String(format: "%.1f km/h · %d km range", context.state.speedKmh, Int(context.state.estimatedRangeKm.rounded())))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(context.state.batteryPercent)%")
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .monospacedDigit()
                    Text("BATTERY")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .activityBackgroundTint(Color(red: 0.05, green: 0.06, blue: 0.07))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let accent = context.state.isLocked ? Color.orange : Color.green
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.isLocked ? "Locked" : context.state.modeCode, systemImage: context.state.isLocked ? "lock.fill" : "scooter")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.batteryPercent)%")
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        if context.state.isCharging {
                            Text("Charging toward \(context.state.targetChargePercent)%")
                        } else {
                            Text(String(format: "%.1f km/h", context.state.speedKmh))
                        }
                        Spacer()
                        Text("\(Int(context.state.estimatedRangeKm.rounded())) km range")
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: context.state.isCharging ? "bolt.fill" : (context.state.isLocked ? "lock.fill" : "scooter"))
                    .foregroundStyle(accent)
            } compactTrailing: {
                Text("\(context.state.batteryPercent)%")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
            } minimal: {
                Image(systemName: context.state.isLocked ? "lock.fill" : "scooter")
                    .foregroundStyle(accent)
            }
        }
    }
}
