import SwiftUI

/// Interactive distance-based proximity calibration sheet with live estimated
/// meters readout and draggable Unlock / Lock distance markers.
struct ProximityCalibrationSheet: View {
    @ObservedObject var proximity: ProximityEngine
    let isConnected: Bool
    @Environment(\.dismiss) private var dismiss

    private let minMeters: Double = 0.5
    private let maxMeters: Double = 15.0
    private let minSeparationMeters: Double = 1.0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Live Distance Header
                    VStack(spacing: 8) {
                        HStack {
                            Text("ESTIMATED DISTANCE")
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
                            if let meters = proximity.estimatedDistanceMeters {
                                Text(String(format: "%.1f", meters))
                                    .font(.system(size: 46, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("m away")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.textSecondary)
                            } else {
                                Text("--")
                                    .font(.system(size: 46, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.textSecondary)
                                Text(isConnected ? "Measuring…" : "Connect scooter to calibrate")
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            Spacer()
                        }
                    }
                    .padding(18)
                    .oemCard()

                    // Interactive Horizontal Distance Meter & Draggable Thresholds
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Drag Unlock & Lock Distances")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)

                        HStack(spacing: 8) {
                            presetPill(title: "Tight", subtitle: "1.0 / 3.0 m", unlock: 1.0, lock: 3.0)
                            presetPill(title: "Balanced", subtitle: "1.5 / 6.0 m", unlock: 1.5, lock: 6.0)
                            presetPill(title: "Wide", subtitle: "2.0 / 9.0 m", unlock: 2.0, lock: 9.0)
                        }

                        GeometryReader { geo in
                            let width = max(1, geo.size.width)
                            let unlockM = clampedMeters(proximity.unlockDistanceMeters)
                            let lockM = clampedMeters(proximity.lockDistanceMeters)
                            let unlockX = xPosition(for: unlockM, width: width)
                            let lockX = xPosition(for: lockM, width: width)

                            ZStack(alignment: .leading) {
                                // Track zones: Near (0.5m..Unlock) Emerald | Hold (Unlock..Lock) Neutral | Far (Lock..15m) Amber
                                HStack(spacing: 0) {
                                    Rectangle()
                                        .fill(AppTheme.unlockedAccent.opacity(0.32))
                                        .frame(width: max(0, unlockX))
                                    Rectangle()
                                        .fill(AppTheme.surfaceElevated)
                                        .frame(width: max(0, lockX - unlockX))
                                    Rectangle()
                                        .fill(AppTheme.lockedAccent.opacity(0.32))
                                        .frame(width: max(0, width - lockX))
                                }
                                .frame(height: 22)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(AppTheme.border, lineWidth: 1)
                                )

                                // Live distance needle
                                if let meters = proximity.estimatedDistanceMeters {
                                    let needleX = xPosition(for: meters, width: width)
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(AppTheme.textPrimary)
                                        .frame(width: 3.5, height: 34)
                                        .position(x: needleX, y: 36)
                                        .animation(.easeOut(duration: 0.25), value: meters)
                                }

                                // Unlock marker handle (Emerald)
                                markerHandle(
                                    label: formatMeters(unlockM),
                                    color: AppTheme.unlockedAccent,
                                    isTop: false
                                )
                                .position(x: unlockX, y: 60)
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            let raw = metersValue(for: value.location.x, width: width)
                                            let snapped = snapHalfMeter(raw)
                                            let next = min(max(minMeters, snapped), lockM - minSeparationMeters)
                                            if abs(next - unlockM) >= 0.25 {
                                                HapticsService.shared.playDetent()
                                            }
                                            proximity.unlockDistanceMeters = next
                                        }
                                )

                                // Lock marker handle (Amber)
                                markerHandle(
                                    label: formatMeters(lockM),
                                    color: AppTheme.lockedAccent,
                                    isTop: true
                                )
                                .position(x: lockX, y: 12)
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            let raw = metersValue(for: value.location.x, width: width)
                                            let snapped = snapHalfMeter(raw)
                                            let next = max(min(maxMeters, snapped), unlockM + minSeparationMeters)
                                            if abs(next - lockM) >= 0.25 {
                                                HapticsService.shared.playDetent()
                                            }
                                            proximity.lockDistanceMeters = next
                                        }
                                )
                            }
                        }
                        .frame(height: 76)

                        HStack {
                            Text("0.5 m (Next to deck)")
                            Spacer()
                            Text("15 m (Far)")
                        }
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)

                        Divider().overlay(AppTheme.border)

                        HStack(spacing: 12) {
                            thresholdPill(
                                title: "Auto-Unlock Within",
                                value: formatMeters(proximity.unlockDistanceMeters),
                                color: AppTheme.unlockedAccent
                            )
                            thresholdPill(
                                title: "Auto-Lock Beyond",
                                value: formatMeters(proximity.lockDistanceMeters),
                                color: AppTheme.lockedAccent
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
                                Text("Approximate Bluetooth range · 10s cooldown")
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
                            proximity.unlockDistanceMeters = 1.5
                            proximity.lockDistanceMeters = 6.0
                            HapticsService.shared.playDetent()
                        } label: {
                            Text("Reset to Default (1.5 m / 6.0 m)")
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
            .navigationTitle("Proximity Distance")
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

    private func clampedMeters(_ meters: Double) -> Double {
        min(max(meters, minMeters), maxMeters)
    }

    private func snapHalfMeter(_ meters: Double) -> Double {
        (meters * 2.0).rounded() / 2.0
    }

    private func formatMeters(_ meters: Double) -> String {
        String(format: "%.1f m", clampedMeters(meters))
    }

    private func presetPill(title: String, subtitle: String, unlock: Double, lock: Double) -> some View {
        let isSelected = abs(proximity.unlockDistanceMeters - unlock) < 0.35
            && abs(proximity.lockDistanceMeters - lock) < 0.35
        return Button {
            proximity.unlockDistanceMeters = unlock
            proximity.lockDistanceMeters = lock
            HapticsService.shared.playDetent()
        } label: {
            VStack(spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(subtitle)
                    .font(.caption2)
                    .monospacedDigit()
                    .opacity(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? AppTheme.unlockedAccent.opacity(0.16) : AppTheme.surfaceElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isSelected ? AppTheme.unlockedAccent.opacity(0.55) : Color.clear, lineWidth: 1)
                    )
            )
            .foregroundStyle(isSelected ? AppTheme.unlockedAccent : AppTheme.textPrimary)
        }
        .buttonStyle(.plain)
    }

    private func xPosition(for meters: Double, width: CGFloat) -> CGFloat {
        let clamped = clampedMeters(meters)
        let ratio = (clamped - minMeters) / (maxMeters - minMeters)
        return min(max(14, ratio * (width - 28) + 14), width - 14)
    }

    private func metersValue(for x: CGFloat, width: CGFloat) -> Double {
        let clampedX = min(max(x, 14), width - 14)
        let ratio = (clampedX - 14) / max(1, width - 28)
        return minMeters + ratio * (maxMeters - minMeters)
    }
}
