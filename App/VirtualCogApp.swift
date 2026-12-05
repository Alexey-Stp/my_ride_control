import SwiftUI
import UIKit

@main
struct VirtualCogApp: App {
    @StateObject private var settings: Settings
    @StateObject private var bridge: Bridge
    @State private var showingSettings: Bool
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let settings = Settings()
        _settings = StateObject(wrappedValue: settings)
        _bridge = StateObject(wrappedValue: Bridge(settings: settings))
        // Settings opens on launch until the rider enters a weight (§4.7).
        _showingSettings = State(initialValue: !settings.hasRiderWeight)
    }

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                RideView(
                    screen: bridge.screen,
                    tap: { isUp in bridge.tap(up: isUp) },
                    openSettings: { showingSettings = true }
                )
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView(settings: settings, bridge: bridge)
            }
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
