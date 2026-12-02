import Testing
@testable import BridgeCore

@Suite("§5.1 Virtual Trainer: Control Point")
struct ControlPointTests {
    @Test("Reply rule table: every write is answered at once, locally", arguments: [
        ([0x00], [0x80, 0x00, 0x01]),                                     // Request Control
        ([0x01], [0x80, 0x01, 0x01]),                                     // Reset
        ([0x05, 0x31, 0x00], [0x80, 0x05, 0x01]),                         // Target Power, SYSTM's 49 W
        ([0x07], [0x80, 0x07, 0x01]),                                     // Start, even when already started
        ([0x08, 0x01], [0x80, 0x08, 0x01]),                               // Stop
        ([0x08, 0x02], [0x80, 0x08, 0x01]),                               // Pause
        ([0x11, 0x00, 0x00, 0x32, 0x00, 0x28, 0x3C], [0x80, 0x11, 0x01]), // Simulation, SYSTM Level
        ([0x04, 0x0A], [0x80, 0x04, 0x02]),                               // Resistance: LEVEL doesn't exist
        ([0x09], [0x80, 0x09, 0x02]),                                     // anything else
        ([0x05, 0x31], [0x80, 0x05, 0x03]),                               // short 05
        ([0x11, 0x00, 0x00, 0x32], [0x80, 0x11, 0x03]),                   // short 11 (needs wind and grade)
    ] as [([UInt8], [UInt8])])
    func reply(request: [UInt8], reply: [UInt8]) {
        var session = Session.withApp()
        #expect(session.write(request).replies() == [reply])
    }

    @Test("Fitness Machine Status table: the matching status after each accepted command", arguments: [
        ([0x01], [[0x01]]),                                                         // Reset
        ([0x07], [[0x04]]),                                                         // Start
        ([0x08, 0x01], [[0x02, 0x01]]),                                             // Stop
        ([0x08, 0x02], [[0x02, 0x02]]),                                             // Pause
        ([0x08], [[0x02, 0x01]]),                                                   // 08 without its parameter is Stop
        ([0x08, 0x07], [[0x02, 0x01]]),                                             // any other value is Stop
        ([0x05, 0x31, 0x00], [[0x08, 0x31, 0x00]]),                                 // 49 W as applied
        ([0x05, 0xDC, 0x05], [[0x08, 0xE8, 0x03]]),                                 // 1500 W is capped at 1000 W
        ([0x05, 0x00, 0x00], [[0x08, 0x00, 0x00]]),                                 // 0 W
        ([0x05, 0x9C, 0xFF], [[0x08, 0x00, 0x00]]),                                 // −100 W
        ([0x05, 0x31, 0x00, 0xFF], [[0x08, 0x31, 0x00]]),                           // extra bytes are ignored
        ([0x11, 0x00, 0x00, 0x32, 0x00, 0x28, 0x3C], [[0x12, 0x00, 0x00, 0x32, 0x00, 0x28, 0x3C]]),
        ([0x11, 0x00, 0x00, 0x32, 0x00], [[0x12, 0x00, 0x00, 0x32, 0x00, 0x28, 0x33]]),       // Crr and Cw filled in
        ([0x11, 0x00, 0x00, 0x32, 0x00, 0x1E], [[0x12, 0x00, 0x00, 0x32, 0x00, 0x1E, 0x33]]), // Cw filled in
        ([0x00], []),                                                               // Request Control: none
        ([0x04, 0x0A], []),                                                         // answered 02: none
        ([0x09], []),
        ([0x05, 0x31], []),                                                         // answered 03: none
        ([0x11, 0x00, 0x00, 0x32], []),
    ] as [([UInt8], [[UInt8]])])
    func status(request: [UInt8], statuses: [[UInt8]]) {
        var session = Session.withApp()
        #expect(session.write(request).notifications(on: machineStatus) == statuses)
    }

    @Test("Statuses go to every subscriber, the writer included, as one notification")
    func statusGoesToEveryone() {
        var session = Session.withApp()
        session.subscribe(appB, to: machineStatus)
        #expect(session.write([0x01], from: appB).notifications(on: machineStatus) == [[0x01]])
    }

    @Test("No status is sent when no app is subscribed to Fitness Machine Status")
    func noStatusWithoutSubscribers() {
        var session = Session.launched()
        session.subscribe(appA, to: controlPoint)
        #expect(session.write([0x01]).notifications(on: machineStatus) == [])
    }

    @Test("The reply goes only to the app that wrote")
    func replyOnlyToWriter() {
        var session = Session.withApp()
        session.subscribe(appB, to: controlPoint)
        let outputs = session.write([0x05, 0x31, 0x00], from: appB)
        #expect(outputs.replies(to: appB) == [[0x80, 0x05, 0x01]])
        #expect(outputs.replies(to: appA) == [])
    }

    @Test("A writer not subscribed to indications is applied and logged, with no reply")
    func unsubscribedWriter() {
        var session = Session.launched()
        session.subscribe(appB, to: machineStatus)
        let outputs = session.write([0x05, 0x31, 0x00])
        #expect(outputs.allReplies == [])
        #expect(outputs.notifications(on: machineStatus) == [[0x08, 0x31, 0x00]])
        #expect(outputs.logs.isEmpty == false)
        #expect(session.command == .erg(watts: 49))
    }

    @Test("An empty write is logged and answered with nothing")
    func emptyWrite() {
        var session = Session.withApp()
        let outputs = session.write([])
        #expect(outputs.bluetooth == [])
        #expect(outputs.logs.isEmpty == false)
    }

    @Test("Request Control is not required first")
    func noRequestControlNeeded() {
        var session = Session.withApp()
        session.write([0x05, 0xC8, 0x00])
        #expect(session.command == .erg(watts: 200))
    }
}
