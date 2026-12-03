import SwiftUI
import UIKit

@main
struct VirtualCogApp: App {
    @StateObject private var bridge = Bridge()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RideView(screen: bridge.screen)
                // `initial` covers launch as well as every return to the screen.
                .onChange(of: scenePhase, initial: true) { _, phase in
                    guard phase == .active else { return }
                    // The screen stays awake while the app is open (§2.1).
                    UIApplication.shared.isIdleTimerDisabled = true
                    bridge.cameToForeground()
                }
        }
    }
}
