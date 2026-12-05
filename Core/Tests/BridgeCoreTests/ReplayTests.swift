import Testing
import BridgeCore

@Suite("§4.9 Replay")
struct ReplayTests {
    /// Writes a log the way the app does (`LogLine.lines`, so silent ticks
    /// are left out), then replays its IN lines into a fresh core and
    /// expects the same OUT lines.
    @Test("A logged ride replays to the same outputs")
    func replay() {
        var core = BridgeCore()
        var log: [String] = []
        var now: Int64 = 0
        func feed(_ input: Input, after milliseconds: Int64 = 0) {
            now += milliseconds
            log += LogLine.lines(for: input, at: now, outputs: core.handle(input, at: now))
        }
        feed(.started(Kept()))
        feed(.bluetooth(isOn: true), after: 400)
        feed(.appSubscribed(appA, characteristic: controlPoint), after: 5000)
        feed(.appSubscribed(appA, characteristic: machineStatus), after: 20)
        feed(.appSubscribed(appA, characteristic: indoorBikeData), after: 20)
        feed(.appWrote(appA, characteristic: controlPoint, [0x00]), after: 30)
        feed(.appWrote(appA, characteristic: controlPoint, [0x05, 0x31, 0x00]), after: 30)
        for _ in 0..<35 { feed(.tick, after: 100) }
        feed(.appWrote(appA, characteristic: controlPoint, [0x11, 0x00, 0x00, 0x32, 0x00, 0x28, 0x3C]), after: 10)
        feed(.appUnsubscribed(appA, characteristic: controlPoint), after: 2000)
        log.insert("0 APP peripheral state 5", at: 1)

        #expect(replayed(log) == log.filter { $0.contains(" OUT ") })
        let tickLines = log.filter { $0.contains(" IN  tick") }.count
        #expect(tickLines > 0 && tickLines < 35)
    }

    /// A ride with the Hub, the Click, the Di2 and an External App that
    /// feeds every input kind, logged the way the app does.
    @Test("A full ride with every input kind replays to the same outputs")
    func fullRideReplays() {
        var ride = RideLog()
        ride.connectsEverything()
        ride.appTakesControl()
        ride.shiftsEverywhere()
        ride.dropsAndForgets()

        #expect(replayed(ride.lines) == ride.lines.filter { $0.contains(" OUT ") })
        let inputs = ride.lines.filter { $0.contains(" IN  ") }
        let kinds = Set(inputs.compactMap { $0.split(separator: " ").dropFirst(2).first })
        #expect(kinds == [
            "started", "bluetooth", "discovered", "connected", "disconnected", "servicesFound",
            "subscriptionFailed", "valueRead",
            "valueChanged", "appSubscribed", "appUnsubscribed", "appWrote", "tapped", "weightsChanged",
            "forget", "tick"
        ])
    }

    private func replayed(_ log: [String]) -> [String] {
        var core = BridgeCore()
        var outputs: [String] = []
        for line in log {
            guard let parsed = LogLine.parseInput(line) else { continue }
            outputs += core.handle(parsed.input, at: parsed.at).map { LogLine.format($0, at: parsed.at) }
        }
        return outputs
    }
}

/// Feeds one core and keeps its log as the app writes it: silent ticks get
/// no line (§4.9).
private struct RideLog {
    private var core = BridgeCore()
    private(set) var lines: [String] = []
    private var now: Int64 = 0
    private let firmware = DeviceInformation.firmwareRevision

    mutating func feed(_ input: Input, after milliseconds: Int64 = 0) {
        now += milliseconds
        lines += LogLine.lines(for: input, at: now, outputs: core.handle(input, at: now))
    }

    mutating func ticks(_ count: Int) {
        for _ in 0..<count { feed(.tick, after: 100) }
    }

    /// Launch with a Known Hub; the Hub connects, then the Click and the Di2 are found.
    mutating func connectsEverything() {
        feed(.started(Kept(weights: Weights(riderKgX100: 7250, bikeKgX100: 830), known: [.hub: hubID])))
        feed(.bluetooth(isOn: true), after: 400)
        hubAnswers()
        feed(.discovered(clickID, name: "Zwift Click", services: [], manufacturerData: [0x4A, 0x09, 0x0A]), after: 200)
        feed(.connected(clickID), after: 300)
        feed(.servicesFound(clickID, [ZwiftGATT.service, DeviceInformation.service]), after: 40)
        feed(.valueRead(clickID, characteristic: firmware, Array("1.1.0".utf8)), after: 40)
        feed(.discovered(di2ID, name: "RDR 8150", services: [], manufacturerData: [0x4A, 0x04]), after: 200)
        feed(.connected(di2ID), after: 300)
        feed(.servicesFound(di2ID, [Di2GATT.service]), after: 40)
        ticks(5)
    }

    /// An External App takes control: ERG 150 W, the Hub's answers and ride data, then SIM 5 %.
    mutating func appTakesControl() {
        feed(.appSubscribed(appA, characteristic: controlPoint), after: 2000)
        feed(.appSubscribed(appA, characteristic: machineStatus), after: 20)
        feed(.appSubscribed(appA, characteristic: indoorBikeData), after: 20)
        feed(.appWrote(appA, characteristic: controlPoint, [0x00]), after: 30)
        feed(.appWrote(appA, characteristic: controlPoint, [0x05, 0x96, 0x00]), after: 30)
        feed(.valueChanged(hubID, characteristic: HubGATT.controlPoint, [0x80, 0x00, 0x01]), after: 40)
        feed(.valueChanged(hubID, characteristic: HubGATT.controlPoint, [0x80, 0x05, 0x01]), after: 40)
        feed(.valueChanged(hubID, characteristic: HubGATT.indoorBikeData,
                           [0x64, 0x02, 0x38, 0x09, 0x4C, 0x00, 0x14, 0x00, 0x78, 0x00, 0x00]), after: 200)
        ticks(12)
        feed(.appWrote(appA, characteristic: controlPoint, [0x11, 0x00, 0x00, 0xF4, 0x01, 0x28, 0x33]), after: 30)
        ticks(3)
    }

    /// Shifts from the Click, the Di2 and the buttons; a burst and its
    /// read-back; then taps past gear 24, which flash.
    mutating func shiftsEverywhere() {
        let idle: [UInt8] = [0x23, 0x08, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F]
        let plus: [UInt8] = [0x23, 0x08, 0xFF, 0xDF, 0xFF, 0xFF, 0x0F]
        feed(.valueChanged(clickID, characteristic: ZwiftGATT.async, idle), after: 500)
        feed(.valueChanged(clickID, characteristic: ZwiftGATT.async, plus), after: 300)
        feed(.valueChanged(clickID, characteristic: ZwiftGATT.async, idle), after: 150)
        ticks(3)
        feed(.valueChanged(di2ID, characteristic: Di2GATT.dfly, [0x20, 0xF0, 0x11, 0xF0, 0xF0]), after: 500)
        ticks(3)
        feed(.valueChanged(di2ID, characteristic: Di2GATT.dfly, [0x21, 0xF0, 0x11, 0xF0, 0x11]), after: 500)
        ticks(3)
        feed(.tapped(up: true), after: 1000)
        feed(.tapped(up: true), after: 30)
        feed(.tapped(up: true), after: 30)
        ticks(4)
        feed(.valueChanged(hubID, characteristic: ZwiftGATT.syncTX,
                           [0x3C, 0x08, 0x88, 0x04, 0x12, 0x06, 0x0A, 0x04, 0x40, 0xDC, 0xEC, 0x01]), after: 30)
        for _ in 0..<25 { feed(.tapped(up: true), after: 150) }
        ticks(8)
    }

    /// New weights, the Hub drops and comes back, the Di2 comes back
    /// refusing its subscription, the Click is forgotten, Bluetooth goes off
    /// and on, and the External App leaves.
    mutating func dropsAndForgets() {
        feed(.weightsChanged(Weights(riderKgX100: 7000, bikeKgX100: 900)), after: 2000)
        ticks(3)
        feed(.disconnected(hubID), after: 3000)
        ticks(3)
        hubAnswers()
        ticks(3)
        feed(.disconnected(di2ID), after: 2000)
        feed(.connected(di2ID), after: 300)
        feed(.subscriptionFailed(di2ID, characteristic: Di2GATT.dfly), after: 40)
        feed(.servicesFound(di2ID, [Di2GATT.service]), after: 10)
        feed(.disconnected(di2ID), after: 30)
        feed(.forget(.click), after: 2000)
        feed(.bluetooth(isOn: false), after: 2000)
        feed(.bluetooth(isOn: true), after: 3000)
        feed(.appUnsubscribed(appA, characteristic: controlPoint), after: 2000)
        ticks(5)
    }

    private mutating func hubAnswers() {
        feed(.connected(hubID), after: 300)
        feed(.servicesFound(hubID, [HubGATT.ftms, DeviceInformation.service, ZwiftGATT.service]), after: 40)
        feed(.valueRead(hubID, characteristic: firmware, Array("5.2.2".utf8)), after: 40)
        feed(.valueRead(hubID, characteristic: DeviceInformation.modelNumber, Array("06".utf8)), after: 20)
    }
}
