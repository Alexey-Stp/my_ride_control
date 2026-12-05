/// A characteristic or service UUID as CoreBluetooth prints it:
/// `"2AD9"` for a 16-bit UUID, the full upper-case form otherwise.
public typealias UUIDString = String

/// An External App's `CBCentral.identifier.uuidString`.
public typealias CentralID = String

/// A Real Trainer's or Shifter's `CBPeripheral.identifier.uuidString`.
public typealias DeviceID = String

/// The three devices the Bridge connects to as a central (§4.1).
public enum DeviceKind: String, CaseIterable, Equatable, Hashable, Sendable {
    case hub, click, di2
}

/// The rider's and the bike's weight, in kg × 100, as PhysicalParam sends
/// them (§5.2). Integers, so a weight never drifts through floating point.
public struct Weights: Equatable, Sendable {
    public var riderKgX100: UInt32
    public var bikeKgX100: UInt32

    public init(riderKgX100: UInt32, bikeKgX100: UInt32) {
        self.riderKgX100 = riderKgX100
        self.bikeKgX100 = bikeKgX100
    }

    /// 75.00 kg until the rider enters theirs; the bike 8.30 kg (§4.7).
    public static let defaults = Weights(riderKgX100: 7500, bikeKgX100: 830)
}

/// What the app keeps between launches and hands to the core at launch (§4.8).
public struct Kept: Equatable, Sendable {
    public var weights: Weights
    /// The Known Device of each kind, if any.
    public var known: [DeviceKind: DeviceID]

    public init(weights: Weights = .defaults, known: [DeviceKind: DeviceID] = [:]) {
        self.weights = weights
        self.known = known
    }
}

/// Everything the app layer tells the core, fed to `BridgeCore.handle(_:at:)`.
public enum Input: Equatable, Sendable {
    /// The app launched, with what was kept from earlier launches.
    case started(Kept)
    /// The iPhone's Bluetooth state: on once both the central and the
    /// peripheral manager are powered on. `true` is sent again whenever the
    /// app comes back to the foreground, so the core can rebuild what's gone.
    case bluetooth(isOn: Bool)
    /// An advertisement seen while scanning (the scan has no service filter).
    case discovered(DeviceID, name: String?, services: [UUIDString], manufacturerData: [UInt8])
    /// A pending connection completed.
    case connected(DeviceID)
    /// A connection dropped, or a connection attempt failed.
    case disconnected(DeviceID)
    /// Every service and characteristic is discovered and every subscription
    /// the kind asks for (`DeviceKind.subscriptions`) has answered.
    case servicesFound(DeviceID, [UUIDString])
    /// A subscription the kind asks for was refused, as a Di2 does when its
    /// pairing is gone. Sent before that device's `servicesFound`.
    case subscriptionFailed(DeviceID, characteristic: UUIDString)
    /// The answer to a `read`. Empty when the read failed or the
    /// characteristic doesn't exist.
    case valueRead(DeviceID, characteristic: UUIDString, [UInt8])
    /// A notification or indication from a device.
    case valueChanged(DeviceID, characteristic: UUIDString, [UInt8])
    /// An External App subscribed to a Virtual Trainer characteristic.
    case appSubscribed(CentralID, characteristic: UUIDString)
    /// An External App unsubscribed. iOS has no disconnect callback on the
    /// peripheral side, so this is also how the core learns an app left.
    case appUnsubscribed(CentralID, characteristic: UUIDString)
    /// A write to a Virtual Trainer characteristic. The app layer has already
    /// answered the ATT write with success; result codes travel in `reply`.
    case appWrote(CentralID, characteristic: UUIDString, [UInt8])
    // `up` is the §3.1 label, and reads best at the call site: `.tapped(up: true)`.
    // swiftlint:disable identifier_name
    /// The on-screen + (`up`) or − button.
    case tapped(up: Bool)
    // swiftlint:enable identifier_name
    /// The rider changed a weight in Settings.
    case weightsChanged(Weights)
    /// The rider tapped Forget for a Known Device.
    case forget(DeviceKind)
    /// Every 100 ms. A tick that returns no outputs changes no state, so the
    /// log leaves those ticks out and replay still matches.
    case tick
}
