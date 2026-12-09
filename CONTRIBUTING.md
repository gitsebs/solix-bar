# Contributing to SolixBar

Contributions, bug reports, protocol findings, and UI improvements are very welcome!

## Architecture at a Glance

SolixBar is a Swift 6 package with two targets so protocol logic stays completely testable without hardware or AppKit:

- **`Sources/SolixCore`** — Pure Swift protocol layer (no AppKit or CoreBluetooth imports):
  - `Models.swift`: Domain types (`SolixCommand`, `SolixTelemetry`, `SolixAdvertisementInfo`, `ScreenControlOption`, `SolixProtocolError`).
  - `Framing.swift`: Packet framing, XOR checksum validation, TLV codec, and bounded fragment reassembly.
  - `SolixProtocolEngine.swift`: Fail-closed ECDH + AES-128-GCM handshake state machine, command encoding, and telemetry decoding.
- **`Sources/SolixBar`** — macOS SwiftUI menu bar application:
  - `SolixBLEManager.swift`: CoreBluetooth lifecycle, reconnect state machine, ACK-sequenced command queue, and pairing persistence.
  - `SolixBarApp.swift`, `DashboardView.swift`, `OnboardingView.swift`, `RepairView.swift`: Menu bar label and popover UI.
- **`Tests/SolixCoreTests`** — Behavioral XCTests backed by a synthetic P-256 ECDH mock responder.

## Local Development

### Prerequisites
- macOS 14.0+
- Xcode or Swift 6.0+ Command Line Tools

### Common Commands

```bash
# Run the test suite
swift test

# Build a local release .app bundle into dist/SolixBar.app
./scripts/build-app.sh
open dist/SolixBar.app

# Build a universal (arm64 + x86_64) DMG, ZIP, and SHA256SUMS.txt
./scripts/package-release.sh 0.1.0
```

## Coding & Design Guidelines

1. **Keep `SolixCore` pure and fail-closed.** Never import `AppKit`, `SwiftUI`, or `CoreBluetooth` in `SolixCore`. Invalid frames, bad checksums, tampered GCM tags, or out-of-order handshake transitions must fail closed.
2. **Test behavior, not implementation details.** New protocol logic, TLV parsers, or command encodings should include unit tests in `Tests/SolixCoreTests/SolixCoreTests.swift` using synthetic keys and placeholder device IDs.
3. **Preserve the zero-scroll popover layout.** The main dashboard popover is sized to fit cleanly without scrolling and mirrors the physical C300 DC port grid. Include screenshots in PRs that change UI layout.
4. **Never commit personal information.** Do not commit real device serial numbers, BLE/Wi-Fi MAC addresses, CoreBluetooth peripheral UUIDs, local user home paths, or unredacted BLE captures.
5. **Zero warnings under Swift 6 strict concurrency.** CI runs `swift test` and `./scripts/build-app.sh` on `macos-15`.

## Cutting a Release (Maintainers)

Releases follow [Semantic Versioning](https://semver.org/) (`vMAJOR.MINOR.PATCH`):

1. Update `CHANGELOG.md` and `Resources/Info.plist` (`CFBundleShortVersionString`) on `main`.
2. Tag and push the release:
   ```bash
   git tag -a v0.1.0 -m "Release v0.1.0"
   git push origin v0.1.0
   ```
3. GitHub Actions (`.github/workflows/release.yml`) automatically runs `swift test`, builds a universal (`arm64` + `x86_64`) `SolixBar.app`, packages both `.dmg` and `.zip` installers with `SHA256SUMS.txt`, and publishes the GitHub Release.
4. You can also test packaging before tagging by running the **Release** workflow manually via **Actions → Release → Run workflow**.
