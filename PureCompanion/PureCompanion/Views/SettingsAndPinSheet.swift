import SwiftUI

struct DeviceScannerSheet: View {
    @ObservedObject var ble: ScooterBLEManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Saved Scooter") {
                    if let name = ble.savedPeripheralName, ble.savedPeripheralUUID != nil {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name)
                                    .font(.subheadline.weight(.semibold))
                                Text(ble.connectionPhase.label)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            Spacer()
                            if ble.connectionPhase.isActiveConnection {
                                Button("Disconnect", role: .destructive) {
                                    ble.disconnect(manual: true)
                                }
                                .font(.caption.weight(.semibold))
                            } else {
                                Button("Reconnect") {
                                    ble.reconnectSavedPeripheralIfPossible()
                                    dismiss()
                                }
                                .font(.caption.weight(.semibold))
                            }
                        }
                    } else {
                        Text("No paired scooter saved yet")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                Section {
                    if ble.discoveredDevices.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Scanning for Pure / ZYD scooters…")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    } else {
                        ForEach(ble.discoveredDevices) { device in
                            Button {
                                ble.connect(to: device.peripheral)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(device.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                        Text(device.id.uuidString)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(AppTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text("\(device.rssi) dBm")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Nearby BLE Devices")
                        Spacer()
                        Button("Rescan") {
                            ble.startScanning()
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
            }
            .navigationTitle("Connect Scooter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        ble.stopScanning()
                        dismiss()
                    }
                }
            }
            .onAppear {
                ble.startScanning()
            }
            .onDisappear {
                ble.stopScanning()
            }
        }
    }
}

struct SettingsAndPinSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var storedPIN: String = KeychainService.shared.loadPIN() ?? ""
    @State private var newPINInput = ""
    @State private var confirmPINInput = ""
    @State private var pinFeedback: String?
    @State private var pinFeedbackSuccess = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Battery Health & Pack Spec") {
                    Picker("Pack Curve", selection: $coordinator.battery.selectedProfile) {
                        ForEach(BatteryPackProfile.allCases) { profile in
                            Text(profile.rawValue).tag(profile)
                        }
                    }

                    HStack {
                        Text("Active Chemistry")
                        Spacer()
                        Text("\(coordinator.battery.activeSpec.cellCount)S · \(String(format: "%.1f", coordinator.battery.activeSpec.nominalVoltage))V · \(Int(coordinator.battery.activeSpec.energyWh)) Wh")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.textSecondary)
                    }

                    Toggle("Target Charge Alert", isOn: $coordinator.battery.chargeAlertEnabled)
                        .tint(AppTheme.unlockedAccent)

                    if coordinator.battery.chargeAlertEnabled {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Notify At Charge")
                                Spacer()
                                Text("\(coordinator.battery.targetChargePercent)%")
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                            }
                            Slider(
                                value: Binding(
                                    get: { Double(coordinator.battery.targetChargePercent) },
                                    set: { coordinator.battery.targetChargePercent = Int($0.rounded()) }
                                ),
                                in: 60...100,
                                step: 5
                            )
                            .tint(AppTheme.unlockedAccent)
                        }
                    }
                }

                Section("Scooter Controls") {
                    Toggle("Cruise Control", isOn: Binding(
                        get: { coordinator.ble.baseParams.cruiseControlOn },
                        set: { coordinator.ble.setCruiseControl($0) }
                    ))
                    .disabled(!coordinator.ble.canSendControl)

                    Toggle("Imperial Units (mph)", isOn: Binding(
                        get: { coordinator.ble.baseParams.imperialUnits },
                        set: { coordinator.ble.setImperialUnits($0) }
                    ))
                    .disabled(!coordinator.ble.canSendControl)

                    Picker("Throttle Start", selection: Binding(
                        get: { coordinator.ble.baseParams.zeroStartEnabled },
                        set: { coordinator.ble.setZeroStart($0) }
                    )) {
                        Text("Kick-to-Start").tag(false)
                        Text("0 km/h (Zero-Start)").tag(true)
                    }
                    .disabled(!coordinator.ble.canSendControl)

                    Picker("Auto-Off Timer", selection: Binding(
                        get: { coordinator.ble.autoShutdownMinutes },
                        set: { coordinator.ble.setAutoShutdown(minutes: $0) }
                    )) {
                        ForEach([2, 3, 5, 8, 10, 15, 20, 30], id: \.self) { mins in
                            Text("\(mins) min").tag(mins)
                        }
                    }
                    .disabled(!coordinator.ble.canSendControl)
                }

                Section("Keychain PIN (AT+PWD)") {
                    HStack {
                        SecureField("6-digit PIN", text: $storedPIN)
                            .keyboardType(.numberPad)
                        Button("Save") {
                            let digits = storedPIN.filter(\.isNumber)
                            guard digits.count == 6 else {
                                pinFeedback = "PIN must be 6 digits."
                                pinFeedbackSuccess = false
                                return
                            }
                            try? KeychainService.shared.savePIN(digits)
                            storedPIN = digits
                            pinFeedback = "Saved PIN to iOS Keychain."
                            pinFeedbackSuccess = true
                        }
                        .disabled(storedPIN.filter(\.isNumber).count != 6)
                    }
                }

                Section("Change Scooter PIN (AT+PWDM)") {
                    SecureField("New 6-digit PIN", text: $newPINInput)
                        .keyboardType(.numberPad)
                    SecureField("Confirm New PIN", text: $confirmPINInput)
                        .keyboardType(.numberPad)

                    Button {
                        submitPinChange()
                    } label: {
                        HStack {
                            Text(coordinator.ble.isChangingPIN ? "Updating Scooter PIN…" : "Update Scooter PIN")
                            if coordinator.ble.isChangingPIN {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(
                        coordinator.ble.isChangingPIN
                        || !coordinator.ble.connectionPhase.isActiveConnection
                        || newPINInput.filter(\.isNumber).count != 6
                        || newPINInput != confirmPINInput
                    )

                    if let pinFeedback {
                        Text(pinFeedback)
                            .font(.caption)
                            .foregroundStyle(pinFeedbackSuccess ? AppTheme.unlockedAccent : .red)
                    }
                }
            }
            .navigationTitle("Vehicle Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                coordinator.ble.onPINChangeResult = { result in
                    switch result {
                    case .success:
                        storedPIN = KeychainService.shared.loadPIN() ?? ""
                        newPINInput = ""
                        confirmPINInput = ""
                        pinFeedbackSuccess = true
                        pinFeedback = "Scooter PIN updated (OK+PWDM) and saved to Keychain."
                    case .failure(let error):
                        pinFeedbackSuccess = false
                        pinFeedback = error.localizedDescription
                    }
                }
            }
        }
    }

    private func submitPinChange() {
        let digits = newPINInput.filter(\.isNumber)
        guard digits.count == 6, digits == confirmPINInput else {
            pinFeedbackSuccess = false
            pinFeedback = "New PINs must match and be 6 digits."
            return
        }
        pinFeedback = nil
        coordinator.ble.changeScooterPIN(to: digits)
    }
}

struct PINPromptSheet: View {
    @ObservedObject var ble: ScooterBLEManager
    @State private var pinInput = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("Scooter Authentication")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                Text(ble.pinPromptMessage ?? "Enter the 6-digit PIN for your Pure Air 6 Ultra. It will be stored in the iOS Keychain.")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(AppTheme.textSecondary)

                SecureField("6-digit PIN", text: $pinInput)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                    .padding()
                    .background(RoundedRectangle(cornerRadius: 14).fill(AppTheme.surfaceElevated))

                Button {
                    ble.submitPIN(pinInput)
                } label: {
                    Text("Authenticate")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(AppTheme.unlockedAccent))
                        .foregroundStyle(.white)
                }
                .disabled(pinInput.filter(\.isNumber).count != 6)

                Spacer()
            }
            .padding(24)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        ble.needsPINPrompt = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
