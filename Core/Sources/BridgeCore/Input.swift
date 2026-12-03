/// A characteristic or service UUID as CoreBluetooth prints it:
/// `"2AD9"` for a 16-bit UUID, the full form otherwise.
public typealias UUIDString = String

/// An External App's `CBCentral.identifier.uuidString`.
public typealias CentralID = String

/// Everything the app layer tells the core, fed to `BridgeCore.handle(_:at:)`.
public enum Input: Equatable, Sendable {
    /// The app launched.
    case started
    /// The iPhone's Bluetooth state. `true` is sent again whenever the app
    /// comes back to the foreground, so the core can rebuild what's gone.
    case bluetooth(isOn: Bool)
    /// An External App subscribed to a Virtual Trainer characteristic.
    case appSubscribed(CentralID, characteristic: UUIDString)
    /// An External App unsubscribed. iOS has no disconnect callback on the
    /// peripheral side, so this is also how the core learns an app left.
    case appUnsubscribed(CentralID, characteristic: UUIDString)
    /// A write to a Virtual Trainer characteristic. The app layer has already
    /// answered the ATT write with success; result codes travel in `reply`.
    case appWrote(CentralID, characteristic: UUIDString, [UInt8])
    /// Every 100 ms. A tick that returns no outputs changes no state, so the
    /// log leaves those ticks out and replay still matches.
    case tick
}
