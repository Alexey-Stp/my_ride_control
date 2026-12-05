/// Which way a Shift goes; up is a harder gear.
enum ShiftDirection {
    // `up` is the word on the Click and the on-screen button.
    // swiftlint:disable:next identifier_name
    case up
    case down

    init(isUp: Bool) {
        self = isUp ? .up : .down
    }
}

/// The Virtual Gear: Zwift's 24 ratios, starting at gear 12 on every launch,
/// with no wrap past gear 1 or 24 (§4.3, §5.2 gear table).
struct VirtualGear {
    /// ratio × 10000 for gears 1–24, as integer constants: in floating point
    /// `Int(1.38 * 10000)` is 13799 (§5.2).
    static let ratios: [UInt32] = [
        7500, 8700, 9900, 11100, 12300, 13800, 15300, 16800,
        18600, 20400, 22200, 24000, 26100, 28200, 30300, 32400,
        34900, 37400, 39900, 42400, 45400, 48400, 51400, 54900
    ]
    static let flashMilliseconds: Int64 = 500

    /// 1–24.
    private(set) var number = 12
    private var flashUntil: Int64?

    var ratio: UInt32 { Self.ratios[number - 1] }
    var flashing: Bool { flashUntil != nil }

    /// One Shift. A Shift past gear 1 or 24 is dropped and starts a 500 ms
    /// flash; returns whether the gear changed.
    mutating func shift(_ direction: ShiftDirection, at now: Int64) -> Bool {
        let next = number + (direction == .up ? 1 : -1)
        guard (1...Self.ratios.count).contains(next) else {
            flashUntil = now + Self.flashMilliseconds
            return false
        }
        number = next
        return true
    }

    /// Ends the flash once its time is up. The screen changes with it, so
    /// the tick that ends it always sends an output (§4.9).
    mutating func tick(at now: Int64) {
        if let until = flashUntil, now >= until { flashUntil = nil }
    }
}

extension BridgeCore {
    /// Every Shift, from the Click, the Di2 or the on-screen buttons, comes
    /// through here (§4.3).
    mutating func shift(_ direction: ShiftDirection, at now: Int64) -> [Output] {
        guard !hub.isGearsOff else { return [.log("Gears off: Shift ignored")] }
        guard gear.shift(direction, at: now) else {
            return [.log("Shift \(direction) past gear \(gear.number) dropped")]
        }
        return hub.shifted(ratio: gear.ratio, at: now)
    }
}
