import SwiftUI

@main
struct PureCompanionApp: App {
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        WindowGroup {
            RootTabView(coordinator: coordinator)
        }
    }
}
