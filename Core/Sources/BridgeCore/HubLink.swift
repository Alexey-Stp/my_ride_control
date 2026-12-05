/// The link to the Real Trainer: the control path picked at each connect,
/// the connect sequence, and what goes to the Hub on each path (§4.2, §4.4,
/// §5.2).
struct HubLink {
    enum State: Equatable {
        case missing
        /// Its services are found; the path waits for the firmware revision.
        case connecting(DeviceID)
        case native(DeviceID)
        case gearsOff(DeviceID, reason: String)
    }

    /// The oldest firmware with native gears (§4.2).
    private static let nativeFirmware = [5, 2, 0]

    private(set) var state: State = .missing
    private var services: [UUIDString] = []

    var path: ControlPath? {
        switch state {
        case .native: .native
        case .gearsOff(_, let reason): .gearsOff(reason: reason)
        case .missing, .connecting: nil
        }
    }

    var isGearsOff: Bool {
        if case .gearsOff = state { return true }
        return false
    }

    mutating func servicesFound(_ id: DeviceID, _ services: [UUIDString]) {
        state = .connecting(id)
        self.services = services
    }

    mutating func lost() {
        state = .missing
        services = []
    }

    /// The firmware is known (or missing): pick the path and send the
    /// sequence, then the kept command (§4.2, §5.2 connect sequence).
    mutating func ready(firmware: String?, ratio: UInt32, weights: Weights, kept: Command) -> [Output] {
        guard case .connecting(let id) = state else { return [] }
        switch Self.path(services: services, firmware: firmware) {
        case .native:
            state = .native(id)
            let sequence = [NativeMessage.handshake, NativeMessage.initMessage, NativeMessage.flatGrade,
                            NativeMessage.physical(ratio, weights)]
            return sequence.map { write(id, native: $0) } + [nativeCommand(kept, id)]
        case .gearsOff(let reason):
            state = .gearsOff(id, reason: reason)
            return [.log("Gears off: \(reason)"), ftmsCommand(kept, id)]
        }
    }

    /// Native gears need Zwift's service and firmware 5.2.0 or later,
    /// comparing the dot-separated parts as numbers (§5.2).
    static func path(services: [UUIDString], firmware: String?) -> ControlPath {
        guard services.contains(ZwiftGATT.service) else { return .gearsOff(reason: "no Zwift service") }
        guard let firmware, let parts = numericParts(firmware) else {
            return .gearsOff(reason: "firmware unreadable")
        }
        let width = max(parts.count, nativeFirmware.count)
        let padded = parts + Array(repeating: 0, count: width - parts.count)
        let minimum = nativeFirmware + Array(repeating: 0, count: width - nativeFirmware.count)
        guard !padded.lexicographicallyPrecedes(minimum) else {
            return .gearsOff(reason: "firmware \(firmware) is older than 5.2.0")
        }
        return .native
    }

    private static func numericParts(_ firmware: String) -> [Int]? {
        var parts: [Int] = []
        for part in firmware.split(separator: ".", omittingEmptySubsequences: false) {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), let number = Int(part), number >= 0 else { return nil }
            parts.append(number)
        }
        return parts.isEmpty ? nil : parts
    }

    // MARK: Writes

    private func write(_ id: DeviceID, native bytes: [UInt8]) -> Output {
        .write(id, characteristic: ZwiftGATT.syncRX, bytes, withResponse: false)
    }

    private func write(_ id: DeviceID, ftms bytes: [UInt8]) -> Output {
        .write(id, characteristic: HubGATT.controlPoint, bytes, withResponse: true)
    }

    /// The kept command on the native path: SIM as a native grade, ERG over FTMS.
    private func nativeCommand(_ command: Command, _ id: DeviceID) -> Output {
        switch command {
        case .sim(let simulation): write(id, native: NativeMessage.grade(from: simulation))
        case .erg(let watts): write(id, ftms: FTMSWrite.targetPower(watts))
        }
    }

    /// The kept command with gears off: the External App's FTMS, unchanged.
    private func ftmsCommand(_ command: Command, _ id: DeviceID) -> Output {
        switch command {
        case .sim(let simulation): write(id, ftms: FTMSWrite.simulation(simulation))
        case .erg(let watts): write(id, ftms: FTMSWrite.targetPower(watts))
        }
    }
}

extension BridgeCore {
    mutating func hubReady(_ id: DeviceID, services: [UUIDString]) -> [Output] {
        hub.servicesFound(id, services)
        return []
    }

    mutating func hubFirmwareKnown(_ firmware: String?) -> [Output] {
        hub.ready(firmware: firmware, ratio: gear.ratio, weights: kept.weights, kept: controlMode.kept)
    }
}
