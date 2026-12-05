import Testing
import BridgeCore

/// §5.3: the Click v2 right pod's handshake and its `0x23` button frames.
@Suite("§5.3 Zwift Click")
struct ClickTests {
    /// §5.3 example frames: every bit set; `+` (0x1000) cleared; `B` (0x0020) cleared.
    private let idle: [UInt8] = [0x23, 0x08, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F]
    private let plus: [UInt8] = [0x23, 0x08, 0xFF, 0xDF, 0xFF, 0xFF, 0x0F]
    private let bee: [UInt8] = [0x23, 0x08, 0xDF, 0xFF, 0xFF, 0xFF, 0x0F]

    private func connected() -> Session {
        var session = Session.launched()
        session.connectClick()
        return session
    }

    @discardableResult
    private func press(
        _ frame: [UInt8],
        on session: inout Session,
        characteristic: UUIDString = ZwiftGATT.async
    ) -> Int? {
        session.send(.valueChanged(clickID, characteristic: characteristic, frame))
        return session.screen?.gear
    }

    @Test("Connect sequence step 3: RideOn 02 03 to SyncRX, then the firmware read")
    func handshake() {
        var session = Session.launched()
        let out = session.connectClick()
        #expect(out.writes(to: clickID, on: ZwiftGATT.syncRX) == [[0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x03]])
        #expect(out.contains(.write(clickID, characteristic: ZwiftGATT.syncRX,
                                    [0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x03], withResponse: false)))
        #expect(out.contains(.read(clickID, characteristic: "2A26")))
    }

    @Test("Rule 5: the first frame only sets the starting state, even with + pressed")
    func firstFrameOnlySetsState() {
        var session = connected()
        #expect(press(plus, on: &session) == 12)
    }

    @Test("Rules 2–4: + pressed gives one Shift up; repeats and releases do nothing; B gives one down")
    func pressShiftsOnce() {
        var session = connected()
        press(idle, on: &session)
        #expect(press(plus, on: &session) == 13)
        #expect(press(plus, on: &session) == 13)
        #expect(press(idle, on: &session) == 13)
        #expect(press(bee, on: &session) == 12)
    }

    @Test("Rule 1: other fields are skipped by wire type, not read at fixed offsets")
    func otherFieldsSkipped() {
        var session = connected()
        press(idle, on: &session)
        #expect(press([0x23, 0x18, 0x05, 0x08, 0xFF, 0xDF, 0xFF, 0xFF, 0x0F], on: &session) == 13)
    }

    @Test("Only 0x23 frames can Shift: a battery frame does nothing")
    func otherTypesIgnored() {
        var session = connected()
        press(idle, on: &session)
        #expect(press([0x19, 0x10, 0x50], on: &session) == 12)
        #expect(press(plus, on: &session) == 13)
    }

    @Test("Rule 5 after a reconnect: the handshake again, and the first frame only sets the state")
    func reconnectResetsState() {
        var session = connected()
        press(idle, on: &session)
        let out = session.reconnect(.click)
        #expect(out.writes(to: clickID, on: ZwiftGATT.syncRX) == [[0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x03]])
        #expect(press(plus, on: &session) == 12)
        press(idle, on: &session)
        #expect(press(plus, on: &session) == 13)
    }

    @Test("Rule 5: a frame between the reconnect and the handshake only sets the starting state")
    func frameBeforeServicesFound() {
        var session = connected()
        press(idle, on: &session)
        session.send(.disconnected(clickID))
        session.send(.connected(clickID))
        #expect(press(plus, on: &session) == 12)
    }

    @Test("Only frames on Async Shift")
    func onlyAsyncShifts() {
        var session = connected()
        press(idle, on: &session)
        #expect(press(plus, on: &session, characteristic: ZwiftGATT.syncTX) == 12)
    }

    @Test("Review Focus 2: a 10-byte varint whose last byte has more than bit 0 is rejected; 00 and 01 are valid")
    func tenthVarintByte() {
        var session = connected()
        press(idle, on: &session)
        let longPlus: (UInt8) -> [UInt8] = { last in
            [0x23, 0x08, 0xFF, 0xDF, 0xFF, 0xFF, 0x8F, 0x80, 0x80, 0x80, 0x80, last]
        }
        #expect(press(longPlus(0x02), on: &session) == 12)
        #expect(press(longPlus(0x01), on: &session) == 13)
        press(idle, on: &session)
        #expect(press(longPlus(0x00), on: &session) == 14)
    }

    @Test("Review Focus 2: truncated and empty frames are dropped")
    func malformedFrames() {
        var session = connected()
        press(idle, on: &session)
        #expect(press([0x23], on: &session) == 12)
        #expect(press([0x23, 0x08, 0xFF], on: &session) == 12)
        #expect(press([], on: &session) == 12)
        #expect(press(plus, on: &session) == 13)
    }
}
