import BridgeCore
import SwiftUI

/// The ride screen for build step 1: Bluetooth, the External App and the
/// Control Mode. Gear digits and buttons arrive with the Shifters (step 3).
struct RideView: View {
    let screen: Screen?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("VirtualCog Bridge")
                .font(.largeTitle.bold())
            if let screen {
                row("Bluetooth", screen.bluetoothOn ? "On" : "Off")
                row("External App", externalApp(screen))
                row("Control Mode", controlMode(screen))
            }
            Spacer()
            Text("Build step 1: Virtual Trainer only")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.monospacedDigit())
        }
    }

    private func externalApp(_ screen: Screen) -> String {
        guard screen.bluetoothOn else { return "Bluetooth off" }
        return screen.externalAppConnected ? "Connected" : "Advertising"
    }

    private func controlMode(_ screen: Screen) -> String {
        let mode: String
        switch screen.command {
        case .erg(let watts):
            mode = "ERG \(watts) W"
        case .sim(let simulation):
            mode = String(format: "SIM %.1f %%", Double(simulation.grade) / 100)
        }
        return screen.stopped ? mode + " (stopped)" : mode
    }
}
