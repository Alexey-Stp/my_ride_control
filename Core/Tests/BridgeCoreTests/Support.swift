import BridgeCore

let appA: CentralID = "A0000000-0000-0000-0000-00000000000A"
let appB: CentralID = "B0000000-0000-0000-0000-00000000000B"

let hubID: DeviceID = "48000000-0000-0000-0000-000000000001"
let clickID: DeviceID = "C1000000-0000-0000-0000-000000000002"
let di2ID: DeviceID = "D2000000-0000-0000-0000-000000000003"

let controlPoint = VirtualTrainerGATT.controlPoint
let indoorBikeData = VirtualTrainerGATT.indoorBikeData
let machineStatus = VirtualTrainerGATT.status

/// Drives one `BridgeCore` through `handle`, keeping the clock and the
/// latest screen, so tests read like a ride.
struct Session {
    private(set) var core = BridgeCore()
    private(set) var now: Int64 = 0
    private(set) var screen: Screen?
    /// How each kind answered its last connect, for `reconnect`.
    fileprivate var setups: [DeviceKind: DeviceSetup] = [:]

    /// A launched core with Bluetooth on and no External App.
    static func launched() -> Session {
        var session = Session()
        session.send(.started(Kept()))
        session.send(.bluetooth(isOn: true))
        return session
    }

    /// A launched core with `app` subscribed to Control Point indications
    /// and Fitness Machine Status, as SYSTM and MyWhoosh do.
    static func withApp(_ app: CentralID = appA) -> Session {
        var session = launched()
        session.subscribe(app, to: controlPoint)
        session.subscribe(app, to: machineStatus)
        return session
    }

    @discardableResult
    mutating func send(_ input: Input, after milliseconds: Int64 = 0) -> [Output] {
        now += milliseconds
        let outputs = core.handle(input, at: now)
        if let latest = outputs.screens.last { screen = latest }
        return outputs
    }

    @discardableResult
    mutating func write(_ bytes: [UInt8], from app: CentralID = appA) -> [Output] {
        send(.appWrote(app, characteristic: controlPoint, bytes))
    }

    @discardableResult
    mutating func subscribe(_ app: CentralID, to characteristic: UUIDString) -> [Output] {
        send(.appSubscribed(app, characteristic: characteristic))
    }

    @discardableResult
    mutating func unsubscribe(_ app: CentralID, from characteristic: UUIDString) -> [Output] {
        send(.appUnsubscribed(app, characteristic: characteristic))
    }

    /// Ticks every 100 ms for `milliseconds` and returns everything they sent.
    @discardableResult
    mutating func ride(for milliseconds: Int64) -> [Output] {
        var outputs: [Output] = []
        for _ in 0..<(milliseconds / 100) {
            outputs += send(.tick, after: 100)
        }
        return outputs
    }

    var command: Command? { screen?.command }
}

extension Array where Element == Output {
    /// Control Point indications sent to `app`.
    func replies(to app: CentralID = appA) -> [[UInt8]] {
        compactMap { output -> [UInt8]? in
            guard case .reply(let central, let bytes) = output, central == app else { return nil }
            return bytes
        }
    }

    /// Every Control Point indication, whoever it goes to.
    var allReplies: [[UInt8]] {
        compactMap { output -> [UInt8]? in
            guard case .reply(_, let bytes) = output else { return nil }
            return bytes
        }
    }

    func notifications(on characteristic: UUIDString) -> [[UInt8]] {
        compactMap { output -> [UInt8]? in
            guard case .notify(let target, let bytes) = output, target == characteristic else { return nil }
            return bytes
        }
    }

    /// The Bluetooth work, leaving out screen and log lines and wakes.
    var bluetooth: [Output] {
        filter { output in
            switch output {
            case .screen, .log, .wake: return false
            default: return true
            }
        }
    }

    var screens: [Screen] {
        compactMap { output -> Screen? in
            guard case .screen(let screen) = output else { return nil }
            return screen
        }
    }

    var logs: [String] {
        compactMap { output -> String? in
            guard case .log(let text) = output else { return nil }
            return text
        }
    }
}

/// How a test device answers discovery: its ID, services and firmware text
/// (`nil`: no Device Information service).
struct DeviceSetup {
    let id: DeviceID
    let services: [UUIDString]
    let firmware: String?
}

extension Session {
    /// The Hub advertises `0x1826`, connects, reports its services and, when
    /// it has Device Information, its firmware revision.
    @discardableResult
    mutating func connectHub(
        _ id: DeviceID = hubID,
        name: String = "Zwift Hub",
        firmware: String? = "5.2.2",
        zwiftService: Bool = true
    ) -> [Output] {
        var services = [HubGATT.ftms]
        if firmware != nil { services.append(DeviceInformation.service) }
        if zwiftService { services.append(ZwiftGATT.service) }
        let advert = Input.discovered(id, name: name, services: [HubGATT.ftms], manufacturerData: [])
        return connect(DeviceSetup(id: id, services: services, firmware: firmware), kind: .hub, advert: advert)
    }

    /// A Click v2 right pod: manufacturer data `4A 09 0A`.
    @discardableResult
    mutating func connectClick(_ id: DeviceID = clickID) -> [Output] {
        let advert = Input.discovered(id, name: "Zwift Click", services: [], manufacturerData: [0x4A, 0x09, 0x0A])
        let setup = DeviceSetup(id: id, services: [ZwiftGATT.service, DeviceInformation.service], firmware: "1.1.0")
        return connect(setup, kind: .click, advert: advert)
    }

    /// The RD-R8150 derailleur, found by its name.
    @discardableResult
    mutating func connectDi2(_ id: DeviceID = di2ID) -> [Output] {
        let advert = Input.discovered(id, name: "RDR8150", services: [], manufacturerData: [0x4A, 0x04])
        let setup = DeviceSetup(id: id, services: [Di2GATT.service, DeviceInformation.service], firmware: "4.0.1")
        return connect(setup, kind: .di2, advert: advert)
    }

    /// The device drops and its pending connection completes again: the
    /// same services and firmware as when it first connected.
    @discardableResult
    mutating func reconnect(_ kind: DeviceKind) -> [Output] {
        guard let setup = setups[kind] else { return [] }
        var outputs = send(.disconnected(setup.id))
        outputs += answer(setup)
        return outputs
    }

    private mutating func connect(_ setup: DeviceSetup, kind: DeviceKind, advert: Input) -> [Output] {
        setups[kind] = setup
        return send(advert) + answer(setup)
    }

    private mutating func answer(_ setup: DeviceSetup) -> [Output] {
        var outputs = send(.connected(setup.id))
        outputs += send(.servicesFound(setup.id, setup.services))
        if let firmware = setup.firmware {
            let firmwareRevision = DeviceInformation.firmwareRevision
            let read = Input.valueRead(setup.id, characteristic: firmwareRevision, Array(firmware.utf8))
            outputs += send(read)
        }
        return outputs
    }
}

extension Array where Element == Output {
    /// The bytes written to one device's characteristic, in order.
    func writes(to id: DeviceID, on characteristic: UUIDString) -> [[UInt8]] {
        compactMap { output -> [UInt8]? in
            guard case .write(let target, let written, let bytes, _) = output,
                  target == id, written == characteristic else { return nil }
            return bytes
        }
    }

    /// Only the writes to devices, in order.
    var deviceWrites: [Output] {
        filter { output in
            if case .write = output { return true }
            return false
        }
    }
}
