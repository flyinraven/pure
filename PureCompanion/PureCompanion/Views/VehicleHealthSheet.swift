import SwiftUI

/// OEM NIU-inspired Vehicle Health Check sheet using restrained monochrome/slate surfaces
/// and a single semantic status ring.
struct VehicleHealthSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var scanProgress: Double = 0
    @State private var isScanning = false

    private var isConnected: Bool { coordinator.ble.connectionPhase == .ready }
    private var t: ScooterTelemetry { coordinator.ble.telemetry }
    private var p: ScooterBaseParams { coordinator.ble.baseParams }

    private var escHealthy: Bool {
        !isConnected || (t.escTemperatureC >= -10 && t.escTemperatureC < 75)
    }

    private var motorHealthy: Bool {
        !isConnected || (t.motorTemperatureC >= -10 && t.motorTemperatureC < 95)
    }

    private var batteryHealthy: Bool {
        !isConnected || coordinator.battery.truePercent > 10
    }

    private var linkHealthy: Bool {
        isConnected && coordinator.ble.hasMonitorData1 && coordinator.ble.hasMonitorData2
    }

    private var allHealthy: Bool {
        escHealthy && motorHealthy && batteryHealthy && linkHealthy
    }

    private var score: Int {
        guard isConnected else { return 0 }
        let checks = [escHealthy, motorHealthy, batteryHealthy, linkHealthy]
        let passed = checks.filter { $0 }.count
        return Int((Double(passed) / Double(checks.count) * 100.0).rounded())
    }

    private var statusAccent: Color {
        guard isConnected else { return AppTheme.disconnectedAccent }
        return allHealthy ? AppTheme.unlockedAccent : AppTheme.lockedAccent
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Diagnostic Ring Card
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .stroke(AppTheme.surfaceElevated, lineWidth: 10)

                            Circle()
                                .trim(from: 0, to: isConnected ? scanProgress * (Double(score) / 100.0) : 0)
                                .stroke(
                                    statusAccent,
                                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                                )
                                .rotationEffect(.degrees(-90))

                            VStack(spacing: 2) {
                                Text(isConnected ? "\(Int((Double(score) * scanProgress).rounded()))" : "--")
                                    .font(.system(size: 44, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.textPrimary)

                                Text(isScanning ? "CHECKING" : (isConnected ? (allHealthy ? "NOMINAL" : "ATTENTION") : "OFFLINE"))
                                    .font(.caption2.weight(.semibold))
                                    .tracking(1.1)
                                    .foregroundStyle(statusAccent)
                            }
                        }
                        .frame(width: 156, height: 156)
                        .padding(.top, 6)

                        VStack(spacing: 4) {
                            Text(isConnected ? (allHealthy ? "All Subsystems Nominal" : "Check Highlighted Subsystem") : "Connect Scooter to Run Check")
                                .font(.system(.headline, design: .rounded, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)

                            Text(String(format: "Odometer %.1f km · Reg0 0x%@", t.totalMileageKm, t.faultCodeHex))
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    .oemCard()

                    // Subsystem Rows
                    VStack(spacing: 0) {
                        subsystemRow(
                            icon: "cpu",
                            title: "Controller & ESC",
                            detail: isConnected ? "Temp \(t.escTemperatureC)°C · Reg0 0x\(t.faultCodeHex)" : "Awaiting telemetry",
                            ok: escHealthy,
                            isConnected: isConnected
                        )

                        Divider().overlay(AppTheme.border).padding(.leading, 44)

                        subsystemRow(
                            icon: "gearshape.2",
                            title: "Motor Drive",
                            detail: isConnected ? "Temp \(t.motorTemperatureC)°C · \(p.ridingMode.title) mode" : "Awaiting telemetry",
                            ok: motorHealthy,
                            isConnected: isConnected
                        )

                        Divider().overlay(AppTheme.border).padding(.leading, 44)

                        subsystemRow(
                            icon: "battery.100percent",
                            title: "Battery Pack",
                            detail: isConnected
                                ? String(format: "%.1f V · %d%% (%dS %d Wh)", t.voltage, coordinator.battery.truePercent, coordinator.battery.activeSpec.cellCount, Int(coordinator.battery.activeSpec.energyWh))
                                : "\(coordinator.battery.activeSpec.cellCount)S \(Int(coordinator.battery.activeSpec.energyWh)) Wh profile",
                            ok: batteryHealthy,
                            isConnected: isConnected
                        )

                        Divider().overlay(AppTheme.border).padding(.leading, 44)

                        subsystemRow(
                            icon: "antenna.radiowaves.left.and.right",
                            title: "BLE Link & Firmware",
                            detail: isConnected
                                ? "\(coordinator.ble.firmwareRevision ?? "ZYDTech") · \(coordinator.proximity.estimatedDistanceMeters.map { String(format: "~%.1f m", $0) } ?? "Synced")"
                                : "Disconnected",
                            ok: linkHealthy,
                            isConnected: isConnected
                        )
                    }
                    .oemCard()

                    Button {
                        runScanAnimation()
                    } label: {
                        Text(isScanning ? "Scanning…" : "Run Vehicle Check")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(AppTheme.surfaceElevated))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isScanning || !isConnected)
                    .opacity(isConnected ? 1.0 : 0.5)
                }
                .padding(16)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Vehicle Health")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                runScanAnimation()
            }
        }
    }

    private func subsystemRow(icon: String, title: String, detail: String, ok: Bool, isConnected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isConnected ? (ok ? AppTheme.unlockedAccent : AppTheme.lockedAccent) : AppTheme.textSecondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(detail)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textSecondary)
            }

            Spacer()

            Image(systemName: !isConnected ? "minus.circle" : (ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"))
                .font(.subheadline)
                .foregroundStyle(!isConnected ? AppTheme.textSecondary : (ok ? AppTheme.unlockedAccent : AppTheme.lockedAccent))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private func runScanAnimation() {
        scanProgress = 0
        isScanning = true
        HapticsService.shared.playDetent()
        withAnimation(.easeOut(duration: 0.85)) {
            scanProgress = 1.0
        }
        Task {
            try? await Task.sleep(for: .milliseconds(850))
            isScanning = false
            if isConnected {
                HapticsService.shared.playDetent()
            }
        }
    }
}
