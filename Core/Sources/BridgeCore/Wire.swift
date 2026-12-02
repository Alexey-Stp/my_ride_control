/// Little-endian integers, as FTMS sends them (FTMS v1.0 §1.7).
enum Wire {
    static func int16(_ bytes: [UInt8], at index: Int) -> Int16 {
        Int16(bitPattern: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8)
    }

    static func bytes(_ value: Int16) -> [UInt8] {
        bytes(UInt16(bitPattern: value))
    }

    static func bytes(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8(value >> 8)]
    }
}

/// Bytes as space-separated upper-case hex: `05 31 00`.
public func hexString(_ bytes: [UInt8]) -> String {
    bytes.map { byte in
        let digits = String(byte, radix: 16, uppercase: true)
        return digits.count == 1 ? "0" + digits : digits
    }
    .joined(separator: " ")
}
