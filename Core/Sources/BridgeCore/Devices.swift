/// The Hub, the Click and the Di2 as the central sees them: which
/// advertisement is which device, the Known Devices, pending connections,
/// scanning, names and firmware (§4.1, recognition rules from §5.2–§5.4).
///
/// It only keeps state. `BridgeCore` (extension below) decides the order of
/// the outputs and hands each kind's own work to its part.
struct Devices {
    private(set) var known: [DeviceKind: DeviceID] = [:]
    /// The device of a kind with no Known Device that got a connection
    /// request, until its expected service makes it known.
    private var candidates: [DeviceKind: DeviceID] = [:]
    private var pending: Set<DeviceID> = []
    private var connected: Set<DeviceID> = []
    private var names: [DeviceID: String] = [:]
    private var firmware: [DeviceID: String] = [:]
    /// Devices forgotten this launch. Forget means "not this one", so they
    /// aren't picked again until the next launch.
    private var forgotten: Set<DeviceID> = []
    /// Candidates that lacked their kind's service, so a fresh scan doesn't
    /// pick them again. Cleared when the kind is forgotten or Bluetooth goes off.
    private var rejected: [DeviceKind: Set<DeviceID>] = [:]
    private var radioOn = false
    private var scanning = false

    init(known: [DeviceKind: DeviceID] = [:]) {
        self.known = known
    }

    func kind(of id: DeviceID) -> DeviceKind? {
        DeviceKind.allCases.first { known[$0] == id || candidates[$0] == id }
    }

    func isForgotten(_ id: DeviceID) -> Bool {
        forgotten.contains(id)
    }

    func isConnected(_ kind: DeviceKind) -> Bool {
        guard let id = known[kind] else { return false }
        return connected.contains(id)
    }

    func status(_ kind: DeviceKind) -> DeviceStatus {
        guard radioOn else { return .searching }
        if let id = known[kind] ?? candidates[kind], connected.contains(id) {
            return .connected(name: names[id], firmware: firmware[id])
        }
        return known[kind] == nil ? .searching : .waiting
    }

    // MARK: Recognising (§5.2–§5.4)

    enum Recognised: Equatable {
        case device(DeviceKind)
        case ignored(String)
    }

    /// Manufacturer data first (the Click's type byte), then the Di2's name
    /// or service, then the Hub's FTMS service.
    static func recognise(name: String?, services: [UUIDString], manufacturerData: [UInt8]) -> Recognised? {
        if manufacturerData.count >= 3, manufacturerData[0] == 0x4A, manufacturerData[1] == 0x09 {
            switch manufacturerData[2] {
            case 0x0A: return .device(.click)
            case 0x09: return .ignored("Click v1 ignored")
            case 0x0B: return .ignored("Click v2 left pod ignored")
            default: break
            }
        }
        if name?.hasPrefix("RDR") == true || services.contains(Di2GATT.service) {
            return .device(.di2)
        }
        if services.contains(HubGATT.ftms) {
            return .device(.hub)
        }
        return nil
    }

    /// The service a device must have to become the Known Device.
    static func hasExpectedService(_ kind: DeviceKind, in services: [UUIDString]) -> Bool {
        switch kind {
        case .hub: services.contains(HubGATT.ftms)
        case .click: services.contains(ZwiftGATT.service) || services.contains(ZwiftGATT.service16)
        case .di2: services.contains(Di2GATT.service)
        }
    }

    // MARK: State changes

    /// Rule 2: the first match for a kind with no Known Device and no
    /// candidate becomes the candidate. Returns its kind if it should connect.
    mutating func discovered(_ id: DeviceID, name: String?, as kind: DeviceKind) -> Bool {
        if let name { names[id] = name }
        guard self.kind(of: id) == nil, known[kind] == nil, candidates[kind] == nil,
              rejected[kind]?.contains(id) != true else { return false }
        candidates[kind] = id
        pending.insert(id)
        return true
    }

    mutating func connected(_ id: DeviceID) {
        pending.remove(id)
        connected.insert(id)
    }

    /// Rule 3: the candidate becomes the Known Device. Returns whether that
    /// is new (so the core sends `remember`).
    mutating func remember(_ id: DeviceID, as kind: DeviceKind) -> Bool {
        candidates[kind] = nil
        guard known[kind] != id else { return false }
        known[kind] = id
        return true
    }

    /// A candidate that lacks its service: forget it so the next can be tried.
    mutating func reject(_ id: DeviceID, as kind: DeviceKind) {
        if candidates[kind] == id { candidates[kind] = nil }
        rejected[kind, default: []].insert(id)
        pending.remove(id)
        connected.remove(id)
    }

    /// Firmware text from `2A26`: UTF-8 with NUL bytes and spaces trimmed;
    /// `nil` when empty.
    mutating func firmwareRead(_ id: DeviceID, _ bytes: [UInt8]) -> String? {
        // Core has no Foundation, so the lint rule's `String(bytes:encoding:)`
        // isn't available; invalid UTF-8 becomes U+FFFD, which is fine for display.
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: bytes, as: UTF8.self)
        let trimmed = String(text.drop(while: Self.isPadding).reversed().drop(while: Self.isPadding).reversed())
        firmware[id] = trimmed.isEmpty ? nil : trimmed
        return firmware[id]
    }

    private static func isPadding(_ character: Character) -> Bool {
        character == "\u{0}" || character == " "
    }

    /// Rule 4: a Known Device asks to connect again at once; a candidate is
    /// dropped. Returns whether to send `connect`.
    mutating func disconnected(_ id: DeviceID) -> Bool {
        connected.remove(id)
        firmware[id] = nil
        guard let kind = kind(of: id) else { return false }
        if candidates[kind] == id {
            candidates[kind] = nil
            pending.remove(id)
            return false
        }
        guard radioOn else { return false }
        pending.insert(id)
        return true
    }

    /// Rule 5. Returns the Known Device to cancel, if any. It stays
    /// forgotten until the next launch.
    mutating func forget(_ kind: DeviceKind) -> DeviceID? {
        guard let id = known[kind] else { return nil }
        known[kind] = nil
        forgotten.insert(id)
        rejected[kind] = nil
        pending.remove(id)
        connected.remove(id)
        firmware[id] = nil
        return id
    }

    /// Rule 6: iOS drops every connection, pending request and scan.
    /// Returns the kinds that were connected.
    mutating func bluetoothOff() -> [DeviceKind] {
        let lost = DeviceKind.allCases.filter { isConnected($0) }
        radioOn = false
        scanning = false
        candidates = [:]
        rejected = [:]
        pending = []
        connected = []
        firmware = [:]
        return lost
    }

    /// Rules 1 and 7: a connection request for each Known Device not
    /// connected or pending, then a scan if a kind is missing.
    mutating func bluetoothOn() -> [Output] {
        radioOn = true
        var outputs: [Output] = []
        for kind in DeviceKind.allCases {
            guard let id = known[kind], !connected.contains(id), !pending.contains(id) else { continue }
            pending.insert(id)
            outputs.append(.connect(id))
        }
        return outputs + updateScan()
    }

    /// Scan while Bluetooth is on and some kind has no Known Device.
    mutating func updateScan() -> [Output] {
        let wanted = radioOn && DeviceKind.allCases.contains { known[$0] == nil }
        guard wanted != scanning else { return [] }
        scanning = wanted
        return [.scan(wanted)]
    }

    /// iOS reports each advertiser once per scan, so when the next device of
    /// a kind is wanted (a candidate dropped or rejected, a kind forgotten)
    /// the scan starts afresh, even if one is running.
    mutating func restartScan() -> [Output] {
        guard radioOn, DeviceKind.allCases.contains(where: { known[$0] == nil }) else { return updateScan() }
        scanning = true
        return [.scan(true)]
    }
}

// MARK: - Routing

extension BridgeCore {
    mutating func discovered(
        _ id: DeviceID,
        name: String?,
        services: [UUIDString],
        manufacturerData: [UInt8]
    ) -> [Output] {
        switch Devices.recognise(name: name, services: services, manufacturerData: manufacturerData) {
        case .device(let kind):
            guard !devices.isForgotten(id) else {
                return [.log("\(kind.rawValue) \(id) forgotten: ignored until relaunch")]
            }
            return devices.discovered(id, name: name, as: kind) ? [.connect(id)] : []
        case .ignored(let reason):
            return [.log(reason)]
        case nil:
            return []
        }
    }

    mutating func deviceConnected(_ id: DeviceID) -> [Output] {
        guard let kind = devices.kind(of: id) else {
            return [.cancel(id), .log("connected to unknown \(id); cancelled")]
        }
        devices.connected(id)
        return [.discoverAndSubscribe(id, kind: kind)]
    }

    /// Rule 3: remember, the kind's own setup, the firmware read, then stop
    /// scanning if every kind is known.
    mutating func servicesFound(_ id: DeviceID, _ services: [UUIDString], at now: Int64) -> [Output] {
        guard let kind = devices.kind(of: id) else { return [] }
        let isKnown = devices.known[kind] == id
        guard isKnown || Devices.hasExpectedService(kind, in: services) else {
            devices.reject(id, as: kind)
            let note = Output.log("\(kind.rawValue) candidate \(id) lacks its service; cancelled")
            return [.cancel(id), note] + devices.restartScan()
        }
        var outputs: [Output] = devices.remember(id, as: kind) ? [.remember(kind, id)] : []
        outputs += deviceReady(kind, id, services: services)
        if services.contains(DeviceInformation.service) {
            outputs.append(.read(id, characteristic: DeviceInformation.firmwareRevision))
        } else {
            outputs += firmwareKnown(kind, nil, at: now)
        }
        return outputs + devices.updateScan()
    }

    mutating func valueRead(_ id: DeviceID, characteristic: UUIDString, _ bytes: [UInt8], at now: Int64) -> [Output] {
        guard characteristic == DeviceInformation.firmwareRevision, let kind = devices.kind(of: id) else { return [] }
        let firmware = devices.firmwareRead(id, bytes)
        return firmwareKnown(kind, firmware, at: now)
    }

    mutating func deviceDisconnected(_ id: DeviceID) -> [Output] {
        let kind = devices.kind(of: id)
        let wasKnown = kind.map { devices.known[$0] == id } ?? false
        var outputs: [Output] = devices.disconnected(id) ? [.connect(id)] : []
        guard let kind else { return outputs }
        if wasKnown {
            outputs += deviceLost(kind)
        } else {
            outputs += devices.restartScan()
        }
        return outputs
    }

    mutating func forget(_ kind: DeviceKind) -> [Output] {
        guard let id = devices.forget(kind) else { return [] }
        return [.cancel(id), .remember(kind, nil)] + deviceLost(kind) + devices.restartScan()
    }

    // MARK: Per-kind hooks

    /// The kind's expected service is found: its own setup goes here.
    mutating func deviceReady(_ kind: DeviceKind, _ id: DeviceID, services: [UUIDString]) -> [Output] {
        switch kind {
        case .click: clickReady(id)
        case .di2: di2Ready()
        case .hub: hubReady(id, services: services)
        }
    }

    /// A notification or indication from a Known Device, to its kind's part.
    mutating func deviceValueChanged(
        _ id: DeviceID,
        characteristic: UUIDString,
        _ bytes: [UInt8],
        at now: Int64
    ) -> [Output] {
        guard let kind = devices.kind(of: id), devices.known[kind] == id else { return [] }
        switch kind {
        case .click: return clickValueChanged(characteristic: characteristic, bytes, at: now)
        case .di2: return di2ValueChanged(characteristic: characteristic, bytes, at: now)
        case .hub: return hubValueChanged(characteristic: characteristic, bytes, at: now)
        }
    }

    /// The firmware revision is read, or known to be missing (`nil`).
    mutating func firmwareKnown(_ kind: DeviceKind, _ firmware: String?, at now: Int64) -> [Output] {
        switch kind {
        case .hub: hubFirmwareKnown(firmware, at: now)
        case .click, .di2: []
        }
    }

    /// A Known Device dropped, or was forgotten.
    mutating func deviceLost(_ kind: DeviceKind) -> [Output] {
        switch kind {
        case .hub: hubLost()
        case .click, .di2: []
        }
    }
}
