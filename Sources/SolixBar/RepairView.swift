import SwiftUI
import SolixCore

struct RepairView: View {
    @ObservedObject var ble: SolixBLEManager
    @State private var showLog = false

    private let bgCard = Color(red: 0.15, green: 0.16, blue: 0.19)
    private let bgLCD = Color(red: 0.03, green: 0.04, blue: 0.06)
    private let borderSubtle = Color.white.opacity(0.14)
    private let textSecondary = Color.white.opacity(0.70)
    private let solixCyan = Color(red: 0.16, green: 0.78, blue: 1.0)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    ble.route = .dashboard
                } label: {
                    Label("Back", systemImage: "chevron.left")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(solixCyan)
                }
                .buttonStyle(.borderless)
                Spacer()
                Text("Reconnect & Repair")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                Text(ble.phase.shortStatus)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(textSecondary)
            }

            Divider().overlay(Color.white.opacity(0.14))

            VStack(alignment: .leading, spacing: 4) {
                Text("Paired Unit")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(textSecondary)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ble.savedDeviceName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        HStack(spacing: 6) {
                            if !ble.savedSerial.isEmpty {
                                Text("S/N …\(ble.savedSerial.suffix(4))")
                            }
                            if !ble.savedBLEMAC.isEmpty {
                                Text("· …\(ble.savedBLEMAC.suffix(5))")
                            }
                        }
                        .font(.caption2.monospaced())
                        .foregroundStyle(textSecondary)
                    }
                    Spacer()
                    if ble.phase.isConnected {
                        Label("Live", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    } else if ble.phase.isBusy {
                        ProgressView().controlSize(.mini)
                    }
                }
            }
            .padding(10)
            .background(bgCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))

            if case .awaitingButtonConfirmation(let seconds) = ble.phase {
                HStack(spacing: 10) {
                    Image(systemName: "hand.tap.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tap IoT Button on C300 DC (\(seconds)s)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("Confirm pairing on the power station to authorize this Mac.")
                            .font(.caption2)
                            .foregroundStyle(textSecondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.orange.opacity(0.5), lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Why Did It Disconnect?")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(textSecondary)

                tipRow(icon: "wifi.slash", text: "**Wi-Fi vs. BLE:** The C300 DC disables BLE while on Wi-Fi. Press its **IoT button once** to wake BLE, or hold **7s** to clear Wi-Fi.")
                tipRow(icon: "iphone.slash", text: "**Single BLE Slot:** Close the Anker phone app nearby so this Mac can take the connection.")
                tipRow(icon: "arrow.triangle.2.circlepath", text: "**Stuck Advertising:** If the Bluetooth icon blinks but won't appear, power-cycle the C300 DC.")
            }
            .padding(10)
            .background(bgCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))

            VStack(spacing: 7) {
                Button {
                    ble.reconnectNow()
                } label: {
                    Label("Scan & Reconnect Now", systemImage: "dot.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                HStack(spacing: 8) {
                    Button {
                        ble.repairWithFreshToken()
                    } label: {
                        Label("Fresh Re-Pair", systemImage: "key.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Generate a fresh per-install client token (committed only after approval).")

                    Button(role: .destructive) {
                        ble.forgetDeviceLocallyAndStartOnboarding()
                    } label: {
                        Label("Forget Locally", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Clears saved device on this Mac only and reopens onboarding.")
                }

                Button {
                    ble.repairWithSolixBLECompatToken()
                } label: {
                    Text("Use Shared SolixBLE Compatibility Token")
                        .font(.caption2)
                        .foregroundStyle(solixCyan)
                }
                .buttonStyle(.link)
            }

            DisclosureGroup(isExpanded: $showLog) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(ble.logLines.suffix(25).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 95)
                .padding(6)
                .background(bgLCD, in: RoundedRectangle(cornerRadius: 6))
            } label: {
                Text("Connection Log (\(ble.logLines.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
            }
        }
        .padding(14)
    }

    private func tipRow(icon: String, text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(solixCyan)
                .frame(width: 16)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
