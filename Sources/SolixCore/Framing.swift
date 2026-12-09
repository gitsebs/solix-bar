import Foundation

public struct SolixPacket: Equatable, Sendable {
    public let pattern: Data
    public let cmd: UInt16
    public let payload: Data

    public init(pattern: Data, cmd: UInt16, payload: Data) {
        self.pattern = Data(pattern)
        self.cmd = cmd
        self.payload = Data(payload)
    }

    public var channel: UInt8 { pattern.count >= 3 ? pattern[2] : 0 }
    public var composer: UInt8 { pattern.count >= 2 ? pattern[1] : 0 }
    public var isFragmented: Bool { (cmd & 0x8000) != 0 }
    public var isEncrypted: Bool { (cmd & 0x4000) != 0 }
    public var msgType: UInt16 { cmd & 0x0FFF }
    public var normalizedCmd: UInt16 { cmd & 0x7FFF }

    public static func build(pattern: Data, cmd: UInt16, payload: Data) throws -> Data {
        guard pattern.count == 3 else {
            throw SolixProtocolError.invalidFrame("Pattern must be 3 bytes")
        }
        let total = 10 + payload.count
        guard total <= Int(UInt16.max) else {
            throw SolixProtocolError.payloadTooLarge(payload.count)
        }
        let totalLen = UInt16(total)
        var frame = Data(capacity: total)
        frame.append(contentsOf: [0xFF, 0x09])
        frame.append(UInt8(totalLen & 0xFF))
        frame.append(UInt8((totalLen >> 8) & 0xFF))
        frame.append(pattern)
        frame.append(UInt8((cmd >> 8) & 0xFF))
        frame.append(UInt8(cmd & 0xFF))
        frame.append(payload)
        var xor: UInt8 = 0
        for b in frame { xor ^= b }
        frame.append(xor)
        return frame
    }

    public static func parse(_ raw: Data) throws -> SolixPacket {
        let data = Data(raw)
        guard data.count >= 10 else {
            throw SolixProtocolError.invalidFrame("Frame shorter than 10 bytes (\(data.count))")
        }
        guard data[0] == 0xFF && data[1] == 0x09 else {
            throw SolixProtocolError.invalidFrame("Invalid magic header")
        }
        let declaredLen = Int(UInt16(data[2]) | (UInt16(data[3]) << 8))
        guard declaredLen >= 10 else {
            throw SolixProtocolError.invalidFrame("Declared length \(declaredLen) below header size")
        }
        guard data.count == declaredLen else {
            throw SolixProtocolError.invalidFrame("Frame size \(data.count) does not match declared length \(declaredLen)")
        }

        var xor: UInt8 = 0
        for i in 0..<(declaredLen - 1) { xor ^= data[i] }
        guard xor == data[declaredLen - 1] else {
            throw SolixProtocolError.invalidFrame("XOR checksum mismatch")
        }

        let pattern = Data(data[4..<7])
        let cmd = (UInt16(data[7]) << 8) | UInt16(data[8])
        let payload = Data(data[9..<(declaredLen - 1)])
        return SolixPacket(pattern: pattern, cmd: cmd, payload: payload)
    }
}

public struct SolixTLV: Equatable, Sendable {
    public let tag: UInt8
    public let rawValue: Data

    public init(tag: UInt8, rawValue: Data) {
        self.tag = tag
        self.rawValue = Data(rawValue)
    }

    // Telemetry TLVs with length > 1 carry a 1-byte type prefix before the value bytes.
    public var typedPayload: Data {
        rawValue.count > 1 ? Data(rawValue.dropFirst(1)) : Data(rawValue)
    }

    public var uintLE: Int {
        let d = typedPayload
        var result = 0
        for (i, b) in d.enumerated() where i < 8 {
            result |= Int(b) << (8 * i)
        }
        return result
    }

    public var signedInt8: Int {
        guard let first = typedPayload.first else { return 0 }
        return Int(Int8(bitPattern: first))
    }

    public var rawUInt16LE: UInt16? {
        guard rawValue.count >= 2 else { return nil }
        return UInt16(rawValue[0]) | (UInt16(rawValue[1]) << 8)
    }

    public var rawUInt8: UInt8? {
        rawValue.first
    }

    public var typedASCII: String {
        String(bytes: typedPayload, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters) ?? ""
    }

    public var rawASCII: String {
        String(bytes: rawValue, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters) ?? ""
    }

    public static func encode(_ items: [(UInt8, Data)]) throws -> Data {
        var out = Data()
        for (tag, val) in items {
            guard val.count <= Int(UInt8.max) else {
                throw SolixProtocolError.tlvValueTooLarge(tag: tag, length: val.count)
            }
            out.append(tag)
            out.append(UInt8(val.count))
            out.append(val)
        }
        return out
    }

    // Anker reply payloads begin with a 1-byte status (< 0xA1); TLV tags start at 0xA1.
    public static func parse(_ raw: Data) throws -> (status: UInt8?, tags: [UInt8: SolixTLV], ordered: [SolixTLV]) {
        let data = Data(raw)
        var idx = 0
        var status: UInt8? = nil
        if idx < data.count && data[idx] < 0xA1 {
            status = data[idx]
            idx += 1
        }
        var dict: [UInt8: SolixTLV] = [:]
        var ordered: [SolixTLV] = []
        while idx < data.count {
            guard idx + 2 <= data.count else {
                throw SolixProtocolError.invalidTLV("Truncated TLV header at offset \(idx)")
            }
            let tag = data[idx]
            let len = Int(data[idx + 1])
            idx += 2
            guard idx + len <= data.count else {
                throw SolixProtocolError.invalidTLV("Truncated TLV value for tag 0x\(String(format: "%02x", tag))")
            }
            let val = Data(data[idx..<(idx + len)])
            let tlv = SolixTLV(tag: tag, rawValue: val)
            dict[tag] = tlv
            ordered.append(tlv)
            idx += len
        }
        return (status, dict, ordered)
    }
}

public struct FragmentReassembler: Sendable {
    private struct Buffer: Sendable {
        let total: Int
        let startedAt: Date
        var totalBytes: Int
        var chunks: [Data]
    }

    private var buffers: [Data: Buffer] = [:]

    public init() {}

    public mutating func reset() {
        buffers.removeAll()
    }

    /// Consumes a fragmented packet payload (`[index<<4 | total][data...]`).
    /// Returns the reassembled payload once all 1-based fragments arrive, or `nil` while buffering / on reset.
    public mutating func append(packet: SolixPacket, now: Date = Date()) -> Result<Data?, SolixProtocolError> {
        pruneExpired(now: now)

        guard let headerByte = packet.payload.first else {
            return .failure(.invalidFrame("Empty fragmented payload"))
        }
        let fragIndex = Int((headerByte >> 4) & 0x0F)
        let fragTotal = Int(headerByte & 0x0F)
        guard fragTotal >= 1, fragTotal <= SolixConstants.maxFragments, fragIndex >= 1, fragIndex <= fragTotal else {
            return .failure(.invalidFrame("Invalid fragment header \(fragIndex)/\(fragTotal)"))
        }

        let fragData = Data(packet.payload.dropFirst(1))
        var key = Data(packet.pattern)
        key.append(UInt8((packet.cmd >> 8) & 0xFF))
        key.append(UInt8(packet.cmd & 0xFF))

        if fragIndex == 1 {
            if fragData.count > SolixConstants.maxReassembledBytes {
                buffers.removeValue(forKey: key)
                return .failure(.payloadTooLarge(fragData.count))
            }
            if fragTotal == 1 {
                buffers.removeValue(forKey: key)
                return .success(fragData)
            }
            buffers[key] = Buffer(total: fragTotal, startedAt: now, totalBytes: fragData.count, chunks: [fragData])
            return .success(nil)
        }

        guard var buf = buffers[key] else {
            return .failure(.invalidFrame("Unexpected fragment \(fragIndex)/\(fragTotal) without fragment 1"))
        }
        guard buf.total == fragTotal, fragIndex == buf.chunks.count + 1 else {
            buffers.removeValue(forKey: key)
            return .failure(.invalidFrame("Out-of-order or mismatched fragment \(fragIndex)/\(fragTotal)"))
        }
        let newSize = buf.totalBytes + fragData.count
        guard newSize <= SolixConstants.maxReassembledBytes else {
            buffers.removeValue(forKey: key)
            return .failure(.payloadTooLarge(newSize))
        }

        buf.chunks.append(fragData)
        buf.totalBytes = newSize

        if buf.chunks.count < buf.total {
            buffers[key] = buf
            return .success(nil)
        }

        buffers.removeValue(forKey: key)
        var combined = Data(capacity: buf.totalBytes)
        for chunk in buf.chunks { combined.append(chunk) }
        return .success(combined)
    }

    private mutating func pruneExpired(now: Date) {
        buffers = buffers.filter { now.timeIntervalSince($0.value.startedAt) <= SolixConstants.fragmentTTLSeconds }
    }
}
