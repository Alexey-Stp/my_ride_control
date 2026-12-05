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
    /// Forget means "not this one", so a forgotten device isn't picked again
    /// until Bluetooth goes off or the app relaunches.
    private var forgotten: Set<DeviceID> = []
    /// Devices that refused a subscription on this connection; told before
    /// their `servicesFound`.
    private var refusing: Set<DeviceID> = []
    /// Devices that refused a subscription: not connected again until the
    /// app is back on screen, so a Di2 whose pairing is gone can't loop.
    private var held: Set<DeviceID> = []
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
        if let id = known[kind], held.contains(id) { return .subscriptionFailed }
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

    // MARK: State changes

    /// Rule 2: the first match for a kind with no Known Device and no
    /// candidate becomes the candidate. Returns whether to connect to it.
    mutating func discovered(_ id: DeviceID, name: String?, as kind: DeviceKind) -> Bool {
        if let name { names[id] = name }
        guard self.kind(of: id) == nil, known[kind] == nil, candidates[kind] == nil,
              rejected[kind]?.contains(id) != true, !held.contains(id) else { return false }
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

    mutating func subscriptionFailed(_ id: DeviceID) {
        guard kind(of: id) != nil else { return }
        refusing.insert(id)
    }

    /// At `servicesFound`: whether a subscription was refused on this connection.
    mutating func takeRefusal(_ id: DeviceID) -> Bool {
        refusing.remove(id) != nil
    }

    /// Not connected again until the app is back on screen; a candidate is dropped.
    mutating func hold(_ id: DeviceID, as kind: DeviceKind) {
        held.insert(id)
        if candidates[kind] == id { candidates[kind] = nil }
        pending.remove(id)
        connected.remove(id)
    }

    /// Firmware text from `2A26`.
    mutating func firmwareRead(_ id: DeviceID, _ bytes: [UInt8]) -> String? {
        firmware[id] = Self.text(bytes)
        return firmware[id]
    }

    /// Device Information text: UTF-8 with NUL bytes and spaces trimmed;
    /// `nil` when empty.
    static func text(_ bytes: [UInt8]) -> String? {
        // Core has no Foundation, so the lint rule's `String(bytes:encoding:)`
        // isn't available; invalid UTF-8 becomes U+FFFD, which is fine for display.
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: bytes, as: UTF8.self)
        let trimmed = String(text.drop(while: isPadding).reversed().drop(while: isPadding).reversed())
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func isPadding(_ character: Character) -> Bool {
        character == "\u{0}" || character == " "
    }

    /// Rule 4: a Known Device asks to connect again at once, unless it's
    /// held; a candidate is dropped. Returns whether to send `connect`.
    mutating func disconnected(_ id: DeviceID) -> Bool {
        connected.remove(id)
        refusing.remove(id)
        firmware[id] = nil
        guard let kind = kind(of: id) else { return false }
        if candidates[kind] == id {
            candidates[kind] = nil
            pending.remove(id)
            return false
        }
        guard radioOn, !held.contains(id) else { return false }
        pending.insert(id)
        return true
    }

    /// Rule 5. Returns the Known Device to cancel, if any. It stays
    /// forgotten until Bluetooth goes off or the next launch.
    mutating func forget(_ kind: DeviceKind) -> DeviceID? {
        guard let id = known[kind] else { return nil }
        known[kind] = nil
        forgotten.insert(id)
        held.remove(id)
        rejected[kind] = nil
        pending.remove(id)
        connected.remove(id)
        firmware[id] = nil
        return id
    }

    /// Rule 6: iOS drops every connection, pending request and scan. Turning
    /// Bluetooth off and on is also how the rider undoes a Forget.
    /// Returns the kinds that were connected.
    mutating func bluetoothOff() -> [DeviceKind] {
        let lost = DeviceKind.allCases.filter { isConnected($0) }
        radioOn = false
        scanning = false
        candidates = [:]
        rejected = [:]
        forgotten = []
        refusing = []
        pending = []
        connected = []
        firmware = [:]
        return lost
    }

    /// Rules 1 and 7: a connection request for each Known Device not
    /// connected or pending, then a scan if a kind is missing. Sent again on
    /// every return to the foreground, which ends any hold.
    mutating func bluetoothOn() -> [Output] {
        radioOn = true
        // iOS reports each advertiser once per scan, so a released candidate
        // seen during this scan needs the scan restarted.
        let releasesCandidate = held.contains { !known.values.contains($0) }
        held = []
        var outputs: [Output] = []
        for kind in DeviceKind.allCases {
            guard let id = known[kind], !connected.contains(id), !pending.contains(id) else { continue }
            pending.insert(id)
            outputs.append(.connect(id))
        }
        return outputs + (releasesCandidate ? restartScan() : updateScan())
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
                return [.log("\(kind.rawValue) \(id) forgotten: ignored until Bluetooth restarts or relaunch")]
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
        // Decoder rule 1 (§5.3, §5.4): the first frame of each connection only sets the state.
        switch kind {
        case .click: clickDecoder.reset()
        case .di2: di2Decoder.reset()
        case .hub: break
        }
        return [.discoverAndSubscribe(id, kind: kind)]
    }

    mutating func subscriptionFailed(_ id: DeviceID) -> [Output] {
        devices.subscriptionFailed(id)
        return []
    }

    /// Rule 3: remember, the kind's own setup, the Device Information reads,
    /// then stop scanning if every kind is known. A refused subscription, or
    /// a candidate with no services (its discovery failed), cancels instead
    /// and holds the device until the app is back on screen (rule 9).
    mutating func servicesFound(_ id: DeviceID, _ services: [UUIDString], at now: Int64) -> [Output] {
        guard let kind = devices.kind(of: id) else { return [] }
        let isKnown = devices.known[kind] == id
        let refused = devices.takeRefusal(id)
        if refused || (!isKnown && services.isEmpty) {
            devices.hold(id, as: kind)
            let reason = refused ? "subscription failed" : "no services found"
            let note = Output.log("\(kind.rawValue) \(id): \(reason); held until the app is back on screen")
            return [.cancel(id), note] + (isKnown ? [] : devices.restartScan())
        }
        guard isKnown || kind.hasExpectedService(in: services) else {
            devices.reject(id, as: kind)
            let note = Output.log("\(kind.rawValue) candidate \(id) lacks its service; cancelled")
            return [.cancel(id), note] + devices.restartScan()
        }
        var outputs: [Output] = devices.remember(id, as: kind) ? [.remember(kind, id)] : []
        switch kind {
        case .hub: hub.servicesFound(id, services)
        case .click: outputs.append(ClickDecoder.handshakeWrite(id))
        case .di2: break
        }
        if services.contains(DeviceInformation.service) {
            outputs.append(.read(id, characteristic: DeviceInformation.firmwareRevision))
            if kind == .hub { outputs.append(.read(id, characteristic: DeviceInformation.modelNumber)) }
        } else if kind == .hub {
            outputs += hubFirmwareKnown(nil, at: now)
        }
        return outputs + devices.updateScan()
    }

    mutating func valueRead(_ id: DeviceID, characteristic: UUIDString, _ bytes: [UInt8], at now: Int64) -> [Output] {
        guard let kind = devices.kind(of: id) else { return [] }
        switch characteristic {
        case DeviceInformation.firmwareRevision:
            let firmware = devices.firmwareRead(id, bytes)
            return kind == .hub ? hubFirmwareKnown(firmware, at: now) : []
        case DeviceInformation.modelNumber:
            // Logged only (§5.2).
            return Devices.text(bytes).map { [.log("\(kind.rawValue) \(id) model number \($0)")] } ?? []
        default:
            return []
        }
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

    /// A Known Device dropped, or was forgotten. Only the Hub's part keeps
    /// anything about the link; each Shifter's decoder resets at its next connect.
    mutating func deviceLost(_ kind: DeviceKind) -> [Output] {
        kind == .hub ? hubLost() : []
    }
}
