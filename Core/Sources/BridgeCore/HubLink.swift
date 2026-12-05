/// What the Hub must get after a Control Point command or the External App
/// leaving (§4.4 table, Hub columns).
enum HubAction: Equatable {
    case flatRoad
    case erg(Int16)
    /// With the External App's own `0x11` bytes when it sent one, which
    /// gears off forwards unchanged (§4.4).
    case sim(Simulation, request: [UInt8]? = nil)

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

    // Gear writes (§4.3): at most one per 100 ms, then one read-back.
    static let gearInterval: Int64 = 100
    private var lastGearAt: Int64?
    private var heldRatio: UInt32?
    private var readBackArmed = false
    private var lastSentRatio: UInt32?
    /// The ratio the pending read-back asks about; a newer gear write voids it.
    private var readBackFor: UInt32?
    private(set) var readBack: ReadBack?
    /// The rider's and the bike's weight, as PhysicalParam sends them.
    private var weights: Weights
    /// A weight change during ERG, sent with the next native grade.
    private var weightsPending = false

    init(weights: Weights = .defaults) {
        self.weights = weights
    }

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
        lastGearAt = nil
        heldRatio = nil
        readBackArmed = false
        readBackFor = nil
        lastSentRatio = nil
        readBack = nil
        weightsPending = false
    }

    /// The firmware is known (or missing): pick the path and send the
    /// sequence, then the kept command (§4.2, §5.2 connect sequence).
    mutating func ready(firmware: String?, ratio: UInt32, command: Command, at now: Int64) -> [Output] {
        guard case .connecting(let id) = state else { return [] }
        switch Self.path(services: services, firmware: firmware) {
        case .native:
            state = .native(id)
            lastSentRatio = ratio
            let sequence = [NativeMessage.handshake, NativeMessage.initMessage, NativeMessage.flatGrade,
                            NativeMessage.physical(ratio, weights)]
            return sequence.map { write(id, native: $0) } + send(HubAction(command), ratio: ratio, at: now)
        case .gearsOff(let reason):
            state = .gearsOff(id, reason: reason)
            return [.log("Gears off: \(reason)")] + send(HubAction(command), ratio: ratio, at: now)
        }
    }

    /// One command to the Hub on its path (§4.4, §5.2 "When native messages
    /// go out"). Nothing while the Hub is missing or its path isn't picked.
    mutating func send(_ action: HubAction, ratio: UInt32, at now: Int64) -> [Output] {
        switch state {
        case .native(let id):
            let comingFromErg = inErg
            inErg = false
            switch action {
            case .sim(let simulation, _):
                // A native command replaces any FTMS one, so a late refusal mustn't resend it.
                lastFTMS = nil
                let grade = write(id, native: NativeMessage.grade(from: simulation))
                guard comingFromErg else { return [grade] }
                return [grade] + gearWriteAfterGrade(id, ratio, at: now)
            case .erg(let watts):
                inErg = true
                // No native message goes out during ERG (§4.3): neither a
                // held gear nor a read-back.
                heldRatio = nil
                readBackArmed = false
                return [ftms(id, FTMSWrite.targetPower(watts))]
            case .flatRoad:
                lastFTMS = nil
                return [write(id, native: NativeMessage.flatGrade)] + gearWriteAfterGrade(id, ratio, at: now)
            }
        case .gearsOff(let id, _):
            switch action {
            case .sim(let simulation, let request): return [ftms(id, request ?? FTMSWrite.simulation(simulation))]
            case .erg(let watts): return [ftms(id, FTMSWrite.targetPower(watts))]
            case .flatRoad: return [ftms(id, FTMSWrite.simulation(.flatRoad))]
            }
        case .missing, .connecting:
            return []
        }
    }

    // MARK: Shifts, weights and read-back

    /// A Shift in SIM on the native path: the new ratio at once, unless a
    /// gear write went out less than 100 ms ago; then it's held for `tick`.
    /// In ERG, with gears off or with no Hub, nothing (§4.3).
    mutating func shifted(ratio: UInt32, at now: Int64) -> [Output] {
        guard case .native(let id) = state, !inErg else { return [] }
        if let last = lastGearAt, now - last < Self.gearInterval {
            heldRatio = ratio
            return []
        }
        return gearWrite(id, ratio, physical: nil, at: now)
    }

    /// Sends a held ratio once 100 ms have passed since the last gear write;
    /// once 100 ms pass with nothing held, one read-back.
    mutating func tick(at now: Int64) -> [Output] {
        guard case .native(let id) = state, let last = lastGearAt, now - last >= Self.gearInterval else { return [] }
        if let held = heldRatio {
            return gearWrite(id, held, physical: nil, at: now)
        }
        guard readBackArmed else { return [] }
        readBackArmed = false
        readBackFor = lastSentRatio
        return [write(id, native: NativeMessage.readBackRequest)]
    }

    /// A weight change: PhysicalParam at once in SIM on the native path; in
    /// ERG it waits for the next native grade (§4.3, §5.2). Unchanged
    /// weights send nothing.
    mutating func weightsChanged(_ weights: Weights, ratio: UInt32, at now: Int64) -> [Output] {
        guard weights != self.weights else { return [] }
        self.weights = weights
        guard case .native(let id) = state else { return [] }
        if inErg {
            weightsPending = true
            return []
        }
        return gearWrite(id, ratio, physical: weights, at: now)
    }

    /// The Hub's `0x3C` read-back reply: compare its ratio with the one sent.
    mutating func readBackReply(_ frame: [UInt8]) -> [Output] {
        guard let got = ReadBackReply.ratio(frame), let sent = readBackFor else { return [] }
        readBackFor = nil
        if got == sent {
            readBack = .matches(got)
            return [.log("gear read-back matches \(Self.ratioText(got))")]
        }
        readBack = .differs(sent: sent, got: got)
        return [.log("gear read-back differs: sent \(Self.ratioText(sent)), Hub has \(Self.ratioText(got))")]
    }

    /// ratio × 10000 as a ratio with two decimals: 30300 is "3.03".
    static func ratioText(_ ratio: UInt32) -> String {
        let hundredths = (UInt64(ratio) + 50) / 100
        let decimals = hundredths % 100
        return "\(hundredths / 100)." + (decimals < 10 ? "0" : "") + "\(decimals)"
    }

    /// The gear that follows a native grade after ERG: PhysicalParam if the
    /// weights changed during ERG, the bare gear otherwise.
    private mutating func gearWriteAfterGrade(_ id: DeviceID, _ ratio: UInt32, at now: Int64) -> [Output] {
        gearWrite(id, ratio, physical: weightsPending ? weights : nil, at: now)
    }

    /// One gear write: the bare gear, or PhysicalParam (which carries the
    /// gear) when given weights. It clears any held ratio, arms the
    /// read-back, and asks for a tick when the next gear write may go out,
    /// so a held gear or the read-back goes out on time.
    private mutating func gearWrite(
        _ id: DeviceID,
        _ ratio: UInt32,
        physical weights: Weights?,
        at now: Int64
    ) -> [Output] {
        let bytes: [UInt8]
        if let weights {
            bytes = NativeMessage.physical(ratio, weights)
            weightsPending = false
        } else {
            bytes = NativeMessage.gear(ratio)
        }
        lastGearAt = now
        heldRatio = nil
        readBackArmed = true
        readBackFor = nil
        lastSentRatio = ratio
        return [write(id, native: bytes), .wake(time: now + Self.gearInterval)]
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
    mutating func hubFirmwareKnown(_ firmware: String?, at now: Int64) -> [Output] {
        hub.ready(firmware: firmware, ratio: gear.ratio, command: controlMode.kept, at: now)
    }

    mutating func weightsChanged(_ weights: Weights, at now: Int64) -> [Output] {
        hub.weightsChanged(weights, ratio: gear.ratio, at: now)
    }

    /// A notification or indication from the Hub, by characteristic.
    mutating func hubValueChanged(characteristic: UUIDString, _ bytes: [UInt8], at now: Int64) -> [Output] {
        switch characteristic {
        case HubGATT.controlPoint:
            return hub.controlPointAnswer(bytes)
        case ZwiftGATT.syncTX, ZwiftGATT.async:
            // 0x3C is the read-back reply; RideOn replies and 0x03 riding data are only logged.
            return bytes.first == 0x3C ? hub.readBackReply(bytes) : []
        case HubGATT.indoorBikeData:
            guard let data = HubIndoorBikeData.parse(bytes, keeping: trainer.rideData) else {
                return [.log("Hub Indoor Bike Data too short: dropped")]
            }
            trainer.update(data)
            return []
        default:
            return []
        }
    }

    /// The Hub dropped or was forgotten: the Virtual Trainer sends zeros.
    mutating func hubLost() -> [Output] {
        trainer.update(RideData())
        hub.lost()
        return []
    }
}
