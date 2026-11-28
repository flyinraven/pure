import Foundation
import CoreLocation
import MapKit
import Combine

@MainActor
final class LocationAndTripManager: NSObject, ObservableObject {
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var currentLocation: CLLocation?
    @Published private(set) var lastParked: ParkedLocation?
    @Published private(set) var trips: [TripRecord] = []
    @Published private(set) var activeTripDistanceKm: Double = 0
    @Published private(set) var isRecordingTrip = false

    private let locationManager = CLLocationManager()
    private let geocoder = CLGeocoder()

    // Active ride state
    private var activeTripStartDate: Date?
    private var activeRoute: [CoordinatePoint] = []
    private var activeLastLocation: CLLocation?
    private var activeStartOdometerKm: Double?
    private var activeLatestOdometerKm: Double?
    private var activeStartBatteryPercent: Int = 0
    private var activeLatestBatteryPercent: Int = 0
    private var activeStartVoltage: Double = 0
    private var activeLatestVoltage: Double = 0
    private var activeMaxSpeedKmh: Double = 0
    private var activeSpeedSum: Double = 0
    private var activeSpeedCount: Int = 0
    private var finalizeWorkItem: DispatchWorkItem?
    private var pendingParkPinOnNextLocation = false

    private weak var batteryEstimator: BatteryEstimator?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 5
        locationManager.activityType = .otherNavigation
        locationManager.pausesLocationUpdatesAutomatically = false
        authorizationStatus = locationManager.authorizationStatus

        loadPersistedState()
    }

    func attachBatteryEstimator(_ estimator: BatteryEstimator) {
        self.batteryEstimator = estimator
    }

    func requestPermissions() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            locationManager.requestAlwaysAuthorization()
        default:
            break
        }
    }

    func refreshOneShotLocation() {
        guard authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways else { return }
        locationManager.requestLocation()
    }

    func pinParkedLocationNow() {
        if let loc = currentLocation, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 120 {
            saveParkedCoordinate(loc.coordinate)
        } else {
            pendingParkPinOnNextLocation = true
            refreshOneShotLocation()
        }
    }

    func openWalkingDirectionsToParked() {
        guard let parked = lastParked else { return }
        let placemark = MKPlacemark(coordinate: parked.coordinate.clCoordinate)
        let item = MKMapItem(placemark: placemark)
        item.name = "Pure Air 6 Ultra"
        item.openInMaps(launchOptions: [
            MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking
        ])
    }

    func deleteTrip(_ trip: TripRecord) {
        trips.removeAll { $0.id == trip.id }
        saveTrips()
    }

    func clearAllTrips() {
        trips.removeAll()
        saveTrips()
    }

    // MARK: - Passive Trip State Machine

    func ingestTelemetry(_ telemetry: ScooterTelemetry, params: ScooterBaseParams, batteryPercent: Int) {
        let unlocked = !params.isLocked

        if !isRecordingTrip {
            // Start recording automatically when speed exceeds 3 km/h after an unlock
            if unlocked && telemetry.speedKmh > 3.0 {
                startTrip(telemetry: telemetry, batteryPercent: batteryPercent)
            }
            return
        }

        // Trip is currently recording
        activeLatestOdometerKm = telemetry.totalMileageKm
        activeLatestBatteryPercent = batteryPercent
        activeLatestVoltage = telemetry.voltage
        activeMaxSpeedKmh = max(activeMaxSpeedKmh, telemetry.speedKmh)

        if telemetry.speedKmh > 0.5 {
            activeSpeedSum += telemetry.speedKmh
            activeSpeedCount += 1
        }

        // Finalize 30 seconds after locking or stopping
        if params.isLocked || telemetry.speedKmh < 0.8 {
            scheduleTripFinalizationIfNeeded()
        } else {
            cancelTripFinalization()
        }
    }

    func handleDisconnect() {
        if isRecordingTrip {
            scheduleTripFinalizationIfNeeded()
        }
    }

    private func startTrip(telemetry: ScooterTelemetry, batteryPercent: Int) {
        cancelTripFinalization()
        isRecordingTrip = true
        activeTripStartDate = Date()
        activeTripDistanceKm = 0
        activeRoute.removeAll()
        activeLastLocation = nil
        activeStartOdometerKm = telemetry.totalMileageKm
        activeLatestOdometerKm = telemetry.totalMileageKm
        activeStartBatteryPercent = batteryPercent
        activeLatestBatteryPercent = batteryPercent
        activeStartVoltage = telemetry.voltage
        activeLatestVoltage = telemetry.voltage
        activeMaxSpeedKmh = telemetry.speedKmh
        activeSpeedSum = telemetry.speedKmh
        activeSpeedCount = 1

        if authorizationStatus == .authorizedAlways {
            locationManager.allowsBackgroundLocationUpdates = true
        }
        if authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways {
            locationManager.startUpdatingLocation()
        }
        if let loc = currentLocation {
            appendRouteLocation(loc)
        }
    }

    private func scheduleTripFinalizationIfNeeded() {
        guard finalizeWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.finalizeActiveTrip()
            }
        }
        finalizeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30.0, execute: work)
    }

    private func cancelTripFinalization() {
        finalizeWorkItem?.cancel()
        finalizeWorkItem = nil
    }

    private func finalizeActiveTrip() {
        finalizeWorkItem = nil
        guard isRecordingTrip, let startDate = activeTripStartDate else { return }
        isRecordingTrip = false
        locationManager.stopUpdatingLocation()
        locationManager.allowsBackgroundLocationUpdates = false

        let odoDelta = max(0, (activeLatestOdometerKm ?? 0) - (activeStartOdometerKm ?? 0))
        let distanceKm = max(activeTripDistanceKm, odoDelta)
        let endDate = Date()
        let avgSpeed = activeSpeedCount > 0 ? activeSpeedSum / Double(activeSpeedCount) : 0
        let usedWh = batteryEstimator?.energyConsumedWh(
            fromStartPercent: activeStartBatteryPercent,
            toEndPercent: activeLatestBatteryPercent
        ) ?? 0
        let efficiency = distanceKm >= 0.05 ? (usedWh / distanceKm) : 0

        // Discard micro-blips under 30 meters and 10 seconds
        if distanceKm >= 0.03 || endDate.timeIntervalSince(startDate) >= 15 {
            let record = TripRecord(
                id: UUID(),
                startDate: startDate,
                endDate: endDate,
                distanceKm: (distanceKm * 100.0).rounded() / 100.0,
                maxSpeedKmh: (activeMaxSpeedKmh * 10.0).rounded() / 10.0,
                avgSpeedKmh: (avgSpeed * 10.0).rounded() / 10.0,
                startBatteryPercent: activeStartBatteryPercent,
                endBatteryPercent: activeLatestBatteryPercent,
                startVoltage: activeStartVoltage,
                endVoltage: activeLatestVoltage,
                energyUsedWh: usedWh,
                efficiencyWhPerKm: (efficiency * 10.0).rounded() / 10.0,
                route: activeRoute
            )
            trips.insert(record, at: 0)
            saveTrips()
        }

        activeTripStartDate = nil
        activeTripDistanceKm = 0
        activeRoute.removeAll()
        activeLastLocation = nil
    }

    private func appendRouteLocation(_ loc: CLLocation) {
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 65 else { return }
        if let prev = activeLastLocation {
            let meters = loc.distance(from: prev)
            guard meters >= 4 else { return }
            activeTripDistanceKm += meters / 1000.0
        }
        activeLastLocation = loc
        activeRoute.append(CoordinatePoint(loc.coordinate))
    }

    private func saveParkedCoordinate(_ coord: CLLocationCoordinate2D) {
        let initial = ParkedLocation(
            coordinate: CoordinatePoint(coord),
            timestamp: Date(),
            addressHint: lastParked?.addressHint
        )
        lastParked = initial
        saveParked()

        let clLoc = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        geocoder.cancelGeocode()
        geocoder.reverseGeocodeLocation(clLoc) { [weak self] placemarks, _ in
            guard let place = placemarks?.first else { return }
            let parts = [place.thoroughfare, place.subLocality ?? place.locality].compactMap { $0 }
            let hint = parts.isEmpty ? place.name : parts.joined(separator: ", ")
            Task { @MainActor in
                guard let self, var current = self.lastParked else { return }
                current.addressHint = hint
                self.lastParked = current
                self.saveParked()
            }
        }
    }

    // MARK: - Persistence

    private var storageDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("PureCompanion", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var tripsURL: URL { storageDirectory.appendingPathComponent("trips.json") }
    private var parkedURL: URL { storageDirectory.appendingPathComponent("last_parked.json") }

    private func loadPersistedState() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: tripsURL),
           let decoded = try? decoder.decode([TripRecord].self, from: data) {
            trips = decoded
        }
        if let data = try? Data(contentsOf: parkedURL),
           let decoded = try? decoder.decode(ParkedLocation.self, from: data) {
            lastParked = decoded
        }
    }

    private func saveTrips() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(trips) {
            try? data.write(to: tripsURL, options: .atomic)
        }
    }

    private func saveParked() {
        guard let lastParked else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(lastParked) {
            try? data.write(to: parkedURL, options: .atomic)
        }
    }
}

extension LocationAndTripManager: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorizationStatus = status
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                self.refreshOneShotLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in
            self.currentLocation = latest
            if self.pendingParkPinOnNextLocation {
                self.pendingParkPinOnNextLocation = false
                self.saveParkedCoordinate(latest.coordinate)
            }
            if self.isRecordingTrip {
                for loc in locations {
                    self.appendRouteLocation(loc)
                }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Ignore transient CoreLocation errors during one-shot requests
    }
}
