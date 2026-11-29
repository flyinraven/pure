import SwiftUI

@main
struct PureCompanionApp: App {
    @StateObject private var coordinator = AppCoordinator()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView(coordinator: coordinator)
                .onChange(of: scenePhase) { _, newPhase in
                    coordinator.ble.isAppInForeground = (newPhase == .active)
                }
        }
    }
}
