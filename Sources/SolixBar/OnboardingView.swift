import SwiftUI
import AppKit
import CoreBluetooth
import SolixCore

struct OnboardingView: View {
    @ObservedObject var ble: SolixBLEManager

    private let bgCard = Color(red: 0.15, green: 0.16, blue: 0.19)
    private let borderSubtle = Color.white.opacity(0.14)
    private let textSecondary = Color.white.opacity(0.70)
    private let solixCyan = Color(red: 0.16, green: 0.78, blue: 1.0)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(solixCyan.opacity(0.18))
                        .frame(width: 38, height: 38)
                    Image(systemName: "bolt.batteryblock.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(solixCyan)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Set Up SolixBar")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("Connect your Anker SOLIX C300 DC over Bluetooth")
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                }
                Spacer()
                if ble.savedDeviceID != nil {
                    Button("Cancel") {
                        ble.cancelOnboarding()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(solixCyan)
                }
            }

            Divider().overlay(Color.white.opacity(0.14))

            if case .bluetoothUnavailable(let state, let msg) = ble.phase {
                bluetoothWarningCard(state: state, message: msg)
            } else if case .awaitingButtonConfirmation(let seconds) = ble.phase {
                VStack(spacing: 10) {
                    Image(systemName: "hand.tap.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.orange)
                        .symbolEffect(.pulse)
                    Text("Confirm on Your C300 DC")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("Press the IoT / Bluetooth button on your Anker SOLIX C300 DC once to authorize this Mac.")
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                        .multilineTextAlignment(.center)
                    Text("Waiting for button press… \(seconds)s")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.orange.opacity(0.45), lineWidth: 1))
            } else if case .connecting(let msg) = ble.phase {
                handshakeProgressCard(title: "Connecting…", detail: msg)
            } else if case .negotiating(let msg) = ble.phase {
                handshakeProgressCard(title: "Encrypted ECDH Handshake", detail: msg)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    stepRow(num: "1", text: "Press the **IoT / Bluetooth** button on your C300 DC once so the Bluetooth icon blinks.")
                    stepRow(num: "2", text: "Close the Anker app on your phone if it is nearby (the C300 DC accepts one BLE link at a time).")
                    stepRow(num: "3", text: "Select your unit below. If prompted, tap the IoT button once more to approve this Mac.")
                }
                .padding(11)
                .background(bgCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Nearby SOLIX Devices")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(textSecondary)
                        Spacer()
                        if case .scanning = ble.phase {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini)
                                Text("Scanning")
                                    .font(.caption2)
                                    .foregroundStyle(textSecondary)
                            }
                        } else {
                            Button("Scan Again") {
                                ble.startScan(forOnboarding: true, automatic: false)
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                    }

                    if ble.discoveredDevices.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.title2)
                                .foregroundStyle(textSecondary)
                            Text("Listening for Anker SOLIX broadcast…")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.88))
                            Text("Wi-Fi pauses automatically while Bluetooth mode is active.")
                                .font(.caption2)
                                .foregroundStyle(textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                        .background(bgCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))
                    } else {
                        ForEach(ble.discoveredDevices) { dev in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(dev.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                    HStack(spacing: 6) {
                                        if let adv = dev.advInfo {
                                            if !adv.sku.isEmpty { Text("SKU \(adv.sku)") }
                                            Text("· \(adv.macAddress.suffix(8))")
                                            if adv.supportsEncryptedECDH {
                                                Image(systemName: "lock.fill")
                                                    .foregroundStyle(.green)
                                            }
                                        }
                                    }
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(textSecondary)
                                }
                                Spacer()
                                Text("\(dev.rssi) dBm")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(textSecondary)
                                Button("Connect") {
                                    ble.connectToDiscovered(dev)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(10)
                            .background(bgCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))
                        }
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.14))

            HStack {
                Text("Encrypted AES-GCM · Local BLE only")
                    .font(.caption2)
                    .foregroundStyle(textSecondary)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(textSecondary)
            }
        }
        .padding(14)
        .onAppear {
            if ble.bluetoothState == .poweredOn && !ble.phase.isBusy && !ble.phase.isConnected {
                ble.startScan(forOnboarding: true, automatic: false)
            }
        }
    }

    private func bluetoothWarningCard(state: CBManagerState, message: String) -> some View {
        let guidance: String
        let settingsURL: String
        let buttonTitle: String
        switch state {
        case .poweredOff:
            guidance = "Turn Bluetooth on in System Settings to discover your C300 DC."
            settingsURL = "x-apple.systempreferences:com.apple.BluetoothSettings"
            buttonTitle = "Open Bluetooth Settings"
        case .unauthorized:
            guidance = "Allow SolixBar in System Settings → Privacy & Security → Bluetooth."
            settingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
            buttonTitle = "Open Bluetooth Privacy"
        default:
            guidance = "Waiting for macOS Bluetooth controller to initialize."
            settingsURL = "x-apple.systempreferences:com.apple.BluetoothSettings"
            buttonTitle = "Open Bluetooth Settings"
        }

        return VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text(guidance)
                .font(.caption)
                .foregroundStyle(textSecondary)
            Button(buttonTitle) {
                if let url = URL(string: settingsURL) {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.orange.opacity(0.45), lineWidth: 1))
    }

    private func stepRow(num: String, text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(num)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.black)
                .frame(width: 16, height: 16)
                .background(solixCyan, in: Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func handshakeProgressCard(title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.regular)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text(detail)
                .font(.caption)
                .foregroundStyle(textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(bgCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))
    }
}
