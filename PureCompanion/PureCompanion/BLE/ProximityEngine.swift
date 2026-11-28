import Foundation
import Combine

/// Handles 1.5s RSSI polling, 3-sample moving average, 3-consecutive hysteresis,
/// 10-second transition cooldown, and 15-minute manual auto-lock pause.
@MainActor
final class ProximityEngine: ObservableObject {
    private enum Keys {
        static let enabled = "pure.proximity.enabled"
        static let lockThreshold = "pure.proximity.lockDbm"
        static let unlockThreshold = "pure.proximity.unlockDbm"
    }

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Keys.enabled) }
    }

    @Published var lockThresholdDbm: Double {
        didSet {
            let clamped = min(max(lockThresholdDbm, -95), -55)
            if clamped != lockThresholdDbm { lockThresholdDbm = clamped }
            if unlockThresholdDbm < lockThresholdDbm + 6 {
                unlockThresholdDbm = min(-40, lockThresholdDbm + 6)
            }
            UserDefaults.standard.set(lockThresholdDbm, forKey: Keys.lockThreshold)
        }
    }

    @Published var unlockThresholdDbm: Double {
        didSet {
            let clamped = min(max(unlockThresholdDbm, -85), -40)
            if clamped != unlockThresholdDbm { unlockThresholdDbm = clamped }
            if lockThresholdDbm > unlockThresholdDbm - 6 {
                lockThresholdDbm = max(-95, unlockThresholdDbm - 6)
            }
            UserDefaults.standard.set(unlockThresholdDbm, forKey: Keys.unlockThreshold)
        }
    }

    @Published private(set) var rawRSSI: Int?
    @Published private(set) var smoothedRSSI: Double?
    @Published private(set) var consecutiveLockCount: Int = 0
    @Published private(set) var consecutiveUnlockCount: Int = 0
    @Published private(set) var pauseRemainingSeconds: Int = 0
    @Published private(set) var cooldownRemainingSeconds: Int = 0

    var isPaused: Bool { pauseRemainingSeconds > 0 }

    private static let referenceDbmAt1m: Double = -59.0
    private static let pathLossExponent: Double = 2.4

    static func estimatedMeters(forDbm dbm: Double) -> Double {
        let raw = pow(10.0, (referenceDbmAt1m - dbm) / (10.0 * pathLossExponent))
        return min(max(raw, 0.3), 25.0)
    }

    static func dbm(forMeters meters: Double) -> Double {
        let clamped = min(max(meters, 0.3), 25.0)
        return referenceDbmAt1m - 10.0 * pathLossExponent * log10(clamped)
    }

    var estimatedDistanceMeters: Double? {
        smoothedRSSI.map { Self.estimatedMeters(forDbm: $0) }
    }

    var lockDistanceMeters: Double {
        get { Self.estimatedMeters(forDbm: lockThresholdDbm) }
        set { lockThresholdDbm = Self.dbm(forMeters: newValue) }
    }

    var unlockDistanceMeters: Double {
        get { Self.estimatedMeters(forDbm: unlockThresholdDbm) }
        set { unlockThresholdDbm = Self.dbm(forMeters: newValue) }
    }

    var currentZone: ProximityZone {
        guard let rssi = smoothedRSSI else { return .unavailable }
        if rssi >= unlockThresholdDbm {
            return .unlock
        } else if rssi <= lockThresholdDbm {
            return .lock
        } else {
            return .neutral
        }
    }

    var onRequestPollRSSI: (() -> Void)?
    var onTriggerAutoLock: (() -> Void)?
    var onTriggerAutoUnlock: (() -> Void)?

    private var samples: [Double] = []
    private var lastTransitionDate: Date = .distantPast
    private var pauseUntilDate: Date?
    private var rssiTimer: Timer?
    private var countdownTimer: Timer?

    private var isConnected = false
    private var isLocked = false
    private var currentSpeedKmh: Double = 0

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Keys.enabled) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = defaults.bool(forKey: Keys.enabled)
        }
        let storedLock = defaults.double(forKey: Keys.lockThreshold)
        self.lockThresholdDbm = storedLock != 0 ? storedLock : -78.0
        let storedUnlock = defaults.double(forKey: Keys.unlockThreshold)
        self.unlockThresholdDbm = storedUnlock != 0 ? storedUnlock : -62.0

        startCountdownTimer()
    }

    func updateConnectionState(connected: Bool, locked: Bool, speedKmh: Double) {
        let wasConnected = isConnected
        isConnected = connected
        isLocked = locked
        currentSpeedKmh = speedKmh

        if connected && !wasConnected {
            samples.removeAll()
            consecutiveLockCount = 0
            consecutiveUnlockCount = 0
            startPolling()
        } else if !connected && wasConnected {
            stopPolling()
            rawRSSI = nil
            smoothedRSSI = nil
            samples.removeAll()
            consecutiveLockCount = 0
            consecutiveUnlockCount = 0
        }
    }

    func recordManualTransition() {
        lastTransitionDate = Date()
        consecutiveLockCount = 0
        consecutiveUnlockCount = 0
        updateCountdowns()
    }

    func pauseAutoLock(minutes: Int = 15) {
        pauseUntilDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
        consecutiveLockCount = 0
        updateCountdowns()
    }

    func cancelPause() {
        pauseUntilDate = nil
        pauseRemainingSeconds = 0
    }

    func ingestRSSI(_ value: Int) {
        // Filter out invalid CoreBluetooth RSSI sentinel readings (0 and 127) or impossible positives
        guard value != 0, value != 127, value < 0, value >= -115 else { return }

        rawRSSI = value
        samples.append(Double(value))
        if samples.count > 3 {
            samples.removeFirst(samples.count - 3)
        }
        let average = samples.reduce(0, +) / Double(samples.count)
        smoothedRSSI = (average * 10.0).rounded() / 10.0

        evaluateProximityTransition()
    }

    private func evaluateProximityTransition() {
        guard isEnabled,
              isConnected,
              let avg = smoothedRSSI else { return }

        // Never auto-lock/unlock while in 10s hysteresis cooldown
        let elapsedSinceTransition = Date().timeIntervalSince(lastTransitionDate)
        guard elapsedSinceTransition >= 10.0 else {
            consecutiveLockCount = 0
            consecutiveUnlockCount = 0
            return
        }

        if isLocked {
            consecutiveLockCount = 0
            if avg > unlockThresholdDbm {
                consecutiveUnlockCount += 1
                if consecutiveUnlockCount >= 3 {
                    consecutiveUnlockCount = 0
                    lastTransitionDate = Date()
                    onTriggerAutoUnlock?()
                }
            } else {
                consecutiveUnlockCount = 0
            }
        } else {
            consecutiveUnlockCount = 0
            // Never auto-lock if paused or scooter is moving
            guard !isPaused, currentSpeedKmh < 1.5 else {
                consecutiveLockCount = 0
                return
            }

            if avg < lockThresholdDbm {
                consecutiveLockCount += 1
                if consecutiveLockCount >= 2 {
                    consecutiveLockCount = 0
                    lastTransitionDate = Date()
                    onTriggerAutoLock?()
                }
            } else {
                consecutiveLockCount = 0
            }
        }
    }

    private func startPolling() {
        stopPolling()
        onRequestPollRSSI?()
        rssiTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.onRequestPollRSSI?()
            }
        }
    }

    private func stopPolling() {
        rssiTimer?.invalidate()
        rssiTimer = nil
    }

    private func startCountdownTimer() {
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateCountdowns()
            }
        }
    }

    private func updateCountdowns() {
        if let pauseUntilDate {
            let rem = Int(ceil(pauseUntilDate.timeIntervalSinceNow))
            if rem <= 0 {
                self.pauseUntilDate = nil
                self.pauseRemainingSeconds = 0
            } else {
                self.pauseRemainingSeconds = rem
            }
        } else {
            pauseRemainingSeconds = 0
        }

        let cooldownRem = Int(ceil(10.0 - Date().timeIntervalSince(lastTransitionDate)))
        cooldownRemainingSeconds = max(0, cooldownRem)
    }
}
