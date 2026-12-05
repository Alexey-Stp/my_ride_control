import BridgeCore
import CoreBluetooth
import Foundation

/// The Virtual Trainer's `CBPeripheralManager`: publishes the Fitness Machine
/// service, advertises, answers ATT requests, and sends the core's replies
/// and notifications through the outbox (§5.1). Everything runs on the main
/// queue, so delegate callbacks hop to the main actor with `assumeIsolated`.
final class Peripheral: NSObject, CBPeripheralManagerDelegate {
    private let onInput: @MainActor (Input) -> Void
    private let onNote: @MainActor (String) -> Void
    private let onState: @MainActor (Bool) -> Void
    private var manager: CBPeripheralManager!

    private var serviceAdded = false
    private var addingService = false
    private var wantsAdvertising = false
    private var advertisingStarted = false

    // The characteristics of the published service, rebuilt on each publish.
    private var controlPoint: CBMutableCharacteristic?
    private var indoorBikeData: CBMutableCharacteristic?
    private var machineStatus: CBMutableCharacteristic?

    /// The External Apps seen so far, so replies can go to one of them.
    private var centrals: [CentralID: CBCentral] = [:]

    // Outbox (§5.1): replies first, then statuses, then the latest ride data.
    private struct Reply {
        let central: CBCentral
        let value: Data
    }
    private var replies: [Reply] = []
    private var statuses: [Data] = []
    private var latestBikeData: Data?

    init(
        onInput: @escaping @MainActor (Input) -> Void,
        onNote: @escaping @MainActor (String) -> Void,
        onState: @escaping @MainActor (Bool) -> Void
    ) {
        self.onInput = onInput
        self.onNote = onNote
        self.onState = onState
        super.init()
        manager = CBPeripheralManager(delegate: self, queue: nil)
    }

    var isPoweredOn: Bool { manager.state == .poweredOn }

    /// The subscriptions iOS holds on the published service. It outlives a
    /// `bluetooth(isOn: false)` when only the central manager went off, and
    /// so do the External App's subscriptions, which the core then dropped.
    func keptSubscriptions() -> [(central: CentralID, characteristic: UUIDString)] {
        guard serviceAdded else { return [] }
        return [controlPoint, indoorBikeData, machineStatus].compactMap { $0 }.flatMap { characteristic in
            (characteristic.subscribedCentrals ?? []).map { central in
                let id = central.identifier.uuidString
                centrals[id] = central
                return (id, characteristic.uuid.uuidString)
            }
        }
    }

    func carryOut(_ output: Output) {
        switch output {
        case .publishVirtualTrainer:
            publish()
        case .advertise(let isOn):
            wantsAdvertising = isOn
            updateAdvertising()
        case .reply(let id, let bytes):
            guard let central = centrals[id] else { return }
            replies.append(Reply(central: central, value: Data(bytes)))
            drain()
        case .notify(let characteristic, let bytes):
            switch characteristic {
            case VirtualTrainerGATT.indoorBikeData: latestBikeData = Data(bytes)
            case VirtualTrainerGATT.status: statuses.append(Data(bytes))
            default: return
            }
            drain()
        case .scan, .connect, .cancel, .discoverAndSubscribe, .read, .write, .remember, .screen, .log, .wake:
            break // Not the Virtual Trainer's.
        }
    }

    // MARK: - Publishing and advertising

    private func publish() {
        guard isPoweredOn, !serviceAdded, !addingService else { return }
        let feature = CBMutableCharacteristic(
            type: CBUUID(string: VirtualTrainerGATT.feature), properties: [.read],
            value: Data(VirtualTrainerGATT.featureValue), permissions: [.readable])
        let bikeData = CBMutableCharacteristic(
            type: CBUUID(string: VirtualTrainerGATT.indoorBikeData), properties: [.notify],
            value: nil, permissions: [])
        let trainingStatus = CBMutableCharacteristic(
            type: CBUUID(string: VirtualTrainerGATT.trainingStatus), properties: [.read, .notify],
            value: nil, permissions: [.readable])
        let powerRange = CBMutableCharacteristic(
            type: CBUUID(string: VirtualTrainerGATT.supportedPowerRange), properties: [.read],
            value: Data(VirtualTrainerGATT.supportedPowerRangeValue), permissions: [.readable])
        let point = CBMutableCharacteristic(
            type: CBUUID(string: VirtualTrainerGATT.controlPoint), properties: [.write, .indicate],
            value: nil, permissions: [.writeable])
        let status = CBMutableCharacteristic(
            type: CBUUID(string: VirtualTrainerGATT.status), properties: [.notify],
            value: nil, permissions: [])

        let service = CBMutableService(type: CBUUID(string: VirtualTrainerGATT.service), primary: true)
        service.characteristics = [feature, bikeData, trainingStatus, powerRange, point, status]
        controlPoint = point
        indoorBikeData = bikeData
        machineStatus = status

        manager.removeAllServices()
        addingService = true
        manager.add(service)
    }

    private func updateAdvertising() {
        guard isPoweredOn else { return }
        if wantsAdvertising, serviceAdded, !advertisingStarted {
            advertisingStarted = true
            manager.startAdvertising([
                CBAdvertisementDataLocalNameKey: VirtualTrainerGATT.localName,
                CBAdvertisementDataServiceUUIDsKey: [CBUUID(string: VirtualTrainerGATT.service)]
            ])
        } else if !wantsAdvertising, advertisingStarted {
            advertisingStarted = false
            manager.stopAdvertising()
        }
    }

    // MARK: - Outbox

    /// Sends the head of each queue in order until iOS says its queue is full;
    /// `peripheralManagerIsReady` drains again.
    private func drain() {
        guard isPoweredOn, serviceAdded,
              let controlPoint, let indoorBikeData, let machineStatus else { return }
        while let reply = replies.first {
            let sent = manager.updateValue(reply.value, for: controlPoint, onSubscribedCentrals: [reply.central])
            guard sent else { return }
            replies.removeFirst()
        }
        while let status = statuses.first {
            guard manager.updateValue(status, for: machineStatus, onSubscribedCentrals: nil) else { return }
            statuses.removeFirst()
        }
        if let frame = latestBikeData {
            guard manager.updateValue(frame, for: indoorBikeData, onSubscribedCentrals: nil) else { return }
            latestBikeData = nil
        }
    }

    // MARK: - CBPeripheralManagerDelegate

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        let isOn = peripheral.state == .poweredOn
        if !isOn {
            // iOS clears the service and every subscription.
            serviceAdded = false
            addingService = false
            advertisingStarted = false
            centrals = [:]
            replies = []
            statuses = []
            latestBikeData = nil
        }
        note("peripheral state \(peripheral.state.rawValue)")
        // The Bridge sends `bluetooth` once the central is powered on too (§3.1).
        MainActor.assumeIsolated { onState(isOn) }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        addingService = false
        if let error {
            note("adding the service failed: \(error.localizedDescription); trying again in 2 s")
            perform(#selector(retryPublish), with: nil, afterDelay: 2)
            return
        }
        serviceAdded = true
        updateAdvertising()
        drain()
    }

    /// Adds the service again if Bluetooth is still on and it isn't added
    /// yet; `publish` checks both. Advertising waits until it's added.
    @objc private func retryPublish() {
        publish()
    }

    /// A failed start is tried again every 2 s for as long as advertising is
    /// wanted, so the Virtual Trainer can't stay hidden after a drop (§7, #15).
    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        guard let error else { return }
        // Already advertising is what was asked for.
        if (error as? CBError)?.code == .alreadyAdvertising { return }
        advertisingStarted = false
        note("advertising failed: \(error.localizedDescription); trying again in 2 s")
        perform(#selector(retryAdvertising), with: nil, afterDelay: 2)
    }

    /// Starts advertising if it's still wanted and hasn't started since.
    @objc private func retryAdvertising() {
        updateAdvertising()
    }

    func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didSubscribeTo characteristic: CBCharacteristic
    ) {
        let id = central.identifier.uuidString
        centrals[id] = central
        input(.appSubscribed(id, characteristic: characteristic.uuid.uuidString))
    }

    func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didUnsubscribeFrom characteristic: CBCharacteristic
    ) {
        input(.appUnsubscribed(central.identifier.uuidString, characteristic: characteristic.uuid.uuidString))
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        guard request.characteristic.uuid == CBUUID(string: VirtualTrainerGATT.trainingStatus) else {
            peripheral.respond(to: request, withResult: .attributeNotFound)
            return
        }
        let value = Data(VirtualTrainerGATT.trainingStatusValue)
        guard request.offset <= value.count else {
            peripheral.respond(to: request, withResult: .invalidOffset)
            return
        }
        request.value = value.subdata(in: request.offset..<value.count)
        peripheral.respond(to: request, withResult: .success)
    }

    /// Answers the ATT write with success at once; result codes travel in
    /// the core's `reply` indication (§3.1).
    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard let first = requests.first else { return }
        peripheral.respond(to: first, withResult: .success)
        for request in requests {
            let id = request.central.identifier.uuidString
            centrals[id] = request.central
            let bytes = [UInt8](request.value ?? Data())
            input(.appWrote(id, characteristic: request.characteristic.uuid.uuidString, bytes))
        }
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        drain()
    }

    // MARK: - To the Bridge

    private func input(_ input: Input) {
        MainActor.assumeIsolated { onInput(input) }
    }

    private func note(_ text: String) {
        MainActor.assumeIsolated { onNote(text) }
    }
}
