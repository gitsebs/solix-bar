# Changelog

All notable changes to **SolixBar** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-09

### Added
- Native macOS 14+ SwiftUI menu bar app for the **Anker SOLIX C300 DC (A1726)** over Bluetooth Low Energy.
- Pure-Swift `SolixCore` protocol engine with fail-closed P-256 ECDH + AES-128-GCM handshake, packet/TLV validation, bounded fragment reassembly, and `0xFE` timestamped control commands.
- Compact, zero-scroll digital-twin dashboard mirroring the C300 DC LCD readout and physical three-column 8-port layout (`A1`, `A2`, `XT60`, `C4`, `Car Socket`, `C1`, `C2`, `C3`).
- In-place loading indicators and click locking for Car Socket, Screen (`Off` / `Low` / `Med` / `High`), and Light Bar (`Off` / `Low` / `Med` / `High`) controls.
- Guided Bluetooth onboarding, physical IoT button confirmation flow, automatic reconnect, Launch at Login, and Repair / compatibility token tooling.
- Privacy-first status report export with serial number and BLE MAC redacted by default.
- Behavioral unit test suite (`SolixCoreTests`) backed by a synthetic C300 DC ECDH responder.
- Universal (`arm64` + `x86_64`) macOS `.dmg` and `.zip` release packaging with SHA-256 checksums and automated GitHub Releases workflow.
