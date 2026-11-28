import SwiftUI

/// High-contrast, distraction-free riding speedometer cockpit.
/// Auto-activates when speed > 2 km/h (with `isIdleTimerDisabled = true`).
struct RidingCockpitView: View {
    @ObservedObject var coordinator: AppCoordinator
    let cockpitNamespace: Namespace.ID

    private var telemetry: ScooterTelemetry { coordinator.ble.telemetry }
    private var params: ScooterBaseParams { coordinator.ble.baseParams }

    private var unitLabel: String {
        params.imperialUnits ? "mph" : "km/h"
    }

    private var displayedSpeed: Double {
        params.imperialUnits ? telemetry.speedKmh * 0.621371 : telemetry.speedKmh
    }

    private var accent: Color { AppTheme.unlockedAccent }

    /// Instantaneous voltage sag ratio compared to resting OCV
    private var sagVolts: Double {
        max(0, coordinator.battery.restingVoltage - telemetry.voltage)
    }

    private var voltageFillFraction: Double {
        let spec = coordinator.battery.activeSpec
        let span = max(1.0, spec.fullVoltage - spec.emptyVoltage)
        return min(max((telemetry.voltage - spec.emptyVoltage) / span, 0.0), 1.0)
    }

    var body: some View {
        ZStack {
            AppTheme.background.ignoresSafeArea()

            VStack(spacing: 24) {
                // Top Cockpit Bar
                HStack {
                    Button {
                        coordinator.exitCockpitManually()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.bold))
                            Text("Dashboard")
                                .font(.subheadline.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(AppTheme.surfaceElevated))
                        .foregroundStyle(AppTheme.textPrimary)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    // Active Mode Badge (matchedGeometryEffect)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(accent)
                            .frame(width: 7, height: 7)
                        Text(params.ridingMode.title.uppercased())
                            .font(.caption.weight(.bold))
                            .tracking(0.8)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(accent.opacity(0.16)))
                    .foregroundStyle(accent)
                    .matchedGeometryEffect(id: "modeBadge", in: cockpitNamespace)
                }

                Spacer()

                // Oversized Tabular Speedometer
                VStack(spacing: 6) {
                    Text(String(format: "%.1f", displayedSpeed))
                        .font(.system(size: 96, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textPrimary)
                        .contentTransition(.numericText())

                    Text(unitLabel.uppercased())
                        .font(.system(.headline, design: .rounded, weight: .semibold))
                        .tracking(2.0)
                        .foregroundStyle(AppTheme.textSecondary)
                }

                // Compact Live Trip & Power Strip
                HStack(spacing: 28) {
                    cockpitStat(
                        label: "TRIP",
                        value: String(format: "%.1f km", max(telemetry.tripMileageKm, coordinator.locationTrips.activeTripDistanceKm))
                    )
                    cockpitStat(
                        label: "POWER",
                        value: String(format: "%.0f W", telemetry.powerWatts)
                    )
                    cockpitStat(
                        label: "RANGE",
                        value: String(format: "%.0f km", coordinator.battery.estimatedRangeKm)
                    )
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 20)
                .oemCard(cornerRadius: 18)

                Spacer()

                // Minimal Real-Time Voltage-Sag Bar
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("PACK VOLTAGE & SAG")
                            .font(.caption2.weight(.semibold))
                            .tracking(0.8)
                            .foregroundStyle(AppTheme.textSecondary)

                        Spacer()

                        Text(String(format: "%.1f V · Sag -%.1f V · %d%%", telemetry.voltage, sagVolts, coordinator.battery.truePercent))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textPrimary)
                    }

                    GeometryReader { geo in
                        let w = geo.size.width
                        let fillW = max(6, w * voltageFillFraction)
                        let sagColor: Color = sagVolts > 2.8 ? AppTheme.lockedAccent : accent

                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(AppTheme.surfaceElevated)

                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(sagColor)
                                .frame(width: fillW)
                                .animation(.easeOut(duration: 0.2), value: fillW)
                        }
                    }
                    .frame(height: 12)
                }
                .padding(18)
                .oemCard(cornerRadius: 20)
            }
            .padding(20)
            .matchedGeometryEffect(id: "cockpitCard", in: cockpitNamespace)
        }
    }

    private func cockpitStat(label: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .tracking(0.7)
                .foregroundStyle(AppTheme.textSecondary)
            Text(value)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary)
        }
    }
}
