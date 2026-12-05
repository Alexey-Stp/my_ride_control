import BridgeCore
import Combine
import Foundation

/// What the app keeps between launches, in `UserDefaults`: the two weights
/// and the three Known Devices (§4.8). Nothing else.
@MainActor
final class Settings: ObservableObject {
    private static let riderKey = "riderKgX100"
    private static let bikeKey = "bikeKgX100"

    private let defaults: UserDefaults

    @Published private(set) var weights: Weights
    @Published private(set) var known: [DeviceKind: DeviceID]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let rider = defaults.object(forKey: Self.riderKey) as? Int
        let bike = defaults.object(forKey: Self.bikeKey) as? Int
        weights = Weights(
            riderKgX100: rider.map { UInt32(clamping: $0) } ?? Weights.defaults.riderKgX100,
            bikeKgX100: bike.map { UInt32(clamping: $0) } ?? Weights.defaults.bikeKgX100
        )
        var known: [DeviceKind: DeviceID] = [:]
        for kind in DeviceKind.allCases {
            known[kind] = defaults.string(forKey: Self.knownKey(kind))
        }
        self.known = known
    }

    /// The rider has entered a weight. Until then the core uses 75 kg and
    /// Settings opens on launch (§4.7).
    var hasRiderWeight: Bool {
        defaults.object(forKey: Self.riderKey) != nil
    }

    /// Handed to the core with `started`.
    var kept: Kept {
        Kept(weights: weights, known: known)
    }

    /// The core picked a Known Device, or forgot one (`nil`).
    func remember(_ kind: DeviceKind, _ id: DeviceID?) {
        known[kind] = id
        if let id {
            defaults.set(id, forKey: Self.knownKey(kind))
        } else {
            defaults.removeObject(forKey: Self.knownKey(kind))
        }
    }

    func setWeights(_ weights: Weights) {
        self.weights = weights
        defaults.set(Int(weights.riderKgX100), forKey: Self.riderKey)
        defaults.set(Int(weights.bikeKgX100), forKey: Self.bikeKey)
    }

    private static func knownKey(_ kind: DeviceKind) -> String {
        "known.\(kind.rawValue)"
    }
}
