import Foundation
import Combine

enum BatteryPackProfile: String, Codable, CaseIterable, Identifiable {
    case auto = "Auto (13S Default)"
    case pack13S = "46.8V · 13S (622 Wh)"
    case pack10S = "36.0V · 10S (360 Wh)"

    var id: String { rawValue }
}

struct ResolvedPackSpec: Equatable {
    let cellCount: Int
    let nominalVoltage: Double
    let capacityAh: Double
    let energyWh: Double
    let fullVoltage: Double
    let emptyVoltage: Double
    let ratedRangeKm: Double
    let internalResistanceOhms: Double

    /// Pure Air 6 Ultra Suspension: 46.8V, 13.3 Ah (~622 Wh) 13S lithium-ion pack
    static let pureAir6Ultra13S = ResolvedPackSpec(
        cellCount: 13,
        nominalVoltage: 46.8,
        capacityAh: 13.3,
        energyWh: 622.44, // 46.8V * 13.3Ah
        fullVoltage: 54.6, // 13 * 4.20V
        emptyVoltage: 39.0, // 13 * 3.00V
        ratedRangeKm: 90.0,
        internalResistanceOhms: 0.16
    )

    /// Fallback 36V (10S) lithium-ion pack profile
    static let standard10S = ResolvedPackSpec(
        cellCount: 10,
        nominalVoltage: 36.0,
        capacityAh: 10.0,
        energyWh: 360.0,
        fullVoltage: 42.0, // 10 * 4.20V
        emptyVoltage: 30.0, // 10 * 3.00V
        ratedRangeKm: 50.0,
        internalResistanceOhms: 0.14
    )
}

@MainActor
final class BatteryEstimator: ObservableObject {
    private enum Keys {
        static let profile = "pure.battery.profile"
        static let chargeAlertEnabled = "pure.battery.chargeAlertEnabled"
        static let targetChargePercent = "pure.battery.targetChargePercent"
    }

    @Published var selectedProfile: BatteryPackProfile {
        didSet {
            UserDefaults.standard.set(selectedProfile.rawValue, forKey: Keys.profile)
            recompute(voltage: lastVoltage, current: lastCurrent, speedKmh: lastSpeedKmh, fallbackPercent: lastRawPercent)
        }
    }

    @Published var chargeAlertEnabled: Bool {
        didSet { UserDefaults.standard.set(chargeAlertEnabled, forKey: Keys.chargeAlertEnabled) }
    }

    @Published var targetChargePercent: Int {
        didSet {
            let clamped = min(max(targetChargePercent, 60), 100)
            if clamped != targetChargePercent { targetChargePercent = clamped }
            UserDefaults.standard.set(targetChargePercent, forKey: Keys.targetChargePercent)
        }
    }

    @Published private(set) var activeSpec: ResolvedPackSpec = .pureAir6Ultra13S
    @Published private(set) var truePercent: Int = 0
    @Published private(set) var estimatedRangeKm: Double = 0
    @Published private(set) var restingVoltage: Double = 0
    @Published private(set) var isLikelyCharging: Bool = false
    @Published private(set) var didTriggerChargeAlertThisSession: Bool = false

    var onTargetChargeReached: ((Int, Double) -> Void)?

    private var smoothedVoltage: Double?
    private var lastVoltage: Double = 0
    private var lastCurrent: Double = 0
    private var lastSpeedKmh: Double = 0
    private var lastRawPercent: Int = 0
    private var lowVoltageSamples = 0
    private var stationaryBaselineVoltage: Double?
    private var chargingConfirmationCount = 0

    /// Per-cell Li-ion OCV table (NMC/NCA chemistry, 3.00V empty to 4.20V full)
    private let cellOCVCurve: [(cellVoltage: Double, soc: Double)] = [
        (3.00, 0.00),
        (3.25, 0.05),
        (3.42, 0.12),
        (3.55, 0.25),
        (3.64, 0.40),
        (3.72, 0.55),
        (3.82, 0.70),
        (3.94, 0.82),
        (4.06, 0.92),
        (4.15, 0.97),
        (4.20, 1.00)
    ]

    init() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Keys.profile),
           let profile = BatteryPackProfile(rawValue: raw) {
            self.selectedProfile = profile
        } else {
            self.selectedProfile = .auto
        }

        if defaults.object(forKey: Keys.chargeAlertEnabled) == nil {
            self.chargeAlertEnabled = true
        } else {
            self.chargeAlertEnabled = defaults.bool(forKey: Keys.chargeAlertEnabled)
        }

        let storedTarget = defaults.integer(forKey: Keys.targetChargePercent)
        self.targetChargePercent = storedTarget > 0 ? storedTarget : 85
    }

    func resetSession() {
        smoothedVoltage = nil
        lowVoltageSamples = 0
        stationaryBaselineVoltage = nil
        chargingConfirmationCount = 0
        isLikelyCharging = false
        didTriggerChargeAlertThisSession = false
    }

    func ingest(telemetry: ScooterTelemetry) {
        recompute(
            voltage: telemetry.voltage,
            current: telemetry.current,
            speedKmh: telemetry.speedKmh,
            fallbackPercent: telemetry.batteryPercent
        )
    }

    func energyConsumedWh(fromStartPercent startPct: Int, toEndPercent endPct: Int) -> Double {
        let deltaFraction = max(0.0, Double(startPct - endPct) / 100.0)
        return (deltaFraction * activeSpec.energyWh * 10.0).rounded() / 10.0
    }

    private func recompute(voltage: Double, current: Double, speedKmh: Double, fallbackPercent: Int) {
        lastVoltage = voltage
        lastCurrent = current
        lastSpeedKmh = speedKmh
        lastRawPercent = fallbackPercent

        guard voltage > 10.0 else {
            truePercent = fallbackPercent
            estimatedRangeKm = ((Double(fallbackPercent) / 100.0) * activeSpec.ratedRangeKm * 10.0).rounded() / 10.0
            return
        }

        // Resolve 13S primary default vs automatic 10S fallback
        switch selectedProfile {
        case .pack13S:
            activeSpec = .pureAir6Ultra13S
        case .pack10S:
            activeSpec = .standard10S
        case .auto:
            // Only drop to 10S fallback if sustained live pack voltage is clearly below 13S empty cutoff (38.2V)
            if voltage < 38.2 {
                lowVoltageSamples += 1
                if lowVoltageSamples >= 3 {
                    activeSpec = .standard10S
                }
            } else if voltage > 42.8 {
                lowVoltageSamples = 0
                activeSpec = .pureAir6Ultra13S
            }
        }

        // Compensate for transient voltage sag under load, then apply gentle EWMA
        let sagCompensated = voltage + max(0, current) * activeSpec.internalResistanceOhms
        let clampedForSmoothing = min(max(sagCompensated, activeSpec.emptyVoltage * 0.9), activeSpec.fullVoltage * 1.02)

        if let prev = smoothedVoltage {
            let alpha = speedKmh > 1.0 ? 0.15 : 0.30
            smoothedVoltage = prev + alpha * (clampedForSmoothing - prev)
        } else {
            smoothedVoltage = clampedForSmoothing
        }

        let effectiveVoltage = smoothedVoltage ?? clampedForSmoothing
        restingVoltage = (effectiveVoltage * 10.0).rounded() / 10.0

        let cellV = effectiveVoltage / Double(activeSpec.cellCount)
        let soc = interpolateSoC(cellVoltage: cellV)
        let pct = Int((soc * 100.0).rounded())
        truePercent = min(max(pct, 0), 100)
        estimatedRangeKm = (soc * activeSpec.ratedRangeKm * 10.0).rounded() / 10.0

        evaluateChargingState(rawVoltage: voltage, current: current, speedKmh: speedKmh)
    }

    private func evaluateChargingState(rawVoltage: Double, current: Double, speedKmh: Double) {
        guard speedKmh < 0.5 else {
            stationaryBaselineVoltage = nil
            chargingConfirmationCount = 0
            isLikelyCharging = false
            return
        }

        if stationaryBaselineVoltage == nil {
            stationaryBaselineVoltage = rawVoltage
        }

        let negativeChargeCurrent = current <= -0.25
        let risingRestingVoltage = (rawVoltage - (stationaryBaselineVoltage ?? rawVoltage)) >= 0.3

        if negativeChargeCurrent || risingRestingVoltage {
            chargingConfirmationCount = min(chargingConfirmationCount + 1, 5)
        } else if current > 0.5 {
            chargingConfirmationCount = 0
        }

        isLikelyCharging = chargingConfirmationCount >= 2

        if chargeAlertEnabled,
           isLikelyCharging,
           !didTriggerChargeAlertThisSession,
           truePercent >= targetChargePercent {
            didTriggerChargeAlertThisSession = true
            onTargetChargeReached?(truePercent, restingVoltage)
        }
    }

    private func interpolateSoC(cellVoltage: Double) -> Double {
        if cellVoltage <= cellOCVCurve.first!.cellVoltage { return 0.0 }
        if cellVoltage >= cellOCVCurve.last!.cellVoltage { return 1.0 }

        for i in 0..<(cellOCVCurve.count - 1) {
            let lower = cellOCVCurve[i]
            let upper = cellOCVCurve[i + 1]
            if cellVoltage >= lower.cellVoltage && cellVoltage <= upper.cellVoltage {
                let ratio = (cellVoltage - lower.cellVoltage) / (upper.cellVoltage - lower.cellVoltage)
                return lower.soc + ratio * (upper.soc - lower.soc)
            }
        }
        return 0.0
    }
}
