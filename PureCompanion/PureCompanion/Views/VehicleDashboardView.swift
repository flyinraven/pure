import SwiftUI
import MapKit

struct VehicleDashboardView: View {
    @ObservedObject var coordinator: AppCoordinator
    let cockpitNamespace: Namespace.ID

    private var isConnected: Bool { coordinator.ble.connectionPhase == .ready }
    private var isLocked: Bool { coordinator.ble.baseParams.isLocked }
    private var accent: Color { AppTheme.stateAccent(isConnected: isConnected, isLocked: isLocked) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                topStatusBar

                vehicleHeroCard

                LockSlideControl(
                    isConnected: isConnected,
                    isLocked: isLocked,
                    isMoving: coordinator.ble.telemetry.speedKmh > 1.5,
                    onToggleLock: { targetLocked in
                        coordinator.toggleLockManually(toLocked: targetLocked)
                    }
                )

                pauseAutoLockPill

                threeMetricPills

                quickControlsCard

                lastParkedCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(AppTheme.background.ignoresSafeArea())
    }

    // MARK: - Top Connection Pill & Battery %

    private var topStatusBar: some View {
        HStack(spacing: 10) {
            Button {
                if coordinator.ble.connectionPhase.isActiveConnection {
                    coordinator.showingScannerSheet = true
                } else {
                    coordinator.ble.reconnectSavedPeripheralIfPossible()
                    coordinator.showingScannerSheet = true
                }
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(connectionDotColor)
                        .frame(width: 8, height: 8)

                    Text(coordinator.ble.connectedDeviceName ?? coordinator.ble.savedPeripheralName ?? "Pure Air 6 Ultra")
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    Text("·")
                        .foregroundStyle(AppTheme.textSecondary)

                    Text(coordinator.ble.connectionPhase.label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(AppTheme.surface)
                        .overlay(Capsule().strokeBorder(AppTheme.border, lineWidth: 1))
                )
            }
            .buttonStyle(.plain)

            Spacer()

            // Battery % pill
            HStack(spacing: 5) {
                Image(systemName: coordinator.battery.isLikelyCharging ? "bolt.fill" : batterySymbolName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(coordinator.battery.isLikelyCharging ? AppTheme.unlockedAccent : batteryColor)

                Text(isConnected ? "\(coordinator.battery.truePercent)%" : "--%")
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(AppTheme.surface)
                    .overlay(Capsule().strokeBorder(AppTheme.border, lineWidth: 1))
            )

            Button {
                coordinator.showingSettingsSheet = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(width: 34, height: 34)
                    .background(
                        Circle()
                            .fill(AppTheme.surface)
                            .overlay(Circle().strokeBorder(AppTheme.border, lineWidth: 1))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scooter Settings")
        }
    }

    // MARK: - Central Vector Scooter Card

    private var vehicleHeroCard: some View {
        VStack(spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(stateHeadline)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)

                    Text(stateSubtitle)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()

                Button {
                    coordinator.showingHealthSheet = true
                } label: {
                    Image(systemName: "checkmark.shield")
                        .font(.caption.weight(.semibold))
                        .padding(7)
                        .background(Circle().fill(AppTheme.surfaceElevated))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Vehicle Health Check")

                Button {
                    coordinator.openCockpitManually()
                } label: {
                    HStack(spacing: 5) {
                        Text(coordinator.ble.baseParams.ridingMode.shortCode)
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                        Image(systemName: "speedometer")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(accent.opacity(0.14)))
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .matchedGeometryEffect(id: "modeBadge", in: cockpitNamespace)
                .accessibilityLabel("Open Riding Cockpit")
            }

            ScooterVectorView(
                isConnected: isConnected,
                isLocked: isLocked,
                headlightOn: coordinator.ble.baseParams.headLightOn,
                speedKmh: coordinator.ble.telemetry.speedKmh
            )
            .frame(height: 158)

            if isConnected && coordinator.battery.isLikelyCharging {
                let target = coordinator.battery.targetChargePercent
                let pct = coordinator.battery.truePercent
                let progress = min(max(Double(pct) / Double(max(target, 1)), 0), 1)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Charging", systemImage: "bolt.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.unlockedAccent)
                        Spacer()
                        Text("\(pct)% / Target \(target)%")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(AppTheme.surfaceElevated)
                            Capsule()
                                .fill(AppTheme.unlockedAccent)
                                .frame(width: geo.size.width * progress)
                        }
                    }
                    .frame(height: 6)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppTheme.surfaceElevated.opacity(0.7)))
            }

            HStack {
                HStack(spacing: 6) {
                    Text("ODO")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text(isConnected ? String(format: "%.1f km", coordinator.ble.telemetry.totalMileageKm) : "-- km")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textPrimary)
                }

                Spacer()

                HStack(spacing: 6) {
                    Text("PACK")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text(isConnected ? String(format: "%.1f V", coordinator.ble.telemetry.voltage) : "46.8 V")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textPrimary)
                }
            }
        }
        .padding(18)
        .oemCard(cornerRadius: 24)
        .matchedGeometryEffect(id: "cockpitCard", in: cockpitNamespace)
    }

    // MARK: - Pause Auto-Lock (15 min) Pill

    private var pauseAutoLockPill: some View {
        HStack(spacing: 10) {
            Button {
                coordinator.togglePauseAutoLock()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: coordinator.proximity.isPaused ? "pause.circle.fill" : "timer")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(coordinator.proximity.isPaused ? AppTheme.lockedAccent : AppTheme.textSecondary)

                    if coordinator.proximity.isPaused {
                        Text("Paused · \(formattedDuration(coordinator.proximity.pauseRemainingSeconds))")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.lockedAccent)
                    } else {
                        Text("Pause Auto-Lock")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(
                    Capsule()
                        .fill(AppTheme.surface)
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    coordinator.proximity.isPaused ? AppTheme.lockedAccent.opacity(0.45) : AppTheme.border,
                                    lineWidth: 1
                                )
                        )
                )
            }
            .buttonStyle(.plain)

            Button {
                coordinator.triggerOvernightAutoOff()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "power")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text("Auto-Off (2m)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    Capsule()
                        .fill(AppTheme.surface)
                        .overlay(Capsule().strokeBorder(AppTheme.border, lineWidth: 1))
                )
            }
            .buttonStyle(.plain)
            .disabled(!coordinator.ble.canSendControl)
            .opacity(coordinator.ble.canSendControl ? 1.0 : 0.5)
        }
    }

    // MARK: - 3 Clean Metric Pills (Est. Range, Battery %, Proximity Zone)

    private var threeMetricPills: some View {
        HStack(spacing: 10) {
            metricPill(
                title: "EST. RANGE",
                value: isConnected ? String(format: "%.0f km", coordinator.battery.estimatedRangeKm) : "-- km",
                subtitle: "\(Int(coordinator.battery.activeSpec.energyWh)) Wh · \(coordinator.battery.activeSpec.cellCount)S",
                accent: AppTheme.textPrimary
            )

            metricPill(
                title: "BATTERY",
                value: isConnected ? "\(coordinator.battery.truePercent)%" : "--%",
                subtitle: coordinator.battery.isLikelyCharging
                    ? "Charging · Target \(coordinator.battery.targetChargePercent)%"
                    : (isConnected ? String(format: "%.1f V OCV", coordinator.battery.restingVoltage) : "Target \(coordinator.battery.targetChargePercent)%"),
                accent: isConnected ? batteryColor : AppTheme.textPrimary
            )

            Button {
                coordinator.showingCalibrationSheet = true
            } label: {
                metricPill(
                    title: "PROXIMITY",
                    value: coordinator.proximity.estimatedDistanceMeters.map { String(format: "~%.1f m", $0) } ?? "-- m",
                    subtitle: coordinator.proximity.isEnabled ? coordinator.proximity.currentZone.rawValue : "Auto Off",
                    accent: proximityColor
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func metricPill(title: String, value: String, subtitle: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .tracking(0.5)

            Text(value)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(subtitle)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .oemCard(cornerRadius: 16)
    }

    // MARK: - Quick Toggles (Headlight & Riding Mode)

    private var quickControlsCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Button {
                    coordinator.toggleHeadlight()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: coordinator.ble.baseParams.headLightOn ? "lightbulb.max.fill" : "lightbulb")
                            .font(.subheadline.weight(.semibold))
                        Text("Headlight")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(coordinator.ble.baseParams.headLightOn ? "ON" : "OFF")
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(coordinator.ble.baseParams.headLightOn && isConnected ? accent.opacity(0.16) : AppTheme.surfaceElevated)
                    )
                    .foregroundStyle(coordinator.ble.baseParams.headLightOn && isConnected ? accent : AppTheme.textPrimary)
                }
                .buttonStyle(.plain)
                .disabled(!coordinator.ble.canSendControl)
                .opacity(coordinator.ble.canSendControl ? 1.0 : 0.55)

                Button {
                    coordinator.locateScooter()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "light.beacon.max")
                            .font(.subheadline.weight(.semibold))
                        Text("Locate")
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(AppTheme.surfaceElevated)
                    )
                    .foregroundStyle(AppTheme.textPrimary)
                }
                .buttonStyle(.plain)
                .disabled(!coordinator.ble.canSendControl)
                .opacity(coordinator.ble.canSendControl ? 1.0 : 0.55)
            }

            // Riding Mode Segmented Selector
            VStack(alignment: .leading, spacing: 8) {
                Text("RIDING MODE")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .tracking(0.6)

                HStack(spacing: 8) {
                    ForEach(RidingMode.primaryModes) { mode in
                        let selected = coordinator.ble.baseParams.ridingMode == mode
                        Button {
                            coordinator.selectRidingMode(mode)
                        } label: {
                            VStack(spacing: 2) {
                                Text(mode.title)
                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                Text("\(speedLimitForMode(mode)) km/h")
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .opacity(0.75)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(selected && isConnected ? accent.opacity(0.18) : AppTheme.surfaceElevated)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(selected && isConnected ? accent.opacity(0.55) : Color.clear, lineWidth: 1)
                                    )
                            )
                            .foregroundStyle(selected && isConnected ? accent : AppTheme.textPrimary)
                        }
                        .buttonStyle(.plain)
                        .disabled(!coordinator.ble.canSendControl)
                    }
                }
                .opacity(coordinator.ble.canSendControl ? 1.0 : 0.55)
            }
        }
        .padding(16)
        .oemCard()
    }

    // MARK: - Compact Apple Maps "Last Parked" Card

    private var lastParkedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("LAST PARKED")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .tracking(0.6)

                    if let parked = coordinator.locationTrips.lastParked {
                        Text(parked.addressHint ?? String(format: "%.5f, %.5f", parked.coordinate.latitude, parked.coordinate.longitude))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                    } else {
                        Text("No parked pin yet")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                Spacer()

                if let parked = coordinator.locationTrips.lastParked {
                    Text(parked.timestamp, style: .relative)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            if let parked = coordinator.locationTrips.lastParked {
                let coord = parked.coordinate.clCoordinate
                let region = MKCoordinateRegion(
                    center: coord,
                    span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004)
                )

                Map(position: .constant(.region(region)), interactionModes: []) {
                    Annotation("Pure Air 6 Ultra", coordinate: coord) {
                        ZStack {
                            Circle()
                                .fill(AppTheme.lockedAccent)
                                .frame(width: 24, height: 24)
                            Image(systemName: "lock.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .frame(height: 126)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(AppTheme.border, lineWidth: 1)
                )

                HStack(spacing: 10) {
                    Button {
                        coordinator.locationTrips.openWalkingDirectionsToParked()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "figure.walk")
                                .font(.subheadline.weight(.semibold))
                            Text("Walk")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(AppTheme.surfaceElevated)
                        )
                        .foregroundStyle(AppTheme.textPrimary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        openFindMyApp()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "location.viewfinder")
                                .font(.subheadline.weight(.semibold))
                            Text("Find My")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(AppTheme.surfaceElevated)
                        )
                        .foregroundStyle(AppTheme.textPrimary)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Button {
                    coordinator.locationTrips.requestPermissions()
                    coordinator.locationTrips.refreshOneShotLocation()
                } label: {
                    Text("Enable Location to Pin Parked Scooter")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppTheme.surfaceElevated))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .oemCard()
    }

    // MARK: - Computed Helpers

    private var stateHeadline: String {
        guard isConnected else { return "Standby" }
        return isLocked ? "Locked & Guarded" : "Unlocked & Ready"
    }

    private var stateSubtitle: String {
        guard isConnected else {
            return coordinator.ble.savedPeripheralUUID == nil
                ? "Tap top pill to pair your Pure Air 6 Ultra"
                : "Searching or awaiting proximity wake-up"
        }
        let tripKm = coordinator.ble.telemetry.tripMileageKm
        let escTemp = coordinator.ble.telemetry.escTemperatureC
        return String(format: "Trip %.1f km · ESC %d°C", tripKm, escTemp)
    }

    private var connectionDotColor: Color {
        switch coordinator.ble.connectionPhase {
        case .ready:
            return accent
        case .scanning, .connecting, .authenticating, .initializingMonitor:
            return AppTheme.lockedAccent
        case .authFailed:
            return .red
        case .disconnected:
            return AppTheme.disconnectedAccent
        }
    }

    private var batteryColor: Color {
        let pct = coordinator.battery.truePercent
        if pct <= 18 { return .red }
        if pct <= 35 { return AppTheme.lockedAccent }
        return AppTheme.unlockedAccent
    }

    private var batterySymbolName: String {
        let pct = coordinator.battery.truePercent
        switch pct {
        case 80...100: return "battery.100percent"
        case 55..<80: return "battery.75percent"
        case 30..<55: return "battery.50percent"
        case 12..<30: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private var proximityColor: Color {
        switch coordinator.proximity.currentZone {
        case .unlock: return AppTheme.unlockedAccent
        case .lock: return AppTheme.lockedAccent
        case .neutral, .unavailable: return AppTheme.textPrimary
        }
    }

    private func speedLimitForMode(_ mode: RidingMode) -> Int {
        switch mode {
        case .pedestrian: return Int(coordinator.ble.baseParams.limitMode1)
        case .eco: return Int(coordinator.ble.baseParams.limitMode2)
        case .sport: return Int(coordinator.ble.baseParams.limitMode3)
        case .walking: return Int(coordinator.ble.baseParams.limitCruise)
        }
    }

    private func formattedDuration(_ totalSeconds: Int) -> String {
        let m = totalSeconds / 60
        let s = totalSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    private func openFindMyApp() {
        if let url = URL(string: "findmy://") {
            UIApplication.shared.open(url) { success in
                if !success, let fallback = URL(string: "fmip1://") {
                    UIApplication.shared.open(fallback)
                }
            }
        }
    }
}
