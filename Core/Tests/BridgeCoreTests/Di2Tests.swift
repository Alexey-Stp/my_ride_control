import Testing
import BridgeCore

/// §5.4: D-FLY indications on `2AC2` to Shifts. Ch.1 and Ch.4 down, Ch.2 and Ch.3 up.
@Suite("§5.4 Di2")
struct Di2Tests {
    private func connected() -> Session {
        var session = Session.launched()
        session.connectDi2()
        return session
    }

    @discardableResult
    private func indicate(_ bytes: [UInt8], on session: inout Session) -> [Output] {
        session.send(.valueChanged(di2ID, characteristic: Di2GATT.dfly, bytes))
    }

    @Test("Worked examples A–D, in order on one link")
    func workedExamples() {
        var session = connected()
        let steps: [([UInt8], Int)] = [
            ([0x20, 0xF0, 0x11, 0xF0, 0xF0], 13),  // A: counter 0x20 carries a Ch.2 short press → up
            ([0x21, 0xF0, 0x11, 0xF0, 0x11], 12),  // A: Ch.4 short → down
            ([0x22, 0xF0, 0x11, 0xF0, 0x12], 11),  // A: Ch.4 again → down
            ([0x23, 0xF0, 0x22, 0xF0, 0x12], 12),  // B: Ch.2 long → up, held
            ([0x24, 0xF0, 0x12, 0xF0, 0x12], 12),  // B: still held → none
            ([0x25, 0xF0, 0x02, 0xF0, 0x12], 12),  // B: released → none
            ([0x26, 0xF0, 0x02, 0xF0, 0x13], 11),  // C: Ch.4 short → down
            ([0x27, 0xF0, 0x02, 0xF0, 0x44], 10)   // C: Ch.4 quick repeat → down
        ]
        for (bytes, gear) in steps {
            indicate(bytes, on: &session)
            #expect(session.screen?.gear == gear, "after \(hexString(bytes))")
        }
        session.reconnect(.di2)
        indicate([0xFF, 0xF0, 0x02, 0xF0, 0x45], on: &session)  // D: first after a reconnect, counter not 0x20
        #expect(session.screen?.gear == 10)
    }

    @Test("Rule 2 and Ch.3: a first indication without counter 0x20 is the baseline; Ch.3 shifts up")
    func ch3Up() {
        var session = connected()
        indicate([0x30, 0xF0, 0xF0, 0xF0, 0xF0], on: &session)
        #expect(session.screen?.gear == 12)
        indicate([0x31, 0xF0, 0xF0, 0x11, 0xF0], on: &session)
        #expect(session.screen?.gear == 13)
    }

    @Test("Rule 1: the decoder resets at connect, before the services are found")
    func resetAtConnect() {
        var session = connected()
        indicate([0x30, 0xF0, 0xF0, 0xF0, 0xF0], on: &session)
        session.send(.disconnected(di2ID))
        session.send(.connected(di2ID))
        indicate([0x31, 0xF0, 0x11, 0xF0, 0xF0], on: &session)
        #expect(session.screen?.gear == 12)
    }

    @Test("Rule 4: a change to high nibble F gives no Shift")
    func idleNibbleNoShift() {
        var session = connected()
        indicate([0x30, 0x11, 0xF0, 0xF0, 0xF0], on: &session)
        indicate([0x31, 0xF1, 0xF0, 0xF0, 0xF0], on: &session)
        #expect(session.screen?.gear == 12)
    }

    @Test("Rule 6: the raw bytes are logged, low nibble included")
    func rawBytesLogged() {
        var session = connected()
        let out = indicate([0x30, 0xF0, 0xF0, 0xF0, 0xF0], on: &session)
        #expect(out.logs.contains("Di2 30 F0 F0 F0 F0"))
    }

    @Test("Review Focus 2: short indications are dropped without touching the state")
    func shortIndication() {
        var session = connected()
        indicate([0x20, 0xF0], on: &session)
        indicate([], on: &session)
        #expect(session.screen?.gear == 12)
        // The next full indication is still the first: counter 0x20 carries its press.
        indicate([0x20, 0xF0, 0x11, 0xF0, 0xF0], on: &session)
        #expect(session.screen?.gear == 13)
    }
}
