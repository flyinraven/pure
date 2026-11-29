import Foundation
import CoreBluetooth

enum PureBLEUUIDs {
    /// Command Service (F2F0)
    static let cmdService = CBUUID(string: "0000F2F0-0000-1000-8000-00805F9B34FB")
    /// Command Write (F2F1)
    static let cmdTX = CBUUID(string: "0000F2F1-0000-1000-8000-00805F9B34FB")
    /// Command Notify (F2F2)
    static let cmdRX = CBUUID(string: "0000F2F2-0000-1000-8000-00805F9B34FB")

    /// Telemetry & Control Service (F1F0)
    static let dataService = CBUUID(string: "0000F1F0-0000-1000-8000-00805F9B34FB")
    /// Data Write (F1F1)
    static let dataTX = CBUUID(string: "0000F1F1-0000-1000-8000-00805F9B34FB")
    /// Data Notify (F1F2)
    static let dataRX = CBUUID(string: "0000F1F2-0000-1000-8000-00805F9B34FB")

    /// Device Information Service (180A)
    static let deviceInfoService = CBUUID(string: "180A")
    static let firmwareRevision = CBUUID(string: "2A26")
}

enum PureProtocolConstants {
    static let headMonitor: UInt8 = 0xAB
    static let headTran: UInt8 = 0xA5
    static let endTran: UInt8 = 0x5A
    static let cmdKeep: UInt8 = 0x02
    static let cmdTranStop: UInt8 = 0xFF
    static let monitorFrameLength = 25
}

enum PureATResponse: Equatable {
    case pwdSuccess
    case pwdFailure
    case pwdModified(Bool)
    case hasPassword(Bool)
    case errorAT
    case other(String)
}

enum PureDataFrame: Equatable {
    case telemetry(ScooterTelemetry, ScooterBaseParams)
    case baseParams(ScooterBaseParams)
    case unknown([UInt8])
}

/// Encodes and decodes Pure Air 6 Ultra (ZYDTech) BLE frames.
enum PureProtocol {

    // MARK: - AT Commands (F2F1 / F2F2)

    static func makeAuthPacket(pin: String) -> Data {
        Data("AT+PWD[\(pin)]\r\n".utf8)
    }

    static func makeChangePinPacket(newPin: String) -> Data {
        Data("AT+PWDM[\(newPin)]\r\n".utf8)
    }

    static func makeQueryHasPasswordPacket() -> Data {
        Data("AT+TYPE?\r\n".utf8)
    }

    static func parseATResponse(_ text: String) -> PureATResponse {
        if text.contains("OK+PWD:Y") {
            return .pwdSuccess
        } else if text.contains("OK+PWD:N") || text.contains("ERR+PWD") {
            return .pwdFailure
        } else if text.contains("OK+PWDM") {
            return .pwdModified(true)
        } else if text.contains("ERR+PWDM") {
            return .pwdModified(false)
        } else if text.contains("OK+TYPE:B") {
            return .hasPassword(true)
        } else if text.contains("OK+TYPE:A") {
            return .hasPassword(false)
        } else if text.contains("ERR+AT") {
            return .errorAT
        } else {
            return .other(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    // MARK: - Transport & Keep-Alive Frames (F1F1)

    /// 8-byte enter-transparent-mode packet (`sendTran`):
    /// `[0xA5, 0x00, 0xFF, 0x00, 0x00, 0x00, 0x00, 0x5A]`
    static func makeStartTranPacket() -> Data {
        Data([PureProtocolConstants.headTran, 0x00, 0xFF, 0x00, 0x00, 0x00, 0x00, PureProtocolConstants.endTran])
    }

    /// 8-byte stop-transparent packet sent 5x at 50ms intervals after authentication:
    /// `[0xA5, 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x5A]`
    static func makeStopTranPacket() -> Data {
        let cmd = PureProtocolConstants.cmdTranStop
        let inv = ~cmd
        return Data([PureProtocolConstants.headTran, cmd, inv, 0x00, 0x00, 0x00, 0x00, PureProtocolConstants.endTran])
    }

    /// Builds a 15-byte `CMD_RW_PARAMETER` (0x17) single-register write packet
    /// (`BleCore.sendCommand(address, value)`).
    static func makeWriteParameterPacket(address: UInt16, value: UInt16) -> Data {
        var frame: [UInt8] = [
            0x01,
            0x17,
            UInt8((address >> 8) & 0xFF),
            UInt8(address & 0xFF),
            0x00, 0x01,
            UInt8((address >> 8) & 0xFF),
            UInt8(address & 0xFF),
            0x00, 0x01,
            0x02,
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
        let crc = CRC16.modbus(frame)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))
        return Data(frame)
    }

    /// Builds the 15-byte `CMD_RW_PARAMETER` (0x17) register-0 write packet used by
    /// `BleCore.sendCommand(0, ...)` to lock (`bit 11 = 0`) or unlock (`bit 11 = 1`) `ZYD_0335280`.
    static func makeLockRegisterPacket(currentStatusRegister: UInt16, locked: Bool) -> Data {
        let updated: UInt16 = locked
            ? (currentStatusRegister & ~0x0800)
            : (currentStatusRegister | 0x0800)
        return makeWriteParameterPacket(address: 0, value: updated)
    }

    /// Builds the 15-byte register-52 (`0x0034`) write packet for scooter auto-shutdown time (2...30 minutes).
    static func makeAutoShutdownPacket(minutes: Int) -> Data {
        let clamped = min(max(minutes, 2), 30)
        return makeWriteParameterPacket(address: 52, value: UInt16(clamped))
    }

    /// 4-byte keep-alive packet sent 3x at startup and every 5th monitor frame:
    /// `[0xA5, 0x02, 0xFD, 0x5A]`
    static func makeKeepAlivePacket() -> Data {
        Data([PureProtocolConstants.headTran, PureProtocolConstants.cmdKeep, 0xFD, PureProtocolConstants.endTran])
    }

    // MARK: - 10-Byte Control Frame (F1F1)

    /// Builds the 10-byte `sendMonitor` control packet with Modbus CRC-16.
    static func makeControlPacket(from params: ScooterBaseParams) -> Data {
        var bitmask: UInt8 = 0
        bitmask |= UInt8(params.gearPosition & 0x01)
        bitmask |= UInt8(params.gearPosition & 0x02)
        if params.headLightOn { bitmask |= (1 << 2) }
        if params.atmosphereLightOn { bitmask |= (1 << 3) }
        if params.cruiseControlOn { bitmask |= (1 << 4) }
        if params.zeroStartEnabled { bitmask |= (1 << 5) }
        if params.imperialUnits { bitmask |= (1 << 6) }
        // HomeFragment.java L167 / BleCore.java L973: locking passes lockSw = true (bit 7 = 1), unlocking passes false (bit 7 = 0).
        if params.isLocked { bitmask |= (1 << 7) }

        var frame: [UInt8] = [
            PureProtocolConstants.headMonitor,
            0x00,
            0x0A,
            bitmask,
            params.limitCruise,
            params.limitMode1,
            params.limitMode2,
            params.limitMode3
        ]
        let crc = CRC16.modbus(frame)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))
        return Data(frame)
    }

    // MARK: - 25-Byte Telemetry Frame Decoder (F1F2)

    static func parseMonitorFrame(
        _ frame: [UInt8],
        currentTelemetry: ScooterTelemetry,
        currentParams: ScooterBaseParams
    ) -> PureDataFrame {
        guard frame.count == PureProtocolConstants.monitorFrameLength,
              frame[0] == PureProtocolConstants.headMonitor else {
            return .unknown(frame)
        }

        switch frame[1] {
        case 0x00:
            var telemetry = currentTelemetry
            var params = currentParams

            params.gearPosition = Int(frame[4])
            telemetry.batteryPercent = Int(frame[5])

            let rawSpeed1 = readUInt16BE(frame, offset: 6)
            let rawSpeed2 = readUInt16BE(frame, offset: 8)
            var speed = Double(max(rawSpeed1, rawSpeed2)) / 1000.0
            if params.thousandUnitsEnable {
                speed *= 100.0
            }
            telemetry.speedKmh = speed

            let rawVoltage = readUInt16BE(frame, offset: 10)
            telemetry.voltage = round1(Double(rawVoltage) / 10.0)

            let rawCurrent = readInt16BE(frame, offset: 12)
            telemetry.current = round1(Double(rawCurrent) / 64.0)
            telemetry.powerWatts = round1(telemetry.voltage * telemetry.current)

            telemetry.escTemperatureC = Int(Int8(bitPattern: frame[14]))
            telemetry.motorTemperatureC = Int(Int8(bitPattern: frame[15]))

            let rawTrip = readUInt16BE(frame, offset: 16)
            telemetry.tripMileageKm = round1(Double(rawTrip) / 10.0)

            let rawOdo = (UInt32(frame[18]) << 16) | (UInt32(frame[19]) << 8) | UInt32(frame[20])
            telemetry.totalMileageKm = round1(Double(rawOdo) / 10.0)

            let regZero = readUInt16BE(frame, offset: 21)
            telemetry.statusRegister = regZero
            telemetry.faultCodeHex = String(format: "%04X", regZero)
            telemetry.timestamp = Date()

            params.headLightOn = bit(regZero, 2)
            params.zeroStartEnabled = bit(regZero, 5)
            params.imperialUnits = bit(regZero, 6)
            params.cruiseControlOn = bit(regZero, 9)
            // ZYDTech protocol (BleCore.java / HomeFragment.java / AdvSettingsFragment.java):
            // registerZero bit 11 (0x0800) == 1 means UNLOCKED, 0 means LOCKED.
            params.isLocked = !bit(regZero, 11)
            params.atmosphereLightOn = bit(regZero, 15)

            return .telemetry(telemetry, params)

        case 0x01:
            var params = currentParams
            params.limitCruise = frame[3]
            params.limitMode1 = frame[4]
            params.limitMode2 = frame[5]
            params.limitMode3 = frame[6]

            let flags10 = readUInt16BE(frame, offset: 10)
            params.thousandUnitsEnable = bit(flags10, 12)

            let displayHex = String(format: "%02X%02X", frame[18], frame[19])
            if displayHex != "0000" {
                params.displayNameHex = displayHex
                params.displayVersion = "V\(frame[20]).\(frame[21]).\(frame[22])"
            }
            return .baseParams(params)

        default:
            return .unknown(frame)
        }
    }

    // MARK: - Helpers

    static func readUInt16BE(_ bytes: [UInt8], offset: Int) -> UInt16 {
        (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    static func readInt16BE(_ bytes: [UInt8], offset: Int) -> Int16 {
        Int16(bitPattern: readUInt16BE(bytes, offset: offset))
    }

    static func bit(_ value: UInt16, _ index: Int) -> Bool {
        ((value >> index) & 1) == 1
    }

    private static func round1(_ value: Double) -> Double {
        (value * 10.0).rounded() / 10.0
    }
}

/// Stream reassembler matching `DataBuffer` + `SubPackageOnce.subData()` for `0xAB` 25-byte frames.
final class PureDataStreamBuffer {
    private var buffer: [UInt8] = []

    func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    func append(_ data: Data) -> [[UInt8]] {
        guard !data.isEmpty else { return [] }
        buffer.append(contentsOf: data)

        var frames: [[UInt8]] = []
        while buffer.count >= PureProtocolConstants.monitorFrameLength {
            guard let headIndex = buffer.firstIndex(of: PureProtocolConstants.headMonitor) else {
                buffer.removeAll(keepingCapacity: true)
                break
            }
            if headIndex > 0 {
                buffer.removeFirst(headIndex)
            }
            guard buffer.count >= PureProtocolConstants.monitorFrameLength else {
                break
            }

            let candidate = Array(buffer[0..<PureProtocolConstants.monitorFrameLength])
            if CRC16.verifyModbus(candidate) {
                frames.append(candidate)
                buffer.removeFirst(PureProtocolConstants.monitorFrameLength)
            } else {
                // Bad CRC at candidate header; advance 1 byte to resynchronize.
                buffer.removeFirst(1)
            }
        }

        if buffer.count > 512 {
            buffer.removeFirst(buffer.count - 64)
        }
        return frames
    }
}

extension Data {
    var hexString: String {
        map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
