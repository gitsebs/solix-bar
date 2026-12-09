import Foundation

public enum SolixConstants {
    public static let serviceIdentifierUUID = "FF09"
    public static let gattServiceUUID = "8C850001-0302-41C5-B46E-CF057C562025"
    public static let commandCharUUID = "8C850002-0302-41C5-B46E-CF057C562025"
    public static let telemetryCharUUID = "8C850003-0302-41C5-B46E-CF057C562025"

    public static let companyID: UInt16 = 0xFFFF
    public static let capabilityEncryptedECDH: UInt8 = 0x04

    // Anker firmware protocol constants for the 4xxx encrypted BLE handshake before ECDH keys exist.
    public static let bootstrapKey = Data(hexString: "b8ff7422955d4eb6d554a2c470280559")!
    public static let bootstrapNonce = Data(hexString: "6ba3e3f2f3a60f2971ce5d1f")!
    public static let aad = Data(hexString: "3322110077665544bbaa9988ffeeddcc")!

    // Shared SolixBLE compatibility token for users migrating from Python SolixBLE without re-pairing.
    public static let solixBLECompatToken = "b2dc0b17-b75d-4abf-ba6e-ec7c997c23e7"

    public static let patternNegotiation = Data([0x03, 0x00, 0x01])
    public static let patternCommand = Data([0x03, 0x00, 0x0F])

    public static let channelNegotiation: UInt8 = 0x01
    public static let channelSession: UInt8 = 0x0F
    public static let channelApp: UInt8 = 0x11

    public static let cmdDCOutput: UInt16 = 0x404B
    public static let cmdDisplayOnOff: UInt16 = 0x4052
    public static let cmdLightMode: UInt16 = 0x404F
    public static let cmdDisplayTimeout: UInt16 = 0x4046
    public static let cmdDisplayMode: UInt16 = 0x404C

    public static let maxFragments = 16
    public static let maxReassembledBytes = 4096
    public static let fragmentTTLSeconds: TimeInterval = 10.0
}

public enum SolixProtocolError: Error, Equatable, LocalizedError {
    case notAuthorized
    case payloadTooLarge(Int)
    case tlvValueTooLarge(tag: UInt8, length: Int)
    case invalidFrame(String)
    case invalidTLV(String)
    case cryptoFailure(String)
    case unexpectedNegotiationStep(expected: String, got: UInt16)
    case missingStatusByte(UInt16)
    case negotiationRejected(cmd: UInt16, status: UInt8)
    case invalidPeerPublicKey

    public var errorDescription: String? {
        switch self {
        case .notAuthorized: return "Session is not authorized"
        case .payloadTooLarge(let n): return "Frame payload too large (\(n) bytes)"
        case .tlvValueTooLarge(let tag, let n): return "TLV 0x\(String(format: "%02x", tag)) exceeds 255 bytes (\(n))"
        case .invalidFrame(let msg): return "Invalid frame: \(msg)"
        case .invalidTLV(let msg): return "Invalid TLV: \(msg)"
        case .cryptoFailure(let msg): return "Crypto error: \(msg)"
        case .unexpectedNegotiationStep(let exp, let got):
            return "Unexpected negotiation reply 0x\(String(format: "%03x", got)) while expecting \(exp)"
        case .missingStatusByte(let cmd):
            return "Missing status byte on reply 0x\(String(format: "%04x", cmd))"
        case .negotiationRejected(let cmd, let status):
            return "Negotiation command 0x\(String(format: "%04x", cmd)) rejected with status 0x\(String(format: "%02x", status))"
        case .invalidPeerPublicKey: return "Invalid peer ECDH public key"
        }
    }
}

public enum PortStatus: Int, Codable, CaseIterable, Sendable {
    case unknown = -1
    case notConnected = 0
    case output = 1
    case input = 2

    public var label: String {
        switch self {
        case .unknown: return "Unknown"
        case .notConnected: return "Idle"
        case .output: return "Output"
        case .input: return "Input"
        }
    }

    public var isActive: Bool {
        self == .output || self == .input
    }

    public static func fromInputOnly(_ raw: Int) -> PortStatus {
        if raw == 1 { return .input }
        return PortStatus(rawValue: raw) ?? .unknown
    }
}

public enum ChargingStatus: Int, Codable, Sendable {
    case unknown = -1
    case idle = 0
    case discharging = 1
    case charging = 2

    public var label: String {
        switch self {
        case .unknown: return "Unknown"
        case .idle: return "Idle"
        case .discharging: return "Discharging"
        case .charging: return "Charging"
        }
    }
}

public enum LightModeOption: Int, Codable, CaseIterable, Identifiable, Sendable {
    case off = 0
    case low = 1
    case medium = 2
    case high = 3

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .off: return "Off"
        case .low: return "Low"
        case .medium: return "Med"
        case .high: return "High"
        }
    }

    public var iconName: String {
        switch self {
        case .off: return "lightbulb.slash"
        case .low: return "lightbulb"
        case .medium: return "lightbulb.min.fill"
        case .high: return "lightbulb.max.fill"
        }
    }
}

public enum DisplayBrightnessOption: Int, Codable, CaseIterable, Identifiable, Sendable {
    case low = 1
    case medium = 2
    case high = 3

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Med"
        case .high: return "High"
        }
    }

    public var iconName: String {
        switch self {
        case .low: return "sun.min"
        case .medium: return "sun.max"
        case .high: return "sun.max.fill"
        }
    }
}

public enum ScreenControlOption: Equatable, Hashable, Sendable {
    case off
    case brightness(DisplayBrightnessOption)

    public var label: String {
        switch self {
        case .off: return "Off"
        case .brightness(let opt): return opt.label
        }
    }
}

public enum PortOverload: Int, Codable, Sendable {
    case none = 0
    case usbC1 = 8
    case usbC2 = 9
    case usbC3 = 10
    case unknown = -1

    public var label: String {
        switch self {
        case .none: return "None"
        case .usbC1: return "USB-C1 Overload"
        case .usbC2: return "USB-C2 Overload"
        case .usbC3: return "USB-C3 Overload"
        case .unknown: return "Overload"
        }
    }
}

public enum SolixCommand: Equatable, Sendable {
    case dcOutput(Bool)
    case displayPower(Bool)
    case displayBrightness(DisplayBrightnessOption)
    case lightMode(LightModeOption)
    case displayTimeout(UInt16)

    public var opcode: UInt16 {
        switch self {
        case .dcOutput: return SolixConstants.cmdDCOutput
        case .displayPower: return SolixConstants.cmdDisplayOnOff
        case .displayBrightness: return SolixConstants.cmdDisplayMode
        case .lightMode: return SolixConstants.cmdLightMode
        case .displayTimeout: return SolixConstants.cmdDisplayTimeout
        }
    }

    public var expectedAckOpcode: UInt16 {
        opcode | 0x0800
    }

    public var label: String {
        switch self {
        case .dcOutput(let on): return "12V DC \(on ? "ON" : "OFF")"
        case .displayPower(let on): return "Display \(on ? "ON" : "OFF")"
        case .displayBrightness(let opt): return "Brightness \(opt.label)"
        case .lightMode(let opt): return "Light \(opt.label)"
        case .displayTimeout(let sec): return "Display Timeout \(sec)s"
        }
    }

    public var a2Payload: Data {
        switch self {
        case .dcOutput(let on): return Data([0x01, on ? 1 : 0])
        case .displayPower(let on): return Data([0x01, on ? 1 : 0])
        case .displayBrightness(let opt): return Data([0x01, UInt8(opt.rawValue)])
        case .lightMode(let opt): return Data([0x01, UInt8(opt.rawValue)])
        case .displayTimeout(let sec): return Data([0x02, UInt8(sec & 0xFF), UInt8((sec >> 8) & 0xFF)])
        }
    }
}

public struct SolixAdvertisementInfo: Equatable, Sendable {
    public let versionCode: UInt8
    public let macAddress: String
    public let bindType: UInt8
    public let productCodeHex: String
    public let sku: String
    public let capability: UInt8?

    public init(
        versionCode: UInt8,
        macAddress: String,
        bindType: UInt8,
        productCodeHex: String,
        sku: String,
        capability: UInt8?
    ) {
        self.versionCode = versionCode
        self.macAddress = macAddress
        self.bindType = bindType
        self.productCodeHex = productCodeHex
        self.sku = sku
        self.capability = capability
    }

    public var supportsEncryptedECDH: Bool {
        guard let cap = capability else { return false }
        return (cap & SolixConstants.capabilityEncryptedECDH) != 0
    }

    public static func parse(manufacturerData raw: Data) -> SolixAdvertisementInfo? {
        let data = Data(raw)
        guard data.count >= 13 else { return nil }
        let company = UInt16(data[0]) | (UInt16(data[1]) << 8)
        guard company == SolixConstants.companyID else { return nil }

        let payload = Data(data.dropFirst(2))
        guard payload.count >= 11 else { return nil }

        let version = payload[0]
        guard version == 1 || version == 2 else { return nil }
        let skuLen = version == 2 ? 4 : 3
        guard payload.count >= 10 + skuLen else { return nil }

        let mac = payload[1..<7].map { String(format: "%02x", $0) }.joined(separator: ":")
        let bindType = payload[7]
        let productCodeHex = String(format: "%02X%02X", payload[8], payload[9])
        let skuData = Data(payload[10..<(10 + skuLen)])
        let sku = String(bytes: skuData, encoding: .ascii)?.trimmingCharacters(in: .controlCharacters) ?? ""
        let cap: UInt8? = payload.count > (10 + skuLen) ? payload[10 + skuLen] : nil

        return SolixAdvertisementInfo(
            versionCode: version,
            macAddress: mac,
            bindType: bindType,
            productCodeHex: productCodeHex,
            sku: sku,
            capability: cap
        )
    }
}

public struct TLVEntry: Equatable, Identifiable, Sendable {
    public let tag: String
    public let hex: String
    public var id: String { tag }

    public init(tag: String, hex: String) {
        self.tag = tag
        self.hex = hex
    }
}

public struct SolixTelemetry: Equatable, Sendable {
    public var lastUpdated: Date = Date()

    public var batteryPercentage: Int = 0
    public var batteryHealth: Int = 0
    public var batteryCapacityMah: Int = 0
    public var temperatureC: Int = 0
    public var usesFahrenheit: Bool = false
    public var chargingStatus: ChargingStatus = .unknown
    public var timeRemainingHours: Double = 0
    public var dcTimerRemainingSec: Int = 0

    public var powerInWatts: Int = 0
    public var powerOutWatts: Int = 0
    public var solarInWatts: Int = 0
    public var dcOutWatts: Int = 0

    public var usbC1Watts: Int = 0
    public var usbC2Watts: Int = 0
    public var usbC3Watts: Int = 0
    public var usbC4Watts: Int = 0
    public var usbA1Watts: Int = 0
    public var usbA2Watts: Int = 0

    public var usbC1Status: PortStatus = .notConnected
    public var usbC2Status: PortStatus = .notConnected
    public var usbC3Status: PortStatus = .notConnected
    public var usbC4Status: PortStatus = .notConnected
    public var usbA1Status: PortStatus = .notConnected
    public var usbA2Status: PortStatus = .notConnected
    public var dcOutputStatus: PortStatus = .notConnected
    public var solarPortStatus: PortStatus = .notConnected

    public var overload: PortOverload = .none
    public var isDisplayOn: Bool = false
    public var displayBrightness: DisplayBrightnessOption = .medium
    public var displayTimeoutSec: Int = 30
    public var deviceTimeoutMin: Int = 120
    public var lightMode: LightModeOption = .off
    public var lightTimeoutMin: Int = 60
    public var dc12vAutoOn: Bool = false
    public var dc12vSmartMode: Bool = false

    public var serialNumber: String = ""
    public var firmwareMain: String = ""
    public var firmwareSub1: String = ""
    public var firmwareSub2: String = ""
    public var firmwareSub3: String = ""
    public var firmwareSub4: String = ""

    public var rawTLVs: [TLVEntry] = []

    public init() {}

    public var formattedRemainingTime: String {
        if chargingStatus == .idle || timeRemainingHours <= 0 {
            return "—"
        }
        if timeRemainingHours >= 24 {
            let days = Int(timeRemainingHours / 24)
            let hrs = Int(timeRemainingHours.truncatingRemainder(dividingBy: 24))
            return "\(days)d \(hrs)h"
        }
        let hrs = Int(timeRemainingHours)
        let mins = Int(((timeRemainingHours - Double(hrs)) * 60).rounded())
        if hrs == 0 {
            return "\(mins)m"
        }
        return mins > 0 ? "\(hrs)h \(mins)m" : "\(hrs)h"
    }

    public var formattedTemperature: String {
        if usesFahrenheit {
            let f = Int((Double(temperatureC) * 9.0 / 5.0 + 32.0).rounded())
            return "\(f)°F"
        }
        return "\(temperatureC)°C"
    }

    public var activePortCount: Int {
        [usbC1Status, usbC2Status, usbC3Status, usbC4Status, usbA1Status, usbA2Status, dcOutputStatus, solarPortStatus]
            .filter { $0.isActive }
            .count
    }

    /// Returns a shareable plain-text status summary. Device identifiers (serial/MAC) are omitted by default.
    public func formattedTextReport(
        deviceName: String,
        rssi: Int? = nil,
        includeIdentifiers: Bool = false,
        mac: String? = nil
    ) -> String {
        var lines: [String] = []
        lines.append("\(deviceName) Status Report")
        lines.append("Updated: \(DateFormatter.localizedString(from: lastUpdated, dateStyle: .short, timeStyle: .medium))")
        lines.append("Battery: \(batteryPercentage)% (\(chargingStatus.label), ETA: \(formattedRemainingTime))")
        lines.append("Health: \(batteryHealth)% · Capacity: \(String(format: "%.2f Ah", Double(batteryCapacityMah) / 1000.0)) · Temp: \(formattedTemperature)")
        lines.append("Power: \(powerInWatts)W IN / \(powerOutWatts)W OUT (Solar \(solarInWatts)W, 12V DC \(dcOutWatts)W)")
        lines.append("Ports:")
        lines.append("  A1: \(usbA1Watts)W (\(usbA1Status.label)) | A2: \(usbA2Watts)W (\(usbA2Status.label)) | Car Socket: \(dcOutWatts)W (\(dcOutputStatus.label))")
        lines.append("  XT60: \(solarInWatts)W (\(solarPortStatus.label)) | C4: \(usbC4Watts)W (\(usbC4Status.label))")
        lines.append("  C1: \(usbC1Watts)W (\(usbC1Status.label)) | C2: \(usbC2Watts)W (\(usbC2Status.label)) | C3: \(usbC3Watts)W (\(usbC3Status.label))")
        lines.append("Controls: Screen \(isDisplayOn ? displayBrightness.label : "Off") · Light Bar \(lightMode.label)")
        lines.append("Firmware: \(firmwareMain.isEmpty ? "Unknown" : firmwareMain)\(rssi.map { " · Signal \($0) dBm" } ?? "")")
        if includeIdentifiers {
            if !serialNumber.isEmpty { lines.append("Serial: \(serialNumber)") }
            if let mac = mac, !mac.isEmpty { lines.append("BLE MAC: \(mac)") }
        }
        return lines.joined(separator: "\n")
    }

    public func applyingConfirmed(_ command: SolixCommand) -> SolixTelemetry {
        var copy = self
        switch command {
        case .dcOutput(let on):
            copy.dcOutputStatus = on ? .output : .notConnected
            if on { copy.isDisplayOn = true }
        case .displayPower(let on):
            copy.isDisplayOn = on
        case .displayBrightness(let opt):
            copy.displayBrightness = opt
            copy.isDisplayOn = true
        case .lightMode(let opt):
            copy.lightMode = opt
        case .displayTimeout(let sec):
            copy.displayTimeoutSec = Int(sec)
        }
        return copy
    }
}

public extension Data {
    init?(hexString: String) {
        let clean = hexString.replacingOccurrences(of: " ", with: "")
        guard clean.count % 2 == 0 else { return nil }
        var data = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        self = data
    }

    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
