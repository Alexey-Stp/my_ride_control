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
        return []
    }
}
