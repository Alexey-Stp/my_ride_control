import BridgeCore
import Combine
import Foundation

/// Owns the `BridgeCore`: feeds it inputs, logs every input and output, and
/// carries out the outputs. Holds no rules of its own (§3).
@MainActor
final class Bridge: ObservableObject {
    @Published private(set) var screen: Screen?

    private var core = BridgeCore()
    private let settings: Settings
    private let log = LogFile()
    private let launchNanoseconds = DispatchTime.now().uptimeNanoseconds
    private var peripheral: Peripheral!
    private var central: Central!
    /// Both radios powered on: what `bluetooth(isOn:)` last told the core.
    private var radioOn = false
    private var timer: Timer?

    init(settings: Settings) {
        self.settings = settings
        peripheral = Peripheral(
            onInput: { [weak self] input in self?.feed(input) },
            onNote: { [weak self] text in self?.note(text) },
            onState: { [weak self] _ in self?.radiosChanged() }
        )
        central = Central(
            onInput: { [weak self] input in self?.feed(input) },
            onNote: { [weak self] text in self?.note(text) },
            onState: { [weak self] _ in self?.radiosChanged() }
        )
        feed(.started(settings.kept))
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.feed(.tick) }
        }
        // Common modes, so the tick keeps going while a screen scrolls.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// This launch's log file, marked "current" in Settings.
    var currentLogURL: URL? { log.url }

    /// The app is back on screen: let the core rebuild whatever iOS cleared
    /// (§4.1, rule 7).
    func cameToForeground() {
        if radioOn {
            feed(.bluetooth(isOn: true))
        }
    }

    /// The on-screen − or + button (§4.3).
    func tap(up isUp: Bool) {
        feed(.tapped(up: isUp))
    }

    /// Saves the weights and tells the core, which ignores unchanged ones (§4.3).
    func setWeights(_ weights: Weights) {
        settings.setWeights(weights)
        feed(.weightsChanged(weights))
    }

    /// Settings' Forget button. The core answers with `remember(kind, nil)`.
    func forget(_ kind: DeviceKind) {
        feed(.forget(kind))
    }

    /// `bluetooth(isOn: true)` once the central and the peripheral manager
    /// are both powered on; `false` as soon as either isn't (§3.1).
    private func radiosChanged() {
        let isOn = central.isPoweredOn && peripheral.isPoweredOn
        guard isOn != radioOn else { return }
        radioOn = isOn
        if isOn {
            // If only the central went off, iOS kept the External App's
            // subscriptions. They go back to the core first, so it matches
            // iOS and doesn't advertise over a subscribed app (§3.1).
            for subscription in peripheral.keptSubscriptions() {
                feed(.appSubscribed(subscription.central, characteristic: subscription.characteristic))
            }
        }
        feed(.bluetooth(isOn: isOn))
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
        case .scan, .connect, .cancel, .discoverAndSubscribe, .read, .write:
            central.carryOut(output)
        case .remember(let kind, let id):
            settings.remember(kind, id)
        case .wake(let time):
            wake(at: time)
        }
    }

    /// One extra tick at `time`, so a held gear write goes out on time
    /// rather than on the next 100 ms tick (§4.3).
    private func wake(at time: Int64) {
        let delay = TimeInterval(max(0, time - now)) / 1000
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.feed(.tick) }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// App-layer events that aren't inputs, such as CoreBluetooth errors.
    /// Replay skips these lines.
    private func note(_ text: String) {
        log.write("\(now) APP \(text)")
    }
}
