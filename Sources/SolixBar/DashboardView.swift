import SwiftUI
import AppKit
import CoreBluetooth
import ServiceManagement
import SolixCore

struct DashboardView: View {
    @ObservedObject var ble: SolixBLEManager
    @State private var showRawTLVs = false
    @State private var copiedReport = false
    @State private var loginItemStatus: SMAppService.Status = SMAppService.mainApp.status
    @State private var loginItemError: String?

    private let bgCanvas = Color(red: 0.09, green: 0.10, blue: 0.12)
    private let bgCard = Color(red: 0.15, green: 0.16, blue: 0.19)
    private let bgCardSubtle = Color(red: 0.13, green: 0.14, blue: 0.17)
    private let bgLCD = Color(red: 0.03, green: 0.04, blue: 0.06)
    private let borderSubtle = Color.white.opacity(0.14)
    private let textSecondary = Color.white.opacity(0.70)
    private let textMuted = Color.white.opacity(0.48)
    private let solixCyan = Color(red: 0.16, green: 0.78, blue: 1.0)
    private let solixGreen = Color(red: 0.22, green: 0.88, blue: 0.50)

    private let gridGap: CGFloat = 7
    private let colWidth: CGFloat = 104.6

    var body: some View {
        Group {
            switch ble.route {
            case .onboarding:
                OnboardingView(ble: ble)
            case .repair:
                RepairView(ble: ble)
            case .diagnostics:
                if let t = ble.telemetry {
                    diagnosticsSheet(t)
                } else {
                    mainDashboard
                }
            case .dashboard:
                mainDashboard
            }
        }
        .background(bgCanvas)
        .preferredColorScheme(.dark)
        .onAppear {
            loginItemStatus = SMAppService.mainApp.status
        }
    }

    private var mainDashboard: some View {
        VStack(alignment: .leading, spacing: 10) {
            topStatusHeader
            statusBanner

            if let t = ble.telemetry {
                lcdDisplayCard(t)
                portsGridSection(t)
                controlsSection(t)
            } else {
                waitingForTelemetryCard
            }

            Divider().overlay(Color.white.opacity(0.14))
            footerBar
        }
        .padding(14)
        .background(bgCanvas)
    }

    // MARK: Header

    private var topStatusHeader: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ble.savedDeviceName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                    Text(statusSubtitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer()

            if ble.telemetry != nil {
                headerIconButton(
                    icon: copiedReport ? "checkmark" : "doc.on.doc",
                    tint: copiedReport ? solixGreen : .white,
                    id: "btn-copy-report",
                    a11yLabel: copiedReport ? "Status report copied" : "Copy status report",
                    help: "Copy redacted status report to clipboard"
                ) {
                    copyStatusReport()
                }

                headerIconButton(
                    icon: "info.circle",
                    tint: .white,
                    id: "btn-info",
                    a11yLabel: "Device info and diagnostics",
                    help: "Device info, firmware, and raw TLV tags"
                ) {
                    ble.route = .diagnostics
                }
            }

            headerIconButton(
                icon: "wrench.and.screwdriver",
                tint: .white,
                id: "btn-repair",
                a11yLabel: "Reconnect and repair",
                help: "Reconnect, repair, or view connection log"
            ) {
                ble.route = .repair
            }
        }
    }

    private func headerIconButton(
        icon: String,
        tint: Color,
        id: String,
        a11yLabel: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 24)
                .background(bgCard, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(a11yLabel)
        .accessibilityIdentifier(id)
        .help(help)
    }

    private var statusDotColor: Color {
        switch ble.phase {
        case .connected: return solixGreen
        case .awaitingButtonConfirmation: return .orange
        case .scanning, .connecting, .negotiating: return .yellow
        default: return .gray
        }
    }

    private var statusSubtitle: String {
        switch ble.phase {
        case .connected:
            if !ble.hasFreshSessionTelemetry {
                return "Connected · Syncing telemetry…"
            }
            if let rssi = ble.rssi {
                return "Connected · \(rssi) dBm"
            }
            return "Connected · Encrypted BLE"
        case .scanning:
            return ble.telemetry != nil ? "Offline · Scanning…" : "Scanning for unit…"
        case .connecting:
            return "Connecting…"
        case .negotiating(let step):
            return step
        case .awaitingButtonConfirmation(let s):
            return "Tap IoT button on unit (\(s)s)"
        case .disconnected:
            if let last = ble.lastConnectedAt {
                return "Offline · Last seen \(RelativeDateTimeFormatter().localizedString(for: last, relativeTo: Date()))"
            }
            return "Disconnected"
        case .bluetoothUnavailable(_, let msg):
            return msg
        case .needsOnboarding:
            return "Setup required"
        }
    }

    // MARK: Status Banner

    @ViewBuilder
    private var statusBanner: some View {
        switch ble.phase {
        case .awaitingButtonConfirmation(let seconds):
            HStack(spacing: 8) {
                Image(systemName: "hand.tap.fill")
                    .foregroundStyle(.orange)
                Text("Tap IoT button on C300 DC to approve (\(seconds)s)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
            }
            .padding(8)
            .background(Color.orange.opacity(0.22), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.orange.opacity(0.6), lineWidth: 1))

        case .disconnected, .scanning:
            if !ble.phase.isConnected {
                HStack(spacing: 8) {
                    if case .scanning = ble.phase {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "antenna.radiowaves.left.and.right.slash")
                            .foregroundStyle(textSecondary)
                    }
                    Text(ble.phase == .scanning ? "Waiting for C300 DC…" : "Disconnected — press IoT button to wake")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    Button("Repair") { ble.route = .repair }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(bgCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))
            }

        case .bluetoothUnavailable(let state, let msg):
            let urlStr = state == .unauthorized
                ? "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
                : "x-apple.systempreferences:com.apple.BluetoothSettings"
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(msg).font(.caption.weight(.semibold)).foregroundStyle(.white)
                Spacer()
                Button("Settings") {
                    if let url = URL(string: urlStr) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(8)
            .background(Color.orange.opacity(0.2), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

        default:
            EmptyView()
        }
    }

    // MARK: 1. Authentic C300 DC LCD Display Card

    private func lcdDisplayCard(_ t: SolixTelemetry) -> some View {
        let arcColor: Color = {
            if t.chargingStatus == .charging { return solixGreen }
            if t.batteryPercentage <= 15 { return Color(red: 1.0, green: 0.30, blue: 0.30) }
            if t.batteryPercentage <= 25 { return .orange }
            return solixCyan
        }()

        let anyUSBCActive = t.usbC1Status.isActive || t.usbC2Status.isActive || t.usbC3Status.isActive || t.usbC4Status.isActive

        return VStack(spacing: 5) {
            if t.overload != .none {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.octagon.fill")
                    Text(t.overload.label).font(.caption2.weight(.bold))
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.red, in: RoundedRectangle(cornerRadius: 6))
            }

            HStack(spacing: 9) {
                HStack(spacing: 5) {
                    Image(systemName: ble.phase.isConnected ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(ble.phase.isConnected ? .white : Color.white.opacity(0.25))
                    if !t.isDisplayOn {
                        Text("LCD OFF")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.white.opacity(0.16), in: Capsule())
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                Spacer()
                Image(systemName: "oval.inset.filled")
                    .font(.system(size: 10.5))
                    .foregroundStyle(anyUSBCActive ? solixCyan : Color.white.opacity(0.20))
                    .help("USB-C Active")
                Image(systemName: "car.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(t.dcOutputStatus.isActive ? solixCyan : Color.white.opacity(0.20))
                    .help("12V Car Socket")
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(t.lightMode != .off ? solixCyan : Color.white.opacity(0.20))
                    .help("Light Bar")
                Image(systemName: "sun.and.horizon.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(t.solarPortStatus.isActive ? solixGreen : Color.white.opacity(0.20))
                    .help("Solar XT60 Input")
            }

            ZStack {
                Circle()
                    .trim(from: 0.14, to: 0.86)
                    .stroke(Color.white.opacity(0.15), style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .frame(width: 90, height: 90)

                Circle()
                    .trim(from: 0.14, to: 0.14 + 0.72 * CGFloat(min(max(t.batteryPercentage, 0), 100)) / 100.0)
                    .stroke(arcColor, style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .frame(width: 90, height: 90)
                    .shadow(color: arcColor.opacity(0.55), radius: 5)

                VStack(spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text("\(t.batteryPercentage)")
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                        Text("%")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    HStack(spacing: 3) {
                        if t.chargingStatus == .charging {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(solixGreen)
                        }
                        Text(t.chargingStatus.label.uppercased())
                            .font(.system(size: 8, weight: .heavy, design: .rounded))
                            .foregroundStyle(arcColor)
                    }
                }
            }
            .frame(height: 80)

            HStack {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Text("OUT")
                            .font(.system(size: 8.5, weight: .heavy))
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(solixCyan.opacity(0.24), in: RoundedRectangle(cornerRadius: 3.5))
                            .foregroundStyle(solixCyan)
                        Text("\(t.powerOutWatts)W")
                            .font(.system(size: 14.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                    HStack(spacing: 4) {
                        Text("IN")
                            .font(.system(size: 8.5, weight: .heavy))
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(
                                (t.powerInWatts > 0 ? solixGreen : Color.white).opacity(0.18),
                                in: RoundedRectangle(cornerRadius: 3.5)
                            )
                            .foregroundStyle(t.powerInWatts > 0 ? solixGreen : textSecondary)
                        Text("\(t.powerInWatts)W")
                            .font(.system(size: 14.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(t.powerInWatts > 0 ? solixGreen : textSecondary)
                    }
                }
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(textSecondary)
                    Text(t.formattedRemainingTime)
                        .font(.system(size: 13.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                }
            }

            HStack {
                Text("\(t.formattedTemperature) · Health \(t.batteryHealth)% · \(String(format: "%.1f", Double(t.batteryCapacityMah) / 1000.0)) Ah")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(textSecondary)
                Spacer()
            }
            .padding(.top, 1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(bgLCD, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.20), lineWidth: 1.1)
        )
        .opacity(ble.canSendControls ? 1.0 : 0.72)
    }

    // MARK: 2. Strict 3-Column Aligned Port Grid

    private func portsGridSection(_ t: SolixTelemetry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Ports")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(textSecondary)
                Spacer()
                Text("\(t.activePortCount) active")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(textMuted)
            }

            HStack(alignment: .top, spacing: gridGap) {
                VStack(spacing: gridGap) {
                    HStack(spacing: gridGap) {
                        usbAPortTile(label: "A1", rating: "12W", watts: t.usbA1Watts, status: t.usbA1Status)
                            .frame(width: colWidth)
                        usbAPortTile(label: "A2", rating: "12W", watts: t.usbA2Watts, status: t.usbA2Status)
                            .frame(width: colWidth)
                    }
                    HStack(spacing: gridGap) {
                        solarXT60Tile(watts: t.solarInWatts, status: t.solarPortStatus)
                            .frame(width: colWidth)
                        usbCPortTile(label: "C4", rating: "15W", watts: t.usbC4Watts, status: t.usbC4Status)
                            .frame(width: colWidth)
                    }
                }

                carSocketTile(t)
                    .frame(width: colWidth)
            }
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: gridGap) {
                usbCPortTile(label: "C1", rating: "100W", watts: t.usbC1Watts, status: t.usbC1Status)
                    .frame(width: colWidth)
                usbCPortTile(label: "C2", rating: "140W ⇅", watts: t.usbC2Watts, status: t.usbC2Status)
                    .frame(width: colWidth)
                usbCPortTile(label: "C3", rating: "140W ⇅", watts: t.usbC3Watts, status: t.usbC3Status)
                    .frame(width: colWidth)
            }
        }
        .opacity(ble.canSendControls ? 1.0 : 0.72)
    }

    private func usbAPortTile(label: String, rating: String, watts: Int, status: PortStatus) -> some View {
        let active = status.isActive || watts > 0
        return VStack(spacing: 4) {
            HStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                Text(active ? "OUT" : rating)
                    .font(.system(size: 8.5, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? solixCyan : textSecondary)
            }
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.black.opacity(0.65))
                    .frame(width: 26, height: 10)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(active ? solixCyan : Color.white.opacity(0.32), lineWidth: 1))
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color(red: 0.16, green: 0.62, blue: 1.0))
                    .frame(width: 22, height: 3.5)
                    .padding(.top, 1.5)
            }
            Text(active ? (watts > 0 ? "\(watts)W" : "ON") : "0W")
                .font(.system(size: 11, weight: active ? .bold : .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(active ? solixCyan : textSecondary)
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(active ? solixCyan.opacity(0.18) : bgCard, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(active ? solixCyan : borderSubtle, lineWidth: active ? 1.3 : 0.9))
    }

    private func solarXT60Tile(watts: Int, status: PortStatus) -> some View {
        let active = status.isActive || watts > 0
        return VStack(spacing: 4) {
            HStack(spacing: 3) {
                Text("XT60")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                Text("IN")
                    .font(.system(size: 8.5, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? solixGreen : textSecondary)
            }
            HStack(spacing: 4) {
                Circle().fill(Color.black.opacity(0.85)).frame(width: 4, height: 4)
                Circle().fill(Color.black.opacity(0.85)).frame(width: 4, height: 4)
            }
            .frame(width: 22, height: 10)
            .background(
                active ? Color(red: 0.98, green: 0.80, blue: 0.18) : Color(red: 0.18, green: 0.58, blue: 0.82),
                in: RoundedRectangle(cornerRadius: 2.5)
            )
            .overlay(RoundedRectangle(cornerRadius: 2.5).stroke(active ? solixGreen : Color.white.opacity(0.28), lineWidth: 0.9))

            Text(active ? "+\(watts)W" : "0W")
                .font(.system(size: 11, weight: active ? .bold : .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(active ? solixGreen : textSecondary)
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(active ? solixGreen.opacity(0.18) : bgCard, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(active ? solixGreen : borderSubtle, lineWidth: active ? 1.3 : 0.9))
    }

    private func usbCPortTile(label: String, rating: String, watts: Int, status: PortStatus) -> some View {
        let active = status.isActive || watts > 0
        let isInput = (status == .input)
        let tint: Color = isInput ? solixGreen : solixCyan

        return VStack(spacing: 4) {
            HStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                Text(active ? (isInput ? "IN" : "OUT") : rating)
                    .font(.system(size: 8.5, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? tint : textSecondary)
            }
            ZStack {
                Capsule()
                    .fill(Color.black.opacity(0.65))
                    .frame(width: 18, height: 7)
                    .overlay(Capsule().stroke(active ? tint : Color.white.opacity(0.35), lineWidth: 1))
                Capsule()
                    .fill(active ? tint : Color.white.opacity(0.45))
                    .frame(width: 10, height: 1.5)
            }
            .frame(height: 10)

            HStack(spacing: 2) {
                if isInput {
                    Image(systemName: "arrow.down").font(.system(size: 8, weight: .bold))
                } else if active {
                    Image(systemName: "arrow.up").font(.system(size: 8, weight: .bold))
                }
                Text(active ? (watts > 0 ? "\(isInput ? "+" : "")\(watts)W" : "ON") : "0W")
                    .font(.system(size: 11, weight: active ? .bold : .semibold, design: .rounded).monospacedDigit())
            }
            .foregroundStyle(active ? tint : textSecondary)
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(active ? tint.opacity(0.18) : bgCard, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(active ? tint : borderSubtle, lineWidth: active ? 1.3 : 0.9))
    }

    private func carSocketTile(_ t: SolixTelemetry) -> some View {
        let dcOn = t.dcOutputStatus.isActive
        let loading = ble.pendingDC
        let bgColor: Color = dcOn ? solixCyan.opacity(0.18) : bgCard
        let borderColor: Color = (dcOn || loading) ? solixCyan : borderSubtle

        return Button {
            ble.setDCOutput(on: !dcOn)
        } label: {
            ZStack {
                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(Color.black.opacity(0.48))
                            .frame(width: 58, height: 58)
                            .overlay(
                                Circle().stroke(
                                    dcOn ? solixCyan : Color.white.opacity(0.28),
                                    lineWidth: dcOn ? 2.4 : 1.2
                                )
                            )
                        VStack(spacing: 1) {
                            Text("12V")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(textSecondary)
                            Text(dcOn ? "\(t.dcOutWatts)W" : "OFF")
                                .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(dcOn ? solixCyan : textSecondary)
                        }
                    }

                    VStack(spacing: 1.5) {
                        HStack(spacing: 3) {
                            Image(systemName: "car.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(dcOn ? solixCyan : textSecondary)
                            Text("Car Socket")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        Text(dcOn ? "ON · Tap off" : "120W · Tap on")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(dcOn ? solixCyan : textSecondary)
                    }
                }
                .opacity(loading ? 0.25 : 1.0)

                if loading {
                    VStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(solixCyan)
                        Text(dcOn ? "Turning off…" : "Turning on…")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 8)
            .background(bgColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(borderColor, lineWidth: (dcOn || loading) ? 1.3 : 0.9))
        }
        .buttonStyle(.plain)
        .disabled(!ble.canSendControls || loading)
        .accessibilityLabel("12V Car Socket")
        .accessibilityValue(dcOn ? "On, \(t.dcOutWatts) watts" : "Off")
        .accessibilityIdentifier("toggle-dc-socket")
        .accessibilityAddTraits(dcOn ? .isSelected : [])
        .help("Toggle 12V Car Socket output")
    }

    // MARK: 3. Unified 4-Card Controls (Screen & Light Bar)

    private func controlsSection(_ t: SolixTelemetry) -> some View {
        let screenBusy = (ble.pendingScreenTarget != nil)
        let lightBusy = (ble.pendingLightTarget != nil)

        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "display")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(t.isDisplayOn ? solixCyan : textSecondary)
                    Text("Screen")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(textSecondary)
                }

                HStack(spacing: 6) {
                    selectableCard(
                        label: "Off",
                        a11yLabel: "Screen Off",
                        icon: "moon.zzz.fill",
                        isSelected: !t.isDisplayOn,
                        isLoading: ble.pendingScreenTarget == .off,
                        isDisabled: !ble.canSendControls || screenBusy,
                        accent: solixCyan,
                        id: "screen-card-off"
                    ) {
                        ble.setDisplay(on: false)
                    }

                    ForEach(DisplayBrightnessOption.allCases) { opt in
                        let selected = t.isDisplayOn && (t.displayBrightness == opt)
                        selectableCard(
                            label: opt.label,
                            a11yLabel: "Screen \(opt.label)",
                            icon: opt.iconName,
                            isSelected: selected,
                            isLoading: ble.pendingScreenTarget == .brightness(opt),
                            isDisabled: !ble.canSendControls || screenBusy,
                            accent: solixCyan,
                            id: "screen-card-\(opt.label.lowercased())"
                        ) {
                            ble.setDisplayBrightness(opt)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(t.lightMode != .off ? solixCyan : textSecondary)
                    Text("Light Bar")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(textSecondary)
                }

                HStack(spacing: 6) {
                    ForEach(LightModeOption.allCases) { opt in
                        let selected = (t.lightMode == opt)
                        selectableCard(
                            label: opt.label,
                            a11yLabel: "Light Bar \(opt.label)",
                            icon: opt.iconName,
                            isSelected: selected,
                            isLoading: ble.pendingLightTarget == opt,
                            isDisabled: !ble.canSendControls || lightBusy,
                            accent: solixCyan,
                            id: "light-card-\(opt.label.lowercased())"
                        ) {
                            ble.setLightMode(opt)
                        }
                    }
                }
            }

            if let err = ble.lastCommandResult {
                Text(err)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.orange)
            }
        }
        .padding(10)
        .background(bgCardSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))
    }

    private func selectableCard(
        label: String,
        a11yLabel: String,
        icon: String,
        isSelected: Bool,
        isLoading: Bool,
        isDisabled: Bool,
        accent: Color,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                        .frame(width: 12, height: 12)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(label)
                    .font(.system(size: 11, weight: (isSelected || isLoading) ? .bold : .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6.5)
            .foregroundStyle(isSelected ? Color.black : (isLoading ? accent : Color.white.opacity(0.88)))
            .background(
                isSelected ? accent : (isLoading ? accent.opacity(0.18) : bgCard),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke((isSelected || isLoading) ? accent : borderSubtle, lineWidth: 1)
            )
            .opacity(isDisabled && !isLoading && !isSelected ? 0.55 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(a11yLabel)
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Diagnostics Sheet

    private func diagnosticsSheet(_ t: SolixTelemetry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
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
                Text("Device Info & Diagnostics")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                headerIconButton(
                    icon: copiedReport ? "checkmark" : "doc.on.doc",
                    tint: copiedReport ? solixGreen : .white,
                    id: "btn-copy-report-diag",
                    a11yLabel: "Copy redacted status report",
                    help: "Copy redacted status report"
                ) {
                    copyStatusReport()
                }
            }

            Divider().overlay(Color.white.opacity(0.14))

            VStack(alignment: .leading, spacing: 6) {
                diagRow("Model", ble.savedDeviceName)
                diagRow("Serial", t.serialNumber.isEmpty ? ble.savedSerial : t.serialNumber)
                diagRow("BLE MAC", ble.savedBLEMAC.isEmpty ? "—" : ble.savedBLEMAC)
                diagRow("Main Firmware", t.firmwareMain.isEmpty ? "—" : t.firmwareMain)
                diagRow("Sub-MCUs", [t.firmwareSub1, t.firmwareSub2, t.firmwareSub3, t.firmwareSub4].filter { !$0.isEmpty }.joined(separator: " / "))
                diagRow("12V Mode", "\(t.dc12vSmartMode ? "Smart" : "Normal") · Auto-On \(t.dc12vAutoOn ? "On" : "Off")")
                diagRow("Timeouts", "Disp \(t.displayTimeoutSec)s · Dev \(t.deviceTimeoutMin)m · Light \(t.lightTimeoutMin)m")
                diagRow("Updated", DateFormatter.localizedString(from: t.lastUpdated, dateStyle: .none, timeStyle: .medium))
            }
            .padding(10)
            .background(bgCard, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))

            if !t.rawTLVs.isEmpty {
                DisclosureGroup(isExpanded: $showRawTLVs) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(t.rawTLVs) { item in
                                Text("\(item.tag): \(item.hex)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(textSecondary)
                                    .textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 120)
                    .padding(6)
                    .background(bgLCD, in: RoundedRectangle(cornerRadius: 6))
                } label: {
                    Text("Raw TLV Tags (\(t.rawTLVs.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .padding(14)
        .background(bgCanvas)
    }

    private func diagRow(_ key: String, _ val: String) -> some View {
        HStack {
            Text(key)
                .font(.caption2.weight(.medium))
                .foregroundStyle(textSecondary)
            Spacer()
            Text(val.isEmpty ? "—" : val)
                .font(.caption2.monospaced())
                .foregroundStyle(.white)
                .textSelection(.enabled)
        }
    }

    private var waitingForTelemetryCard: some View {
        VStack(spacing: 8) {
            if ble.phase.isConnected {
                ProgressView().controlSize(.small)
                Text("Connected — waiting for first telemetry packet…")
                    .font(.caption)
                    .foregroundStyle(textSecondary)
            } else {
                Image(systemName: "bolt.batteryblock")
                    .font(.title2)
                    .foregroundStyle(textSecondary)
                Text("No telemetry received yet")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                HStack(spacing: 8) {
                    Button("Reconnect") { ble.reconnectNow() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("Setup / Repair") { ble.route = .repair }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(bgCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(borderSubtle, lineWidth: 0.9))
    }

    // MARK: Footer

    private var footerBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Toggle("Auto-Reconnect", isOn: $ble.autoReconnect)
                    .toggleStyle(.checkbox)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
                Toggle("Launch at Login", isOn: Binding(
                    get: { loginItemStatus == .enabled },
                    set: { enabled in
                        loginItemError = nil
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            loginItemError = error.localizedDescription
                        }
                        loginItemStatus = SMAppService.mainApp.status
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                Spacer()
            }

            if loginItemStatus == .requiresApproval {
                HStack(spacing: 6) {
                    Text("Login item needs approval in System Settings.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Button("Open Login Items") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                    .buttonStyle(.link)
                    .font(.caption2)
                }
            } else if let err = loginItemError {
                Text("Login item error: \(err)")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            HStack {
                if ble.phase.isConnected {
                    Button("Disconnect") { ble.disconnect() }
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(textSecondary)
                } else {
                    Button("Reconnect") { ble.reconnectNow() }
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(solixCyan)
                }

                Text("·").foregroundStyle(textMuted)

                Button("Onboarding") { ble.route = .onboarding }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(textSecondary)

                Spacer()

                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(textSecondary)
            }
        }
    }

    private func copyStatusReport() {
        guard let t = ble.telemetry else { return }
        let report = t.formattedTextReport(
            deviceName: ble.savedDeviceName,
            rssi: ble.rssi,
            includeIdentifiers: false
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        copiedReport = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            copiedReport = false
        }
    }
}
