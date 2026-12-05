import Testing
import BridgeCore

/// §4.3: the Virtual Gear, the on-screen buttons and the end-of-range flash.
@Suite("§4.3 Virtual Gear")
struct GearTests {
    @Test("Every launch starts at gear 12")
    func startsAt12() {
        #expect(Session.launched().screen?.gear == 12)
    }

    @Test("On-screen + is one gear harder, − one gear easier")
    func tapsShift() {
        var session = Session.launched()
        session.send(.tapped(up: true))
        #expect(session.screen?.gear == 13)
        session.send(.tapped(up: false))
        session.send(.tapped(up: false))
        #expect(session.screen?.gear == 11)
    }

    @Test("A Shift past 24 is dropped and the number flashes for 500 ms")
    func clampsWithFlash() {
        var session = Session.launched()
        for _ in 0..<12 { session.send(.tapped(up: true)) }
        #expect(session.screen?.gear == 24)
        #expect(session.screen?.gearFlashing == false)
        session.send(.tapped(up: true))
        #expect(session.screen?.gear == 24)
        #expect(session.screen?.gearFlashing == true)
        session.ride(for: 400)
        #expect(session.screen?.gearFlashing == true)
        let end = session.ride(for: 100)
        #expect(session.screen?.gearFlashing == false)
        #expect(!end.screens.isEmpty)
    }

    @Test("A Shift past 1 is dropped and flashes too")
    func clampsAtOne() {
        var session = Session.launched()
        for _ in 0..<11 { session.send(.tapped(up: false)) }
        #expect(session.screen?.gear == 1)
        session.send(.tapped(up: false))
        #expect(session.screen?.gear == 1)
        #expect(session.screen?.gearFlashing == true)
    }

    @Test("One Shift per press: time passing never repeats it")
    func holdingNeverRepeats() {
        var session = Session.launched()
        session.send(.tapped(up: true))
        session.ride(for: 2000)
        #expect(session.screen?.gear == 13)
    }
}
