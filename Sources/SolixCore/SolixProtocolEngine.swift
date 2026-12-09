import Foundation
import CryptoKit

public struct SolixSessionKeys: Equatable, Sendable {
    public let key: Data
    public let nonce: Data

    public init(key: Data, nonce: Data) {
        self.key = Data(key)
        self.nonce = Data(nonce)
    }
}

public enum HandshakeStage: Equatable, Sendable {
    case idle
    case awaitingInitAck
    case awaitingCapabilities
    case awaitingIdentity
    case awaitingMethodAck
    case awaitingKeyExchange
    case awaitingClockAck
    case awaitingAuth
    case authorized

    public var description: String {
        switch self {
        case .idle: return "idle"
        case .awaitingInitAck: return "4801"
        case .awaitingCapabilities: return "4803"
        case .awaitingIdentity: return "4829"
        case .awaitingMethodAck: return "4805"
        case .awaitingKeyExchange: return "4821"
        case .awaitingClockAck: return "4822"
        case .awaitingAuth: return "4827"
        case .authorized: return "authorized"
        }
    }
}

public enum EngineEvent: Equatable {
    case sendPacket(Data, stepDescription: String)
    case identityUpdated(serial: String, mac: String, platform: String, sdk: String)
    case awaitingButtonConfirmation(windowSeconds: Int)
    case authorized
    case telemetry(SolixTelemetry)
    case commandAck(cmd: UInt16, status: UInt8)
    case ignored(String)
    case error(SolixProtocolError)
}

/// Pure, deterministic protocol engine for the Anker SOLIX 4xxx encrypted BLE transport.
///
/// Firmware compatibility note: Anker's 4xxx BLE protocol requires AES-128-GCM with a fixed
/// bootstrap key/nonce before ECDH, and a single session key/nonce derived from the first 28 bytes
/// of the raw P-256 ECDH shared secret afterward. Changing the nonce schedule or KDF breaks
/// interoperability with stock Anker firmware.
public final class SolixProtocolEngine {
    public private(set) var stage: HandshakeStage = .idle
    public private(set) var sessionKeys: SolixSessionKeys?
    public var isAuthorized: Bool { stage == .authorized && sessionKeys != nil }

    public private(set) var deviceMTU: UInt16 = 253
    public private(set) var authMethod: UInt8 = 2
    public private(set) var platformName: String = ""
    public private(set) var sdkVersion: String = ""
    public private(set) var serialNumber: String = ""
    public private(set) var bleMAC: String = ""

    public var clientToken: String
    private let clock: () -> Date
    private var privateKey: P256.KeyAgreement.PrivateKey?
    private var reassembler = FragmentReassembler()

    public init(clientToken: String, clock: @escaping () -> Date = Date.init) {
        self.clientToken = clientToken
        self.clock = clock
    }

    public func reset() {
        stage = .idle
        privateKey = nil
        sessionKeys = nil
        reassembler.reset()
    }

    public func encrypt(_ plaintext: Data, useSessionKey: Bool) throws -> Data {
        let keys: SolixSessionKeys
        if useSessionKey {
            guard let sk = sessionKeys else { throw SolixProtocolError.notAuthorized }
            keys = sk
        } else {
            keys = SolixSessionKeys(key: SolixConstants.bootstrapKey, nonce: SolixConstants.bootstrapNonce)
        }
        return try Self.aesGCMEncrypt(plaintext, keys: keys)
    }

    public func decrypt(_ ciphertextAndTag: Data, useSessionKey: Bool) throws -> Data {
        let keys: SolixSessionKeys
        if useSessionKey {
            guard let sk = sessionKeys else { throw SolixProtocolError.notAuthorized }
            keys = sk
        } else {
            keys = SolixSessionKeys(key: SolixConstants.bootstrapKey, nonce: SolixConstants.bootstrapNonce)
        }
        return try Self.aesGCMDecrypt(ciphertextAndTag, keys: keys)
    }

    public static func aesGCMEncrypt(_ plaintext: Data, keys: SolixSessionKeys) throws -> Data {
        do {
            let key = SymmetricKey(data: keys.key)
            let nonce = try AES.GCM.Nonce(data: keys.nonce)
            let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: SolixConstants.aad)
            var out = Data(capacity: sealed.ciphertext.count + sealed.tag.count)
            out.append(sealed.ciphertext)
            out.append(sealed.tag)
            return out
        } catch {
            throw SolixProtocolError.cryptoFailure(error.localizedDescription)
        }
    }

    public static func aesGCMDecrypt(_ raw: Data, keys: SolixSessionKeys) throws -> Data {
        let data = Data(raw)
        guard data.count >= 16 else {
            throw SolixProtocolError.cryptoFailure("Ciphertext shorter than 16-byte GCM tag")
        }
        do {
            let key = SymmetricKey(data: keys.key)
            let nonce = try AES.GCM.Nonce(data: keys.nonce)
            let ct = Data(data.dropLast(16))
            let tag = Data(data.suffix(16))
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ct, tag: tag)
            return Data(try AES.GCM.open(box, using: key, authenticating: SolixConstants.aad))
        } catch {
            throw SolixProtocolError.cryptoFailure(error.localizedDescription)
        }
    }

    // MARK: Outgoing Frames

    public func makeInitPacket() throws -> Data {
        reset()
        let pkt = try buildEncryptedNegotiation(msgType: 0x001, tlvs: [(0xA1, timestampLE())], useSessionKey: false)
        stage = .awaitingInitAck
        return pkt
    }

    public func makeCommandPacket(_ command: SolixCommand) throws -> Data {
        guard isAuthorized else { throw SolixProtocolError.notAuthorized }
        // Anker firmware rejects control commands missing trailing 0xFE (type 0x03 + 4B LE Unix timestamp).
        var feVal = Data([0x03])
        feVal.append(timestampLE())
        let pt = try SolixTLV.encode([
            (0xA1, Data([0x21])),
            (0xA2, command.a2Payload),
            (0xFE, feVal)
        ])
        let ct = try encrypt(pt, useSessionKey: true)
        return try SolixPacket.build(pattern: SolixConstants.patternCommand, cmd: command.opcode, payload: ct)
    }

    // MARK: Incoming Notifications

    public func handleIncomingNotification(_ raw: Data) -> [EngineEvent] {
        let now = clock()
        let packet: SolixPacket
        do {
            packet = try SolixPacket.parse(raw)
        } catch let err as SolixProtocolError {
            return [.error(err)]
        } catch {
            return [.error(.invalidFrame(error.localizedDescription))]
        }

        let assembledPayload: Data
        if packet.isFragmented {
            switch reassembler.append(packet: packet, now: now) {
            case .success(let maybePayload):
                guard let full = maybePayload else {
                    return [.ignored("Buffered fragment for 0x\(String(format: "%04x", packet.cmd))")]
                }
                assembledPayload = full
            case .failure(let err):
                return [.error(err)]
            }
        } else {
            assembledPayload = packet.payload
        }

        if packet.channel == SolixConstants.channelNegotiation {
            return handleNegotiationPacket(packet: packet, payload: assembledPayload)
        }

        if packet.channel == SolixConstants.channelSession || packet.channel == SolixConstants.channelApp {
            return handleSessionPacket(packet: packet, payload: assembledPayload, now: now)
        }

        return [.ignored("Channel 0x\(String(format: "%02x", packet.channel)) cmd 0x\(String(format: "%04x", packet.cmd))")]
    }

    private func handleSessionPacket(packet: SolixPacket, payload: Data, now: Date) -> [EngineEvent] {
        let plaintext: Data
        if packet.isEncrypted {
            guard sessionKeys != nil else {
                return [.error(.notAuthorized)]
            }
            do {
                plaintext = try decrypt(payload, useSessionKey: true)
            } catch let err as SolixProtocolError {
                return [.error(err)]
            } catch {
                return [.error(.cryptoFailure(error.localizedDescription))]
            }
        } else {
            plaintext = payload
        }

        // Telemetry push frames (0405 / 0402 / 0300)
        if packet.msgType == 0x0405 || packet.msgType == 0x0402 || packet.msgType == 0x0300 {
            guard packet.isEncrypted, sessionKeys != nil else {
                return [.ignored("Ignoring unauthenticated telemetry frame 0x\(String(format: "%04x", packet.cmd))")]
            }
            var events: [EngineEvent] = []
            // Anker firmware may begin pushing session-encrypted telemetry right after 4027 approval.
            if stage == .awaitingAuth {
                stage = .authorized
                events.append(.authorized)
            } else if stage != .authorized {
                return [.error(.notAuthorized)]
            }

            do {
                let telemetry = try decodeC300DCTelemetry(plaintext, now: now)
                events.append(.telemetry(telemetry))
                return events
            } catch let err as SolixProtocolError {
                return [.error(err)]
            } catch {
                return [.error(.invalidTLV(error.localizedDescription))]
            }
        }

        // Session command ACK replies (response bit 0x0800)
        if (packet.msgType & 0x0800) != 0 {
            guard isAuthorized, packet.isEncrypted else {
                return [.error(.notAuthorized)]
            }
            do {
                let parsed = try SolixTLV.parse(plaintext)
                guard let status = parsed.status else {
                    return [.error(.missingStatusByte(packet.normalizedCmd))]
                }
                return [.commandAck(cmd: packet.normalizedCmd, status: status)]
            } catch let err as SolixProtocolError {
                return [.error(err)]
            } catch {
                return [.error(.invalidTLV(error.localizedDescription))]
            }
        }

        return [.ignored("Session cmd 0x\(String(format: "%04x", packet.cmd)) (\(plaintext.count)B)")]
    }

    private func handleNegotiationPacket(packet: SolixPacket, payload: Data) -> [EngineEvent] {
        guard packet.isEncrypted else {
            return [.error(.invalidFrame("Unencrypted negotiation frame 0x\(String(format: "%04x", packet.cmd)) rejected"))]
        }

        let expectsSessionKey = (stage == .awaitingClockAck || stage == .awaitingAuth || stage == .authorized)
        let plaintext: Data
        do {
            plaintext = try decrypt(payload, useSessionKey: expectsSessionKey)
        } catch let err as SolixProtocolError {
            return [.error(err)]
        } catch {
            return [.error(.cryptoFailure(error.localizedDescription))]
        }

        let parsed: (status: UInt8?, tags: [UInt8: SolixTLV], ordered: [SolixTLV])
        do {
            parsed = try SolixTLV.parse(plaintext)
        } catch let err as SolixProtocolError {
            return [.error(err)]
        } catch {
            return [.error(.invalidTLV(error.localizedDescription))]
        }

        guard let status = parsed.status else {
            return [.error(.missingStatusByte(packet.normalizedCmd))]
        }
        let tags = parsed.tags

        do {
            switch (stage, packet.msgType) {
            case (.awaitingInitAck, 0x801):
                guard status == 0 else { return [.error(.negotiationRejected(cmd: packet.normalizedCmd, status: status))] }
                let pkt = try buildEncryptedNegotiation(msgType: 0x003, tlvs: [
                    (0xA1, timestampLE()),
                    (0xA3, Data([0x20])),
                    (0xA4, Data([0x00, 0xF0]))
                ], useSessionKey: false)
                stage = .awaitingCapabilities
                return [.sendPacket(pkt, stepDescription: "Negotiating capabilities (4003)")]

            case (.awaitingCapabilities, 0x803):
                guard status == 0 else { return [.error(.negotiationRejected(cmd: packet.normalizedCmd, status: status))] }
                if let mtu = tags[0xA2]?.rawUInt16LE, mtu >= 23 { deviceMTU = mtu }
                if let auth = tags[0xA5]?.rawUInt8 { authMethod = auth }
                let pkt = try buildEncryptedNegotiation(msgType: 0x029, tlvs: [
                    (0xA1, timestampLE())
                ], useSessionKey: false)
                stage = .awaitingIdentity
                return [.sendPacket(pkt, stepDescription: "Reading device identity (4029)")]

            case (.awaitingIdentity, 0x829):
                guard status == 0 else { return [.error(.negotiationRejected(cmd: packet.normalizedCmd, status: status))] }
                if let p = tags[0xA2] { platformName = p.rawASCII }
                if let s = tags[0xA3] { sdkVersion = s.rawASCII }
                if let sn = tags[0xA4] { serialNumber = sn.rawASCII }
                if let m = tags[0xA5], m.rawValue.count == 6 {
                    bleMAC = m.rawValue.map { String(format: "%02x", $0) }.joined(separator: ":")
                }
                var mtuLE = deviceMTU.littleEndian
                let pkt = try buildEncryptedNegotiation(msgType: 0x005, tlvs: [
                    (0xA1, timestampLE()),
                    (0xA3, Data([0x20])),
                    (0xA4, Data(bytes: &mtuLE, count: 2)),
                    (0xA5, Data([0x44])),
                    (0xA6, Data([authMethod]))
                ], useSessionKey: false)
                stage = .awaitingMethodAck
                return [
                    .identityUpdated(serial: serialNumber, mac: bleMAC, platform: platformName, sdk: sdkVersion),
                    .sendPacket(pkt, stepDescription: "Selecting ECDH encryption (4005)")
                ]

            case (.awaitingMethodAck, 0x805):
                guard status == 0 else { return [.error(.negotiationRejected(cmd: packet.normalizedCmd, status: status))] }
                let priv = P256.KeyAgreement.PrivateKey()
                privateKey = priv
                let pkt = try buildEncryptedNegotiation(msgType: 0x021, tlvs: [
                    (0xA1, priv.publicKey.rawRepresentation)
                ], useSessionKey: false)
                stage = .awaitingKeyExchange
                return [.sendPacket(pkt, stepDescription: "Exchanging ECDH keys (4021)")]

            case (.awaitingKeyExchange, 0x821):
                guard status == 0 else { return [.error(.negotiationRejected(cmd: packet.normalizedCmd, status: status))] }
                guard let priv = privateKey, let devPubTLV = tags[0xA1], devPubTLV.rawValue.count == 64 else {
                    return [.error(.invalidPeerPublicKey)]
                }
                let devPub: P256.KeyAgreement.PublicKey
                do {
                    devPub = try P256.KeyAgreement.PublicKey(rawRepresentation: devPubTLV.rawValue)
                } catch {
                    return [.error(.invalidPeerPublicKey)]
                }
                let secret = try priv.sharedSecretFromKeyAgreement(with: devPub)
                let secretBytes = secret.withUnsafeBytes { Data($0) }
                guard secretBytes.count >= 28 else {
                    return [.error(.cryptoFailure("ECDH shared secret shorter than 28 bytes"))]
                }
                sessionKeys = SolixSessionKeys(
                    key: Data(secretBytes.prefix(16)),
                    nonce: Data(secretBytes.dropFirst(16).prefix(12))
                )
                privateKey = nil

                let pkt = try buildEncryptedNegotiation(msgType: 0x022, tlvs: [
                    (0xA1, timestampLE()),
                    (0xA3, offsetSecondsWestLE()),
                    (0xA5, Data(posixTimezoneString().utf8))
                ], useSessionKey: true)
                stage = .awaitingClockAck
                return [.sendPacket(pkt, stepDescription: "Syncing clock (4022)")]

            case (.awaitingClockAck, 0x822):
                guard status == 0 else { return [.error(.negotiationRejected(cmd: packet.normalizedCmd, status: status))] }
                let pkt = try buildEncryptedNegotiation(msgType: 0x027, tlvs: [
                    (0xA1, timestampLE()),
                    (0xA2, Data(clientToken.utf8))
                ], useSessionKey: true)
                stage = .awaitingAuth
                return [.sendPacket(pkt, stepDescription: "Authorizing client token (4027)")]

            case (.awaitingAuth, 0x827):
                if status == 0x00 {
                    stage = .authorized
                    return [.authorized]
                } else if status == 0x09 {
                    let window = tags[0xA1]?.rawUInt16LE.map(Int.init) ?? 30
                    return [.awaitingButtonConfirmation(windowSeconds: max(window, 10))]
                } else {
                    return [.error(.negotiationRejected(cmd: packet.normalizedCmd, status: status))]
                }

            default:
                return [.error(.unexpectedNegotiationStep(expected: stage.description, got: packet.msgType))]
            }
        } catch let err as SolixProtocolError {
            return [.error(err)]
        } catch {
            return [.error(.cryptoFailure(error.localizedDescription))]
        }
    }

    // MARK: Helpers & Telemetry Decoder

    private func timestampLE() -> Data {
        var ts = UInt32(max(0, clock().timeIntervalSince1970)).littleEndian
        return Data(bytes: &ts, count: 4)
    }

    private func offsetSecondsWestLE() -> Data {
        var le = Int32(-TimeZone.current.secondsFromGMT(for: clock())).littleEndian
        return Data(bytes: &le, count: 4)
    }

    private func posixTimezoneString() -> String {
        let tz = TimeZone.current
        let abbr = tz.abbreviation(for: clock()) ?? "UTC"
        let hoursWest = -tz.secondsFromGMT(for: clock()) / 3600
        return "\(abbr)\(hoursWest)"
    }

    private func buildEncryptedNegotiation(msgType: UInt16, tlvs: [(UInt8, Data)], useSessionKey: Bool) throws -> Data {
        let pt = try SolixTLV.encode(tlvs)
        let ct = try encrypt(pt, useSessionKey: useSessionKey)
        let cmd: UInt16 = 0x4000 | (msgType & 0x0FFF)
        return try SolixPacket.build(pattern: SolixConstants.patternNegotiation, cmd: cmd, payload: ct)
    }

    private func formatVersion(_ intVal: Int) -> String {
        guard intVal > 0 else { return "" }
        return String(intVal).map(String.init).joined(separator: ".")
    }

    private func decodeC300DCTelemetry(_ plaintext: Data, now: Date) throws -> SolixTelemetry {
        let parsed = try SolixTLV.parse(plaintext)
        let tags = parsed.tags
        var t = SolixTelemetry()
        t.lastUpdated = now

        t.dcTimerRemainingSec = tags[0xA2]?.uintLE ?? 0
        t.timeRemainingHours = Double(tags[0xA3]?.uintLE ?? 0) / 10.0

        t.usbC1Watts = tags[0xA4]?.uintLE ?? 0
        t.usbC2Watts = tags[0xA5]?.uintLE ?? 0
        t.usbC3Watts = tags[0xA6]?.uintLE ?? 0
        t.usbC4Watts = tags[0xA7]?.uintLE ?? 0
        t.usbA1Watts = tags[0xA8]?.uintLE ?? 0
        t.usbA2Watts = tags[0xA9]?.uintLE ?? 0
        t.dcOutWatts = tags[0xAA]?.uintLE ?? 0
        t.solarInWatts = tags[0xAB]?.uintLE ?? 0
        t.powerInWatts = tags[0xAC]?.uintLE ?? 0
        t.powerOutWatts = tags[0xAD]?.uintLE ?? 0

        t.batteryCapacityMah = tags[0xAF]?.uintLE ?? 0
        t.firmwareMain = formatVersion(tags[0xB0]?.uintLE ?? 0)
        t.firmwareSub1 = formatVersion(tags[0xB1]?.uintLE ?? 0)
        t.firmwareSub2 = formatVersion(tags[0xB2]?.uintLE ?? 0)
        t.firmwareSub3 = formatVersion(tags[0xB3]?.uintLE ?? 0)
        t.firmwareSub4 = formatVersion(tags[0xB4]?.uintLE ?? 0)

        t.temperatureC = tags[0xB5]?.signedInt8 ?? 0
        t.chargingStatus = ChargingStatus(rawValue: tags[0xB6]?.uintLE ?? -1) ?? .unknown
        t.batteryPercentage = min(max(tags[0xB7]?.uintLE ?? 0, 0), 100)
        t.batteryHealth = min(max(tags[0xB8]?.uintLE ?? 0, 0), 100)

        t.usbC1Status = PortStatus(rawValue: tags[0xB9]?.uintLE ?? 0) ?? .unknown
        t.usbC2Status = PortStatus(rawValue: tags[0xBA]?.uintLE ?? 0) ?? .unknown
        t.usbC3Status = PortStatus(rawValue: tags[0xBB]?.uintLE ?? 0) ?? .unknown
        t.usbC4Status = PortStatus(rawValue: tags[0xBC]?.uintLE ?? 0) ?? .unknown
        t.usbA1Status = PortStatus(rawValue: tags[0xBD]?.uintLE ?? 0) ?? .unknown
        t.usbA2Status = PortStatus(rawValue: tags[0xBE]?.uintLE ?? 0) ?? .unknown
        t.dcOutputStatus = PortStatus(rawValue: tags[0xBF]?.uintLE ?? 0) ?? .unknown

        t.overload = PortOverload(rawValue: tags[0xC1]?.uintLE ?? 0) ?? .unknown
        t.serialNumber = tags[0xC3]?.typedASCII ?? serialNumber
        t.deviceTimeoutMin = tags[0xC4]?.uintLE ?? 0
        t.displayTimeoutSec = tags[0xC5]?.uintLE ?? 0
        t.displayBrightness = DisplayBrightnessOption(rawValue: tags[0xC7]?.uintLE ?? 2) ?? .medium
        t.lightMode = LightModeOption(rawValue: tags[0xC8]?.uintLE ?? 0) ?? .off
        t.usesFahrenheit = (tags[0xC9]?.uintLE ?? 0) == 1
        t.isDisplayOn = (tags[0xCA]?.uintLE ?? 0) != 0
        t.lightTimeoutMin = tags[0xCB]?.uintLE ?? 0
        t.solarPortStatus = PortStatus.fromInputOnly(tags[0xCD]?.uintLE ?? 0)
        t.dc12vAutoOn = (tags[0xF7]?.uintLE ?? 0) != 0
        if let f8 = tags[0xF8]?.typedPayload, let first = f8.first {
            t.dc12vSmartMode = (first == 2)
        }

        // Redact serial-bearing tag 0xC3 in raw diagnostics by default.
        t.rawTLVs = parsed.ordered.map { tlv in
            let tagHex = String(format: "%02x", tlv.tag)
            let valHex = tlv.tag == 0xC3 ? "<redacted>" : tlv.rawValue.hexString
            return TLVEntry(tag: tagHex, hex: valHex)
        }
        return t
    }
}
