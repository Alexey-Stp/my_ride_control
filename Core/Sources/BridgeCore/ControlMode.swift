/// FTMS Indoor Bike Simulation parameters, in FTMS units (§5.1, op `11`).
public struct Simulation: Equatable, Sendable {
    /// Wind speed, 0.001 m/s.
    public var wind: Int16
    /// Grade, 0.01 %.
    public var grade: Int16
    /// Rolling resistance coefficient, 0.0001.
    public var crr: UInt8
    // `Cw` is the FTMS field's own name (§5.1), so it keeps its two letters.
    // swiftlint:disable identifier_name
    /// Wind resistance coefficient, 0.01 kg/m.
    public var cw: UInt8

    public init(wind: Int16, grade: Int16, crr: UInt8, cw: UInt8) {
        self.wind = wind
        self.grade = grade
        self.crr = crr
        self.cw = cw
    }
    // swiftlint:enable identifier_name

    /// SIM with grade 0 %, wind 0, Crr 0.0040 and Cw 0.51 (§4.4).
    public static let flatRoad = Simulation(wind: 0, grade: 0, crr: 40, cw: 51)

    /// The six parameter bytes, as FTMS sends them.
    var bytes: [UInt8] {
        Wire.bytes(wind) + Wire.bytes(grade) + [crr, cw]
    }
}

/// The command the core keeps for the Hub (§4.4).
public enum Command: Equatable, Sendable {
    case erg(watts: Int16)
    case sim(Simulation)
}

/// The kept command and whether the External App stopped the ride (§4.4).
/// `HubLink` sends it to the Hub (§4.2).
struct ControlMode {
    /// FTMS `0x05` above this is capped: the Hub's own maximum.
    static let maxErgWatts: Int16 = 1000

    private(set) var kept: Command = .sim(.flatRoad)
    /// The External App's own `0x11` bytes for a kept SIM, which gears off
    /// sends unchanged (§4.4).
    private var keptRequest: [UInt8]?
    /// The command before a Stop or Pause; non-nil while stopped.
    private var beforeStop: (command: Command, request: [UInt8]?)?

    var stopped: Bool { beforeStop != nil }

    /// The kept command as the Hub gets it.
    var hubAction: HubAction {
        switch kept {
        case .erg(let watts): .erg(watts)
        case .sim(let simulation): .sim(simulation, request: keptRequest)
        }
    }

    /// A new ERG or SIM command from the External App, with its `0x11` bytes
    /// for SIM. It wins over any command saved by a Stop.
    mutating func set(_ command: Command, request: [UInt8]? = nil) {
        kept = command
        keptRequest = request
        beforeStop = nil
    }

    /// Reset, the External App leaving, or Bluetooth off: a flat road, and
    /// nothing left to resume.
    mutating func reset() {
        set(.sim(.flatRoad))
    }

    /// Stop or Pause: a flat road, keeping the command to resume. A second
    /// Stop keeps the command from before the first.
    mutating func stop() {
        if beforeStop == nil { beforeStop = (kept, keptRequest) }
        kept = .sim(.flatRoad)
        keptRequest = nil
    }

    /// Start or Resume: after a Stop, the saved command. Otherwise nothing.
    mutating func start() {
        guard let saved = beforeStop else { return }
        set(saved.command, request: saved.request)
    }
}
