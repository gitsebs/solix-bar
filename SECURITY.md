# Security Policy

## Scope & Architecture

SolixBar runs 100% locally on your Mac over Bluetooth Low Energy:

- **No cloud accounts or network telemetry.** SolixBar does not connect to Anker cloud servers or send analytics.
- **Per-install client identity.** By default, SolixBar generates a random client token stored locally in `UserDefaults` rather than reusing a static token across installs.
- **PII redaction by default.** Copied status reports and diagnostic logs redact device serial numbers and BLE MAC addresses unless explicitly revealed.
- **Firmware crypto note.** Anker's C300 DC firmware requires a fixed bootstrap AES-128-GCM key/nonce before P-256 ECDH negotiation and a session nonce derived from the ECDH shared secret afterward. These parameters are dictated by the hardware firmware for interoperability, not chosen independently by SolixBar.

## Reporting a Vulnerability

If you discover a security or privacy issue in SolixBar (for example, accidental PII leakage, unsafe BLE state handling, or packaging/signing flaws):

1. **Please do not open a public GitHub issue** with exploit details.
2. Use GitHub's **Security → Advisories → Report a vulnerability** tab (if enabled on the repository), or contact the maintainer privately via their GitHub profile.
3. Include steps to reproduce and the affected version or commit SHA.

We will acknowledge reports promptly and coordinate a fix before public disclosure.
