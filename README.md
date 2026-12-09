<div align="center">

# ⚡ SolixBar

**Native macOS menu bar app for monitoring and controlling an Anker SOLIX C300 DC power station over Bluetooth Low Energy.**

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-0A84FF?logo=apple&logoColor=white)](https://github.com/gitsebs/solix-bar/releases)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](Package.swift)
[![CI](https://github.com/gitsebs/solix-bar/actions/workflows/ci.yml/badge.svg)](https://github.com/gitsebs/solix-bar/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-22C55E.svg)](LICENSE)

SolixBar runs 100% locally with Swift, SwiftUI, CoreBluetooth, and CryptoKit — no Anker cloud account, no Wi-Fi connection, and no Python runtime.

<br />

<img src="docs/screenshots/dashboard.png" width="356" alt="SolixBar menu bar dashboard showing battery percentage, active ports, and controls" />
&nbsp;&nbsp;
<img src="docs/screenshots/disconnected.png" width="356" alt="SolixBar disconnected and repair view" />

</div>

---

## ✨ Features

- 🔋 **Live Menu Bar Telemetry** — Shows real-time battery percentage and input/output wattage right in your macOS menu bar.
- 🖥️ **Digital-Twin LCD Readout** — Mirrors the C300 DC front display: battery arc, charge state, estimated time remaining, wattage, temperature, battery health, and remaining amp-hours.
- 🔌 **Physical 8-Port Layout** — Maps all front ports in the exact three-column hardware grid (`USB-A1`, `USB-A2`, `XT60` solar input, `USB-C4`, `12V Car Socket`, `USB-C1`, `USB-C2`, `USB-C3`) with live wattage and input/output indicators.
- 🎛️ **Instant Hardware Controls** — Toggle the 12V car socket, LCD screen power & brightness (`Off`, `Low`, `Med`, `High`), and pop-up ambient light bar (`Off`, `Low`, `Med`, `High`) with in-place loading indicators while waiting for device ACKs.
- 📡 **Guided Onboarding & Recovery** — Handles first-time Bluetooth pairing, physical IoT button confirmation, automatic reconnect, Launch at Login, and one-click repair when the unit sleeps or disconnects.
- 🔒 **Privacy-First by Default** — Generates a per-install client token locally and redacts your device serial number and BLE MAC address in copied status reports.

## 📦 Download & Install

### Option 1: Prebuilt App (Recommended)

Download the latest universal macOS build (**Apple Silicon + Intel**) from [**GitHub Releases**](https://github.com/gitsebs/solix-bar/releases):

1. Download **`SolixBar-vX.Y.Z-macos-universal.dmg`** (or the `.zip` archive).
2. Drag **`SolixBar.app`** into your **`/Applications`** folder.
3. Launch **SolixBar** and grant Bluetooth permission when prompted.

> [!NOTE]
> Release builds are ad-hoc signed rather than Apple Developer notarized, so macOS Gatekeeper may show a warning on first launch. Right-click **`SolixBar.app` → Open**, or run:
> ```bash
> xattr -dr com.apple.quarantine /Applications/SolixBar.app
> ```

### Option 2: Build from Source

Requires **macOS 14.0+** and the **Swift 6.0** toolchain (Xcode or Command Line Tools).

```bash
git clone git@github.com:gitsebs/solix-bar.git
cd solix-bar
./scripts/build-app.sh
open dist/SolixBar.app
```

Copy `dist/SolixBar.app` into `/Applications` if you enable **Launch at Login**.

To package a universal (`.dmg` + `.zip` + `SHA256SUMS.txt`) release bundle locally:

```bash
./scripts/package-release.sh 0.1.0
```

## 🧪 Tests

```bash
swift test
```

`SolixCore` contains the protocol framing, fragment reassembler, ECDH and AES-GCM state machine, and telemetry decoder with zero AppKit or CoreBluetooth dependency. Tests run against a synthetic mock C300 DC responder using generated keys and placeholder identifiers.

## 🛠️ Hardware Behavior Notes

- **📶 Bluetooth and Wi-Fi are mutually exclusive on the C300 DC.** The unit uses a single-radio ESP32-C3 and stops BLE advertising when connected to Wi-Fi. Press the physical **IoT** button once to wake Bluetooth, or hold it for **7 seconds** to clear saved Wi-Fi credentials so it stays in Bluetooth mode.
- **📱 One BLE client at a time.** Close the Anker phone app nearby if SolixBar cannot discover or connect to the power station.
- **🔘 First-time pairing confirmation.** Firmware with auth mode `0x02` responds with status `0x09` during token registration and opens a confirmation window — press the **IoT** button once when prompted to approve your Mac.
- **🚨 SOS light mode is hardware-only.** On model `A1726`, BLE command `0x404F` accepts modes `0` (Off), `1` (Low), `2` (Med), and `3` (High). Hold the physical lamp button on the unit for 2 seconds for SOS.

## 🗂️ Project Layout

- `Sources/SolixCore` — Pure Swift protocol engine (`SolixProtocolEngine`), packet & TLV codecs (`Framing`), and domain models (`Models`).
- `Sources/SolixBar` — macOS SwiftUI menu bar app (`SolixBarApp`), CoreBluetooth lifecycle manager (`SolixBLEManager`), dashboard, onboarding, and repair views.
- `Tests/SolixCoreTests` — Unit tests for framing, fragmentation, fail-closed handshake transitions, encrypted command encoding, telemetry decoding, and PII redaction.
- `scripts/build-app.sh` — Builds, validates, and signs `dist/SolixBar.app`.
- `scripts/package-release.sh` — Builds universal `.dmg` and `.zip` release installers with `SHA256SUMS.txt`.

## 🔐 Protocol Notes

SolixBar speaks the Anker `4xxx` encrypted BLE transport over GATT service `8C850001-0302-41C5-B46E-CF057C562025` (write `8C850002`, notify `8C850003`, advertised identifier `FF09`). Pre-key handshake frames use Anker's firmware bootstrap AES-128-GCM key and nonce, then switch to a session key and nonce derived from a fresh P-256 ECDH exchange. Every control command carries a trailing `0xFE` Unix timestamp TLV required by firmware.

Protocol knowledge builds on community reverse engineering from [flip-dots/SolixBLE](https://github.com/flip-dots/SolixBLE) and [thomluther/anker-solix-api](https://github.com/thomluther/anker-solix-api).

## 🤝 Contributing & Releases

- Read [CONTRIBUTING.md](CONTRIBUTING.md) for development guidelines, testing standards, and how to cut a versioned release.
- See [CHANGELOG.md](CHANGELOG.md) for version history and [SECURITY.md](SECURITY.md) for privacy and vulnerability reporting.

## 📄 License

MIT. See [LICENSE](LICENSE).
