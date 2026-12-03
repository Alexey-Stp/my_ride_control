/// Everything the core asks the app layer to do, in order.
public enum Output: Equatable, Sendable {
    /// Add the Fitness Machine service (§5.1) if iOS doesn't have it.
    case publishVirtualTrainer
    /// Start or stop advertising the Virtual Trainer. Advertising starts only
    /// once the service is added.
    case advertise(Bool)
    /// A Control Point indication to one External App.
    case reply(CentralID, [UInt8])
    /// A notification to every External App subscribed to the characteristic.
    case notify(characteristic: UUIDString, [UInt8])
    /// The whole screen state, sent whenever it changes.
    case screen(Screen)
    /// A free-text line for the BLE log.
    case log(String)
}

/// What the ride screen shows. SwiftUI draws it as it is.
public struct Screen: Equatable, Sendable {
    public var bluetoothOn: Bool
    /// An External App is subscribed to Control Point indications.
    public var externalAppConnected: Bool
    /// The kept command: ERG at some watts, or SIM.
    public var command: Command
    /// The External App stopped or paused the ride.
    public var stopped: Bool

    public init(bluetoothOn: Bool, externalAppConnected: Bool, command: Command, stopped: Bool) {
        self.bluetoothOn = bluetoothOn
        self.externalAppConnected = externalAppConnected
        self.command = command
        self.stopped = stopped
    }
}
