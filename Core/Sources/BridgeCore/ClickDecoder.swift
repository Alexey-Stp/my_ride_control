/// The Click v2 right pod's `0x23` button frames to Shifts (§5.3, decoder
/// rules 1–5). `+` (`0x1000`) is up, `B` (`0x0020`) is down; a cleared bit
/// means pressed.
struct ClickDecoder {
    static let handshake: [UInt8] = ZwiftGATT.rideOn + [0x02, 0x03]
    private static let buttons: [(mask: UInt32, direction: ShiftDirection)] = [(0x1000, .up), (0x0020, .down)]

    /// The last bitmap; `nil` until the first frame after a connect.
    private var last: UInt32?

    /// Every connect and reconnect: the next frame only sets the state (rule 5).
    mutating func reset() {
        last = nil
    }

    /// The Shifts in one Async frame. Anything but a `0x23` frame with a
    /// readable field 1 is ignored and leaves the state alone.
    mutating func decode(_ frame: [UInt8]) -> [ShiftDirection] {
        guard frame.first == 0x23,
              let fields = Wire.protoFields(frame.dropFirst()),
              let raw = Wire.varintField(1, in: fields) else { return [] }
        let bitmap = UInt32(truncatingIfNeeded: raw)
        defer { last = bitmap }
        guard let last else { return [] }
        return Self.buttons
            .filter { last & $0.mask != 0 && bitmap & $0.mask == 0 }
            .map(\.direction)
    }
}

extension ClickDecoder {
    /// Connect sequence steps 2–3: both subscriptions are on (the app layer
    /// sends `servicesFound` only then), so write the handshake (§5.3).
    static func handshakeWrite(_ id: DeviceID) -> Output {
        .write(id, characteristic: ZwiftGATT.syncRX, handshake, withResponse: false)
    }
}

extension BridgeCore {
    mutating func clickValueChanged(characteristic: UUIDString, _ bytes: [UInt8], at now: Int64) -> [Output] {
        guard characteristic == ZwiftGATT.async else { return [] }
        return clickDecoder.decode(bytes).flatMap { shift($0, at: now) }
    }
}
