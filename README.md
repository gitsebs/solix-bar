# SolixBar

Native macOS menu bar app for monitoring and controlling an Anker SOLIX C300 DC power station over Bluetooth Low Energy.

SolixBar runs locally with Swift, SwiftUI, CoreBluetooth, and CryptoKit. It requires no Anker cloud account, no Wi-Fi connection, and no Python runtime.

<p align="center">
  <img src="docs/screenshots/dashboard.png" width="356" alt="SolixBar menu bar dashboard showing battery percentage, active ports, and controls" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/disconnected.png" width="356" alt="SolixBar disconnected and repair view" />
</p>

## What it does

- Displays live battery percentage and input or output wattage in the macOS menu bar.
- Mirrors the C300 DC front LCD readout: battery arc, charge state, estimated time remaining, wattage, temperature, battery health, and remaining amp-hours.
- Maps all 8 front ports in the same three-column physical layout as the hardware: USB-A1, USB-A2, XT60 solar input, USB-C4, 12V car socket, USB-C1, USB-C2, and USB-C3.
- Controls the 12V car socket, LCD screen power and brightness (Low, Med, High), and pop-up ambient light bar (Off, Low, Med, High) with in-place loading indicators while waiting for device ACKs.
- Walks through first-time Bluetooth pairing, physical IoT button confirmation, automatic reconnect, and recovery when the unit sleeps or disconnects.
- Copies a plain-text status report with serial number and BLE MAC redacted by default.

## Requirements

- macOS 14.0 or later
- Swift 6.0 toolchain (Xcode or Command Line Tools)
- Anker SOLIX C300 DC (model A1726, firmware supporting encrypted `4xxx` BLE negotiation)

## Build and run

```bash
git clone git@github.com:gitsebs/solix-bar.git
cd solix-bar
./scripts/build-app.sh
open dist/SolixBar.app
```

To keep Launch at Login pointing at a permanent location, copy `dist/SolixBar.app` into `/Applications`.

## Run tests

```bash
swift test
```

`SolixCore` contains the protocol framing, fragment reassembler, ECDH and AES-GCM state machine, and telemetry decoder with no AppKit or CoreBluetooth dependency. Tests run against a synthetic mock C300 DC responder using generated keys and placeholder device identifiers.

## Hardware behavior notes

- **Bluetooth and Wi-Fi are mutually exclusive on the C300 DC.** The unit uses a single-radio ESP32-C3 and stops BLE advertising when connected to Wi-Fi. Press the physical IoT button once to wake Bluetooth. Hold the IoT button for 7 seconds to clear saved Wi-Fi credentials if you want the unit to stay in Bluetooth mode.
- **One BLE client at a time.** Close the Anker phone app nearby if SolixBar cannot see the power station.
- **First-time pairing confirmation.** Firmware with auth mode `0x02` responds with status `0x09` during token registration and opens a confirmation window. Press the IoT button on the unit once when prompted to approve your Mac.
- **SOS light mode is hardware-only.** On model A1726, command `0x404F` accepts modes `0` (Off), `1` (Low), `2` (Med), and `3` (High). Hold the physical lamp button on the unit for 2 seconds for SOS.

## Project layout

- `Sources/SolixCore`: Pure Swift protocol engine (`SolixProtocolEngine`), packet and TLV codecs (`Framing`), and domain models (`Models`).
- `Sources/SolixBar`: macOS SwiftUI menu bar app (`SolixBarApp`), CoreBluetooth lifecycle manager (`SolixBLEManager`), dashboard, onboarding, and repair views.
- `Tests/SolixCoreTests`: Unit tests for framing, fragmentation, fail-closed handshake transitions, encrypted command encoding, telemetry decoding, and PII redaction.
- `scripts/build-app.sh`: Builds a release `.app` bundle into `dist/SolixBar.app` with plist validation and code signing.

## Protocol notes

SolixBar speaks the Anker `4xxx` encrypted BLE transport over GATT service `8C850001-0302-41C5-B46E-CF057C562025` (write `8C850002`, notify `8C850003`, advertised identifier `FF09`). Pre-key handshake frames use Anker's firmware bootstrap AES-128-GCM key and nonce, then switch to a session key and nonce derived from a fresh P-256 ECDH exchange. Every control command carries a trailing `0xFE` Unix timestamp TLV required by firmware.

Protocol knowledge builds on community reverse engineering from [flip-dots/SolixBLE](https://github.com/flip-dots/SolixBLE) and [thomluther/anker-solix-api](https://github.com/thomluther/anker-solix-api).

## License

MIT. See [LICENSE](LICENSE).
