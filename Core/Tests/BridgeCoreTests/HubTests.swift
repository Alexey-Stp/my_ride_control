import Testing
import BridgeCore

let syncRX = ZwiftGATT.syncRX
let hubCP = HubGATT.controlPoint

/// A native write to the Hub (§5.2: every native command goes to …0003 without response).
func native(_ bytes: [UInt8]) -> Output {
    .write(hubID, characteristic: syncRX, bytes, withResponse: false)
}

/// An FTMS Control Point write to the Hub, with response.
func ftms(_ bytes: [UInt8]) -> Output {
    .write(hubID, characteristic: hubCP, bytes, withResponse: true)
}

/// §5.2 connect sequence messages.
let handshake: [UInt8] = [0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x01]
let initMessage: [UInt8] = [0x41, 0x08, 0x05]
let flatGrade: [UInt8] = [0x04, 0x22, 0x02, 0x10, 0x00]
/// Gear 12, 8.30 kg, 75.00 kg.
let physical12: [UInt8] = [0x04, 0x2A, 0x0A, 0x10, 0xC0, 0xBB, 0x01, 0x20, 0xBE, 0x06, 0x28, 0xCC, 0x3A]
/// "Grade from SIM" for a flat road: wind 0, grade 0, CWa 5100, Crr 400.
let flatSim: [UInt8] = [0x04, 0x22, 0x0A, 0x08, 0x00, 0x10, 0x00, 0x18, 0xEC, 0x27, 0x20, 0x90, 0x03]
/// `11 00 00 F4 01 28 33` (5.00 %, Crr 0.0040, Cw 0.51) as "Grade from SIM".
let fivePercent: [UInt8] = [0x04, 0x22, 0x0B, 0x08, 0x00, 0x10, 0xE8, 0x07, 0x18, 0xEC, 0x27, 0x20, 0x90, 0x03]
let gear12: [UInt8] = [0x04, 0x2A, 0x04, 0x10, 0xC0, 0xBB, 0x01]

@Suite("§4.2 Control path and connect sequence")
struct HubPathTests {
    @Test("Native: the five-step sequence, flat road kept")
    func nativeSequence() {
        var session = Session.launched()
        let out = session.connectHub()
        #expect(out.deviceWrites == [native(handshake), native(initMessage), native(flatGrade), native(physical12),
                                     native(flatSim)])
        #expect(session.screen?.path == .native)
    }

    @Test("Step 5: a kept ERG goes as FTMS 0x05")
    func keptErgAtConnect() {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        let out = session.connectHub()
        #expect(out.deviceWrites.last == ftms([0x05, 0xC8, 0x00]))
    }

    @Test("Step 5: a kept SIM goes as one Grade from SIM message (§5.2 SIM conversion example)")
    func keptSimAtConnect() {
        var session = Session.withApp()
        session.write([0x11, 0x00, 0x00, 0xF4, 0x01, 0x28, 0x33])
        let out = session.connectHub()
        #expect(out.deviceWrites.last == native(fivePercent))
    }

    @Test("SIM conversion: wind ÷ 10 and a negative grade, both zigzag")
    func windAndNegativeGrade() {
        var session = Session.withApp()
        // wind −1.000 m/s, grade −2.50 %
        session.write([0x11, 0x18, 0xFC, 0x06, 0xFF, 0x28, 0x33])
        let out = session.connectHub()
        #expect(out.deviceWrites.last
            == native([0x04, 0x22, 0x0C, 0x08, 0xC7, 0x01, 0x10, 0xF3, 0x03, 0x18, 0xEC, 0x27, 0x20, 0x90, 0x03]))
    }

    @Test("Step 4: PhysicalParam carries the kept weights (Zwift's capture: 8.31 kg, 85.00 kg)")
    func weightsFromKept() {
        var session = Session()
        session.send(.started(Kept(weights: Weights(riderKgX100: 8500, bikeKgX100: 831))))
        session.send(.bluetooth(isOn: true))
        let out = session.connectHub()
        #expect(out.deviceWrites.contains(
            native([0x04, 0x2A, 0x0A, 0x10, 0xC0, 0xBB, 0x01, 0x20, 0xBF, 0x06, 0x28, 0xB4, 0x42])))
    }

    @Test("The gear survives until the Hub connects, and the sequence runs again on each reconnect")
    func gearSurvivesReconnect() {
        var session = Session.launched()
        session.send(.tapped(up: true))
        session.send(.tapped(up: true))
        let physical14: [UInt8] = [0x04, 0x2A, 0x0A, 0x10, 0xA8, 0xDC, 0x01, 0x20, 0xBE, 0x06, 0x28, 0xCC, 0x3A]
        #expect(session.connectHub().deviceWrites.contains(native(physical14)))
        let again = session.reconnect(.hub)
        #expect(again.deviceWrites == [native(handshake), native(initMessage), native(flatGrade), native(physical14),
                                       native(flatSim)])
    }

    @Test("Review Focus 1: no Zwift service means Gears off, the kept command as FTMS, and Shifts do nothing")
    func gearsOffWithoutZwiftService() {
        var session = Session.launched()
        let out = session.connectHub(zwiftService: false)
        #expect(out.deviceWrites == [ftms([0x11, 0x00, 0x00, 0x00, 0x00, 0x28, 0x33])])
        #expect(session.screen?.path == .gearsOff(reason: "no Zwift service"))
        let tap = session.send(.tapped(up: true))
        #expect(session.screen?.gear == 12)
        #expect(tap.logs.contains("Gears off: Shift ignored"))
    }

    @Test("Review Focus 3: firmware compared part by part as numbers", arguments: [
        ("5.2.2", ControlPath.native),
        ("5.2.2\u{0}", .native),
        ("5.10.0", .native),
        ("5.2", .native),
        ("6.0.0", .native),
        ("5.1.9", .gearsOff(reason: "firmware 5.1.9 is older than 5.2.0")),
        ("4.9", .gearsOff(reason: "firmware 4.9 is older than 5.2.0")),
        ("v5.2.2", .gearsOff(reason: "firmware unreadable")),
        ("5..2", .gearsOff(reason: "firmware unreadable")),
        ("", .gearsOff(reason: "firmware unreadable"))
    ])
    func firmwareVariants(firmware: String, path: ControlPath) {
        var session = Session.launched()
        session.connectHub(firmware: firmware)
        #expect(session.screen?.path == path)
    }

    @Test("No Device Information service: Gears off, decided at once")
    func noDeviceInformation() {
        var session = Session.launched()
        let out = session.connectHub(firmware: nil)
        #expect(session.screen?.path == .gearsOff(reason: "firmware unreadable"))
        #expect(out.deviceWrites == [ftms([0x11, 0x00, 0x00, 0x00, 0x00, 0x28, 0x33])])
    }

    @Test("The path is cleared while the Hub is lost")
    func pathClearedWhenLost() {
        var session = Session.launched()
        session.connectHub()
        session.send(.disconnected(hubID))
        #expect(session.screen?.path == nil)
    }
}
