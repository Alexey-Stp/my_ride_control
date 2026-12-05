import Testing
import BridgeCore

@Suite("§4.9 Replay")
struct ReplayTests {
    /// Writes a log the way the app does (`LogLine.lines`, so silent ticks
    /// are left out), then replays its IN lines into a fresh core and
    /// expects the same OUT lines.
    @Test("A logged ride replays to the same outputs")
    func replay() {
        var core = BridgeCore()
        var log: [String] = []
        var now: Int64 = 0
        func feed(_ input: Input, after milliseconds: Int64 = 0) {
            now += milliseconds
            log += LogLine.lines(for: input, at: now, outputs: core.handle(input, at: now))
        }
        feed(.started(Kept()))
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
        let tickLines = log.filter { $0.contains(" IN  tick") }.count
        #expect(tickLines > 0 && tickLines < 35)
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
