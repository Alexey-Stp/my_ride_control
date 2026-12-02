import Testing
@testable import BridgeCore

@Suite("§4.9 The BLE log")
struct LogLineTests {
    @Test("An input line: milliseconds, IN, the case and its fields, bytes in hex")
    func inputLine() {
        let line = LogLine.format(.appWrote(appA, characteristic: "2AD9", [0x05, 0x31, 0x00]), at: 1234)
        #expect(line == "1234 IN  appWrote \(appA) 2AD9 05 31 00")
    }

    @Test("Output lines")
    func outputLines() {
        let notify = LogLine.format(.notify(characteristic: "2ADA", [0x08, 0x31, 0x00]), at: 1240)
        #expect(notify == "1240 OUT notify 2ADA 08 31 00")
        #expect(LogLine.format(.reply(appA, [0x80, 0x05, 0x01]), at: 1240) == "1240 OUT reply \(appA) 80 05 01")
        #expect(LogLine.format(.advertise(false), at: 7) == "7 OUT advertise off")
        #expect(LogLine.format(.publishVirtualTrainer, at: 7) == "7 OUT publishVirtualTrainer")
        #expect(LogLine.format(.log("External App left"), at: 1300) == "1300 OUT log \"External App left\"")
    }

    @Test("Screen lines")
    func screenLines() {
        let erg = Screen(bluetoothOn: true, externalAppConnected: true, command: .erg(watts: 200), stopped: false)
        #expect(LogLine.format(.screen(erg), at: 5) == "5 OUT screen bluetooth=on app=connected erg=200")
        let stopped = Screen(bluetoothOn: true, externalAppConnected: false, command: .sim(.flatRoad), stopped: true)
        let stoppedLine = "5 OUT screen bluetooth=on app=none sim wind=0 grade=0 crr=40 cw=51 stopped"
        #expect(LogLine.format(.screen(stopped), at: 5) == stoppedLine)
    }

    @Test("Every input parses back from its line", arguments: [
        .started,
        .bluetooth(isOn: true),
        .bluetooth(isOn: false),
        .appSubscribed(appA, characteristic: "2AD9"),
        .appUnsubscribed(appB, characteristic: "2AD2"),
        .appWrote(appA, characteristic: "2AD9", [0x11, 0x00, 0x00, 0x32, 0x00, 0x28, 0x3C]),
        .appWrote(appA, characteristic: "2AD9", []),
        .tick
    ] as [Input])
    func roundTrip(input: Input) {
        let parsed = LogLine.parseInput(LogLine.format(input, at: 98765))
        #expect(parsed?.at == 98765)
        #expect(parsed?.input == input)
    }

    @Test("Output, app-note and malformed lines are not inputs", arguments: [
        "12 OUT advertise on",
        "12 APP peripheral state 5",
        "12 IN  appWrote \(appA) 2AD9 5",
        "12 IN  bluetooth maybe",
        "x IN  tick",
        ""
    ])
    func notInputs(line: String) {
        #expect(LogLine.parseInput(line) == nil)
    }
}

@Suite("§4.9 Replay")
struct ReplayTests {
    /// Writes a log the way the app does (silent ticks left out), then
    /// replays its IN lines into a fresh core and expects the same OUT lines.
    @Test("A logged ride replays to the same outputs")
    func replay() {
        var core = BridgeCore()
        var log: [String] = []
        var now: Int64 = 0
        func feed(_ input: Input, after milliseconds: Int64 = 0) {
            now += milliseconds
            let outputs = core.handle(input, at: now)
            if input != .tick || !outputs.isEmpty { log.append(LogLine.format(input, at: now)) }
            log += outputs.map { LogLine.format($0, at: now) }
        }
        feed(.started)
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
        #expect(log.contains { $0.contains(" IN  tick") })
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
