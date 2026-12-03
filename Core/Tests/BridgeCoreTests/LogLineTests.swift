import Testing
import BridgeCore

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

    @Test("The lines for one input: its IN line, then its OUT lines in order")
    func linesForOneInput() {
        let outputs: [Output] = [.reply(appA, [0x80, 0x00, 0x01]), .advertise(false)]
        let lines = LogLine.lines(for: .appWrote(appA, characteristic: "2AD9", [0x00]), at: 30, outputs: outputs)
        #expect(lines == [
            "30 IN  appWrote \(appA) 2AD9 00",
            "30 OUT reply \(appA) 80 00 01",
            "30 OUT advertise off"
        ])
        #expect(LogLine.lines(for: .started, at: 0, outputs: []) == ["0 IN  started"])
    }

    @Test("A tick that sends nothing gets no line; a tick that sends something does")
    func silentTicksLeftOut() {
        #expect(LogLine.lines(for: .tick, at: 100, outputs: []) == [])
        let frame = LogLine.lines(for: .tick, at: 1000, outputs: [.notify(characteristic: "2AD2", [0x44, 0x00])])
        #expect(frame == ["1000 IN  tick", "1000 OUT notify 2AD2 44 00"])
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
