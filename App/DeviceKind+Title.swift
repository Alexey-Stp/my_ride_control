import BridgeCore

extension DeviceKind {
    /// The device's name on the ride screen and in Settings.
    var title: String {
        switch self {
        case .hub: "Hub"
        case .click: "Click"
        case .di2: "Di2"
        }
    }
}
