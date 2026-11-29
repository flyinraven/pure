import Foundation
import CoreBluetooth
import Combine

struct DiscoveredScooter: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
    let peripheral: CBPeripheral

    static func == (lhs: DiscoveredScooter, rhs: DiscoveredScooter) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.rssi == rhs.rssi
    }
}

@MainActor
final class ScooterBLEManager: NSObject, ObservableObject {
    @Published private(set) var bluetoothState: CBManagerState = .unknown
    @Published private(set) var connectionPhase: ConnectionPhase = .disconnected
    @Published private(set) var discoveredDevices: [DiscoveredScooter] = []
    @Published private(set) var connectedDeviceName: String?
    @Published private(set) var connectedDeviceID: UUID?
    @Published private(set) var firmwareRevision: String?
    @Published private(set) var telemetry = ScooterTelemetry()
    @Published private(set) var baseParams = ScooterBaseParams()
    @Published private(set) var hasMonitorData1 = false
    @Published private(set) var hasMonitorData2 = false
    @Published private(set) var packetLog: [BLEPacketLogEntry] = []
    @Published private(set) var isChangingPIN = false

    @Published var needsPINPrompt = false
    @Published var pinPromptMessage: String?
    @Published var autoShutdownMinutes: Int = {
        let stored = UserDefaults.standard.integer(forKey: "pure.autoShutdownMinutes")
        return stored >= 2 && stored <= 30 ? stored : 8
    }()

    var onRSSIReading: ((Int) -> Void)?
    var onTelemetryUpdate: ((ScooterTelemetry, ScooterBaseParams) -> Void)?
    var onLockStateChanged: ((Bool, Bool) -> Void)? // (isLocked, wasAutomaticOrUser)
    var onPINChangeResult: ((Result<Void, Error>) -> Void)?

    private let restoreIdentifier = "com.purecompanion.central"
    private let savedUUIDKey = "pure.savedPeripheralUUID"
    private let savedNameKey = "pure.savedPeripheralName"
    private let cachedLimitsKey = "pure.cachedModeLimits"

    private var centralManager: CBCentralManager!
    private var activePeripheral: CBPeripheral?
    private var cmdTX: CBCharacteristic?
    private var cmdRX: CBCharacteristic?
    private var dataTX: CBCharacteristic?
    private var dataRX: CBCharacteristic?
    private var fwRevisionChar: CBCharacteristic?

    private let streamBuffer = PureDataStreamBuffer()
    private var startupTask: Task<Void, Never>?
    private var authRetryTask: Task<Void, Never>?
    private var controlResendTask: Task<Void, Never>?
    private var pinChangeTimeoutTask: Task<Void, Never>?
    private var pendingNewPIN: String?
    private var pendingAuthPIN: String?
    private var usingDefaultFallbackPIN = false

    private var idleFrameCounter = 0
    private var isWritingControl = false
    private var lastKnownLocked: Bool?
    private var optimisticLockValue: Bool?
    private var optimisticLockHoldUntil: Date?
    private var forceDataWriteWithoutResponse = false
    private var hasSentInitialHandshake = false
    private var userInitiatedDisconnect = false
    private var keepPendingReconnect = false
    var isAppInForeground = true

    var canSendControl: Bool {
        connectionPhase == .ready && hasMonitorData1 && hasMonitorData2
    }

    var savedPeripheralUUID: UUID? {
        guard let str = UserDefaults.standard.string(forKey: savedUUIDKey) else { return nil }
        return UUID(uuidString: str)
    }

    var savedPeripheralName: String? {
        UserDefaults.standard.string(forKey: savedNameKey)
    }

    override init() {
        super.init()
        if let cached = UserDefaults.standard.array(forKey: cachedLimitsKey) as? [Int], cached.count == 4 {
            baseParams.limitCruise = UInt8(clamping: cached[0])
            baseParams.limitMode1 = UInt8(clamping: cached[1])
            baseParams.limitMode2 = UInt8(clamping: cached[2])
            baseParams.limitMode3 = UInt8(clamping: cached[3])
        }
        centralManager = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [
                CBCentralManagerOptionRestoreIdentifierKey: restoreIdentifier,
                CBCentralManagerOptionShowPowerAlertKey: true
            ]
        )
    }

    // MARK: - Public Connection & Scanning

    func startScanning() {
        guard bluetoothState == .poweredOn else {
            appendLog(.sys, channel: "BLE", summary: "Bluetooth not powered on (\(bluetoothState.rawValue))", payload: "")
            return
        }
        discoveredDevices.removeAll()
        if !connectionPhase.isActiveConnection {
            connectionPhase = .scanning
        }
        centralManager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        appendLog(.sys, channel: "SCAN", summary: "Started BLE scan for ZYD/Pure scooters", payload: "")
    }

    func stopScanning() {
        centralManager.stopScan()
        if connectionPhase == .scanning {
            connectionPhase = .disconnected
        }
    }

    func connect(to peripheral: CBPeripheral, keepPendingAfterLock: Bool = true) {
        stopScanning()
        userInitiatedDisconnect = false
        keepPendingReconnect = keepPendingAfterLock

        activePeripheral = peripheral
        peripheral.delegate = self
        connectedDeviceID = peripheral.identifier
        connectedDeviceName = peripheral.name ?? savedPeripheralName ?? "Pure Air 6 Ultra"

        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: savedUUIDKey)
        if let name = peripheral.name, !name.isEmpty {
            UserDefaults.standard.set(name, forKey: savedNameKey)
        }

        connectionPhase = .connecting
        appendLog(.sys, channel: "CONN", summary: "Connecting to \(connectedDeviceName ?? peripheral.identifier.uuidString)", payload: "")
        centralManager.connect(peripheral, options: [
            CBConnectPeripheralOptionNotifyOnConnectionKey: true,
            CBConnectPeripheralOptionNotifyOnDisconnectionKey: true
        ])
    }

    func reconnectSavedPeripheralIfPossible() {
        guard bluetoothState == .poweredOn,
              let uuid = savedPeripheralUUID else { return }
        let retrieved = centralManager.retrievePeripherals(withIdentifiers: [uuid])
        if let peripheral = retrieved.first {
            connect(to: peripheral, keepPendingAfterLock: true)
        } else {
            startScanning()
        }
    }

    func maintainPendingReconnectAfterAutoLock() {
        keepPendingReconnect = true
        guard bluetoothState == .poweredOn else { return }
        if let peripheral = activePeripheral, peripheral.state == .disconnected {
            appendLog(.sys, channel: "WAKE", summary: "Queued pending connect() for background wake-up", payload: peripheral.identifier.uuidString)
            centralManager.connect(peripheral, options: [
                CBConnectPeripheralOptionNotifyOnConnectionKey: true,
                CBConnectPeripheralOptionNotifyOnDisconnectionKey: true
            ])
        } else if activePeripheral == nil, let uuid = savedPeripheralUUID,
                  let peripheral = centralManager.retrievePeripherals(withIdentifiers: [uuid]).first {
            activePeripheral = peripheral
            peripheral.delegate = self
            centralManager.connect(peripheral, options: [
                CBConnectPeripheralOptionNotifyOnConnectionKey: true,
                CBConnectPeripheralOptionNotifyOnDisconnectionKey: true
            ])
        }
    }

    func disconnect(manual: Bool = true) {
        userInitiatedDisconnect = manual
        if manual {
            keepPendingReconnect = false
        }
        startupTask?.cancel()
        authRetryTask?.cancel()
        controlResendTask?.cancel()
        if let peripheral = activePeripheral {
            centralManager.cancelPeripheralConnection(peripheral)
        }
        resetSessionState(to: .disconnected)
    }

    func submitPIN(_ pin: String) {
        let sanitized = pin.filter(\.isNumber)
        guard sanitized.count == 6 else {
            pinPromptMessage = "PIN must be 6 digits."
            return
        }
        do {
            try KeychainService.shared.savePIN(sanitized)
            needsPINPrompt = false
            pinPromptMessage = nil
            if activePeripheral?.state == .connected {
                authenticateWithStoredPIN()
            } else {
                reconnectSavedPeripheralIfPossible()
            }
        } catch {
            pinPromptMessage = error.localizedDescription
        }
    }

    func readRSSI() {
        guard let peripheral = activePeripheral, peripheral.state == .connected else { return }
        peripheral.readRSSI()
    }

    // MARK: - Scooter Controls (F1F1)

    func setLocked(_ locked: Bool) {
        guard canSendControl,
              let peripheral = activePeripheral,
              peripheral.state == .connected,
              let dataTX else {
            appendLog(.sys, channel: "CTRL", summary: "Lock blocked (wait for 0xAB 0x00 & 0x01 sync)", payload: "")
            return
        }

        controlResendTask?.cancel()
        optimisticLockValue = locked
        optimisticLockHoldUntil = Date().addingTimeInterval(2.0)
        lastKnownLocked = locked
        baseParams.isLocked = locked
        isWritingControl = true

        let baseReg0: UInt16 = telemetry.statusRegister != 0 ? telemetry.statusRegister : 0x0C02
        let startTran = PureProtocol.makeStartTranPacket()
        let lockPacket = PureProtocol.makeLockRegisterPacket(currentStatusRegister: baseReg0, locked: locked)
        let stopTran = PureProtocol.makeStopTranPacket()
        let keepAlive = PureProtocol.makeKeepAlivePacket()

        controlResendTask = Task { [weak self] in
            guard let self else { return }
            let wt = self.preferredDataWriteType(for: dataTX)
            peripheral.writeValue(startTran, for: dataTX, type: wt)
            self.appendLog(.tx, channel: "F1F1", summary: "sendTran (enter param mode)", payload: startTran.hexString)
            try? await Task.sleep(for: .milliseconds(150))

            guard !Task.isCancelled,
                  let p = self.activePeripheral, p.state == .connected,
                  let tx = self.dataTX else {
                self.isWritingControl = false
                return
            }
            let lockWT = self.preferredDataWriteType(for: tx)
            p.writeValue(lockPacket, for: tx, type: lockWT)
            self.appendLog(
                .tx,
                channel: "F1F1",
                summary: "Reg0 \(locked ? "LOCK" : "UNLOCK") (\(lockWT == .withoutResponse ? "noRsp" : "withRsp"))",
                payload: lockPacket.hexString
            )
            try? await Task.sleep(for: .milliseconds(250))

            for i in 1...3 {
                guard !Task.isCancelled,
                      let p = self.activePeripheral, p.state == .connected,
                      let tx = self.dataTX else { break }
                p.writeValue(stopTran, for: tx, type: self.preferredDataWriteType(for: tx))
                self.appendLog(.tx, channel: "F1F1", summary: "sendStopTran (\(i)/3)", payload: stopTran.hexString)
                try? await Task.sleep(for: .milliseconds(50))
            }

            if !locked {
                for i in 1...3 {
                    guard !Task.isCancelled,
                          let p = self.activePeripheral, p.state == .connected,
                          let tx = self.dataTX else { break }
                    p.writeValue(keepAlive, for: tx, type: self.preferredDataWriteType(for: tx))
                    self.appendLog(.tx, channel: "F1F1", summary: "sendKeep (\(i)/3)", payload: keepAlive.hexString)
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }

            self.isWritingControl = false
        }
    }

    func setHeadlight(_ on: Bool) {
        sendControlUpdate { params in
            params.headLightOn = on
        }
    }

    func setRidingMode(_ mode: RidingMode) {
        sendControlUpdate { params in
            params.gearPosition = mode.rawValue
        }
    }

    func setCruiseControl(_ on: Bool) {
        sendControlUpdate { params in
            params.cruiseControlOn = on
        }
    }

    func setImperialUnits(_ imperial: Bool) {
        sendControlUpdate { params in
            params.imperialUnits = imperial
        }
    }

    func setZeroStart(_ enabled: Bool) {
        sendControlUpdate { params in
            params.zeroStartEnabled = enabled
        }
    }

    func setAutoShutdown(minutes: Int) {
        let clamped = min(max(minutes, 2), 30)
        autoShutdownMinutes = clamped
        UserDefaults.standard.set(clamped, forKey: "pure.autoShutdownMinutes")

        guard canSendControl,
              let peripheral = activePeripheral,
              peripheral.state == .connected,
              let dataTX else {
            appendLog(.sys, channel: "CTRL", summary: "Auto-Off saved (\(clamped) min); connect scooter to apply", payload: "")
            return
        }

        controlResendTask?.cancel()
        isWritingControl = true

        let startTran = PureProtocol.makeStartTranPacket()
        let shutdownPacket = PureProtocol.makeAutoShutdownPacket(minutes: clamped)
        let stopTran = PureProtocol.makeStopTranPacket()

        controlResendTask = Task { [weak self] in
            guard let self else { return }
            let wt = self.preferredDataWriteType(for: dataTX)
            peripheral.writeValue(startTran, for: dataTX, type: wt)
            self.appendLog(.tx, channel: "F1F1", summary: "sendTran (auto-off \(clamped)m)", payload: startTran.hexString)
            try? await Task.sleep(for: .milliseconds(150))

            guard !Task.isCancelled,
                  let p = self.activePeripheral, p.state == .connected,
                  let tx = self.dataTX else {
                self.isWritingControl = false
                return
            }
            let pWT = self.preferredDataWriteType(for: tx)
            p.writeValue(shutdownPacket, for: tx, type: pWT)
            self.appendLog(.tx, channel: "F1F1", summary: "Auto-Off \(clamped) min (Reg 52)", payload: shutdownPacket.hexString)
            try? await Task.sleep(for: .milliseconds(250))

            for i in 1...3 {
                guard !Task.isCancelled,
                      let p = self.activePeripheral, p.state == .connected,
                      let tx = self.dataTX else { break }
                p.writeValue(stopTran, for: tx, type: self.preferredDataWriteType(for: tx))
                self.appendLog(.tx, channel: "F1F1", summary: "sendStopTran (\(i)/3)", payload: stopTran.hexString)
                try? await Task.sleep(for: .milliseconds(50))
            }

            self.isWritingControl = false
        }
    }

    /// One-tap overnight/home battery saver: ensures Reg 52 = 2 min, unlocks Reg 0 (so firmware
    /// auto-shutdown runs), exits transparent mode without sendKeep, and cleanly disconnects.
    func prepareOvernightAutoOff() {
        guard canSendControl,
              let peripheral = activePeripheral,
              peripheral.state == .connected,
              let dataTX else {
            return
        }

        controlResendTask?.cancel()
        optimisticLockValue = false
        optimisticLockHoldUntil = Date().addingTimeInterval(2.0)
        lastKnownLocked = false
        baseParams.isLocked = false
        autoShutdownMinutes = 2
        UserDefaults.standard.set(2, forKey: "pure.autoShutdownMinutes")
        isWritingControl = true

        let baseReg0: UInt16 = telemetry.statusRegister != 0 ? telemetry.statusRegister : 0x0C02
        let startTran = PureProtocol.makeStartTranPacket()
        let shutdownPacket = PureProtocol.makeAutoShutdownPacket(minutes: 2)
        let unlockPacket = PureProtocol.makeLockRegisterPacket(currentStatusRegister: baseReg0, locked: false)
        let stopTran = PureProtocol.makeStopTranPacket()

        controlResendTask = Task { [weak self] in
            guard let self else { return }
            let wt = self.preferredDataWriteType(for: dataTX)
            peripheral.writeValue(startTran, for: dataTX, type: wt)
            self.appendLog(.tx, channel: "F1F1", summary: "sendTran (overnight auto-off)", payload: startTran.hexString)
            try? await Task.sleep(for: .milliseconds(150))

            if !Task.isCancelled, let p = self.activePeripheral, p.state == .connected, let tx = self.dataTX {
                p.writeValue(shutdownPacket, for: tx, type: self.preferredDataWriteType(for: tx))
                self.appendLog(.tx, channel: "F1F1", summary: "Auto-Off 2 min (Reg 52)", payload: shutdownPacket.hexString)
                try? await Task.sleep(for: .milliseconds(200))
            }

            if !Task.isCancelled, let p = self.activePeripheral, p.state == .connected, let tx = self.dataTX {
                p.writeValue(unlockPacket, for: tx, type: self.preferredDataWriteType(for: tx))
                self.appendLog(.tx, channel: "F1F1", summary: "Reg0 UNLOCK (for auto-off)", payload: unlockPacket.hexString)
                try? await Task.sleep(for: .milliseconds(200))
            }

            for i in 1...3 {
                guard !Task.isCancelled,
                      let p = self.activePeripheral, p.state == .connected,
                      let tx = self.dataTX else { break }
                p.writeValue(stopTran, for: tx, type: self.preferredDataWriteType(for: tx))
                self.appendLog(.tx, channel: "F1F1", summary: "sendStopTran (\(i)/3)", payload: stopTran.hexString)
                try? await Task.sleep(for: .milliseconds(50))
            }

            self.isWritingControl = false
            self.disconnect(manual: true)
        }
    }

    func flashHeadlightLocate() {
        guard canSendControl else { return }
        let original = baseParams.headLightOn
        Task { [weak self] in
            for step in 0..<4 {
                guard let self, self.canSendControl else { return }
                let target = (step % 2 == 0) ? !original : original
                self.sendControlUpdate { $0.headLightOn = target }
                try? await Task.sleep(for: .milliseconds(240))
            }
            if let self, self.canSendControl, self.baseParams.headLightOn != original {
                self.sendControlUpdate { $0.headLightOn = original }
            }
        }
    }

    func changeScooterPIN(to newPIN: String) {
        let digits = newPIN.filter(\.isNumber)
        guard digits.count == 6 else {
            onPINChangeResult?(.failure(NSError(domain: "PureBLE", code: -1, userInfo: [NSLocalizedDescriptionKey: "PIN must be exactly 6 digits."])))
            return
        }
        guard let peripheral = activePeripheral, peripheral.state == .connected, let cmdTX else {
            onPINChangeResult?(.failure(NSError(domain: "PureBLE", code: -2, userInfo: [NSLocalizedDescriptionKey: "Scooter must be connected to change PIN."])))
            return
        }

        isChangingPIN = true
        pendingNewPIN = digits
        let packet = PureProtocol.makeChangePinPacket(newPin: digits)
        peripheral.writeValue(packet, for: cmdTX, type: preferredCmdWriteType(for: cmdTX))
        appendLog(.tx, channel: "F2F1", summary: "Change PIN (AT+PWDM)", payload: "AT+PWDM[******]")

        pinChangeTimeoutTask?.cancel()
        pinChangeTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled, self.isChangingPIN else { return }
            self.isChangingPIN = false
            self.pendingNewPIN = nil
            self.onPINChangeResult?(.failure(NSError(domain: "PureBLE", code: -3, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for AT+PWDM confirmation."])))
        }
    }

    func clearLogs() {
        packetLog.removeAll()
    }

    @discardableResult
    func sendRawHex(_ hexString: String, toDataService: Bool = true, appendModbusCRC: Bool = false) -> Result<Data, Error> {
        let cleaned = hexString
            .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
            .filter { $0.isHexDigit }

        guard !cleaned.isEmpty, cleaned.count.isMultiple(of: 2) else {
            return .failure(NSError(domain: "PureBLE", code: -10, userInfo: [NSLocalizedDescriptionKey: "Enter an even number of hex digits."]))
        }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(cleaned.count / 2 + (appendModbusCRC ? 2 : 0))
        var idx = cleaned.startIndex
        while idx < cleaned.endIndex {
            let nextIdx = cleaned.index(idx, offsetBy: 2)
            guard let byte = UInt8(cleaned[idx..<nextIdx], radix: 16) else {
                return .failure(NSError(domain: "PureBLE", code: -11, userInfo: [NSLocalizedDescriptionKey: "Invalid hex byte."]))
            }
            bytes.append(byte)
            idx = nextIdx
        }

        if appendModbusCRC {
            let crc = CRC16.modbus(bytes)
            bytes.append(UInt8(crc & 0xFF))
            bytes.append(UInt8((crc >> 8) & 0xFF))
        }

        guard let peripheral = activePeripheral, peripheral.state == .connected else {
            return .failure(NSError(domain: "PureBLE", code: -12, userInfo: [NSLocalizedDescriptionKey: "Scooter is not connected."]))
        }

        let payload = Data(bytes)
        if toDataService {
            guard let tx = dataTX else {
                return .failure(NSError(domain: "PureBLE", code: -13, userInfo: [NSLocalizedDescriptionKey: "F1F1 characteristic unavailable."]))
            }
            let wt = preferredDataWriteType(for: tx)
            peripheral.writeValue(payload, for: tx, type: wt)
            appendLog(.tx, channel: "F1F1", summary: "Raw Hex (\(wt == .withoutResponse ? "noRsp" : "withRsp")\(appendModbusCRC ? "+CRC" : ""))", payload: payload.hexString)
        } else {
            guard let tx = cmdTX else {
                return .failure(NSError(domain: "PureBLE", code: -14, userInfo: [NSLocalizedDescriptionKey: "F2F1 characteristic unavailable."]))
            }
            let wt = preferredCmdWriteType(for: tx)
            peripheral.writeValue(payload, for: tx, type: wt)
            appendLog(.tx, channel: "F2F1", summary: "Raw Hex (\(wt == .withoutResponse ? "noRsp" : "withRsp")\(appendModbusCRC ? "+CRC" : ""))", payload: payload.hexString)
        }
        return .success(payload)
    }

    // MARK: - Internal Protocol Sequences

    private func preferredCmdWriteType(for characteristic: CBCharacteristic) -> CBCharacteristicWriteType {
        characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
    }

    private func preferredDataWriteType(for characteristic: CBCharacteristic) -> CBCharacteristicWriteType {
        // MyBleManager.java uses WRITE_TYPE_DEFAULT (2 = .withResponse). Fall back to .withoutResponse if .write is absent or errors.
        if forceDataWriteWithoutResponse && characteristic.properties.contains(.writeWithoutResponse) {
            return .withoutResponse
        }
        if characteristic.properties.contains(.write) {
            return .withResponse
        }
        return .withoutResponse
    }

    private func sendControlUpdate(
        repeatCount: Int = 1,
        intervalMs: UInt64 = 50,
        _ mutate: (inout ScooterBaseParams) -> Void
    ) {
        guard canSendControl,
              let peripheral = activePeripheral,
              peripheral.state == .connected,
              let dataTX else {
            appendLog(.sys, channel: "CTRL", summary: "Control blocked (wait for 0xAB 0x00 & 0x01 sync)", payload: "")
            return
        }

        controlResendTask?.cancel()

        var next = baseParams
        mutate(&next)
        if let holdUntil = optimisticLockHoldUntil,
           let heldLock = optimisticLockValue,
           Date() < holdUntil {
            next.isLocked = heldLock
        }
        baseParams = next

        let packet = PureProtocol.makeControlPacket(from: next)
        let sendCount = max(1, repeatCount)
        let writeType = preferredDataWriteType(for: dataTX)
        let modeTag = writeType == .withoutResponse ? "noRsp" : "withRsp"
        isWritingControl = true

        peripheral.writeValue(packet, for: dataTX, type: writeType)
        appendLog(
            .tx,
            channel: "F1F1",
            summary: "Control (\(modeTag) 1/\(sendCount)) lock=\(next.isLocked ? "LOCK" : "UNLOCK") light=\(next.headLightOn ? 1 : 0) mode=\(next.ridingMode.shortCode)",
            payload: packet.hexString
        )

        controlResendTask = Task { [weak self] in
            if sendCount > 1 {
                for attempt in 2...sendCount {
                    try? await Task.sleep(for: .milliseconds(intervalMs))
                    guard let self,
                          !Task.isCancelled,
                          let p = self.activePeripheral,
                          p.state == .connected,
                          let tx = self.dataTX else { break }
                    let wt = self.preferredDataWriteType(for: tx)
                    p.writeValue(packet, for: tx, type: wt)
                    self.appendLog(
                        .tx,
                        channel: "F1F1",
                        summary: "Control (\(wt == .withoutResponse ? "noRsp" : "withRsp") \(attempt)/\(sendCount))",
                        payload: packet.hexString
                    )
                }
            }
            try? await Task.sleep(for: .milliseconds(50))
            guard let self, !Task.isCancelled else { return }
            self.isWritingControl = false
        }
    }

    private func authenticateWithStoredPIN() {
        guard let peripheral = activePeripheral,
              peripheral.state == .connected,
              let cmdTX else { return }

        let storedPIN = KeychainService.shared.loadPIN()
        let activePIN: String
        if let storedPIN, storedPIN.count == 6 {
            activePIN = storedPIN
            usingDefaultFallbackPIN = false
        } else {
            // Match ZYDTech DialogManager default PIN fallback ("888888") when Keychain is empty.
            activePIN = "888888"
            usingDefaultFallbackPIN = true
            pinPromptMessage = "Enter your 6-digit scooter PIN (trying default 888888)."
        }

        pendingAuthPIN = activePIN
        connectionPhase = .authenticating
        authRetryTask?.cancel()
        let packet = PureProtocol.makeAuthPacket(pin: activePIN)
        let cmdType = preferredCmdWriteType(for: cmdTX)
        peripheral.writeValue(packet, for: cmdTX, type: cmdType)
        appendLog(
            .tx,
            channel: "F2F1",
            summary: usingDefaultFallbackPIN ? "Send Default PIN Auth (AT+PWD)" : "Send PIN Auth (AT+PWD)",
            payload: "AT+PWD[******]"
        )

        // Match EasyBleClient retry cadence (1000ms + 3x 200ms) and wait up to 2.5s total for OK+PWD:Y.
        authRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1000))
            for attempt in 1...3 {
                guard let self, !Task.isCancelled, self.connectionPhase == .authenticating else { return }
                guard let p = self.activePeripheral, p.state == .connected, let tx = self.cmdTX else { return }
                p.writeValue(packet, for: tx, type: self.preferredCmdWriteType(for: tx))
                self.appendLog(.tx, channel: "F2F1", summary: "Retry PIN Auth (\(attempt)/3)", payload: "AT+PWD[******]")
                try? await Task.sleep(for: .milliseconds(200))
            }
            try? await Task.sleep(for: .milliseconds(900))
            guard let self, !Task.isCancelled, self.connectionPhase == .authenticating else { return }
            if self.usingDefaultFallbackPIN {
                self.needsPINPrompt = true
                self.pinPromptMessage = "No reply for default PIN 888888. Enter your 6-digit scooter PIN if prompted."
            }
            // Some firmwares proceed directly without password or after timeout; run startup handshake once.
            self.appendLog(.sys, channel: "AUTH", summary: "No AT+PWD reply after 2.5s; attempting monitor handshake", payload: "")
            self.beginMonitorStartupSequence()
        }
    }

    private func beginMonitorStartupSequence() {
        guard !hasSentInitialHandshake else { return }
        hasSentInitialHandshake = true

        startupTask?.cancel()
        authRetryTask?.cancel()
        connectionPhase = .initializingMonitor
        hasMonitorData1 = false
        hasMonitorData2 = false
        idleFrameCounter = 0
        streamBuffer.reset()

        let stopTran = PureProtocol.makeStopTranPacket()
        let keepAlive = PureProtocol.makeKeepAlivePacket()

        startupTask = Task { [weak self] in
            guard let self else { return }
            // 5x sendStopTran() at 50ms intervals (BleCore$listener$1$onConnectStatusChanged$1)
            for i in 1...5 {
                guard !Task.isCancelled,
                      let p = self.activePeripheral, p.state == .connected,
                      let tx = self.dataTX else { return }
                p.writeValue(stopTran, for: tx, type: self.preferredDataWriteType(for: tx))
                self.appendLog(.tx, channel: "F1F1", summary: "sendStopTran (\(i)/5)", payload: stopTran.hexString)
                try? await Task.sleep(for: .milliseconds(50))
            }

            // 3x sendKeep() at 50ms intervals
            for i in 1...3 {
                guard !Task.isCancelled,
                      let p = self.activePeripheral, p.state == .connected,
                      let tx = self.dataTX else { return }
                p.writeValue(keepAlive, for: tx, type: self.preferredDataWriteType(for: tx))
                self.appendLog(.tx, channel: "F1F1", summary: "sendKeep (\(i)/3)", payload: keepAlive.hexString)
                try? await Task.sleep(for: .milliseconds(50))
            }

            guard !Task.isCancelled else { return }
            self.connectionPhase = .ready
            self.appendLog(.sys, channel: "BLE", summary: "Monitor mode active", payload: "")
        }
    }

    private func sendPeriodicKeepAlive() {
        guard let p = activePeripheral, p.state == .connected, let tx = dataTX else { return }
        let keepAlive = PureProtocol.makeKeepAlivePacket()
        p.writeValue(keepAlive, for: tx, type: preferredDataWriteType(for: tx))
        appendLog(.tx, channel: "F1F1", summary: "Keep-Alive (every 5th frame)", payload: keepAlive.hexString)
    }

    private func resetSessionState(to phase: ConnectionPhase) {
        startupTask?.cancel()
        authRetryTask?.cancel()
        controlResendTask?.cancel()
        cmdTX = nil
        cmdRX = nil
        dataTX = nil
        dataRX = nil
        fwRevisionChar = nil
        hasMonitorData1 = false
        hasMonitorData2 = false
        idleFrameCounter = 0
        isWritingControl = false
        optimisticLockValue = nil
        optimisticLockHoldUntil = nil
        pendingAuthPIN = nil
        usingDefaultFallbackPIN = false
        forceDataWriteWithoutResponse = false
        hasSentInitialHandshake = false
        streamBuffer.reset()
        connectionPhase = phase
    }

    private func appendLog(_ direction: BLEPacketLogEntry.Direction, channel: String, summary: String, payload: String) {
        let entry = BLEPacketLogEntry(
            timestamp: Date(),
            direction: direction,
            channel: channel,
            summary: summary,
            hexOrText: payload
        )
        packetLog.append(entry)
        if packetLog.count > 250 {
            packetLog.removeFirst(packetLog.count - 250)
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension ScooterBLEManager: CBCentralManagerDelegate {
    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        Task { @MainActor in
            guard let restored = peripherals.first else { return }
            self.activePeripheral = restored
            restored.delegate = self
            self.connectedDeviceID = restored.identifier
            self.connectedDeviceName = restored.name ?? self.savedPeripheralName ?? "Pure Air 6 Ultra"
            self.appendLog(.sys, channel: "RESTORE", summary: "CoreBluetooth restored peripheral state (\(restored.state.rawValue))", payload: restored.identifier.uuidString)
            if restored.state == .connected {
                self.connectionPhase = .connecting
                restored.discoverServices([PureBLEUUIDs.cmdService, PureBLEUUIDs.dataService, PureBLEUUIDs.deviceInfoService])
            }
        }
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            self.bluetoothState = central.state
            self.appendLog(.sys, channel: "BLE", summary: "Central state: \(central.state.rawValue)", payload: "")
            if central.state == .poweredOn {
                if let peripheral = self.activePeripheral, peripheral.state == .connected {
                    peripheral.discoverServices([PureBLEUUIDs.cmdService, PureBLEUUIDs.dataService, PureBLEUUIDs.deviceInfoService])
                } else if self.keepPendingReconnect {
                    self.maintainPendingReconnectAfterAutoLock()
                }
            } else {
                self.resetSessionState(to: .disconnected)
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let serviceUUIDs = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let matchesPure = advName.localizedCaseInsensitiveContains("ZYD")
            || advName.localizedCaseInsensitiveContains("PURE")
            || serviceUUIDs.contains(PureBLEUUIDs.dataService)
            || serviceUUIDs.contains(PureBLEUUIDs.cmdService)

        guard matchesPure || !advName.isEmpty else { return }
        let rssiValue = RSSI.intValue

        Task { @MainActor in
            let item = DiscoveredScooter(
                id: peripheral.identifier,
                name: advName.isEmpty ? "Unknown BLE (\(peripheral.identifier.uuidString.prefix(6)))" : advName,
                rssi: rssiValue,
                peripheral: peripheral
            )
            if let idx = self.discoveredDevices.firstIndex(where: { $0.id == item.id }) {
                self.discoveredDevices[idx] = item
            } else if matchesPure {
                self.discoveredDevices.insert(item, at: 0)
            } else {
                self.discoveredDevices.append(item)
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.activePeripheral = peripheral
            peripheral.delegate = self
            self.connectionPhase = .connecting
            self.appendLog(.sys, channel: "CONN", summary: "Connected; discovering GATT services", payload: peripheral.identifier.uuidString)
            peripheral.discoverServices([
                PureBLEUUIDs.cmdService,
                PureBLEUUIDs.dataService,
                PureBLEUUIDs.deviceInfoService
            ])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            self.appendLog(.sys, channel: "ERR", summary: "Failed to connect: \(error?.localizedDescription ?? "Unknown")", payload: "")
            self.resetSessionState(to: .disconnected)
            if self.keepPendingReconnect && !self.userInitiatedDisconnect {
                self.maintainPendingReconnectAfterAutoLock()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            self.appendLog(.sys, channel: "DISC", summary: "Disconnected (\(error?.localizedDescription ?? "clean"))", payload: "")
            self.resetSessionState(to: .disconnected)
            if !self.userInitiatedDisconnect && self.keepPendingReconnect {
                self.maintainPendingReconnectAfterAutoLock()
            }
        }
    }
}

// MARK: - CBPeripheralDelegate

extension ScooterBLEManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            if let error {
                self.appendLog(.sys, channel: "ERR", summary: "Service discovery failed: \(error.localizedDescription)", payload: "")
                return
            }
            for service in peripheral.services ?? [] {
                switch service.uuid {
                case PureBLEUUIDs.cmdService:
                    peripheral.discoverCharacteristics([PureBLEUUIDs.cmdTX, PureBLEUUIDs.cmdRX], for: service)
                case PureBLEUUIDs.dataService:
                    peripheral.discoverCharacteristics([PureBLEUUIDs.dataTX, PureBLEUUIDs.dataRX], for: service)
                case PureBLEUUIDs.deviceInfoService:
                    peripheral.discoverCharacteristics([PureBLEUUIDs.firmwareRevision], for: service)
                default:
                    break
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        Task { @MainActor in
            if let error {
                self.appendLog(.sys, channel: "ERR", summary: "Characteristic discovery error: \(error.localizedDescription)", payload: "")
                return
            }
            for ch in service.characteristics ?? [] {
                switch ch.uuid {
                case PureBLEUUIDs.cmdTX:
                    self.cmdTX = ch
                    self.appendLog(.sys, channel: "GATT", summary: "Discovered F2F1 props=\(ch.properties.rawValue)", payload: "")
                case PureBLEUUIDs.cmdRX:
                    self.cmdRX = ch
                    peripheral.setNotifyValue(true, for: ch)
                case PureBLEUUIDs.dataTX:
                    self.dataTX = ch
                    self.appendLog(.sys, channel: "GATT", summary: "Discovered F1F1 props=\(ch.properties.rawValue) (noRsp=\(ch.properties.contains(.writeWithoutResponse)))", payload: "")
                case PureBLEUUIDs.dataRX:
                    self.dataRX = ch
                    peripheral.setNotifyValue(true, for: ch)
                case PureBLEUUIDs.firmwareRevision:
                    self.fwRevisionChar = ch
                    peripheral.readValue(for: ch)
                default:
                    break
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        Task { @MainActor in
            if let error {
                let channel = characteristic.uuid == PureBLEUUIDs.dataTX ? "F1F1" : "F2F1"
                self.appendLog(.sys, channel: channel, summary: "Write failed: \(error.localizedDescription)", payload: "")
                if characteristic.uuid == PureBLEUUIDs.dataTX,
                   characteristic.properties.contains(.writeWithoutResponse) {
                    self.forceDataWriteWithoutResponse = true
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        Task { @MainActor in
            if let error {
                self.appendLog(.sys, channel: "ERR", summary: "Notify failed on \(characteristic.uuid.uuidString): \(error.localizedDescription)", payload: "")
                return
            }
            self.appendLog(.sys, channel: "BLE", summary: "Notifications \(characteristic.isNotifying ? "enabled" : "disabled") on \(characteristic.uuid.uuidString)", payload: "")
            if self.cmdRX?.isNotifying == true && self.dataRX?.isNotifying == true && self.connectionPhase == .connecting {
                self.authenticateWithStoredPIN()
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value else { return }

        Task { @MainActor in
            switch characteristic.uuid {
            case PureBLEUUIDs.firmwareRevision:
                let version = String(data: value, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters) ?? ""
                if !version.isEmpty {
                    self.firmwareRevision = version
                }

            case PureBLEUUIDs.cmdRX:
                let text = String(data: value, encoding: .utf8) ?? value.hexString
                self.appendLog(.rx, channel: "F2F2", summary: "AT Response", payload: text.trimmingCharacters(in: .whitespacesAndNewlines))
                switch PureProtocol.parseATResponse(text) {
                case .pwdSuccess:
                    self.authRetryTask?.cancel()
                    if self.usingDefaultFallbackPIN, let pin = self.pendingAuthPIN {
                        try? KeychainService.shared.savePIN(pin)
                    }
                    self.needsPINPrompt = false
                    self.pinPromptMessage = nil
                    self.pendingAuthPIN = nil
                    self.usingDefaultFallbackPIN = false
                    if !self.hasSentInitialHandshake {
                        self.beginMonitorStartupSequence()
                    }
                case .pwdFailure:
                    self.authRetryTask?.cancel()
                    self.connectionPhase = .authFailed("Incorrect PIN")
                    self.needsPINPrompt = true
                    self.pinPromptMessage = self.usingDefaultFallbackPIN
                        ? "Default PIN 888888 rejected (OK+PWD:N). Enter your 6-digit scooter PIN."
                        : "Scooter rejected the PIN (OK+PWD:N). Enter the 6-digit PIN."
                case .pwdModified(let success):
                    self.pinChangeTimeoutTask?.cancel()
                    self.isChangingPIN = false
                    if success, let newPIN = self.pendingNewPIN {
                        do {
                            try KeychainService.shared.savePIN(newPIN)
                            self.onPINChangeResult?(.success(()))
                        } catch {
                            self.onPINChangeResult?(.failure(error))
                        }
                    } else {
                        self.onPINChangeResult?(.failure(NSError(domain: "PureBLE", code: -4, userInfo: [NSLocalizedDescriptionKey: "Scooter rejected PIN change (ERR+PWDM)."])))
                    }
                    self.pendingNewPIN = nil
                default:
                    break
                }

            case PureBLEUUIDs.dataRX:
                let frames = self.streamBuffer.append(value)
                for frame in frames {
                    self.idleFrameCounter += 1
                    // Match BleCore.app_onPauseCancelsHeartbeat(): pause A5 02 FD 5A keep-alive when locked or backgrounded so scooter auto-shutdown works.
                    if self.connectionPhase == .ready && !self.isWritingControl && !self.baseParams.isLocked && self.isAppInForeground && self.idleFrameCounter >= 5 {
                        self.idleFrameCounter = 0
                        self.sendPeriodicKeepAlive()
                    }

                    let parsed = PureProtocol.parseMonitorFrame(
                        frame,
                        currentTelemetry: self.telemetry,
                        currentParams: self.baseParams
                    )
                    switch parsed {
                    case .telemetry(let newTelemetry, var newParams):
                        if let holdUntil = self.optimisticLockHoldUntil,
                           let heldLock = self.optimisticLockValue,
                           Date() < holdUntil {
                            newParams.isLocked = heldLock
                        } else if self.optimisticLockHoldUntil != nil {
                            self.optimisticLockHoldUntil = nil
                            self.optimisticLockValue = nil
                        }

                        self.telemetry = newTelemetry
                        self.baseParams = newParams
                        self.hasMonitorData1 = true
                        self.onTelemetryUpdate?(newTelemetry, newParams)

                        if self.lastKnownLocked != newParams.isLocked {
                            self.lastKnownLocked = newParams.isLocked
                            self.onLockStateChanged?(newParams.isLocked, false)
                        }

                        self.appendLog(
                            .rx,
                            channel: "F1F2",
                            summary: String(format: "0x00 %.1f km/h · %d%% · %.1fV · %@", newTelemetry.speedKmh, newTelemetry.batteryPercent, newTelemetry.voltage, newParams.isLocked ? "LOCKED" : "READY"),
                            payload: Data(frame).hexString
                        )

                    case .baseParams(let newParams):
                        self.baseParams = newParams
                        self.hasMonitorData2 = true
                        if newParams.limitMode1 > 0 && newParams.limitMode2 > 0 && newParams.limitMode3 > 0 {
                            UserDefaults.standard.set(
                                [
                                    Int(newParams.limitCruise),
                                    Int(newParams.limitMode1),
                                    Int(newParams.limitMode2),
                                    Int(newParams.limitMode3)
                                ],
                                forKey: self.cachedLimitsKey
                            )
                        }
                        self.appendLog(
                            .rx,
                            channel: "F1F2",
                            summary: "0x01 Limits [\(newParams.limitCruise)/\(newParams.limitMode1)/\(newParams.limitMode2)/\(newParams.limitMode3)] \(newParams.displayVersion)",
                            payload: Data(frame).hexString
                        )

                    case .unknown:
                        self.appendLog(.rx, channel: "F1F2", summary: "Unknown 25B frame", payload: Data(frame).hexString)
                    }
                }

            default:
                break
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil else { return }
        let value = RSSI.intValue
        Task { @MainActor in
            self.onRSSIReading?(value)
        }
    }
}
