/// Every rule of the Bridge, behind one entry point (§3).
///
/// The app layer turns CoreBluetooth and UI callbacks into `Input`s, feeds
/// them here with a monotonic time in milliseconds, and carries out the
/// `Output`s in order. It holds no rules of its own.
///
public struct BridgeCore {
    // Internal, not private: each part's routing lives in an extension in
    // that part's own file.
    var bluetoothOn = false
    var controlMode = ControlMode()
    var trainer = VirtualTrainer()
    var devices = Devices()
    var gear = VirtualGear()
    var clickDecoder = ClickDecoder()
    var di2Decoder = Di2Decoder()
    var hub = HubLink()
    private var shownScreen: Screen?

    public init() {}

    /// Feed one input at a monotonic time in milliseconds; get the outputs
    /// to carry out, in order. A `.screen` output comes last, and only when
    /// the screen changed.
    public mutating func handle(_ input: Input, at now: Int64) -> [Output] {
        var outputs: [Output]
        switch input {
        case .started(let kept):
            devices = Devices(known: kept.known)
            hub = HubLink(weights: kept.weights)
            outputs = []
        case .bluetooth(let isOn):
            outputs = bluetoothChanged(isOn: isOn)
        case .appSubscribed(let central, let characteristic):
            outputs = trainer.subscribe(central, to: characteristic, at: now)
        case .appUnsubscribed(let central, let characteristic):
            outputs = appUnsubscribed(central, from: characteristic, at: now)
        case .appWrote(let central, let characteristic, let bytes):
            outputs = appWrote(bytes, from: central, to: characteristic, at: now)
        case .tick:
            gear.tick(at: now)
            outputs = trainer.tick(at: now) + hub.tick(at: now)
        case .discovered(let id, let name, let services, let manufacturerData):
            outputs = discovered(id, name: name, services: services, manufacturerData: manufacturerData)
        case .connected(let id):
            outputs = deviceConnected(id)
        case .disconnected(let id):
            outputs = deviceDisconnected(id)
        case .servicesFound(let id, let services):
            outputs = servicesFound(id, services, at: now)
        case .subscriptionFailed(let id, _):
            outputs = subscriptionFailed(id)
        case .valueRead(let id, let characteristic, let bytes):
            outputs = valueRead(id, characteristic: characteristic, bytes, at: now)
        case .forget(let kind):
            outputs = forget(kind)
        case .tapped(let isUp):
            outputs = shift(ShiftDirection(isUp: isUp), at: now)
        case .valueChanged(let id, let characteristic, let bytes):
            outputs = deviceValueChanged(id, characteristic: characteristic, bytes, at: now)
        case .weightsChanged(let weights):
            outputs = weightsChanged(weights, at: now)
        }
        let screen = currentScreen
        if screen != shownScreen {
            shownScreen = screen
            outputs.append(.screen(screen))
        }
        return outputs
    }

    /// Everything the ride screen shows, as it is now (§4.7).
    private var currentScreen: Screen {
        Screen(
            bluetoothOn: bluetoothOn,
            externalAppConnected: trainer.appConnected,
            command: controlMode.kept,
            stopped: controlMode.stopped,
            gear: gear.number,
            gearFlashing: gear.flashing,
            hub: devices.status(.hub),
            click: devices.status(.click),
            di2: devices.status(.di2),
            path: hub.path,
            readBack: hub.readBack,
            hubProblem: hub.problem)
    }

    /// §4.1 rules 6 and 7. On: publish again (iOS clears the service at
    /// power-off; the app layer skips it if it's still there), advertise
    /// unless an External App is subscribed, then connect the Known Devices
    /// and scan for missing kinds. Off: every device is lost, the External App counts
    /// as gone, and the Control Mode resets even if none was subscribed, so
    /// a command from an app that only wrote doesn't outlive Bluetooth.
    private mutating func bluetoothChanged(isOn: Bool) -> [Output] {
        bluetoothOn = isOn
        if isOn {
            let trainerOutputs: [Output] = trainer.appConnected
                ? [.publishVirtualTrainer]
                : [.publishVirtualTrainer, .advertise(true)]
            return trainerOutputs + devices.bluetoothOn()
        }
        var outputs: [Output] = []
        for kind in devices.bluetoothOff() {
            outputs += deviceLost(kind)
        }
        let appWasConnected = trainer.appConnected
        trainer.dropAllSubscriptions()
        controlMode.reset()
        guard appWasConnected else { return outputs }
        return outputs + [.log("Bluetooth off: External App gone, flat road")]
    }

    /// The last Control Point subscription gone means the External App left:
    /// advertise again and go to a flat road (§4.5, #15).
    private mutating func appUnsubscribed(
        _ central: CentralID,
        from characteristic: UUIDString,
        at now: Int64
    ) -> [Output] {
        let appWasConnected = trainer.appConnected
        trainer.unsubscribe(central, from: characteristic)
        guard appWasConnected, !trainer.appConnected else { return [] }
        controlMode.reset()
        return [.advertise(true), .log("External App left: advertising again, flat road")]
            + hub.send(.flatRoad, ratio: gear.ratio, at: now)
    }

    private mutating func appWrote(
        _ bytes: [UInt8],
        from central: CentralID,
        to characteristic: UUIDString,
        at now: Int64
    ) -> [Output] {
        guard characteristic == VirtualTrainerGATT.controlPoint else {
            return [.log("write to \(characteristic) ignored")]
        }
        let (outputs, action) = trainer.write(bytes, from: central, to: &controlMode)
        guard let action else { return outputs }
        return outputs + hub.send(action, ratio: gear.ratio, at: now)
    }
}
