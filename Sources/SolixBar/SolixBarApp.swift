import SwiftUI
import AppKit
import SolixCore

@main
struct SolixBarApp: App {
    @StateObject private var ble = SolixBLEManager()

    var body: some Scene {
        MenuBarExtra {
            DashboardView(ble: ble)
                .frame(width: 356)
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: menuBarIconName)
                .symbolRenderingMode(.hierarchical)
            Text(menuBarText)
                .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
        }
    }

    private var menuBarIconName: String {
        switch ble.phase {
        case .awaitingButtonConfirmation:
            return "hand.tap.fill"
        case .bluetoothUnavailable:
            return "exclamationmark.triangle"
        case .needsOnboarding:
            return "bolt.batteryblock"
        case .connected:
            guard let t = ble.telemetry else { return "bolt.batteryblock.fill" }
            if t.chargingStatus == .charging {
                return "battery.100percent.bolt"
            }
            switch t.batteryPercentage {
            case 88...100: return "battery.100percent"
            case 63..<88: return "battery.75percent"
            case 38..<63: return "battery.50percent"
            case 13..<38: return "battery.25percent"
            default: return "battery.0percent"
            }
        case .scanning, .connecting, .negotiating:
            return "bolt.horizontal.circle"
        case .disconnected:
            return "bolt.batteryblock"
        }
    }

    private var menuBarText: String {
        switch ble.phase {
        case .connected:
            guard let t = ble.telemetry else { return "SOLIX" }
            if t.powerInWatts > 0 && t.powerOutWatts > 0 {
                return "\(t.batteryPercentage)% ↑\(t.powerInWatts)W ↓\(t.powerOutWatts)W"
            } else if t.powerInWatts > 0 {
                return "\(t.batteryPercentage)% +\(t.powerInWatts)W"
            } else if t.powerOutWatts > 0 {
                return "\(t.batteryPercentage)% \(t.powerOutWatts)W"
            } else {
                return "\(t.batteryPercentage)%"
            }
        case .awaitingButtonConfirmation:
            return "Pair"
        case .scanning, .connecting, .negotiating:
            if let t = ble.telemetry {
                return "\(t.batteryPercentage)%…"
            }
            return "…"
        case .disconnected:
            if let t = ble.telemetry {
                return "\(t.batteryPercentage)%"
            }
            return "Off"
        case .needsOnboarding:
            return "Setup"
        case .bluetoothUnavailable(let state, _):
            switch state {
            case .poweredOff: return "BT Off"
            case .unauthorized: return "No BT"
            case .unsupported: return "No BT"
            default: return "BT…"
            }
        }
    }
}
