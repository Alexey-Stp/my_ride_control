/// The Virtual Trainer's GATT layout (§5.1). The app layer builds the
/// Fitness Machine service from these, in this order, on every launch.
public enum VirtualTrainerGATT {
    public static let localName = "VirtualCog Bridge"

    public static let service: UUIDString = "1826"
    public static let feature: UUIDString = "2ACC"
    public static let indoorBikeData: UUIDString = "2AD2"
    public static let trainingStatus: UUIDString = "2AD3"
    public static let supportedPowerRange: UUIDString = "2AD8"
    public static let controlPoint: UUIDString = "2AD9"
    public static let status: UUIDString = "2ADA"

    /// Static. Machine features: Cadence (bit 1), Power Measurement (bit 14).
    /// Target settings: Power (bit 3), Indoor Bike Simulation (bit 13).
    public static let featureValue: [UInt8] = [0x02, 0x40, 0x00, 0x00, 0x08, 0x20, 0x00, 0x00]
    /// Static. 0 W to 1000 W in 1 W steps: the Hub's own range.
    public static let supportedPowerRangeValue: [UInt8] = [0x00, 0x00, 0xE8, 0x03, 0x01, 0x00]
    /// Answered to every read: flags 0, status "Other". Never notified.
    public static let trainingStatusValue: [UInt8] = [0x00, 0x00]
}

/// The External Apps' subscriptions, the advertising rule, the Control Point
/// and the once-a-second ride data (§4.5, §4.6, §5.1).
struct VirtualTrainer {
    private var controlPointSubscribers: Set<CentralID> = []
    private var statusSubscribers: Set<CentralID> = []
    private var bikeDataSubscribers: Set<CentralID> = []
    private var nextFrameAt: Int64?
    /// The Hub's latest values; zeros while the Hub is missing (§4.6).
    private(set) var rideData = RideData()

    /// An External App is subscribed to Control Point indications.
    var appConnected: Bool { !controlPointSubscribers.isEmpty }

    // MARK: Subscriptions and advertising

    mutating func subscribe(_ central: CentralID, to characteristic: UUIDString, at now: Int64) -> [Output] {
        switch characteristic {
        case VirtualTrainerGATT.controlPoint:
            let first = controlPointSubscribers.isEmpty
            controlPointSubscribers.insert(central)
            return first ? [.advertise(false)] : []
        case VirtualTrainerGATT.status:
            statusSubscribers.insert(central)
            return []
        case VirtualTrainerGATT.indoorBikeData:
            let first = bikeDataSubscribers.isEmpty
            bikeDataSubscribers.insert(central)
            guard first else { return [] }
            nextFrameAt = now + 1000
            return [frame]
        default:
            // Training Status: accepted, never notified.
            return []
        }
    }

    mutating func unsubscribe(_ central: CentralID, from characteristic: UUIDString) {
        switch characteristic {
        case VirtualTrainerGATT.controlPoint:
            controlPointSubscribers.remove(central)
        case VirtualTrainerGATT.status:
            statusSubscribers.remove(central)
        case VirtualTrainerGATT.indoorBikeData:
            bikeDataSubscribers.remove(central)
            if bikeDataSubscribers.isEmpty { nextFrameAt = nil }
        default:
            break
        }
    }

    /// Bluetooth off: iOS drops every subscription.
    mutating func dropAllSubscriptions() {
        controlPointSubscribers = []
        statusSubscribers = []
        bikeDataSubscribers = []
        nextFrameAt = nil
    }

    // MARK: Ride data

    /// The Hub's latest speed, cadence and power, for the next frame.
    mutating func update(_ data: RideData) {
        rideData = data
    }

    mutating func tick(at now: Int64) -> [Output] {
        guard let due = nextFrameAt, now >= due else { return [] }
        nextFrameAt = now + 1000
        return [frame]
    }

    private var frame: Output {
        .notify(characteristic: VirtualTrainerGATT.indoorBikeData, IndoorBikeData.frame(rideData))
    }

    // MARK: Control Point

    /// Answers one Control Point write at once, locally, and applies it to
    /// the kept command. Never waits for the Hub (§5.1, reply rule). Also
    /// returns what the Hub must now get, if anything (§4.4).
    func write(
        _ bytes: [UInt8],
        from central: CentralID,
        to controlMode: inout ControlMode
    ) -> (outputs: [Output], action: HubAction?) {
        guard let request = ControlPointRequest(bytes) else {
            return ([.log("empty Control Point write ignored")], nil)
        }
        let applied = Self.apply(request.kind, bytes: bytes, to: &controlMode)
        let (result, status, action) = (applied.result, applied.status, applied.action)
        var outputs: [Output] = []
        if controlPointSubscribers.contains(central) {
            outputs.append(.reply(central, [0x80, request.opCode, result.rawValue]))
        } else {
            outputs.append(.log("no reply: \(central) is not subscribed to Control Point indications"))
        }
        if let status, !statusSubscribers.isEmpty {
            outputs.append(.notify(characteristic: VirtualTrainerGATT.status, status))
        }
        return (outputs, action)
    }

    /// The reply's result code, the Fitness Machine Status to send, and what
    /// the Hub must get (§4.4 table). Request Control, Reset, Start and Stop
    /// themselves never go to the Hub; their effect on the road does.
    private static func apply(
        _ request: ControlPointRequest.Kind,
        bytes: [UInt8],
        to controlMode: inout ControlMode
    ) -> Applied {
        switch request {
        case .requestControl:
            return Applied(.success, nil, nil)
        case .reset:
            controlMode.reset()
            return Applied(.success, [0x01], .flatRoad)
        case .targetPower(let watts):
            let applied = watts > 0 ? min(watts, ControlMode.maxErgWatts) : 0
            controlMode.set(applied > 0 ? .erg(watts: applied) : .sim(.flatRoad))
            return Applied(.success, [0x08] + Wire.bytes(applied), applied > 0 ? .erg(applied) : .flatRoad)
        case .start:
            let wasStopped = controlMode.stopped
            controlMode.start()
            return Applied(.success, [0x04], wasStopped ? HubAction(controlMode.kept) : nil)
        case .stop(let pause):
            controlMode.stop()
            return Applied(.success, [0x02, pause ? 0x02 : 0x01], .flatRoad)
        case .simulation(let simulation):
            controlMode.set(.sim(simulation))
            return Applied(.success, [0x12] + simulation.bytes, .sim(simulation, request: bytes))
        case .notSupported:
            return Applied(.opCodeNotSupported, nil, nil)
        case .invalidParameter:
            return Applied(.invalidParameter, nil, nil)
        }
    }
}

/// What one Control Point command did: the reply's result code, the
/// Fitness Machine Status to send, and what the Hub must get.
private struct Applied {
    let result: ResultCode
    let status: [UInt8]?
    let action: HubAction?

    init(_ result: ResultCode, _ status: [UInt8]?, _ action: HubAction?) {
        self.result = result
        self.status = status
        self.action = action
    }
}

/// Result codes used in Control Point replies. Never `04` Operation Failed
/// or `05` Control Not Permitted (§5.1).
enum ResultCode: UInt8 {
    case success = 0x01
    case opCodeNotSupported = 0x02
    case invalidParameter = 0x03
}

/// One Control Point write, parsed (§5.1, Control Point table).
struct ControlPointRequest: Equatable {
    enum Kind: Equatable {
        case requestControl
        case reset
        case targetPower(Int16)
        case start
        case stop(pause: Bool)
        case simulation(Simulation)
        case notSupported
        case invalidParameter
    }

    let opCode: UInt8
    let kind: Kind

    /// `nil` for an empty write, which has no opcode to answer.
    init?(_ bytes: [UInt8]) {
        guard let opCode = bytes.first else { return nil }
        let parameter = Array(bytes.dropFirst())
        self.opCode = opCode
        switch opCode {
        case 0x00:
            kind = .requestControl
        case 0x01:
            kind = .reset
        case 0x05:
            kind = parameter.count >= 2 ? .targetPower(Wire.int16(parameter, at: 0)) : .invalidParameter
        case 0x07:
            kind = .start
        case 0x08:
            // Without its parameter byte, or with any value but 02: Stop.
            kind = .stop(pause: parameter.first == 0x02)
        case 0x11:
            guard parameter.count >= 4 else {
                kind = .invalidParameter
                return
            }
            kind = .simulation(Simulation(
                wind: Wire.int16(parameter, at: 0),
                grade: Wire.int16(parameter, at: 2),
                crr: parameter.count > 4 ? parameter[4] : Simulation.flatRoad.crr,
                cw: parameter.count > 5 ? parameter[5] : Simulation.flatRoad.cw))
        default:
            // 04 Resistance (LEVEL doesn't exist) and everything else.
            kind = .notSupported
        }
    }
}

/// The values in an Indoor Bike Data frame, in FTMS units.
struct RideData: Equatable {
    /// 0.01 km/h.
    var speed: UInt16 = 0
    /// 0.5 rpm.
    var cadence: UInt16 = 0
    /// 1 W.
    var power: Int16 = 0
}

enum IndoorBikeData {
    /// Always 8 bytes with the same flags (`44 00`: speed, cadence, power),
    /// because MyWhoosh locks onto the fields of the first frame (§5.1).
    static func frame(_ data: RideData) -> [UInt8] {
        [0x44, 0x00] + Wire.bytes(data.speed) + Wire.bytes(data.cadence) + Wire.bytes(data.power)
    }
}
