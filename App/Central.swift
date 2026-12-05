import BridgeCore
import CoreBluetooth
import Foundation

/// The `CBCentralManager` for the Hub, the Click and the Di2. It carries out
/// the core's central outputs and turns CoreBluetooth callbacks into inputs;
/// which device is which, and when to connect, is the core's call (§3.1).
/// Everything runs on the main queue, so delegate callbacks hop to the main
/// actor with `assumeIsolated`, as in `Peripheral`.
final class Central: NSObject {
    private let onInput: @MainActor (Input) -> Void
    private let onNote: @MainActor (String) -> Void
    fileprivate let onState: @MainActor (Bool) -> Void
    fileprivate var manager: CBCentralManager!

    /// The peripherals in use, by ID: connected, connecting, or being
    /// discovered. CoreBluetooth doesn't retain them, and a released one
    /// drops its connection. Advertisers the core ignores aren't kept.
    fileprivate var peripherals: [DeviceID: CBPeripheral] = [:]
    /// IDs the core asked to connect that iOS didn't know: connected as soon
    /// as a scan sees them (§3.1).
    fileprivate var unresolved: Set<DeviceID> = []
    private var coreWantsScan = false
    fileprivate var scanning = false

    /// Discovery in progress: services still answering, then subscriptions.
    fileprivate struct Discovery {
        let kind: DeviceKind
        var servicesLeft = 0
        var subscriptionsLeft = 0
        var subscriptionFailed = false
    }
    fileprivate var discoveries: [DeviceID: Discovery] = [:]
    /// `read` outputs not answered yet, so their value arrives as `valueRead`.
    fileprivate var pendingReads: Set<String> = []

    /// One FIFO per peripheral, so writes keep their order (§5.2: the
    /// connect sequence must arrive in order).
    fileprivate struct Write {
        let characteristic: UUIDString
        let value: Data
        let withResponse: Bool
    }
    fileprivate var writeQueues: [DeviceID: [Write]] = [:]

    init(
        onInput: @escaping @MainActor (Input) -> Void,
        onNote: @escaping @MainActor (String) -> Void,
        onState: @escaping @MainActor (Bool) -> Void
    ) {
        self.onInput = onInput
        self.onNote = onNote
        self.onState = onState
        super.init()
        manager = CBCentralManager(delegate: self, queue: nil)
    }

    var isPoweredOn: Bool { manager.state == .poweredOn }

    func carryOut(_ output: Output) {
        switch output {
        case .scan(let isOn):
            coreWantsScan = isOn
            // iOS reports each advertiser once per scan: `scan(true)` starts
            // afresh, so devices seen earlier are reported again (§3.1).
            if isOn, scanning {
                scanning = false
                manager.stopScan()
            }
            updateScan()
        case .connect(let id):
            connect(id)
        case .cancel(let id):
            cancel(id)
        case .discoverAndSubscribe(let id, let kind):
            discover(id, kind)
        case .read(let id, let characteristic):
            read(id, characteristic)
        case .write(let id, let characteristic, let bytes, let withResponse):
            let write = Write(characteristic: characteristic, value: Data(bytes), withResponse: withResponse)
            writeQueues[id, default: []].append(write)
            drain(id)
        default:
            break // Not the central's.
        }
    }

    // MARK: - Scanning and connecting

    /// Scan with no service filter while the core wants it or an ID is
    /// still unresolved.
    fileprivate func updateScan() {
        let wanted = isPoweredOn && (coreWantsScan || !unresolved.isEmpty)
        if wanted, !scanning {
            scanning = true
            manager.scanForPeripherals(withServices: nil, options: nil)
        } else if !wanted, scanning {
            scanning = false
            manager.stopScan()
        }
    }

    /// `retrievePeripherals` plus `connect`. A pending connection never
    /// times out, so there's no retry timer (§4.1 rule 4).
    private func connect(_ id: DeviceID) {
        guard isPoweredOn else { return }
        let known = UUID(uuidString: id).flatMap { manager.retrievePeripherals(withIdentifiers: [$0]).first }
        guard let peripheral = peripherals[id] ?? known else {
            note("\(id) unknown to iOS; scanning for it")
            unresolved.insert(id)
            updateScan()
            return
        }
        start(peripheral)
    }

    fileprivate func start(_ peripheral: CBPeripheral) {
        peripherals[peripheral.identifier.uuidString] = peripheral
        peripheral.delegate = self
        manager.connect(peripheral)
    }

    private func cancel(_ id: DeviceID) {
        unresolved.remove(id)
        forgetProgress(id)
        if let peripheral = peripherals[id] {
            manager.cancelPeripheralConnection(peripheral)
        }
        updateScan()
    }

    fileprivate func forgetProgress(_ id: DeviceID) {
        discoveries[id] = nil
        writeQueues[id] = nil
        pendingReads = pendingReads.filter { !$0.hasPrefix(id + "|") }
    }

    // MARK: - Discovery and subscriptions

    /// Every service, then every characteristic, then a subscription to each
    /// one the kind asks for; `servicesFound` once all have answered.
    private func discover(_ id: DeviceID, _ kind: DeviceKind) {
        guard let peripheral = peripherals[id] else { return }
        discoveries[id] = Discovery(kind: kind)
        peripheral.discoverServices(nil)
    }

    fileprivate func subscribe(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier.uuidString
        guard var discovery = discoveries[id] else { return }
        let wanted = Set(discovery.kind.subscriptions)
        let characteristics = allCharacteristics(of: peripheral).filter {
            wanted.contains($0.uuid.uuidString) && !$0.properties.isDisjoint(with: [.notify, .indicate])
        }
        discovery.subscriptionsLeft = characteristics.count
        discoveries[id] = discovery
        guard !characteristics.isEmpty else { return finishDiscovery(peripheral) }
        for characteristic in characteristics {
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    fileprivate func finishDiscovery(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier.uuidString
        guard discoveries.removeValue(forKey: id) != nil else { return }
        let services = (peripheral.services ?? []).map(\.uuid.uuidString)
        input(.servicesFound(id, services))
    }

    private func allCharacteristics(of peripheral: CBPeripheral) -> [CBCharacteristic] {
        (peripheral.services ?? []).flatMap { $0.characteristics ?? [] }
    }

    private func characteristic(_ uuid: UUIDString, of peripheral: CBPeripheral) -> CBCharacteristic? {
        allCharacteristics(of: peripheral).first { $0.uuid.uuidString == uuid }
    }

    // MARK: - Reads and writes

    private func read(_ id: DeviceID, _ uuid: UUIDString) {
        guard let peripheral = peripherals[id], let characteristic = characteristic(uuid, of: peripheral) else {
            input(.valueRead(id, characteristic: uuid, []))
            return
        }
        pendingReads.insert(id + "|" + uuid)
        peripheral.readValue(for: characteristic)
    }

    /// Sends from the head of the queue: a write with response at once, a
    /// write without response only while iOS can take one;
    /// `peripheralIsReady(toSendWriteWithoutResponse:)` drains again.
    fileprivate func drain(_ id: DeviceID) {
        guard let peripheral = peripherals[id], peripheral.state == .connected else { return }
        while let write = writeQueues[id]?.first {
            guard let characteristic = characteristic(write.characteristic, of: peripheral) else {
                note("write to \(write.characteristic) on \(id) dropped: no such characteristic")
                writeQueues[id]?.removeFirst()
                continue
            }
            if write.withResponse {
                peripheral.writeValue(write.value, for: characteristic, type: .withResponse)
            } else {
                guard peripheral.canSendWriteWithoutResponse else { return }
                peripheral.writeValue(write.value, for: characteristic, type: .withoutResponse)
            }
            writeQueues[id]?.removeFirst()
        }
    }

    // MARK: - To the Bridge

    fileprivate func input(_ input: Input) {
        MainActor.assumeIsolated { onInput(input) }
    }

    fileprivate func note(_ text: String) {
        MainActor.assumeIsolated { onNote(text) }
    }
}

// MARK: - CBCentralManagerDelegate

extension Central: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let isOn = central.state == .poweredOn
        if !isOn {
            // iOS drops every connection, pending request and scan. Below
            // `.poweredOff` (resetting, unauthorized) every peripheral object
            // becomes invalid, so none is kept: `connect` retrieves them again.
            peripherals = [:]
            scanning = false
            unresolved = []
            discoveries = [:]
            writeQueues = [:]
            pendingReads = []
        }
        note("central state \(central.state.rawValue)")
        MainActor.assumeIsolated { onState(isOn) }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let id = peripheral.identifier.uuidString
        // Held while the core decides: its `connect` comes back from this
        // input synchronously and starts the peripheral.
        let wasHeld = peripherals[id] != nil
        peripherals[id] = peripheral
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let overflow = advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? []
        let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        input(.discovered(
            id,
            name: name,
            services: (advertised + overflow).map(\.uuidString),
            manufacturerData: manufacturer.map { [UInt8]($0) } ?? []))
        if unresolved.remove(id) != nil {
            start(peripheral)
            updateScan()
        }
        // Not started (`start` sets the delegate): an ignored advertiser, so
        // a long scan doesn't keep every device nearby.
        if !wasHeld, peripheral.delegate == nil {
            peripherals[id] = nil
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        input(.connected(peripheral.identifier.uuidString))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier.uuidString
        forgetProgress(id)
        if let error { note("\(id) disconnected: \(error.localizedDescription)") }
        input(.disconnected(id))
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let id = peripheral.identifier.uuidString
        forgetProgress(id)
        note("\(id) failed to connect: \(error?.localizedDescription ?? "no reason given")")
        input(.disconnected(id))
    }

}

// MARK: - CBPeripheralDelegate

extension Central: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let id = peripheral.identifier.uuidString
        guard var discovery = discoveries[id] else { return }
        if let error { note("\(id) service discovery: \(error.localizedDescription)") }
        let services = peripheral.services ?? []
        discovery.servicesLeft = services.count
        discoveries[id] = discovery
        guard !services.isEmpty else { return finishDiscovery(peripheral) }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let id = peripheral.identifier.uuidString
        guard var discovery = discoveries[id] else { return }
        if let error { note("\(id) characteristics of \(service.uuid.uuidString): \(error.localizedDescription)") }
        discovery.servicesLeft -= 1
        discoveries[id] = discovery
        if discovery.servicesLeft <= 0 { subscribe(peripheral) }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let id = peripheral.identifier.uuidString
        if let error { note("\(id) subscribe to \(characteristic.uuid.uuidString): \(error.localizedDescription)") }
        guard var discovery = discoveries[id] else { return }
        if error != nil { discovery.subscriptionFailed = true }
        discovery.subscriptionsLeft -= 1
        discoveries[id] = discovery
        guard discovery.subscriptionsLeft <= 0 else { return }
        if discovery.subscriptionFailed {
            // Without its notifications the device can't work (a cancelled
            // Di2 pairing, say), so it mustn't show as Connected. Disconnect:
            // the core sees `disconnected` and reconnects a Known Device or
            // scans afresh for a candidate, which retries the subscription.
            discoveries[id] = nil
            note("\(id) disconnected: a subscription failed")
            manager.cancelPeripheralConnection(peripheral)
        } else {
            finishDiscovery(peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let id = peripheral.identifier.uuidString
        let uuid = characteristic.uuid.uuidString
        let bytes = error == nil ? [UInt8](characteristic.value ?? Data()) : []
        if pendingReads.remove(id + "|" + uuid) != nil {
            input(.valueRead(id, characteristic: uuid, bytes))
        } else if let error {
            note("\(id) value of \(uuid): \(error.localizedDescription)")
        } else {
            input(.valueChanged(id, characteristic: uuid, bytes))
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let error else { return }
        let id = peripheral.identifier.uuidString
        note("\(id) write to \(characteristic.uuid.uuidString): \(error.localizedDescription)")
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        drain(peripheral.identifier.uuidString)
    }
}
