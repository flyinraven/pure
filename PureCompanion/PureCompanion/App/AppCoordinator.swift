import Foundation
import Combine
import UIKit

@MainActor
final class AppCoordinator: ObservableObject {
    static weak var shared: AppCoordinator?

    var ble = ScooterBLEManager()
    var proximity = ProximityEngine()
    var battery = BatteryEstimator()
    var locationTrips = LocationAndTripManager()

    @Published var isCockpitActive = false
    @Published var showingScannerSheet = false
    @Published var showingCalibrationSheet = false
    @Published var showingSettingsSheet = false
    @Published var showingHealthSheet = false

    private var cancellables = Set<AnyCancellable>()
    private var cockpitExitTask: Task<Void, Never>?
    private var manualCockpitOverride = false

    init() {
        Self.shared = self
        locationTrips.attachBatteryEstimator(battery)
        bindPipelines()
        NotificationService.shared.requestAuthorization()
    }

    private func bindPipelines() {
        // Forward BLE child object updates so root views stay reactive
        ble.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        proximity.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        battery.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        locationTrips.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)

        ble.onRSSIReading = { [weak self] rssi in
            self?.proximity.ingestRSSI(rssi)
        }

        ble.onTelemetryUpdate = { [weak self] telemetry, params in
            guard let self else { return }
            self.battery.ingest(telemetry: telemetry)
            self.proximity.updateConnectionState(
                connected: self.ble.connectionPhase == .ready,
                locked: params.isLocked,
                speedKmh: telemetry.speedKmh
            )
            self.locationTrips.ingestTelemetry(
                telemetry,
                params: params,
                batteryPercent: self.battery.truePercent
            )
            self.evaluateCockpitTransition(speedKmh: telemetry.speedKmh)
            LiveActivityService.shared.sync(
                scooterName: self.ble.connectedDeviceName ?? "Pure Air 6 Ultra",
                isConnected: self.ble.connectionPhase == .ready,
                batteryPercent: self.battery.truePercent,
                estimatedRangeKm: self.battery.estimatedRangeKm,
                speedKmh: telemetry.speedKmh,
                isLocked: params.isLocked,
                isCharging: self.battery.isLikelyCharging,
                modeCode: params.ridingMode.shortCode,
                targetChargePercent: self.battery.targetChargePercent
            )
        }

        ble.onLockStateChanged = { [weak self] isLocked, _ in
            guard let self else { return }
            if isLocked {
                self.locationTrips.pinParkedLocationNow()
            }
        }

        ble.$connectionPhase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in
                guard let self else { return }
                let ready = (phase == .ready)
                self.proximity.updateConnectionState(
                    connected: ready,
                    locked: self.ble.baseParams.isLocked,
                    speedKmh: self.ble.telemetry.speedKmh
                )
                if phase == .disconnected {
                    LiveActivityService.shared.endAll()
                    self.battery.resetSession()
                    self.locationTrips.handleDisconnect()
                    if !self.manualCockpitOverride {
                        self.setCockpitActive(false)
                    }
                }
            }
            .store(in: &cancellables)

        proximity.onRequestPollRSSI = { [weak self] in
            self?.ble.readRSSI()
        }

        proximity.onTriggerAutoLock = { [weak self] in
            guard let self, self.ble.canSendControl else { return }
            self.ble.setLocked(true)
            self.ble.maintainPendingReconnectAfterAutoLock()
            self.locationTrips.pinParkedLocationNow()
            HapticsService.shared.playLockPattern()
            NotificationService.shared.sendProximityNotification(locked: true)
        }

        proximity.onTriggerAutoUnlock = { [weak self] in
            guard let self, self.ble.canSendControl else { return }
            self.ble.setLocked(false)
            HapticsService.shared.playUnlockPattern()
            NotificationService.shared.sendProximityNotification(locked: false)
        }

        battery.onTargetChargeReached = { percent, voltage in
            NotificationService.shared.sendTargetChargeNotification(percent: percent, voltage: voltage)
        }
    }

    // MARK: - User Actions

    func toggleLockManually(toLocked locked: Bool) {
        guard ble.canSendControl else { return }
        proximity.recordManualTransition()
        ble.setLocked(locked)
        if locked {
            HapticsService.shared.playLockPattern()
            locationTrips.pinParkedLocationNow()
            ble.maintainPendingReconnectAfterAutoLock()
        } else {
            HapticsService.shared.playUnlockPattern()
        }
    }

    func toggleHeadlight() {
        guard ble.canSendControl else { return }
        HapticsService.shared.playDetent()
        ble.setHeadlight(!ble.baseParams.headLightOn)
    }

    func locateScooter() {
        guard ble.canSendControl else { return }
        HapticsService.shared.playDetent()
        ble.flashHeadlightLocate()
    }

    func triggerOvernightAutoOff() {
        guard ble.canSendControl else { return }
        proximity.pauseAutoLock(minutes: 15)
        HapticsService.shared.playUnlockPattern()
        LiveActivityService.shared.endAll()
        ble.prepareOvernightAutoOff()
    }

    func selectRidingMode(_ mode: RidingMode) {
        guard ble.canSendControl else { return }
        HapticsService.shared.playModeSwitch()
        ble.setRidingMode(mode)
    }

    func togglePauseAutoLock() {
        HapticsService.shared.playDetent()
        if proximity.isPaused {
            proximity.cancelPause()
        } else {
            proximity.pauseAutoLock(minutes: 15)
        }
    }

    func openCockpitManually() {
        manualCockpitOverride = true
        cockpitExitTask?.cancel()
        setCockpitActive(true)
    }

    func exitCockpitManually() {
        manualCockpitOverride = false
        cockpitExitTask?.cancel()
        setCockpitActive(false)
    }

    private func evaluateCockpitTransition(speedKmh: Double) {
        if speedKmh > 2.0 {
            manualCockpitOverride = false
            cockpitExitTask?.cancel()
            cockpitExitTask = nil
            if !isCockpitActive {
                setCockpitActive(true)
            }
        } else if speedKmh < 0.8 && isCockpitActive && !manualCockpitOverride {
            if cockpitExitTask == nil {
                cockpitExitTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    guard let self, !Task.isCancelled else { return }
                    if self.ble.telemetry.speedKmh < 0.8 && !self.manualCockpitOverride {
                        self.setCockpitActive(false)
                    }
                    self.cockpitExitTask = nil
                }
            }
        }
    }

    private func setCockpitActive(_ active: Bool) {
        isCockpitActive = active
        UIApplication.shared.isIdleTimerDisabled = active
    }
}
