import BridgeCore
import Combine
import Foundation

/// Owns the `BridgeCore`: feeds it inputs, logs every input and output, and
/// carries out the outputs. Holds no rules of its own (§3).
@MainActor
final class Bridge: ObservableObject {
    @Published private(set) var screen: Screen?

    private var core = BridgeCore()
    private let log = LogFile()
    private let launchNanoseconds = DispatchTime.now().uptimeNanoseconds
    private var peripheral: Peripheral!
    private var timer: Timer?

    init() {
        peripheral = Peripheral(
            onInput: { [weak self] input in self?.feed(input) },
            onNote: { [weak self] text in self?.note(text) }
        )
        feed(.started(Kept()))
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.feed(.tick) }
        }
    }

    /// The app is back on screen: let the core rebuild whatever iOS cleared
    /// (§4.1, rule 7).
    func cameToForeground() {
        if peripheral.isPoweredOn {
            feed(.bluetooth(isOn: true))
        }
    }

    private var now: Int64 {
        Int64((DispatchTime.now().uptimeNanoseconds - launchNanoseconds) / 1_000_000)
    }

    private func feed(_ input: Input) {
        let time = now
        let outputs = core.handle(input, at: time)
        for line in LogLine.lines(for: input, at: time, outputs: outputs) {
            log.write(line)
        }
        for output in outputs {
            carryOut(output)
        }
    }

    private func carryOut(_ output: Output) {
        switch output {
        case .screen(let screen):
            self.screen = screen
        case .log:
            break // Already written to the log file above.
        case .publishVirtualTrainer, .advertise, .reply, .notify:
            peripheral.carryOut(output)
        default:
            break // The central side arrives with Central.swift.
        }
    }

    /// App-layer events that aren't inputs, such as CoreBluetooth errors.
    /// Replay skips these lines.
    private func note(_ text: String) {
        log.write("\(now) APP \(text)")
    }
}
