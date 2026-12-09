import XCTest
import CryptoKit
@testable import SolixCore

final class SolixCoreTests: XCTestCase {

    // MARK: - Synthetic Mock Device Responder

    private struct MockC300Device {
        let serial = "AZV0000000000001"
        let macBytes = Data([0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
        let platform = "ESP32"
        let sdk = "0.0.0.3"
        let authMethod: UInt8 = 0x02
        let mtu: UInt16 = 253
        let bootstrapKeys = SolixSessionKeys(key: SolixConstants.bootstrapKey, nonce: SolixConstants.bootstrapNonce)
        var sessionKeys: SolixSessionKeys?
        var requiresButtonConfirmation = false

        mutating func respond(to clientFrame: Data) throws -> Data {
            let pkt = try SolixPacket.parse(clientFrame)
            XCTAssertTrue(pkt.isEncrypted)
            let isPostECDH = (pkt.msgType == 0x022 || pkt.msgType == 0x027)
            let decryptKeys = isPostECDH ? sessionKeys! : bootstrapKeys
            let pt = try SolixProtocolEngine.aesGCMDecrypt(pkt.payload, keys: decryptKeys)
            let parsed = try SolixTLV.parse(pt)

            let replyCmd: UInt16 = 0x4800 | pkt.msgType
            let replyPlain: Data
            let replyKeys: SolixSessionKeys

            switch pkt.msgType {
            case 0x001:
                replyPlain = Data([0x00]) + (try SolixTLV.encode([(0xA1, Data([0x01]))]))
                replyKeys = bootstrapKeys
            case 0x003:
                var mtuLE = mtu.littleEndian
                replyPlain = Data([0x00]) + (try SolixTLV.encode([
                    (0xA1, Data([0x02])),
                    (0xA2, Data(bytes: &mtuLE, count: 2)),
                    (0xA3, Data([0x44])),
                    (0xA4, Data([0x01])),
                    (0xA5, Data([authMethod]))
                ]))
                replyKeys = bootstrapKeys
            case 0x029:
                replyPlain = Data([0x00]) + (try SolixTLV.encode([
                    (0xA1, Data([0x03])),
                    (0xA2, Data(platform.utf8)),
                    (0xA3, Data(sdk.utf8)),
                    (0xA4, Data(serial.utf8)),
                    (0xA5, macBytes)
                ]))
                replyKeys = bootstrapKeys
            case 0x005:
                replyPlain = Data([0x00])
                replyKeys = bootstrapKeys
            case 0x021:
                let clientPubRaw = try XCTUnwrap(parsed.tags[0xA1]?.rawValue)
                let clientPub = try P256.KeyAgreement.PublicKey(rawRepresentation: clientPubRaw)
                let devPriv = P256.KeyAgreement.PrivateKey()
                let secret = try devPriv.sharedSecretFromKeyAgreement(with: clientPub)
                let secretBytes = secret.withUnsafeBytes { Data($0) }
                sessionKeys = SolixSessionKeys(
                    key: Data(secretBytes.prefix(16)),
                    nonce: Data(secretBytes.dropFirst(16).prefix(12))
                )
                replyPlain = Data([0x00]) + (try SolixTLV.encode([(0xA1, devPriv.publicKey.rawRepresentation)]))
                replyKeys = bootstrapKeys
            case 0x022:
                replyPlain = Data([0x00])
                replyKeys = sessionKeys!
            case 0x027:
                if requiresButtonConfirmation {
                    var windowLE = UInt16(30).littleEndian
                    replyPlain = Data([0x09]) + (try SolixTLV.encode([(0xA1, Data(bytes: &windowLE, count: 2))]))
                } else {
                    replyPlain = Data([0x00])
                }
                replyKeys = sessionKeys!
            default:
                XCTFail("Unexpected client msgType 0x\(String(format: "%03x", pkt.msgType))")
                return Data()
            }

            let ct = try SolixProtocolEngine.aesGCMEncrypt(replyPlain, keys: replyKeys)
            return try SolixPacket.build(pattern: SolixConstants.patternNegotiation, cmd: replyCmd, payload: ct)
        }

        func makeButtonGrantPush() throws -> Data {
            let ct = try SolixProtocolEngine.aesGCMEncrypt(Data([0x00]), keys: sessionKeys!)
            return try SolixPacket.build(pattern: Data([0x03, 0x01, 0x01]), cmd: 0x4827, payload: ct)
        }

        func makeTelemetryFrames(plainTLVs: Data, splitCount: Int = 2) throws -> [Data] {
            let ct = try SolixProtocolEngine.aesGCMEncrypt(plainTLVs, keys: sessionKeys!)
            if splitCount <= 1 {
                return [try SolixPacket.build(pattern: Data([0x03, 0x01, 0x0F]), cmd: 0x4405, payload: ct)]
            }
            let chunkSize = max(1, (ct.count + splitCount - 1) / splitCount)
            var frames: [Data] = []
            var offset = 0
            var index = 1
            while offset < ct.count {
                let end = min(ct.count, offset + chunkSize)
                let slice = Data(ct[offset..<end])
                let fragHeader = UInt8((index << 4) | splitCount)
                var payload = Data([fragHeader])
                payload.append(slice)
                frames.append(try SolixPacket.build(pattern: Data([0x03, 0x01, 0x0F]), cmd: 0xC405, payload: payload))
                offset = end
                index += 1
            }
            return frames
        }
    }

    private func runCompleteHandshake(
        engine: SolixProtocolEngine,
        device: inout MockC300Device
    ) throws {
        var outgoing = try engine.makeInitPacket()
        while !engine.isAuthorized {
            let reply = try device.respond(to: outgoing)
            let events = engine.handleIncomingNotification(reply)
            if events.contains(.authorized) {
                return
            }
            if let send = events.first(where: { if case .sendPacket = $0 { return true }; return false }),
               case .sendPacket(let nextPkt, _) = send {
                outgoing = nextPkt
            } else if events.contains(where: { if case .awaitingButtonConfirmation = $0 { return true }; return false }) {
                return
            } else {
                XCTFail("Handshake stalled with events: \(events)")
                return
            }
        }
    }

    // MARK: - Advertisement Parsing

    func testAdvertisementParsingV1AndV2AndInvalid() {
        // V1: 3-byte SKU "SYN", capability 0x04
        let v1 = Data(hexString: "ffff01aabbccddeeff00b10e53594e04")!
        let parsedV1 = SolixAdvertisementInfo.parse(manufacturerData: v1)
        XCTAssertEqual(parsedV1?.versionCode, 1)
        XCTAssertEqual(parsedV1?.macAddress, "aa:bb:cc:dd:ee:ff")
        XCTAssertEqual(parsedV1?.productCodeHex, "B10E")
        XCTAssertEqual(parsedV1?.sku, "SYN")
        XCTAssertEqual(parsedV1?.capability, 0x04)
        XCTAssertEqual(parsedV1?.supportsEncryptedECDH, true)

        // V2: 4-byte SKU "SYN2", no capability byte
        let v2 = Data(hexString: "ffff02aabbccddeeff01b10e53594e32")!
        let parsedV2 = SolixAdvertisementInfo.parse(manufacturerData: v2)
        XCTAssertEqual(parsedV2?.versionCode, 2)
        XCTAssertEqual(parsedV2?.sku, "SYN2")
        XCTAssertNil(parsedV2?.capability)
        XCTAssertEqual(parsedV2?.supportsEncryptedECDH, false)

        // Wrong company ID
        let wrongCompany = Data(hexString: "4c0001aabbccddeeff00b10e53594e04")!
        XCTAssertNil(SolixAdvertisementInfo.parse(manufacturerData: wrongCompany))

        // Unsupported version code
        let badVersion = Data(hexString: "ffff09aabbccddeeff00b10e53594e04")!
        XCTAssertNil(SolixAdvertisementInfo.parse(manufacturerData: badVersion))

        // Truncated
        XCTAssertNil(SolixAdvertisementInfo.parse(manufacturerData: Data([0xFF, 0xFF, 0x01, 0x02])))
    }

    // MARK: - Framing & TLV Validation

    func testPacketRejectsBadChecksumAndTrailingBytes() throws {
        let valid = try SolixPacket.build(pattern: SolixConstants.patternNegotiation, cmd: 0x4001, payload: Data([0x01, 0x02]))
        let parsed = try SolixPacket.parse(valid)
        XCTAssertEqual(parsed.cmd, 0x4001)
        XCTAssertEqual(parsed.payload, Data([0x01, 0x02]))

        // Corrupt checksum
        var badXor = valid
        badXor[badXor.count - 1] ^= 0xFF
        XCTAssertThrowsError(try SolixPacket.parse(badXor)) { err in
            XCTAssertEqual(err as? SolixProtocolError, .invalidFrame("XOR checksum mismatch"))
        }

        // Trailing garbage byte
        var trailing = valid
        trailing.append(0x00)
        XCTAssertThrowsError(try SolixPacket.parse(trailing))

        // Bad magic header
        var badMagic = valid
        badMagic[0] = 0xAA
        XCTAssertThrowsError(try SolixPacket.parse(badMagic))
    }

    func testTLVValidationRejectsTruncationAndOverflow() throws {
        // Truncated TLV value
        let truncated = Data([0xA1, 0x04, 0x01, 0x02])
        XCTAssertThrowsError(try SolixTLV.parse(truncated))

        // Oversized value (> 255 bytes)
        let huge = Data(repeating: 0xAA, count: 256)
        XCTAssertThrowsError(try SolixTLV.encode([(0xA1, huge)])) { err in
            XCTAssertEqual(err as? SolixProtocolError, .tlvValueTooLarge(tag: 0xA1, length: 256))
        }
    }

    // MARK: - Full Synthetic Handshake & Fail-Closed Authorization

    func testFullSyntheticECDHHandshakeAndButtonConfirmation() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_796_775_000)
        let engine = SolixProtocolEngine(clientToken: "11111111-2222-3333-4444-555555555555", clock: { fixedNow })
        var device = MockC300Device()
        device.requiresButtonConfirmation = true

        try runCompleteHandshake(engine: engine, device: &device)
        XCTAssertEqual(engine.stage, .awaitingAuth)
        XCTAssertFalse(engine.isAuthorized)
        XCTAssertEqual(engine.serialNumber, device.serial)
        XCTAssertEqual(engine.bleMAC, "aa:bb:cc:dd:ee:ff")
        XCTAssertEqual(engine.platformName, "ESP32")
        XCTAssertEqual(engine.deviceMTU, 253)

        // Commands must fail before authorization grant
        XCTAssertThrowsError(try engine.makeCommandPacket(.dcOutput(true))) { err in
            XCTAssertEqual(err as? SolixProtocolError, .notAuthorized)
        }

        // Physical button grant push authorizes the session
        let grant = try device.makeButtonGrantPush()
        let grantEvents = engine.handleIncomingNotification(grant)
        XCTAssertEqual(grantEvents, [.authorized])
        XCTAssertTrue(engine.isAuthorized)
    }

    func testAuthorizationFailsClosedOnOutOfOrderAndBootstrapFallback() throws {
        let engine = SolixProtocolEngine(clientToken: "11111111-2222-3333-4444-555555555555")
        _ = try engine.makeInitPacket()

        // 1. Out-of-order 4827 before ECDH must be rejected
        let bootstrapKeys = SolixSessionKeys(key: SolixConstants.bootstrapKey, nonce: SolixConstants.bootstrapNonce)
        let fake4827 = try SolixPacket.build(
            pattern: SolixConstants.patternNegotiation,
            cmd: 0x4827,
            payload: try SolixProtocolEngine.aesGCMEncrypt(Data([0x00]), keys: bootstrapKeys)
        )
        let ev1 = engine.handleIncomingNotification(fake4827)
        XCTAssertFalse(engine.isAuthorized)
        guard case .error(.unexpectedNegotiationStep) = ev1.first else {
            return XCTFail("Expected unexpectedNegotiationStep, got \(ev1)")
        }

        // 2. Telemetry encrypted under bootstrap key must NOT authorize
        let fakeTel = try SolixPacket.build(
            pattern: Data([0x03, 0x01, 0x0F]),
            cmd: 0x4405,
            payload: try SolixProtocolEngine.aesGCMEncrypt(Data([0xB7, 0x02, 0x01, 0x50]), keys: bootstrapKeys)
        )
        let ev2 = engine.handleIncomingNotification(fakeTel)
        XCTAssertFalse(engine.isAuthorized)
        guard case .error(.notAuthorized) = ev2.first else {
            return XCTFail("Expected notAuthorized, got \(ev2)")
        }

        // 3. Plaintext negotiation reply must be rejected
        let plain4801 = try SolixPacket.build(pattern: SolixConstants.patternNegotiation, cmd: 0x0801, payload: Data([0x00]))
        let ev3 = engine.handleIncomingNotification(plain4801)
        guard case .error(.invalidFrame) = ev3.first else {
            return XCTFail("Expected invalidFrame for unencrypted negotiation reply, got \(ev3)")
        }
    }

    func testTamperedGCMTagIsRejected() throws {
        let engine = SolixProtocolEngine(clientToken: "11111111-2222-3333-4444-555555555555")
        let initPkt = try engine.makeInitPacket()
        var device = MockC300Device()
        let reply4801 = try device.respond(to: initPkt)
        let parsed = try SolixPacket.parse(reply4801)
        var tamperedPayload = parsed.payload
        tamperedPayload[tamperedPayload.count - 1] ^= 0x01
        let tamperedFrame = try SolixPacket.build(pattern: parsed.pattern, cmd: parsed.cmd, payload: tamperedPayload)

        let events = engine.handleIncomingNotification(tamperedFrame)
        guard case .error(.cryptoFailure) = events.first else {
            return XCTFail("Expected cryptoFailure on tampered GCM tag, got \(events)")
        }
        XCTAssertEqual(engine.stage, .awaitingInitAck)
    }

    // MARK: - Commands, ACKs, Fragmentation & Telemetry

    func testCommandEncodingIncludesFETimestampAndNormalizesFragmentedACK() throws {
        let fixedNow = Date(timeIntervalSince1970: 1_796_775_000)
        let engine = SolixProtocolEngine(clientToken: "11111111-2222-3333-4444-555555555555", clock: { fixedNow })
        var device = MockC300Device()
        try runCompleteHandshake(engine: engine, device: &device)
        XCTAssertTrue(engine.isAuthorized)

        // Verify exact 14-byte command plaintext with 0xFE timestamp trailer
        let cmdFrame = try engine.makeCommandPacket(.dcOutput(true))
        let parsedCmd = try SolixPacket.parse(cmdFrame)
        XCTAssertEqual(parsedCmd.pattern, SolixConstants.patternCommand)
        XCTAssertEqual(parsedCmd.cmd, SolixConstants.cmdDCOutput)
        let decrypted = try SolixProtocolEngine.aesGCMDecrypt(parsedCmd.payload, keys: device.sessionKeys!)
        XCTAssertEqual(decrypted.hexString, "a10121a2020101fe0503589c186b")

        // Verify fragmented ACK (0xC84B) normalizes to 0x484B
        let ackCT = try SolixProtocolEngine.aesGCMEncrypt(Data([0x00]), keys: device.sessionKeys!)
        let fragAck = try SolixPacket.build(
            pattern: SolixConstants.patternCommand,
            cmd: 0xC84B,
            payload: Data([0x11]) + ackCT
        )
        let ackEvents = engine.handleIncomingNotification(fragAck)
        XCTAssertEqual(ackEvents, [.commandAck(cmd: 0x484B, status: 0x00)])

        // Verify ACK missing status byte fails closed
        let noStatusCT = try SolixProtocolEngine.aesGCMEncrypt(Data([0xA1, 0x01, 0x00]), keys: device.sessionKeys!)
        let badAck = try SolixPacket.build(pattern: SolixConstants.patternCommand, cmd: 0x484B, payload: noStatusCT)
        let badEvents = engine.handleIncomingNotification(badAck)
        guard case .error(.missingStatusByte(0x484B)) = badEvents.first else {
            return XCTFail("Expected missingStatusByte, got \(badEvents)")
        }
    }

    func testFragmentedTelemetryDecodingAndPIIRedaction() throws {
        var now = Date(timeIntervalSince1970: 1_796_775_000)
        let engine = SolixProtocolEngine(clientToken: "11111111-2222-3333-4444-555555555555", clock: { now })
        var device = MockC300Device()
        try runCompleteHandshake(engine: engine, device: &device)

        let plain = try SolixTLV.encode([
            (0xA3, Data([0x02, 0x47, 0x00])), // 7.1h
            (0xA5, Data([0x02, 0x41, 0x00])), // USB-C2 65W
            (0xA6, Data([0x02, 0x19, 0x00])), // USB-C3 25W
            (0xAC, Data([0x02, 0x41, 0x00])), // Total IN 65W
            (0xAD, Data([0x02, 0x19, 0x00])), // Total OUT 25W
            (0xAF, Data([0x02, 0x02, 0x3A])), // 14850 mAh
            (0xB0, Data([0x02, 0x8A, 0x00])), // FW 1.3.8
            (0xB5, Data([0x01, UInt8(bitPattern: -5)])), // -5 C
            (0xB6, Data([0x01, 0x02])),       // Charging
            (0xB7, Data([0x01, 0x54])),       // 84%
            (0xB8, Data([0x01, 0x64])),       // 100% health
            (0xBA, Data([0x01, 0x02])),       // USB-C2 Input
            (0xBB, Data([0x01, 0x01])),       // USB-C3 Output
            (0xBF, Data([0x01, 0x01])),       // Car Socket ON
            (0xC1, Data([0x01, 0x0A])),       // USB-C3 overload
            (0xC3, Data([0x04]) + Data(device.serial.utf8)),
            (0xC7, Data([0x01, 0x03])),       // Brightness High
            (0xC8, Data([0x01, 0x02])),       // Light Med
            (0xC9, Data([0x01, 0x01])),       // Fahrenheit
            (0xCA, Data([0x01, 0x01])),       // Display ON
            (0xCD, Data([0x01, 0x01])),       // Solar Input
            (0xF7, Data([0x01, 0x01, 0x00, 0x00, 0x00])), // 12V auto-on
            (0xF8, Data([0x04, 0x02, 0x00, 0x00]))        // 12V Smart mode
        ])

        let frames = try device.makeTelemetryFrames(plainTLVs: plain, splitCount: 3)
        XCTAssertEqual(frames.count, 3)

        let e1 = engine.handleIncomingNotification(frames[0])
        let e2 = engine.handleIncomingNotification(frames[1])
        XCTAssertEqual(e1.count, 1)
        XCTAssertEqual(e2.count, 1)

        let e3 = engine.handleIncomingNotification(frames[2])
        guard case .telemetry(let t) = e3.first else {
            return XCTFail("Expected telemetry after final fragment, got \(e3)")
        }
        XCTAssertEqual(t.batteryPercentage, 84)
        XCTAssertEqual(t.batteryHealth, 100)
        XCTAssertEqual(t.temperatureC, -5)
        XCTAssertEqual(t.formattedTemperature, "23°F")
        XCTAssertEqual(t.chargingStatus, .charging)
        XCTAssertEqual(t.usbC2Watts, 65)
        XCTAssertEqual(t.usbC2Status, .input)
        XCTAssertEqual(t.usbC3Watts, 25)
        XCTAssertEqual(t.usbC3Status, .output)
        XCTAssertEqual(t.dcOutputStatus, .output)
        XCTAssertEqual(t.solarPortStatus, .input)
        XCTAssertEqual(t.overload, .usbC3)
        XCTAssertEqual(t.displayBrightness, .high)
        XCTAssertEqual(t.lightMode, .medium)
        XCTAssertTrue(t.dc12vSmartMode)
        XCTAssertEqual(t.firmwareMain, "1.3.8")

        // Raw TLV 0xC3 and default status report must redact serial/MAC
        XCTAssertEqual(t.rawTLVs.first(where: { $0.tag == "c3" })?.hex, "<redacted>")
        let report = t.formattedTextReport(deviceName: "Anker SOLIX C300 DC", rssi: -40)
        XCTAssertFalse(report.contains(device.serial))

        // Out-of-order fragment resets cleanly and reports an error
        let ooo = engine.handleIncomingNotification(frames[1])
        guard case .error(.invalidFrame) = ooo.first else {
            return XCTFail("Expected invalidFrame on missing fragment 1, got \(ooo)")
        }

        // Expired fragment buffer prunes cleanly
        _ = engine.handleIncomingNotification(frames[0])
        now = now.addingTimeInterval(SolixConstants.fragmentTTLSeconds + 1)
        let expired = engine.handleIncomingNotification(frames[1])
        guard case .error(.invalidFrame) = expired.first else {
            return XCTFail("Expected invalidFrame after fragment TTL expiry, got \(expired)")
        }
    }

    func testConfirmedCommandUpdatesTelemetryState() {
        var t = SolixTelemetry()
        t.isDisplayOn = false
        t.displayBrightness = .low
        t.dcOutputStatus = .notConnected
        t.lightMode = .off

        let t1 = t.applyingConfirmed(.dcOutput(true))
        XCTAssertEqual(t1.dcOutputStatus, .output)
        XCTAssertTrue(t1.isDisplayOn)

        let t2 = t1.applyingConfirmed(.displayPower(false))
        XCTAssertFalse(t2.isDisplayOn)

        let t3 = t2.applyingConfirmed(.displayBrightness(.high))
        XCTAssertTrue(t3.isDisplayOn)
        XCTAssertEqual(t3.displayBrightness, .high)

        let t4 = t3.applyingConfirmed(.lightMode(.medium))
        XCTAssertEqual(t4.lightMode, .medium)
    }
}
