/// Everything the core asks the app layer to do, in order.
public enum Output: Equatable, Sendable {
    /// Start or stop scanning, with no service filter. `true` restarts a
    /// running scan, since iOS reports each advertiser once per scan.
    case scan(Bool)
    /// A pending connection request, which never times out.
    case connect(DeviceID)
    /// Cancel a connection or a pending connection request.
    case cancel(DeviceID)
    /// Discover every service and characteristic, then subscribe to the
    /// kind's `subscriptions`; answer with `servicesFound`.
    case discoverAndSubscribe(DeviceID, kind: DeviceKind)
    /// Read a characteristic once; answer with `valueRead`.
    case read(DeviceID, characteristic: UUIDString)
    /// Write to a device's characteristic, keeping the order of writes.
    case write(DeviceID, characteristic: UUIDString, [UInt8], withResponse: Bool)
    /// Add the Fitness Machine service (§5.1) if iOS doesn't have it.
    case publishVirtualTrainer
    /// Start or stop advertising the Virtual Trainer. Advertising starts only
    /// once the service is added.
    case advertise(Bool)
    /// A Control Point indication to one External App.
    case reply(CentralID, [UInt8])
    /// A notification to every External App subscribed to the characteristic.
    case notify(characteristic: UUIDString, [UInt8])
    /// Save or clear a Known Device.
    case remember(DeviceKind, DeviceID?)
    /// The whole screen state, sent whenever it changes.
    case screen(Screen)
    /// A free-text line for the BLE log.
    case log(String)
    /// Feed an extra `tick` at this time, so something held until then (a
    /// gear write, §4.3) goes out on time, not on the next 100 ms tick.
    case wake(time: Int64)
}

/// One device's row on the ride screen (§4.7).
public enum DeviceStatus: Equatable, Sendable {
    /// No Known Device of this kind: scanning for one.
    case searching
    /// A Known Device with a connection pending: "Lost, waiting", or for the
    /// Di2, "Di2 asleep: press a button".
    case waiting
    /// Connected. The firmware revision arrives a moment after connecting.
    case connected(name: String?, firmware: String?)
    /// A subscription was refused, so the device is cancelled and not asked
    /// for again until the app is back on screen.
    case subscriptionFailed
}

/// How the Bridge drives the Hub, picked each time it connects (§4.2).
public enum ControlPath: Equatable, Sendable {
    case native
    case gearsOff(reason: String)
}

/// The last gear read-back (§4.3). Ratios are ratio × 10000.
public enum ReadBack: Equatable, Sendable {
    case matches(UInt32)
    case differs(sent: UInt32, got: UInt32)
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
    /// The Virtual Gear, 1–24.
    public var gear: Int
    /// A Shift past gear 1 or 24 flashes the number for 500 ms.
    public var gearFlashing: Bool
    public var hub: DeviceStatus
    public var click: DeviceStatus
    public var di2: DeviceStatus
    /// `nil` until the connected Hub's path is picked.
    public var path: ControlPath?
    public var readBack: ReadBack?
    /// A refusal from the Hub, shown until it next accepts a command.
    public var hubProblem: String?

    public init(
        bluetoothOn: Bool,
        externalAppConnected: Bool,
        command: Command,
        stopped: Bool,
        gear: Int = 12,
        gearFlashing: Bool = false,
        hub: DeviceStatus = .searching,
        click: DeviceStatus = .searching,
        di2: DeviceStatus = .searching,
        path: ControlPath? = nil,
        readBack: ReadBack? = nil,
        hubProblem: String? = nil
    ) {
        self.bluetoothOn = bluetoothOn
        self.externalAppConnected = externalAppConnected
        self.command = command
        self.stopped = stopped
        self.gear = gear
        self.gearFlashing = gearFlashing
        self.hub = hub
        self.click = click
        self.di2 = di2
        self.path = path
        self.readBack = readBack
        self.hubProblem = hubProblem
    }
}
