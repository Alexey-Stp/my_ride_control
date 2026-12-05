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

    @Test("Free text stays on one line: CR and LF in a log line or a firmware revision are escaped")
    func lineBreaksEscaped() {
        #expect(LogLine.format(.log("model number Hub\nOne\r"), at: 5) == "5 OUT log \"model number Hub%0AOne%0D\"")
        let screen = Screen(bluetoothOn: true, externalAppConnected: false, command: .sim(.flatRoad), stopped: false,
                            hub: .connected(name: "Zwift Hub", firmware: "5.2\n2"))
        #expect(LogLine.format(.screen(screen), at: 5).contains("hub=connected:5.2%0A2"))
    }

    @Test("A native write's line: device, characteristic, bytes, then whether it wants a response")
    func writeLine() {
        let output = Output.write(hubID, characteristic: ZwiftGATT.syncRX,
                                  [0x04, 0x2A, 0x04, 0x10, 0xC0, 0xBB, 0x01], withResponse: false)
        #expect(LogLine.format(output, at: 1240)
            == "1240 OUT write \(hubID) 00000003-19CA-4651-86E5-FA29DCDD09D1 04 2A 04 10 C0 BB 01 noResponse")
        #expect(LogLine.format(.remember(.hub, nil), at: 3) == "3 OUT remember hub -")
        let discover = LogLine.format(.discoverAndSubscribe(hubID, kind: .hub), at: 3)
        #expect(discover == "3 OUT discoverAndSubscribe \(hubID) hub")
    }

    @Test("Screen lines")
    func screenLines() {
        let erg = Screen(bluetoothOn: true, externalAppConnected: true, command: .erg(watts: 200), stopped: false)
        let ergLine = "5 OUT screen bluetooth=on app=connected erg=200 "
            + "gear=12 hub=searching click=searching di2=searching"
        #expect(LogLine.format(.screen(erg), at: 5) == ergLine)
        let stopped = Screen(bluetoothOn: true, externalAppConnected: false, command: .sim(.flatRoad), stopped: true)
        let stoppedLine = "5 OUT screen bluetooth=on app=none sim wind=0 grade=0 crr=40 cw=51 "
            + "gear=12 hub=searching click=searching di2=searching stopped"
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
        let started = LogLine.lines(for: .started(Kept()), at: 0, outputs: [])
        #expect(started == ["0 IN  started rider=7500 bike=830 hub=- click=- di2=-"])
    }

    @Test("A tick that sends nothing gets no line; a tick that sends something does")
    func silentTicksLeftOut() {
        #expect(LogLine.lines(for: .tick, at: 100, outputs: []) == [])
        let frame = LogLine.lines(for: .tick, at: 1000, outputs: [.notify(characteristic: "2AD2", [0x44, 0x00])])
        #expect(frame == ["1000 IN  tick", "1000 OUT notify 2AD2 44 00"])
    }

    @Test("Every input parses back from its line", arguments: [
        .started(Kept()),
        .started(Kept(weights: Weights(riderKgX100: 7500, bikeKgX100: 830), known: [.hub: hubID, .di2: di2ID])),
        .discovered(hubID, name: "Zwift Hub", services: ["1826", "180A"], manufacturerData: [0x4A, 0x09, 0x0A]),
        .discovered(clickID, name: nil, services: [], manufacturerData: []),
        .discovered(di2ID, name: "RDR 100%  done", services: [Di2GATT.service], manufacturerData: [0x4A, 0x04]),
        .discovered(hubID, name: "Two\nlines\r\nand\rCR", services: ["1826"], manufacturerData: []),
        .connected(hubID),
        .disconnected(hubID),
        .subscriptionFailed(di2ID, characteristic: Di2GATT.dfly),
        .servicesFound(hubID, ["1826", ZwiftGATT.service]),
        .valueRead(hubID, characteristic: "2A26", [0x35, 0x2E, 0x32, 0x2E, 0x32]),
        .valueRead(hubID, characteristic: "2A26", []),
        .valueChanged(hubID, characteristic: "2AD2", [0x64, 0x02, 0x38, 0x09]),
        .tapped(up: true),
        .tapped(up: false),
        .weightsChanged(Weights(riderKgX100: 8150, bikeKgX100: 900)),
        .forget(.di2),
        .bluetooth(isOn: true),
        .bluetooth(isOn: false),
        .appSubscribed(appA, characteristic: "2AD9"),
        .appUnsubscribed(appB, characteristic: "2AD2"),
        .appWrote(appA, characteristic: "2AD9", [0x11, 0x00, 0x00, 0x32, 0x00, 0x28, 0x3C]),
        .appWrote(appA, characteristic: "2AD9", []),
        .tick
    ] as [Input])
    func roundTrip(input: Input) {
        let line = LogLine.format(input, at: 98765)
        #expect(!line.contains("\n") && !line.contains("\r"), "one physical line")
        let parsed = LogLine.parseInput(line)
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
