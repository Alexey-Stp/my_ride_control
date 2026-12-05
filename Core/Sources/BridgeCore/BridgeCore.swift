/// Every rule of the Bridge, behind one entry point (§3).
///
/// The app layer turns CoreBluetooth and UI callbacks into `Input`s, feeds
/// them here with a monotonic time in milliseconds, and carries out the
/// `Output`s in order. It holds no rules of its own.
///
/// Build step 1 covers the Virtual Trainer alone: advertising, the Control
/// Point, Fitness Machine Status, ride data and the kept command.
public struct BridgeCore {
    private var bluetoothOn = false
    private var kept = Kept()
    private var controlMode = ControlMode()
    private var trainer = VirtualTrainer()
    private var shownScreen: Screen?

    public init() {}

    /// Feed one input at a monotonic time in milliseconds; get the outputs
    /// to carry out, in order. A `.screen` output comes last, and only when
    /// the screen changed.
    public mutating func handle(_ input: Input, at now: Int64) -> [Output] {
        var outputs: [Output]
        switch input {
        case .started(let kept):
            self.kept = kept
            outputs = []
        case .bluetooth(let isOn):
            outputs = bluetoothChanged(isOn: isOn)
        case .appSubscribed(let central, let characteristic):
            outputs = trainer.subscribe(central, to: characteristic, at: now)
        case .appUnsubscribed(let central, let characteristic):
            outputs = appUnsubscribed(central, from: characteristic)
        case .appWrote(let central, let characteristic, let bytes):
            outputs = appWrote(bytes, from: central, to: characteristic)
        case .tick:
            outputs = trainer.tick(at: now)
        case .discovered, .connected, .disconnected, .servicesFound, .valueRead, .valueChanged,
             .tapped, .weightsChanged, .forget:
            outputs = []
        }
        let screen = Screen(
            bluetoothOn: bluetoothOn,
            externalAppConnected: trainer.appConnected,
            command: controlMode.kept,
            stopped: controlMode.stopped)
        if screen != shownScreen {
            shownScreen = screen
            outputs.append(.screen(screen))
        }
        return outputs
    }

    /// §4.1 rules 6 and 7. On: publish again (iOS clears the service at
    /// power-off; the app layer skips it if it's still there) and advertise
    /// unless an External App is subscribed. Off: the External App counts
    /// as gone, and the Control Mode resets even if none was subscribed, so
    /// a command from an app that only wrote doesn't outlive Bluetooth.
    private mutating func bluetoothChanged(isOn: Bool) -> [Output] {
        bluetoothOn = isOn
        if isOn {
            return trainer.appConnected ? [.publishVirtualTrainer] : [.publishVirtualTrainer, .advertise(true)]
        }
        let appWasConnected = trainer.appConnected
        trainer.dropAllSubscriptions()
        controlMode.reset()
        guard appWasConnected else { return [] }
        return [.log("Bluetooth off: External App gone, flat road")]
    }

    /// The last Control Point subscription gone means the External App left:
    /// advertise again and go to a flat road (§4.5, #15).
    private mutating func appUnsubscribed(_ central: CentralID, from characteristic: UUIDString) -> [Output] {
        let appWasConnected = trainer.appConnected
        trainer.unsubscribe(central, from: characteristic)
        guard appWasConnected, !trainer.appConnected else { return [] }
        controlMode.reset()
        return [.advertise(true), .log("External App left: advertising again, flat road")]
    }

    private mutating func appWrote(
        _ bytes: [UInt8],
        from central: CentralID,
        to characteristic: UUIDString
    ) -> [Output] {
        guard characteristic == VirtualTrainerGATT.controlPoint else {
            return [.log("write to \(characteristic) ignored")]
        }
        return trainer.write(bytes, from: central, to: &controlMode)
    }
}
