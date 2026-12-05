/// What the Hub must get after a Control Point command or the External App
/// leaving (§4.4 table, Hub columns).
enum HubAction: Equatable {
    case flatRoad
    case erg(Int16)
    case sim(Simulation)

    init(_ command: Command) {
        switch command {
        case .erg(let watts): self = .erg(watts)
        case .sim(let simulation): self = .sim(simulation)
        }
    }
}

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
    /// The last command sent was ERG, so the next native grade brings the gear.
    private var inErg = false
    /// The last FTMS command written to the Hub's Control Point, for the
    /// Control Not Permitted retry, and whether it was already retried.
    private var lastFTMS: [UInt8]?
    private var retried = false
    /// A refusal from the Hub, shown until it next accepts a command.
    private(set) var problem: String?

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
        inErg = false
        lastFTMS = nil
        retried = false
        problem = nil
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
            return sequence.map { write(id, native: $0) } + send(HubAction(kept), ratio: ratio, weights: weights)
        case .gearsOff(let reason):
            state = .gearsOff(id, reason: reason)
            return [.log("Gears off: \(reason)")] + send(HubAction(kept), ratio: ratio, weights: weights)
        }
    }

    /// One command to the Hub on its path (§4.4, §5.2 "When native messages
    /// go out"). Nothing while the Hub is missing or its path isn't picked.
    mutating func send(_ action: HubAction, ratio: UInt32, weights: Weights) -> [Output] {
        switch state {
        case .native(let id):
            let comingFromErg = inErg
            inErg = false
            switch action {
            case .sim(let simulation):
                let grade = write(id, native: NativeMessage.grade(from: simulation))
                return comingFromErg ? [grade, write(id, native: NativeMessage.gear(ratio))] : [grade]
            case .erg(let watts):
                inErg = true
                return [ftms(id, FTMSWrite.targetPower(watts))]
            case .flatRoad:
                return [write(id, native: NativeMessage.flatGrade), write(id, native: NativeMessage.gear(ratio))]
            }
        case .gearsOff(let id, _):
            switch action {
            case .sim(let simulation): return [ftms(id, FTMSWrite.simulation(simulation))]
            case .erg(let watts): return [ftms(id, FTMSWrite.targetPower(watts))]
            case .flatRoad: return [ftms(id, FTMSWrite.simulation(.flatRoad))]
            }
        case .missing, .connecting:
            return []
        }
    }

    /// The Hub's Control Point answer to a forwarded command. Control Not
    /// Permitted: Request Control once, then the command again. Any other
    /// refusal is logged and shown; the External App isn't told (§4.4).
    mutating func controlPointAnswer(_ bytes: [UInt8]) -> [Output] {
        guard bytes.count >= 3, bytes[0] == 0x80, bytes[1] != 0x00,
              let id = deviceID, let last = lastFTMS, last.first == bytes[1] else { return [] }
        let opCode = hexString([bytes[1]])
        switch bytes[2] {
        case 0x01:
            problem = nil
            return []
        case 0x05 where !retried:
            retried = true
            return [write(id, ftms: FTMSWrite.requestControl), write(id, ftms: last)]
        case 0x05:
            problem = "Hub refused \(opCode): Control Not Permitted"
        default:
            problem = "Hub refused \(opCode): result \(hexString([bytes[2]]))"
        }
        return [.log(problem ?? "")]
    }

    private var deviceID: DeviceID? {
        switch state {
        case .native(let id), .gearsOff(let id, _): id
        case .missing, .connecting: nil
        }
    }

    /// A new FTMS command: remembered for the retry, which it re-arms.
    private mutating func ftms(_ id: DeviceID, _ bytes: [UInt8]) -> Output {
        lastFTMS = bytes
        retried = false
        return write(id, ftms: bytes)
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
