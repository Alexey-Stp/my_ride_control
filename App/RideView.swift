import BridgeCore
import SwiftUI

/// The ride screen (§4.7): the Virtual Gear, the − and + buttons, the
/// Control Mode and control path, the last gear read-back, and a status row
/// for each device. It draws the core's `Screen` as it is.
struct RideView: View {
    let screen: Screen?
    let tap: (_ isUp: Bool) -> Void
    let openSettings: () -> Void

    var body: some View {
        Group {
            if let screen {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        gear(screen)
                        buttons
                        status(screen)
                    }
                    .padding()
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("VirtualCog Bridge")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
            }
        }
    }

    private func gear(_ screen: Screen) -> some View {
        Text("\(screen.gear)")
            .font(.system(size: 120, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(screen.gearFlashing ? Color.red : Color.primary)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Gear \(screen.gear)")
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            shiftButton("minus", label: "Shift down", isUp: false)
            shiftButton("plus", label: "Shift up", isUp: true)
        }
    }

    private func shiftButton(_ symbol: String, label: String, isUp: Bool) -> some View {
        Button {
            tap(isUp)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 88)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func status(_ screen: Screen) -> some View {
        if !screen.bluetoothOn {
            Text("Bluetooth is off")
                .font(.headline)
                .foregroundStyle(.red)
        }
        row("Control Mode", controlMode(screen))
        row("Control path", path(screen.path))
        row("Gear read-back", readBack(screen.readBack))
        if let problem = screen.hubProblem {
            Text(problem)
                .font(.headline)
                .foregroundStyle(.red)
        }
        Divider()
        row(DeviceKind.hub.title, device(screen.hub, waitingText: "Lost, waiting"))
        row(DeviceKind.click.title, device(screen.click, waitingText: "Lost, waiting"))
        row(DeviceKind.di2.title, device(screen.di2, waitingText: "Di2 asleep: press a button"))
        row("External App", externalApp(screen))
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.monospacedDigit())
        }
        .accessibilityElement(children: .combine)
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

    private func path(_ path: ControlPath?) -> String {
        switch path {
        case .native: "Native gears"
        case .gearsOff(let reason): "Gears off: \(reason)"
        case nil: "—"
        }
    }

    private func readBack(_ readBack: ReadBack?) -> String {
        switch readBack {
        case .matches: "matches"
        case .differs: "doesn't match"
        case nil: "—"
        }
    }

    /// `waitingText` is what a Known Device with a pending connection shows.
    private func device(_ status: DeviceStatus, waitingText: String) -> String {
        switch status {
        case .searching:
            return "Searching"
        case .waiting:
            return waitingText
        case .subscriptionFailed:
            return "Couldn't subscribe: leave the app and come back to retry"
        case .connected(let name, let firmware):
            return (["Connected"] + [name, firmware].compactMap { $0 }).joined(separator: " · ")
        }
    }

    private func externalApp(_ screen: Screen) -> String {
        guard screen.bluetoothOn else { return "Bluetooth off" }
        return screen.externalAppConnected ? "Connected" : "Advertising"
    }
}
