/// D-FLY indications to Shifts, by BikeControl's decoder (§5.4, rules 1–7).
/// Each indication is `[counter][Ch1][Ch2][Ch3][Ch4]`; a channel's byte
/// changing is an event, and its high nibble says which.
struct Di2Decoder {
    /// Ch.1 down, Ch.2 up, Ch.3 up, Ch.4 down (§5.4, channel to Shift).
    private static let channelIsUp = [false, true, true, false]
    /// Starting state when the first indication's counter is `0x20`.
    private static let idle: [UInt8] = [0xF0, 0xF0, 0xF0, 0xF0]

    /// The last byte on each channel; `nil` until the first indication.
    private var last: [UInt8]?
    private var held = [false, false, false, false]

    /// Rule 1: every connect and reconnect.
    mutating func reset() {
        last = nil
        held = [false, false, false, false]
    }

    /// The Shifts in one indication, `true` = up. Shorter than 5 bytes:
    /// ignored, state untouched.
    mutating func decode(_ indication: [UInt8]) -> [Bool] {
        guard indication.count >= 5 else { return [] }
        let channels = Array(indication[1...4])
        let before: [UInt8]
        if let last {
            before = last
        } else if indication[0] == 0x20 {
            // Rule 2: a fresh link's first indication already carries a press.
            before = Self.idle
        } else {
            last = channels
            held = channels.map { $0 >> 4 == 0x2 }
            return []
        }
        var shifts: [Bool] = []
        for channel in 0..<4 where channels[channel] != before[channel] {
            if let isUp = event(on: channel, nibble: channels[channel] >> 4) {
                shifts.append(isUp)
            }
        }
        last = channels
        return shifts
    }

    /// Rules 4 and 5: `1`, `2` and `4` give one Shift, except a `1` while
    /// held; `2` sets held and `0` clears it.
    private mutating func event(on channel: Int, nibble: UInt8) -> Bool? {
        switch nibble {
        case 0x1:
            return held[channel] ? nil : Self.channelIsUp[channel]
        case 0x2:
            held[channel] = true
            return Self.channelIsUp[channel]
        case 0x4:
            return Self.channelIsUp[channel]
        case 0x0:
            held[channel] = false
            return nil
        default:
            return nil
        }
    }
}

extension BridgeCore {
    mutating func di2Ready() -> [Output] {
        di2Decoder.reset()
        return []
    }

    /// Rule 6: every indication's raw bytes are logged.
    mutating func di2ValueChanged(characteristic: UUIDString, _ bytes: [UInt8], at now: Int64) -> [Output] {
        guard characteristic == Di2GATT.dfly else { return [] }
        let shifts = di2Decoder.decode(bytes)
        return [.log("Di2 " + hexString(bytes))] + shifts.flatMap { shift(up: $0, at: now) }
    }
}
