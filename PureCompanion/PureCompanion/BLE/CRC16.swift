import Foundation

/// Standard Modbus CRC-16 (poly 0x8005 reflected -> 0xA001, init 0xFFFF, xorout 0x0000).
/// Matches `com.zydtech.library.help.CRC16.MODBUS`.
enum CRC16 {
    static func modbus(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    static func modbus(_ bytes: [UInt8]) -> UInt16 {
        modbus(bytes[bytes.startIndex..<bytes.endIndex])
    }

    static func verifyModbus(_ frame: [UInt8]) -> Bool {
        guard frame.count >= 3 else { return false }
        let payloadEnd = frame.count - 2
        let computed = modbus(frame[0..<payloadEnd])
        let low = UInt8(computed & 0xFF)
        let high = UInt8((computed >> 8) & 0xFF)
        return frame[payloadEnd] == low && frame[payloadEnd + 1] == high
    }
}
