/// The Hub's FTMS Indoor Bike Data (§5.2): walk the flags in field order,
/// each present field moving the offset on. Bit 0 is inverted: clear means
/// Instantaneous Speed is present.
enum HubIndoorBikeData {
    /// Widths of the fields for flag bits 1–12, after the optional speed.
    private static let widths: [(bit: Int, width: Int)] = [
        (1, 2), (2, 2), (3, 2), (4, 3), (5, 2), (6, 2), (7, 2), (8, 5), (9, 1), (10, 1), (11, 2), (12, 2)
    ]

    /// The new latest values, or `nil` for a frame shorter than its flags
    /// need. A field the frame doesn't carry keeps its value in `previous`.
    static func parse(_ frame: [UInt8], keeping previous: RideData) -> RideData? {
        guard frame.count >= 2 else { return nil }
        let flags = Wire.uint16(frame, at: 0)
        var data = previous
        var offset = 2
        if flags & 0x0001 == 0 {
            guard frame.count >= offset + 2 else { return nil }
            data.speed = Wire.uint16(frame, at: offset)
            offset += 2
        }
        for field in widths where flags & (1 << field.bit) != 0 {
            guard frame.count >= offset + field.width else { return nil }
            switch field.bit {
            case 2: data.cadence = Wire.uint16(frame, at: offset)
            case 6: data.power = Wire.int16(frame, at: offset)
            default: break
            }
            offset += field.width
        }
        return data
    }
}

extension BridgeCore {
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

/// The Hub's native messages (§5.2): a type byte, then a proto2 message.
/// Every one goes to `ZwiftGATT.syncRX` without response.
enum NativeMessage {
    static let handshake: [UInt8] = [0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E, 0x02, 0x01]
    static let initMessage: [UInt8] = [0x41, 0x08, 0x05]
    /// Grade only, 0 %: the Hub ignores gears until it has a native grade.
    static let flatGrade: [UInt8] = [0x04, 0x22, 0x02, 0x10, 0x00]
    /// HubRequest DataId 520: the gear the Hub holds.
    static let readBackRequest: [UInt8] = [0x00, 0x08, 0x88, 0x04]

    /// HubCommand 5 → PhysicalParam 2: `04 2A <len> 10 <varint(ratio)>`.
    static func gear(_ ratio: UInt32) -> [UInt8] {
        command(0x2A, field(0x10, UInt64(ratio)))
    }

    /// PhysicalParam with gear ratio (2), bike weight (4) and rider weight (5).
    static func physical(_ ratio: UInt32, _ weights: Weights) -> [UInt8] {
        var body = field(0x10, UInt64(ratio))
        body += field(0x20, UInt64(weights.bikeKgX100))
        body += field(0x28, UInt64(weights.riderKgX100))
        return command(0x2A, body)
    }

    /// One FTMS `0x11` as SimulationParam: wind (m/s × 100, from 0.001 m/s
    /// ÷ 10, rounded half away from zero) and grade, both zigzag; CWa = Cw × 100;
    /// Crr = Crr × 10 (§5.2 SIM conversion).
    static func grade(from simulation: Simulation) -> [UInt8] {
        let wind = Int32(simulation.wind)
        let windX100: Int32 = (wind + (wind >= 0 ? 5 : -5)) / 10
        let grade = Int32(simulation.grade)
        var body = field(0x08, UInt64(Wire.zigzag(windX100)))
        body += field(0x10, UInt64(Wire.zigzag(grade)))
        body += field(0x18, UInt64(simulation.cw) * 100)
        body += field(0x20, UInt64(simulation.crr) * 10)
        return command(0x22, body)
    }

    /// HubCommand (type `0x04`) with one length-delimited field.
    private static func command(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [0x04, tag]
        bytes += Wire.varint(UInt64(body.count))
        bytes += body
        return bytes
    }

    /// One varint field: its key byte, then the value. Built a step at a time
    /// because long `+` chains of literals time out in Swift 6.0's type checker.
    private static func field(_ key: UInt8, _ value: UInt64) -> [UInt8] {
        var bytes: [UInt8] = [key]
        bytes += Wire.varint(value)
        return bytes
    }
}

/// FTMS Control Point writes to the Hub (§5.2), with response.
enum FTMSWrite {
    static let requestControl: [UInt8] = [0x00]

    static func targetPower(_ watts: Int16) -> [UInt8] {
        [0x05] + Wire.bytes(watts)
    }

    static func simulation(_ simulation: Simulation) -> [UInt8] {
        [0x11] + simulation.bytes
    }
}

/// The Hub's `0x3C` read-back reply (§5.2): DeviceDataEnvelope field 1 =
/// 520; field 2 → DeviceSettings field 1 → SubContent field 8 = ratio × 10000.
enum ReadBackReply {
    static let dataID: UInt64 = 520

    static func ratio(_ frame: [UInt8]) -> UInt32? {
        guard frame.first == 0x3C,
              let envelope = Wire.protoFields(frame.dropFirst()),
              Wire.varintField(1, in: envelope) == dataID,
              let settingsBytes = Wire.bytesField(2, in: envelope),
              let settings = Wire.protoFields(settingsBytes[...]),
              let subBytes = Wire.bytesField(1, in: settings),
              let sub = Wire.protoFields(subBytes[...]),
              let ratio = Wire.varintField(8, in: sub) else { return nil }
        return UInt32(truncatingIfNeeded: ratio)
    }
}
