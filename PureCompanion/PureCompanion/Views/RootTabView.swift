import SwiftUI

struct RootTabView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Namespace private var cockpitNamespace
    @State private var selectedTab = 0

    var body: some View {
        ZStack {
            if coordinator.isCockpitActive {
                RidingCockpitView(coordinator: coordinator, cockpitNamespace: cockpitNamespace)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                TabView(selection: $selectedTab) {
                    VehicleDashboardView(coordinator: coordinator, cockpitNamespace: cockpitNamespace)
                        .tabItem {
                            Label("Vehicle", systemImage: "scooter")
                        }
                        .tag(0)

                    TripsAndDiagnosticsView(coordinator: coordinator)
                        .tabItem {
                            Label("Trips & BLE", systemImage: "map")
                        }
                        .tag(1)
                }
                .tint(AppTheme.stateAccent(
                    isConnected: coordinator.ble.connectionPhase == .ready,
                    isLocked: coordinator.ble.baseParams.isLocked
                ))
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: coordinator.isCockpitActive)
        .sheet(isPresented: $coordinator.showingScannerSheet) {
            DeviceScannerSheet(ble: coordinator.ble)
        }
        .sheet(isPresented: $coordinator.showingCalibrationSheet) {
            ProximityCalibrationSheet(
                proximity: coordinator.proximity,
                isConnected: coordinator.ble.connectionPhase == .ready
            )
        }
        .sheet(isPresented: $coordinator.showingSettingsSheet) {
            SettingsAndPinSheet(coordinator: coordinator)
        }
        .sheet(isPresented: $coordinator.showingHealthSheet) {
            VehicleHealthSheet(coordinator: coordinator)
        }
        .sheet(isPresented: $coordinator.ble.needsPINPrompt) {
            PINPromptSheet(ble: coordinator.ble)
        }
    }
}
