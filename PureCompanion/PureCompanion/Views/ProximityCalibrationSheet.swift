import SwiftUI

/// Interactive RSSI calibration sheet with live smoothed dBm meter and
/// two draggable threshold markers (Lock Zone & Unlock Zone).
struct ProximityCalibrationSheet: View {
    @ObservedObject var proximity: ProximityEngine
    let isConnected: Bool
    @Environment(\.dismiss) private var dismiss

    private let minDbm: Double = -100
    private let maxDbm: Double = -35

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Live RSSI Header
                    VStack(spacing: 8) {
                        HStack {
                            Text("LIVE SIGNAL")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .tracking(0.8)
                            Spacer()
                            Text(proximity.currentZone.rawValue)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(zoneColor.opacity(0.16)))
                                .foregroundStyle(zoneColor)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if let avg = proximity.smoothedRSSI {
                                Text(String(format: "%.1f", avg))
                                    .font(.system(size: 46, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("dBm avg")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.textSecondary)
                            } else {
                                Text("--")
                                    .font(.system(size: 46, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.textSecondary)
                                Text(isConnected ? "Sampling RSSI…" : "Connect scooter to calibrate")
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            Spacer()
                            if let raw = proximity.rawRSSI {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("RAW")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Text("\(raw) dBm")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textPrimary)
                                }
                            }
                        }
                    }
                    .padding(18)
                    .oemCard()

                    // Interactive Horizontal RSSI Signal Meter & Draggable Thresholds
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Drag Lock & Unlock Markers")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)

                        GeometryReader { geo in
                            let width = max(1, geo.size.width)
                            let lockX = xPosition(for: proximity.lockThresholdDbm, width: width)
                            let unlockX = xPosition(for: proximity.unlockThresholdDbm, width: width)

                            ZStack(alignment: .leading) {
                                // Track zones: Far (-100..Lock) Amber | Hold (Lock..Unlock) Neutral | Near (Unlock..-35) Emerald
                                HStack(spacing: 0) {
                                    Rectangle()
                                        .fill(AppTheme.lockedAccent.opacity(0.32))
                                        .frame(width: max(0, lockX))
                                    Rectangle()
                                        .fill(AppTheme.surfaceElevated)
                                        .frame(width: max(0, unlockX - lockX))
                                    Rectangle()
                                        .fill(AppTheme.unlockedAccent.opacity(0.32))
                                        .frame(width: max(0, width - unlockX))
                                }
                                .frame(height: 22)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(AppTheme.border, lineWidth: 1)
                                )

                                // Live RSSI needle
                                if let avg = proximity.smoothedRSSI {
                                    let needleX = xPosition(for: avg, width: width)
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(AppTheme.textPrimary)
                                        .frame(width: 3.5, height: 34)
                                        .position(x: needleX, y: 36)
                                        .animation(.easeOut(duration: 0.25), value: avg)
                                }

                                // Lock marker handle (Amber)
                                markerHandle(
                                    label: "\(Int(proximity.lockThresholdDbm))",
                                    color: AppTheme.lockedAccent,
                                    isTop: true
                                )
                                .position(x: lockX, y: 12)
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            let dbm = dbmValue(for: value.location.x, width: width)
                                            let next = min(dbm, proximity.unlockThresholdDbm - 6)
                                            if Int(next.rounded()) != Int(proximity.lockThresholdDbm.rounded()) {
                                                HapticsService.shared.playDetent()
                                            }
                                            proximity.lockThresholdDbm = next.rounded()
                                        }
                                )

                                // Unlock marker handle (Emerald)
                                markerHandle(
                                    label: "\(Int(proximity.unlockThresholdDbm))",
                                    color: AppTheme.unlockedAccent,
                                    isTop: false
                                )
                                .position(x: unlockX, y: 60)
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            let dbm = dbmValue(for: value.location.x, width: width)
                                            let next = max(dbm, proximity.lockThresholdDbm + 6)
                                            if Int(next.rounded()) != Int(proximity.unlockThresholdDbm.rounded()) {
                                                HapticsService.shared.playDetent()
                                            }
                                            proximity.unlockThresholdDbm = next.rounded()
                                        }
                                )
                            }
                        }
                        .frame(height: 76)

                        HStack {
                            Text("-100 dBm (Far)")
                            Spacer()
                            Text("-35 dBm (Next to deck)")
                        }
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)

                        Divider().overlay(AppTheme.border)

                        HStack(spacing: 12) {
                            thresholdPill(
                                title: "Auto-Lock Below",
                                value: "\(Int(proximity.lockThresholdDbm)) dBm",
                                color: AppTheme.lockedAccent
                            )
                            thresholdPill(
                                title: "Auto-Unlock Above",
                                value: "\(Int(proximity.unlockThresholdDbm)) dBm",
                                color: AppTheme.unlockedAccent
                            )
                        }
                    }
                    .padding(18)
                    .oemCard()

                    // Automation Rules Card
                    VStack(spacing: 14) {
                        Toggle(isOn: $proximity.isEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Hands-Free Proximity")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("3 consecutive readings · 10s hysteresis cooldown")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.unlockedAccent)

                        if proximity.cooldownRemainingSeconds > 0 {
                            HStack {
                                Text("Hysteresis Cooldown")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                Spacer()
                                Text("\(proximity.cooldownRemainingSeconds)s")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.lockedAccent)
                            }
                        }

                        Button {
                            proximity.lockThresholdDbm = -78
                            proximity.unlockThresholdDbm = -62
                            HapticsService.shared.playDetent()
                        } label: {
                            Text("Reset to Default (-78 / -62 dBm)")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppTheme.surfaceElevated))
                                .foregroundStyle(AppTheme.textPrimary)
                        }
                    }
                    .padding(18)
                    .oemCard()
                }
                .padding(16)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Proximity Calibration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var zoneColor: Color {
        switch proximity.currentZone {
        case .unlock: return AppTheme.unlockedAccent
        case .lock: return AppTheme.lockedAccent
        case .neutral, .unavailable: return AppTheme.textSecondary
        }
    }

    private func markerHandle(label: String, color: Color, isTop: Bool) -> some View {
        VStack(spacing: 2) {
            if isTop {
                Text(label)
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(color))
                    .foregroundStyle(.white)
                Circle()
                    .fill(color)
                    .frame(width: 10, height: 10)
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 10, height: 10)
                Text(label)
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(color))
                    .foregroundStyle(.white)
            }
        }
    }

    private func thresholdPill(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(AppTheme.textSecondary)
            Text(value)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppTheme.surfaceElevated))
    }

    private func xPosition(for dbm: Double, width: CGFloat) -> CGFloat {
        let clamped = min(max(dbm, minDbm), maxDbm)
        let ratio = (clamped - minDbm) / (maxDbm - minDbm)
        return min(max(14, ratio * (width - 28) + 14), width - 14)
    }

    private func dbmValue(for x: CGFloat, width: CGFloat) -> Double {
        let clampedX = min(max(x, 14), width - 14)
        let ratio = (clampedX - 14) / max(1, width - 28)
        return minDbm + ratio * (maxDbm - minDbm)
    }
}
