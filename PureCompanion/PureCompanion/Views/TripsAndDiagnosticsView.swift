import SwiftUI
import MapKit
import UIKit

struct TripsAndDiagnosticsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var showDiagnostics = false
    @State private var rawHexInput = "AB 00 0A 82 03 06 0F 19"
    @State private var rawHexToDataService = true
    @State private var rawHexAppendCRC = true
    @State private var rawHexStatus: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Collapsible BLE Telemetry & Packet Console
                    diagnosticsDisclosureCard

                    // Chronological Ride History
                    HStack {
                        Text("RECENT TRIPS")
                            .font(.caption.weight(.semibold))
                            .tracking(0.8)
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        if !coordinator.locationTrips.trips.isEmpty {
                            Button("Clear") {
                                coordinator.locationTrips.clearAllTrips()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 4)

                    if coordinator.locationTrips.trips.isEmpty {
                        emptyTripsCard
                    } else {
                        LazyVStack(spacing: 14) {
                            ForEach(coordinator.locationTrips.trips) { trip in
                                TripCardView(trip: trip)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Trips & Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Empty State

    private var emptyTripsCard: some View {
        VStack(spacing: 8) {
            Text("No Recorded Trips")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("Trips begin automatically once speed exceeds 3 km/h after unlocking and finalize 30 seconds after locking or stopping.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .oemCard()
    }

    // MARK: - Collapsible Diagnostics & Packet Console

    private var diagnosticsDisclosureCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.22)) {
                    showDiagnostics.toggle()
                }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("BLE TELEMETRY & PACKET CONSOLE")
                            .font(.caption.weight(.semibold))
                            .tracking(0.7)
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("\(coordinator.ble.packetLog.count) frames logged · Reg0: 0x\(coordinator.ble.telemetry.faultCodeHex)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: showDiagnostics ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .buttonStyle(.plain)

            if showDiagnostics {
                Divider().overlay(AppTheme.border)

                // Live Telemetry Grid
                let t = coordinator.ble.telemetry
                let p = coordinator.ble.baseParams
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    diagCell("Speed", String(format: "%.2f km/h", t.speedKmh))
                    diagCell("Voltage", String(format: "%.1f V", t.voltage))
                    diagCell("Current", String(format: "%.1f A", t.current))
                    diagCell("Power", String(format: "%.0f W", t.powerWatts))
                    diagCell("ESC / Motor", "\(t.escTemperatureC)° / \(t.motorTemperatureC)°C")
                    diagCell("Raw / True %", "\(t.batteryPercent)% / \(coordinator.battery.truePercent)%")
                    diagCell("Sync 0x00/01", "\(coordinator.ble.hasMonitorData1 ? "Y" : "N") / \(coordinator.ble.hasMonitorData2 ? "Y" : "N")")
                    diagCell("Display", p.displayVersion.isEmpty ? "--" : p.displayVersion)
                    diagCell("RSSI Avg", coordinator.proximity.smoothedRSSI.map { String(format: "%.1f dBm", $0) } ?? "--")
                }

                Divider().overlay(AppTheme.border)

                // Manual Raw Hex Command Sender
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("SEND RAW HEX")
                            .font(.caption2.weight(.semibold))
                            .tracking(0.6)
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        Picker("Characteristic", selection: $rawHexToDataService) {
                            Text("F1F1").tag(true)
                            Text("F2F1").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 120)
                    }

                    HStack(spacing: 8) {
                        TextField("AB 00 0A ...", text: $rawHexInput)
                            .font(.system(size: 12, design: .monospaced))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(AppTheme.surfaceElevated))

                        Toggle("+CRC16", isOn: $rawHexAppendCRC)
                            .labelsHidden()
                            .tint(AppTheme.unlockedAccent)
                        Text("+CRC")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.textSecondary)

                        Button("Send") {
                            let res = coordinator.ble.sendRawHex(
                                rawHexInput,
                                toDataService: rawHexToDataService,
                                appendModbusCRC: rawHexAppendCRC
                            )
                            switch res {
                            case .success(let data):
                                rawHexStatus = "Sent \(data.count)B: \(data.hexString)"
                            case .failure(let err):
                                rawHexStatus = err.localizedDescription
                            }
                        }
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(AppTheme.unlockedAccent))
                        .foregroundStyle(.white)
                    }

                    if let rawHexStatus {
                        Text(rawHexStatus)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                HStack {
                    Text("PACKET STREAM")
                        .font(.caption2.weight(.semibold))
                        .tracking(0.6)
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Button("Copy") {
                        let dump = coordinator.ble.packetLog.map {
                            "[\($0.direction.rawValue) \($0.channel)] \($0.summary) | \($0.hexOrText)"
                        }.joined(separator: "\n")
                        UIPasteboard.general.string = dump
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)

                    Button("Clear") {
                        coordinator.ble.clearLogs()
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(coordinator.ble.packetLog.suffix(60).reversed()) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(entry.direction.rawValue)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(RoundedRectangle(cornerRadius: 4).fill(directionColor(entry.direction).opacity(0.18)))
                                        .foregroundStyle(directionColor(entry.direction))

                                    Text(entry.channel)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(AppTheme.textSecondary)

                                    Text(entry.summary)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                }

                                if !entry.hexOrText.isEmpty {
                                    Text(entry.hexOrText)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                .frame(maxHeight: 220)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppTheme.surfaceElevated))
            }
        }
        .padding(16)
        .oemCard()
    }

    private func diagCell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AppTheme.surfaceElevated))
    }

    private func directionColor(_ dir: BLEPacketLogEntry.Direction) -> Color {
        switch dir {
        case .tx: return AppTheme.lockedAccent
        case .rx: return AppTheme.unlockedAccent
        case .sys: return AppTheme.textSecondary
        }
    }
}

// MARK: - Trip Card + MapKit Snapshot

private struct TripCardView: View {
    let trip: TripRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(trip.startDate.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(formattedDuration(trip.durationSeconds))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Text(String(format: "%.2f km", trip.distanceKm))
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.unlockedAccent)
            }

            if trip.route.count >= 2 {
                RouteSnapshotView(route: trip.route)
                    .frame(height: 124)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(AppTheme.border, lineWidth: 1)
                    )
            }

            HStack(spacing: 12) {
                tripStat("AVG", String(format: "%.1f km/h", trip.avgSpeedKmh))
                tripStat("MAX", String(format: "%.1f km/h", trip.maxSpeedKmh))
                tripStat("USED", "-\(trip.batteryConsumedPercent)%")
                tripStat("EFFICIENCY", trip.efficiencyWhPerKm > 0 ? String(format: "%.1f Wh/km", trip.efficiencyWhPerKm) : "--")
            }
        }
        .padding(16)
        .oemCard()
    }

    private func tripStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
            Text(value)
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func formattedDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let mins = total / 60
        let secs = total % 60
        if mins >= 60 {
            return String(format: "%dh %02dm", mins / 60, mins % 60)
        }
        return String(format: "%dm %02ds", mins, secs)
    }
}

private struct RouteSnapshotView: View {
    let route: [CoordinatePoint]
    @State private var snapshotImage: UIImage?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geo in
            Group {
                if let snapshotImage {
                    Image(uiImage: snapshotImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        AppTheme.surfaceElevated
                        ProgressView()
                            .tint(AppTheme.textSecondary)
                    }
                }
            }
            .task(id: colorScheme) {
                await generateSnapshot(size: geo.size, scale: displayScale)
            }
        }
    }

    private func generateSnapshot(size: CGSize, scale: CGFloat) async {
        guard size.width > 10, size.height > 10, route.count >= 2 else { return }

        let coords = route.map(\.clCoordinate)
        let lats = coords.map(\.latitude)
        let lons = coords.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else { return }

        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) * 0.5,
            longitude: (minLon + maxLon) * 0.5
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.003, (maxLat - minLat) * 1.45),
            longitudeDelta: max(0.003, (maxLon - minLon) * 1.45)
        )

        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: center, span: span)
        options.size = size
        options.scale = scale
        options.mapType = .mutedStandard

        let snapshotter = MKMapSnapshotter(options: options)
        do {
            let snap = try await snapshotter.start()
            let rendered = UIGraphicsImageRenderer(size: size).image { ctx in
                snap.image.draw(at: .zero)
                let cg = ctx.cgContext
                cg.setLineWidth(3.5)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                cg.setStrokeColor(UIColor(red: 0x14 / 255.0, green: 0xB8 / 255.0, blue: 0x8A / 255.0, alpha: 1.0).cgColor)

                for (index, coord) in coords.enumerated() {
                    let pt = snap.point(for: coord)
                    if index == 0 {
                        cg.move(to: pt)
                    } else {
                        cg.addLine(to: pt)
                    }
                }
                cg.strokePath()
            }
            snapshotImage = rendered
        } catch {
            // Keep placeholder on snapshot error
        }
    }
}
