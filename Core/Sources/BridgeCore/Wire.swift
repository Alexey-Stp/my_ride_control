/// Little-endian integers, as FTMS sends them (FTMS v1.0 §1.7).
enum Wire {
    static func int16(_ bytes: [UInt8], at index: Int) -> Int16 {
        Int16(bitPattern: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8)
    }

    static func uint16(_ bytes: [UInt8], at index: Int) -> UInt16 {
        UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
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

/// One protobuf field's value, by wire type (§5.2, §5.3).
/// A proto2 message's fields in wire order; a number may repeat.
typealias ProtoFields = [(number: Int, value: ProtoValue)]

enum ProtoValue: Equatable {
    case varint(UInt64)
    case bytes([UInt8])
    case fixed32
    case fixed64
}

/// Protobuf: base-128 varints, zigzag for sint32, and a walk over a
/// message's top-level fields.
extension Wire {
    /// 7 bits per byte, lowest group first, high bit set on every byte but the last.
    static func varint(_ value: UInt64) -> [UInt8] {
        var rest = value
        var bytes: [UInt8] = []
        while rest >= 0x80 {
            bytes.append(UInt8(rest & 0x7F) | 0x80)
            rest >>= 7
        }
        bytes.append(UInt8(rest))
        return bytes
    }

    /// `zz(n) = (n << 1) ^ (n >> 31)`, for sint32 fields.
    static func zigzag(_ value: Int32) -> UInt32 {
        UInt32(bitPattern: (value << 1) ^ (value >> 31))
    }

    /// Each top-level field, in order. `nil` for a truncated message, an
    /// over-long varint or a wire type protobuf doesn't define.
    static func protoFields(_ bytes: ArraySlice<UInt8>) -> ProtoFields? {
        var fields: ProtoFields = []
        var index = bytes.startIndex
        while index < bytes.endIndex {
            guard let key = readVarint(bytes, at: &index) else { return nil }
            let number = Int(truncatingIfNeeded: key >> 3)
            switch key & 0x07 {
            case 0:
                guard let value = readVarint(bytes, at: &index) else { return nil }
                fields.append((number, .varint(value)))
            case 1:
                guard bytes.endIndex - index >= 8 else { return nil }
                index += 8
                fields.append((number, .fixed64))
            case 2:
                guard let length = readVarint(bytes, at: &index),
                      length <= UInt64(bytes.endIndex - index) else { return nil }
                let end = index + Int(length)
                fields.append((number, .bytes(Array(bytes[index..<end]))))
                index = end
            case 5:
                guard bytes.endIndex - index >= 4 else { return nil }
                index += 4
                fields.append((number, .fixed32))
            default:
                return nil
            }
        }
        return fields
    }

    /// The first varint field with this number, if any.
    static func varintField(_ number: Int, in fields: ProtoFields) -> UInt64? {
        for field in fields where field.number == number {
            if case .varint(let value) = field.value { return value }
        }
        return nil
    }

    /// The first length-delimited field with this number, if any.
    static func bytesField(_ number: Int, in fields: ProtoFields) -> [UInt8]? {
        for field in fields where field.number == number {
            if case .bytes(let value) = field.value { return value }
        }
        return nil
    }

    private static func readVarint(_ bytes: ArraySlice<UInt8>, at index: inout Int) -> UInt64? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while index < bytes.endIndex, shift < 64 {
            let byte = bytes[index]
            index += 1
            // The tenth byte holds only bit 63: anything more is malformed.
            if shift == 63, byte > 1 { return nil }
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
        }
        return nil
    }
}
