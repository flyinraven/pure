import Foundation
import CoreLocation

enum RidingMode: Int, Codable, CaseIterable, Identifiable {
    case eco = 0
    case pedestrian = 1
    case sport = 2
    case walking = 3

    var id: Int { rawValue }

    /// Primary selectable modes shown in the quick-control segmented selector.
    static var primaryModes: [RidingMode] {
        [.pedestrian, .eco, .sport]
    }

    var title: String {
        switch self {
        case .pedestrian: return "Pedestrian"
        case .eco: return "Drive"
        case .sport: return "Sport"
        case .walking: return "Walk"
        }
    }

    var shortCode: String {
        switch self {
        case .pedestrian: return "PED"
        case .eco: return "DRV"
        case .sport: return "SPT"
        case .walking: return "WLK"
        }
    }
}

struct ScooterTelemetry: Equatable {
    var speedKmh: Double = 0
    var batteryPercent: Int = 0
    var voltage: Double = 0
    var current: Double = 0
    var powerWatts: Double = 0
    var escTemperatureC: Int = 0
    var motorTemperatureC: Int = 0
    var tripMileageKm: Double = 0
    var totalMileageKm: Double = 0
    var faultCodeHex: String = "0000"
    var statusRegister: UInt16 = 0
    var timestamp: Date = .distantPast
}

struct ScooterBaseParams: Equatable {
    var gearPosition: Int = 0
    var headLightOn: Bool = false
    var atmosphereLightOn: Bool = false
    var cruiseControlOn: Bool = false
    var zeroStartEnabled: Bool = false
    var imperialUnits: Bool = false
    var isLocked: Bool = false
    var limitCruise: UInt8 = 3
    var limitMode1: UInt8 = 6
    var limitMode2: UInt8 = 10
    var limitMode3: UInt8 = 20
    var thousandUnitsEnable: Bool = false
    var displayNameHex: String = ""
    var displayVersion: String = ""

    var ridingMode: RidingMode {
        RidingMode(rawValue: gearPosition & 0x03) ?? .eco
    }
}

enum ConnectionPhase: Equatable {
    case disconnected
    case scanning
    case connecting
    case authenticating
    case initializingMonitor
    case ready
    case authFailed(String)

    var label: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .scanning: return "Scanning"
        case .connecting: return "Connecting"
        case .authenticating: return "Authenticating"
        case .initializingMonitor: return "Syncing"
        case .ready: return "Connected"
        case .authFailed(let msg): return msg
        }
    }

    var isActiveConnection: Bool {
        switch self {
        case .ready, .initializingMonitor, .authenticating:
            return true
        default:
            return false
        }
    }
}

enum ProximityZone: String, Equatable {
    case unlock = "Unlock Zone"
    case neutral = "Hold Zone"
    case lock = "Lock Zone"
    case unavailable = "No Signal"
}

struct CoordinatePoint: Codable, Equatable, Hashable {
    var latitude: Double
    var longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
    }

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct ParkedLocation: Codable, Equatable {
    var coordinate: CoordinatePoint
    var timestamp: Date
    var addressHint: String?
}

struct TripRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var startDate: Date
    var endDate: Date
    var distanceKm: Double
    var maxSpeedKmh: Double
    var avgSpeedKmh: Double
    var startBatteryPercent: Int
    var endBatteryPercent: Int
    var startVoltage: Double
    var endVoltage: Double
    var energyUsedWh: Double
    var efficiencyWhPerKm: Double
    var route: [CoordinatePoint]

    var durationSeconds: TimeInterval {
        max(0, endDate.timeIntervalSince(startDate))
    }

    var batteryConsumedPercent: Int {
        max(0, startBatteryPercent - endBatteryPercent)
    }
}

struct BLEPacketLogEntry: Identifiable, Equatable {
    enum Direction: String {
        case tx = "TX"
        case rx = "RX"
        case sys = "SYS"
    }

    let id = UUID()
    let timestamp: Date
    let direction: Direction
    let channel: String
    let summary: String
    let hexOrText: String
}
