import Testing
import BridgeCore

/// §4.3 and §5.2: Shifts and weights to the Hub, the 100 ms limit and the read-back.
@Suite("§4.3 Gear writes")
struct GearWriteTests {
    private let readBackRequest: [UInt8] = [0x00, 0x08, 0x88, 0x04]
    private let fivePercentFTMS: [UInt8] = [0x11, 0x00, 0x00, 0xF4, 0x01, 0x28, 0x33]
    /// Gear 15 (3.03) and gear 13 (2.61).
    private let gear15: [UInt8] = [0x04, 0x2A, 0x04, 0x10, 0xDC, 0xEC, 0x01]
    private let gear13: [UInt8] = [0x04, 0x2A, 0x04, 0x10, 0xF4, 0xCB, 0x01]
    private let gear14: [UInt8] = [0x04, 0x2A, 0x04, 0x10, 0xA8, 0xDC, 0x01]
    private let physical85: [UInt8] = [0x04, 0x2A, 0x0A, 0x10, 0xC0, 0xBB, 0x01, 0x20, 0xBF, 0x06, 0x28, 0xB4, 0x42]

    /// A native Hub connected a second ago: the connect sequence's gear write
    /// and its read-back are done, so the 100 ms limit doesn't hold anything.
    private func nativeHub() -> Session {
        var session = Session.withApp()
        session.connectHub()
        session.send(.tick, after: 1000)
        return session
    }

    /// Gears 13, 14, 15 with the last write at +100: then the read-back at +200.
    private func burst(on session: inout Session) {
        session.send(.tapped(up: true), after: 1000)
        session.send(.tapped(up: true), after: 30)
        session.send(.tapped(up: true), after: 30)
        session.send(.tick, after: 40)
        session.send(.tick, after: 100)
    }

    @Test("§5.2 gear table: every gear's message", arguments: [
        (1, [0x04, 0x2A, 0x03, 0x10, 0xCC, 0x3A]), (2, [0x04, 0x2A, 0x03, 0x10, 0xFC, 0x43]),
        (3, [0x04, 0x2A, 0x03, 0x10, 0xAC, 0x4D]), (4, [0x04, 0x2A, 0x03, 0x10, 0xDC, 0x56]),
        (5, [0x04, 0x2A, 0x03, 0x10, 0x8C, 0x60]), (6, [0x04, 0x2A, 0x03, 0x10, 0xE8, 0x6B]),
        (7, [0x04, 0x2A, 0x03, 0x10, 0xC4, 0x77]), (8, [0x04, 0x2A, 0x04, 0x10, 0xA0, 0x83, 0x01]),
        (9, [0x04, 0x2A, 0x04, 0x10, 0xA8, 0x91, 0x01]), (10, [0x04, 0x2A, 0x04, 0x10, 0xB0, 0x9F, 0x01]),
        (11, [0x04, 0x2A, 0x04, 0x10, 0xB8, 0xAD, 0x01]), (12, [0x04, 0x2A, 0x04, 0x10, 0xC0, 0xBB, 0x01]),
        (13, [0x04, 0x2A, 0x04, 0x10, 0xF4, 0xCB, 0x01]), (14, [0x04, 0x2A, 0x04, 0x10, 0xA8, 0xDC, 0x01]),
        (15, [0x04, 0x2A, 0x04, 0x10, 0xDC, 0xEC, 0x01]), (16, [0x04, 0x2A, 0x04, 0x10, 0x90, 0xFD, 0x01]),
        (17, [0x04, 0x2A, 0x04, 0x10, 0xD4, 0x90, 0x02]), (18, [0x04, 0x2A, 0x04, 0x10, 0x98, 0xA4, 0x02]),
        (19, [0x04, 0x2A, 0x04, 0x10, 0xDC, 0xB7, 0x02]), (20, [0x04, 0x2A, 0x04, 0x10, 0xA0, 0xCB, 0x02]),
        (21, [0x04, 0x2A, 0x04, 0x10, 0xD8, 0xE2, 0x02]), (22, [0x04, 0x2A, 0x04, 0x10, 0x90, 0xFA, 0x02]),
        (23, [0x04, 0x2A, 0x04, 0x10, 0xC8, 0x91, 0x03]), (24, [0x04, 0x2A, 0x04, 0x10, 0xF4, 0xAC, 0x03])
    ] as [(Int, [UInt8])])
    func gearTable(gear: Int, bytes: [UInt8]) {
        var session = Session.launched()
        session.connectHub()
        var writes: [[UInt8]] = []
        let taps = gear == 12 ? [true, false] : Array(repeating: gear > 12, count: abs(gear - 12))
        for isUp in taps {
            writes += session.send(.tapped(up: isUp), after: 100).writes(to: hubID, on: syncRX)
        }
        #expect(session.screen?.gear == gear)
        #expect(writes.last == bytes)
    }

    @Test("At most one gear write per 100 ms; a burst collapses to the latest gear, then one read-back")
    func burstCollapses() {
        var session = nativeHub()
        #expect(session.send(.tapped(up: true), after: 1000).deviceWrites == [native(gear13)])
        #expect(session.send(.tapped(up: true), after: 30).deviceWrites.isEmpty)
        #expect(session.send(.tapped(up: true), after: 30).deviceWrites.isEmpty)
        #expect(session.send(.tick, after: 40).deviceWrites == [native(gear15)])
        #expect(session.send(.tick, after: 100).deviceWrites == [native(readBackRequest)])
        #expect(session.send(.tick, after: 100).deviceWrites.isEmpty)
    }

    @Test("Read-back reply field 8 matches: shown and logged, on …0004 or …0002",
          arguments: [ZwiftGATT.syncTX, ZwiftGATT.async])
    func readBackMatches(characteristic: UUIDString) {
        var session = nativeHub()
        burst(on: &session)
        let reply: [UInt8] = [0x3C, 0x08, 0x88, 0x04, 0x12, 0x06, 0x0A, 0x04, 0x40, 0xDC, 0xEC, 0x01]
        let out = session.send(.valueChanged(hubID, characteristic: characteristic, reply))
        #expect(session.screen?.readBack == .matches(30300))
        #expect(out.logs.contains("gear read-back matches 3.03"))
    }

    @Test("Read-back reply that differs: shown and logged")
    func readBackDiffers() {
        var session = nativeHub()
        burst(on: &session)
        let reply: [UInt8] = [0x3C, 0x08, 0x88, 0x04, 0x12, 0x06, 0x0A, 0x04, 0x40, 0xF4, 0xCB, 0x01]
        let out = session.send(.valueChanged(hubID, characteristic: ZwiftGATT.syncTX, reply))
        #expect(session.screen?.readBack == .differs(sent: 30300, got: 26100))
        #expect(out.logs.contains("gear read-back differs: sent 3.03, Hub has 2.61"))
    }

    @Test("Review Focus 2: a read-back ratio of UInt32.max is shown, not a crash")
    func readBackHugeRatio() {
        var session = nativeHub()
        burst(on: &session)
        let reply: [UInt8] = [0x3C, 0x08, 0x88, 0x04, 0x12, 0x08, 0x0A, 0x06, 0x40, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F]
        let out = session.send(.valueChanged(hubID, characteristic: ZwiftGATT.syncTX, reply))
        #expect(session.screen?.readBack == .differs(sent: 30300, got: UInt32.max))
        #expect(out.logs.contains("gear read-back differs: sent 3.03, Hub has 429496.73"))
    }

    @Test("A reply to a read-back that a newer gear write superseded is ignored; the next one counts")
    func staleReadBackIgnored() {
        var session = nativeHub()
        burst(on: &session)
        session.send(.tapped(up: false), after: 50)
        let oldReply: [UInt8] = [0x3C, 0x08, 0x88, 0x04, 0x12, 0x06, 0x0A, 0x04, 0x40, 0xDC, 0xEC, 0x01]
        let out = session.send(.valueChanged(hubID, characteristic: ZwiftGATT.syncTX, oldReply), after: 10)
        #expect(out.logs.isEmpty)
        #expect(session.screen?.readBack == nil)
        session.send(.tick, after: 100)
        let newReply: [UInt8] = [0x3C, 0x08, 0x88, 0x04, 0x12, 0x06, 0x0A, 0x04, 0x40, 0xA8, 0xDC, 0x01]
        session.send(.valueChanged(hubID, characteristic: ZwiftGATT.syncTX, newReply), after: 10)
        #expect(session.screen?.readBack == .matches(28200))
    }

    @Test("Review Focus 2: garbage, another DataId and a bare 3C leave the read-back alone",
          arguments: [[0x3C, 0x08], [0x3C, 0x08, 0x01, 0x12, 0x06, 0x0A, 0x04, 0x40, 0xDC, 0xEC, 0x01], [0x3C]]
            as [[UInt8]])
    func readBackGarbage(reply: [UInt8]) {
        var session = nativeHub()
        burst(on: &session)
        session.send(.valueChanged(hubID, characteristic: ZwiftGATT.syncTX, reply))
        #expect(session.screen?.readBack == nil)
    }

    @Test("A flat-road gear message counts as a gear write and gets its read-back")
    func flatRoadArmsReadBack() {
        var session = nativeHub()
        session.write([0x05, 0x96, 0x00])
        session.send(.tick, after: 1000)
        #expect(session.write([0x01]).deviceWrites == [native(flatGrade), native(gear12)])
        #expect(session.send(.tick, after: 100).deviceWrites == [native(readBackRequest)])
    }

    @Test("In ERG a Shift changes the screen only; the gear goes after the next SIM's grade")
    func ergShiftsScreenOnly() {
        var session = nativeHub()
        session.write([0x05, 0x96, 0x00])
        #expect(session.send(.tapped(up: true), after: 1000).deviceWrites.isEmpty)
        #expect(session.screen?.gear == 13)
        #expect(session.write(fivePercentFTMS).deviceWrites == [native(fivePercent), native(gear13)])
    }

    @Test("No read-back goes out once ERG starts, even right after a gear write (§4.3)")
    func noReadBackInErg() {
        var session = nativeHub()
        session.send(.tapped(up: true), after: 1000)
        session.write([0x05, 0x96, 0x00])
        #expect(session.send(.tick, after: 100).writes(to: hubID, on: syncRX).isEmpty)
        #expect(session.ride(for: 500).writes(to: hubID, on: syncRX).isEmpty)
    }

    @Test("A weight change in SIM sends PhysicalParam at once")
    func weightsInSim() {
        var session = nativeHub()
        let out = session.send(.weightsChanged(Weights(riderKgX100: 8500, bikeKgX100: 831)))
        #expect(out.deviceWrites == [native(physical85)])
    }

    @Test("A weight change in ERG waits for the next SIM, after its grade")
    func weightsHeldInErg() {
        var session = nativeHub()
        session.write([0x05, 0x96, 0x00])
        #expect(session.send(.weightsChanged(Weights(riderKgX100: 8500, bikeKgX100: 831))).deviceWrites.isEmpty)
        #expect(session.write(fivePercentFTMS).deviceWrites == [native(fivePercent), native(physical85)])
    }

    @Test("Gears off or no Hub: a weight change sends nothing, and the next connect uses it")
    func weightsWithoutNativeHub() {
        var session = Session.launched()
        #expect(session.send(.weightsChanged(Weights(riderKgX100: 8500, bikeKgX100: 831))).deviceWrites.isEmpty)
        #expect(session.connectHub().deviceWrites.contains(native(physical85)))
    }

    @Test("Review Focus 4: a Hub lost mid-burst gets nothing; the reconnect carries the current gear")
    func disconnectCancelsPendingGear() {
        var session = nativeHub()
        session.send(.tapped(up: true), after: 1000)
        session.send(.tapped(up: true), after: 30)
        session.send(.disconnected(hubID), after: 20)
        var later: [Output] = []
        for _ in 0..<3 { later += session.send(.tick, after: 100) }
        #expect(later.deviceWrites.isEmpty)
        let physical14: [UInt8] = [0x04, 0x2A, 0x0A, 0x10, 0xA8, 0xDC, 0x01, 0x20, 0xBE, 0x06, 0x28, 0xCC, 0x3A]
        #expect(session.reconnect(.hub).deviceWrites.contains(native(physical14)))
    }

    @Test("Review Focus 5: a Click and a Di2 press within 100 ms are two Shifts and one held write")
    func twoShiftersOneBurst() {
        var session = nativeHub()
        session.connectClick()
        session.connectDi2()
        let idle: [UInt8] = [0x23, 0x08, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F]
        session.send(.valueChanged(clickID, characteristic: ZwiftGATT.async, idle))
        session.send(.valueChanged(di2ID, characteristic: Di2GATT.dfly, [0x30, 0xF0, 0xF0, 0xF0, 0xF0]))
        let plus: [UInt8] = [0x23, 0x08, 0xFF, 0xDF, 0xFF, 0xFF, 0x0F]
        let click = session.send(.valueChanged(clickID, characteristic: ZwiftGATT.async, plus), after: 1000)
        #expect(click.deviceWrites == [native(gear13)])
        let di2 = session.send(.valueChanged(di2ID, characteristic: Di2GATT.dfly, [0x31, 0xF0, 0x11, 0xF0, 0xF0]),
                               after: 20)
        #expect(di2.deviceWrites.isEmpty)
        #expect(session.send(.tick, after: 80).deviceWrites
            == [native([0x04, 0x2A, 0x04, 0x10, 0xA8, 0xDC, 0x01])])
    }

    @Test("Each gear write asks for a tick 100 ms later, so a held gear goes out on time")
    func heldGearWakesOnTime() {
        var session = nativeHub()
        #expect(session.send(.tapped(up: true), after: 1000).contains(.wake(time: session.now + 100)))
        let due = session.now + 100
        session.send(.tapped(up: true), after: 30)
        #expect(session.send(.tick, after: due - session.now).deviceWrites == [native(gear14)])
    }

    @Test("Weights that didn't change send nothing")
    func unchangedWeights() {
        var session = nativeHub()
        #expect(session.send(.weightsChanged(.defaults)).deviceWrites.isEmpty)
    }

    @Test("The connect sequence's PhysicalParam is a gear write: a Shift 20 ms later waits for the 100 ms")
    func connectGearLimitsNextShift() {
        var session = Session.withApp()
        session.connectHub()
        #expect(session.send(.tapped(up: true), after: 20).deviceWrites.isEmpty)
        #expect(session.send(.tick, after: 80).deviceWrites == [native(gear13)])
    }

    @Test("With no Shift after connecting, the connect sequence's gear is read back")
    func connectGearReadBack() {
        var session = Session.withApp()
        session.connectHub()
        #expect(session.send(.tick, after: 100).deviceWrites == [native(readBackRequest)])
    }

    @Test("A flat road's gear message waits for the 100 ms limit; its grade goes at once")
    func flatRoadGearLimited() {
        var session = nativeHub()
        session.send(.tapped(up: true), after: 1000)
        #expect(session.send(.appWrote(appA, characteristic: controlPoint, [0x01]), after: 20).deviceWrites
            == [native(flatGrade)])
        #expect(session.send(.tick, after: 80).deviceWrites == [native(gear13)])
    }

    @Test("A weight change in SIM waits for the 100 ms limit too, and carries the latest gear")
    func weightsLimited() {
        var session = nativeHub()
        session.send(.tapped(up: true), after: 1000)
        session.send(.tapped(up: false), after: 30)
        #expect(session.send(.weightsChanged(Weights(riderKgX100: 8500, bikeKgX100: 831)), after: 20).deviceWrites
            .isEmpty)
        #expect(session.send(.tick, after: 50).deviceWrites == [native(physical85)])
    }
}
