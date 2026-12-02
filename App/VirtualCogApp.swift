import SwiftUI
import UIKit

@main
struct VirtualCogApp: App {
    @StateObject private var bridge = Bridge()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RideView(screen: bridge.screen)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { bridge.cameToForeground() }
                }
        }
    }
}
