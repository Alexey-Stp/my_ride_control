import Testing
@testable import BridgeCore

/// §4.4: the kept command, as far as build step 1 goes (no Hub yet).
@Suite("§4.4 Control Mode: the kept command")
struct ControlModeTests {
    /// `11 00 00 32 00 28 3C`: no wind, 0.5 % grade, Crr 0.0040, Cw 0.60.
    private let gentleClimb = Simulation(wind: 0, grade: 50, crr: 40, cw: 60)

    @Test("Launch: SIM on a flat road")
    func startsFlat() {
        let session = Session.launched()
        #expect(session.command == .sim(.flatRoad))
        #expect(Simulation.flatRoad == Simulation(wind: 0, grade: 0, crr: 40, cw: 51))
    }

    @Test("0x05 with W > 0: ERG at W")
    func targetPower() {
        var session = Session.withApp()
        session.write([0x05, 0x31, 0x00])
        #expect(session.command == .erg(watts: 49))
    }

    @Test("0x05 above 1000 W: ERG at 1000 W")
    func targetPowerCapped() {
        var session = Session.withApp()
        session.write([0x05, 0xDC, 0x05])
        #expect(session.command == .erg(watts: 1000))
    }

    @Test("0x05 with W ≤ 0: flat road", arguments: [[0x05, 0x00, 0x00], [0x05, 0x9C, 0xFF]] as [[UInt8]])
    func zeroWattsIsFlatRoad(request: [UInt8]) {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        session.write(request)
        #expect(session.command == .sim(.flatRoad))
    }

    @Test("0x11: SIM with its values")
    func simulation() {
        var session = Session.withApp()
        session.write([0x11, 0x00, 0x00, 0x32, 0x00, 0x28, 0x3C])
        #expect(session.command == .sim(gentleClimb))
    }

    @Test("0x11 without Crr and Cw: 0.0040 and 0.51")
    func simulationDefaults() {
        var session = Session.withApp()
        session.write([0x11, 0x00, 0x00, 0x32, 0x00])
        #expect(session.command == .sim(Simulation(wind: 0, grade: 50, crr: 40, cw: 51)))
    }

    @Test("0x11 with a negative grade and wind")
    func simulationNegative() {
        var session = Session.withApp()
        // wind −1.000 m/s, grade −2.50 %
        session.write([0x11, 0x18, 0xFC, 0x06, 0xFF, 0x28, 0x33])
        #expect(session.command == .sim(Simulation(wind: -1000, grade: -250, crr: 40, cw: 51)))
    }

    @Test("0x01 Reset: flat road")
    func reset() {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        session.write([0x01])
        #expect(session.command == .sim(.flatRoad))
    }

    @Test("0x08 Stop, then 0x07 Start: back to the command before the Stop")
    func stopThenStart() {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        session.write([0x08, 0x01])
        #expect(session.command == .sim(.flatRoad))
        #expect(session.screen?.stopped == true)
        session.write([0x07])
        #expect(session.command == .erg(watts: 200))
        #expect(session.screen?.stopped == false)
    }

    @Test("0x08 Pause behaves like Stop")
    func pauseThenResume() {
        var session = Session.withApp()
        session.write([0x11, 0x00, 0x00, 0x32, 0x00, 0x28, 0x3C])
        session.write([0x08, 0x02])
        #expect(session.command == .sim(.flatRoad))
        session.write([0x07])
        #expect(session.command == .sim(gentleClimb))
    }

    @Test("A second Stop keeps the command from before the first")
    func stopTwice() {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        session.write([0x08, 0x01])
        session.write([0x08, 0x01])
        session.write([0x07])
        #expect(session.command == .erg(watts: 200))
    }

    @Test("0x07 without a Stop changes nothing")
    func startWithoutStop() {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        session.write([0x07])
        #expect(session.command == .erg(watts: 200))
    }

    @Test("A new target after a Stop wins over the saved command")
    func newTargetAfterStop() {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        session.write([0x08, 0x01])
        session.write([0x05, 0x96, 0x00])
        session.write([0x07])
        #expect(session.command == .erg(watts: 150))
        #expect(session.screen?.stopped == false)
    }

    @Test("A Reset after a Stop: Start stays on the flat road")
    func resetAfterStop() {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        session.write([0x08, 0x01])
        session.write([0x01])
        session.write([0x07])
        #expect(session.command == .sim(.flatRoad))
    }

    @Test("Commands answered 02 or 03 change nothing", arguments: [
        [0x04, 0x0A], [0x09], [0x05, 0x31], [0x11, 0x00, 0x00, 0x32], [0x00]
    ] as [[UInt8]])
    func refusedCommandsChangeNothing(request: [UInt8]) {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        session.write(request)
        #expect(session.command == .erg(watts: 200))
    }

    @Test("The External App leaves mid-ERG: flat road")
    func appLeavesMidErg() {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        session.unsubscribe(appA, from: controlPoint)
        #expect(session.command == .sim(.flatRoad))
    }

    @Test("Bluetooth off mid-ERG: the app counts as gone, flat road")
    func bluetoothOffMidErg() {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        session.send(.bluetooth(isOn: false))
        #expect(session.command == .sim(.flatRoad))
    }

    @Test("Bluetooth off with no app subscribed: flat road, and nothing left to resume")
    func bluetoothOffWithoutSubscriber() {
        var session = Session.launched()
        session.write([0x05, 0xC8, 0x00])
        session.write([0x08, 0x01])
        session.send(.bluetooth(isOn: false))
        session.send(.bluetooth(isOn: true))
        session.write([0x07])
        #expect(session.command == .sim(.flatRoad))
    }

    @Test("Two apps: the latest command wins")
    func latestWins() {
        var session = Session.withApp()
        session.subscribe(appB, to: controlPoint)
        session.write([0x05, 0xC8, 0x00], from: appA)
        session.write([0x11, 0x00, 0x00, 0x32, 0x00, 0x28, 0x3C], from: appB)
        #expect(session.command == .sim(gentleClimb))
    }
}
