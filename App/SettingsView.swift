import BridgeCore
import SwiftUI

/// Settings (§4.7): the two weights, a Forget button per Known Device, and
/// "Share log" for the current and recent log files. Opens on launch until
/// the rider has entered a weight.
struct SettingsView: View {
    @ObservedObject var settings: Settings
    let bridge: Bridge

    @Environment(\.dismiss) private var dismiss
    @State private var riderText = ""
    @State private var bikeText = ""
    @State private var logs: [URL] = []

    /// Weights a rider and a bike could have; anything else is a typo.
    private static let riderRange = 20.0...250.0
    private static let bikeRange = 1.0...50.0

    var body: some View {
        NavigationStack {
            Form {
                weightSection
                devicesSection
                logsSection
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        save()
                        dismiss()
                    }
                    .disabled(newWeights == nil)
                }
            }
        }
        .interactiveDismissDisabled(!settings.hasRiderWeight)
        .onAppear(perform: load)
    }

    private var weightSection: some View {
        Section {
            weightField("Rider", text: $riderText, range: Self.riderRange)
            weightField("Bike", text: $bikeText, range: Self.bikeRange)
        } header: {
            Text("Weight")
        } footer: {
            Text("Sent to the Hub, which uses it for the gears' feel.")
        }
    }

    private var devicesSection: some View {
        Section("Known Devices") {
            ForEach(DeviceKind.allCases, id: \.self) { kind in
                HStack {
                    Text(Self.title(kind))
                    Spacer()
                    Button("Forget", role: .destructive) {
                        bridge.forget(kind)
                    }
                    .disabled(settings.known[kind] == nil)
                }
            }
        }
    }

    private var logsSection: some View {
        Section("Logs") {
            if logs.isEmpty {
                Text("No log files yet")
                    .foregroundStyle(.secondary)
            }
            ForEach(logs, id: \.self) { url in
                ShareLink(item: url) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(url.lastPathComponent == bridge.currentLogURL?.lastPathComponent
                                 ? "Share log (current)" : "Share log")
                            Text(url.lastPathComponent)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    private func weightField(_ title: String, text: Binding<String>, range: ClosedRange<Double>) -> some View {
        let valid = Self.kilograms(text.wrappedValue).map(range.contains) ?? false
        return HStack {
            Text(title)
            Spacer()
            TextField("kg", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(valid || text.wrappedValue.isEmpty ? Color.primary : Color.red)
                .frame(maxWidth: 120)
            Text("kg")
                .foregroundStyle(.secondary)
        }
    }

    /// Both fields hold weights in range, as kg × 100.
    private var newWeights: Weights? {
        guard let rider = Self.kilograms(riderText), Self.riderRange.contains(rider),
              let bike = Self.kilograms(bikeText), Self.bikeRange.contains(bike)
        else { return nil }
        return Weights(riderKgX100: Self.hundredths(rider), bikeKgX100: Self.hundredths(bike))
    }

    private func load() {
        riderText = settings.hasRiderWeight ? Self.text(settings.weights.riderKgX100) : ""
        bikeText = Self.text(settings.weights.bikeKgX100)
        logs = LogFile.recentURLs()
    }

    private func save() {
        guard let weights = newWeights else { return }
        bridge.setWeights(weights)
    }

    private static func title(_ kind: DeviceKind) -> String {
        switch kind {
        case .hub: "Hub"
        case .click: "Click"
        case .di2: "Di2"
        }
    }

    /// Accepts either decimal separator: "72.5" or "72,5".
    private static func kilograms(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private static func hundredths(_ kilograms: Double) -> UInt32 {
        UInt32((kilograms * 100).rounded())
    }

    /// kg × 100 as kg with one decimal, or two when the saved weight has
    /// them, so saving without an edit never changes it.
    private static func text(_ hundredths: UInt32) -> String {
        String(format: hundredths % 10 == 0 ? "%.1f" : "%.2f", Double(hundredths) / 100)
    }
}
