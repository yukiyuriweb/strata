import Foundation
import zlib

public enum NBTError: Error, LocalizedError {
    case unexpectedEOF
    case invalidTagType(UInt8)
    case invalidUTF8
    case decompressionFailed(Int32)
    case rootNotCompound

    public var errorDescription: String? {
        switch self {
        case .unexpectedEOF: return "Unexpected end of NBT data"
        case .invalidTagType(let t): return "Invalid NBT tag type: \(t)"
        case .invalidUTF8: return "Invalid UTF-8 string in NBT"
        case .decompressionFailed(let code): return "Zlib/GZip decompression failed (\(code))"
        case .rootNotCompound: return "NBT root tag is not a compound"
        }
    }
}

public enum NBTTag: Sendable {
    case byte(Int8)
    case short(Int16)
    case int(Int32)
    case long(Int64)
    case float(Float)
    case double(Double)
    case byteArray([Int8])
    case string(String)
    case list([NBTTag])
    case compound([String: NBTTag])
    case intArray([Int32])
    case longArray([Int64])

    public subscript(key: String) -> NBTTag? {
        guard case .compound(let dict) = self else { return nil }
        return dict[key]
    }

    public var compoundValue: [String: NBTTag]? {
        if case .compound(let d) = self { return d }
        return nil
    }

    public var listValue: [NBTTag]? {
        if case .list(let l) = self { return l }
        return nil
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var int64Value: Int64? {
        switch self {
        case .long(let v): return v
        case .int(let v): return Int64(v)
        case .short(let v): return Int64(v)
        case .byte(let v): return Int64(v)
        default: return nil
        }
    }

    public var int32Value: Int32? {
        switch self {
        case .int(let v): return v
        case .short(let v): return Int32(v)
        case .byte(let v): return Int32(v)
        default: return nil
        }
    }

    public var longArrayValue: [Int64]? {
        if case .longArray(let arr) = self { return arr }
        return nil
    }
}

public enum ZlibCodec {
    /// Decompresses either Zlib or GZip formatted data using libz auto-detection (windowBits = 15 + 32).
    public static func decompress(_ data: Data) throws -> Data {
        if data.isEmpty { return Data() }
        var stream = z_stream()
        let initStatus = inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else {
            throw NBTError.decompressionFailed(initStatus)
        }
        defer { inflateEnd(&stream) }

        var output = Data()
        output.reserveCapacity(max(data.count * 4, 4096))
        let chunkSize = 16384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        var status: Int32 = Z_OK
        try data.withUnsafeBytes { rawInput in
            guard let base = rawInput.bindMemory(to: Bytef.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer(mutating: base)
            stream.avail_in = uInt(data.count)

            repeat {
                let produced: Int = buffer.withUnsafeMutableBytes { rawOut in
                    let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress!
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(contentsOf: buffer[0..<produced])
                }
            } while status == Z_OK

            if status != Z_STREAM_END {
                throw NBTError.decompressionFailed(status)
            }
        }
        return output
    }

    /// Compresses data in Zlib format (primarily used for unit tests and sample world generation).
    public static func compressZlib(_ data: Data) throws -> Data {
        var stream = z_stream()
        let initStatus = deflateInit_(&stream, Z_DEFAULT_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else {
            throw NBTError.decompressionFailed(initStatus)
        }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        var status: Int32 = Z_OK
        data.withUnsafeBytes { rawInput in
            if let base = rawInput.bindMemory(to: Bytef.self).baseAddress {
                stream.next_in = UnsafeMutablePointer(mutating: base)
            }
            stream.avail_in = uInt(data.count)

            repeat {
                let produced: Int = buffer.withUnsafeMutableBytes { rawOut in
                    stream.next_out = rawOut.bindMemory(to: Bytef.self).baseAddress!
                    stream.avail_out = uInt(chunkSize)
                    status = deflate(&stream, Z_FINISH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(contentsOf: buffer[0..<produced])
                }
            } while status == Z_OK
        }
        guard status == Z_STREAM_END else {
            throw NBTError.decompressionFailed(status)
        }
        return output
    }
}

public enum NBTParser {
    /// Parses a binary NBT payload (automatically decompressing GZip or Zlib if detected).
    public static func parse(_ raw: Data) throws -> NBTTag {
        let bytes: Data
        if raw.count >= 2 && ((raw[0] == 0x1F && raw[1] == 0x8B) || raw[0] == 0x78) {
            bytes = try ZlibCodec.decompress(raw)
        } else {
            bytes = raw
        }

        return try bytes.withUnsafeBytes { rawBuf in
            let buf = rawBuf.bindMemory(to: UInt8.self)
            var cursor = Cursor(buf: buf)
            let rootType = try cursor.readUInt8()
            guard rootType == 10 else {
                throw NBTError.rootNotCompound
            }
            _ = try cursor.readString() // Root name (usually empty)
            return try cursor.readPayload(tagType: 10)
        }
    }

    private struct Cursor {
        let buf: UnsafeBufferPointer<UInt8>
        var offset: Int = 0

        mutating func readUInt8() throws -> UInt8 {
            guard offset < buf.count else { throw NBTError.unexpectedEOF }
            let value = buf[offset]
            offset += 1
            return value
        }

        mutating func readInt16() throws -> Int16 {
            guard offset + 2 <= buf.count else { throw NBTError.unexpectedEOF }
            let hi = UInt16(buf[offset])
            let lo = UInt16(buf[offset + 1])
            offset += 2
            return Int16(bitPattern: (hi << 8) | lo)
        }

        mutating func readInt32() throws -> Int32 {
            guard offset + 4 <= buf.count else { throw NBTError.unexpectedEOF }
            let b0 = UInt32(buf[offset]) << 24
            let b1 = UInt32(buf[offset + 1]) << 16
            let b2 = UInt32(buf[offset + 2]) << 8
            let b3 = UInt32(buf[offset + 3])
            offset += 4
            return Int32(bitPattern: b0 | b1 | b2 | b3)
        }

        mutating func readInt64() throws -> Int64 {
            guard offset + 8 <= buf.count else { throw NBTError.unexpectedEOF }
            var value: UInt64 = 0
            for i in 0..<8 {
                value = (value << 8) | UInt64(buf[offset + i])
            }
            offset += 8
            return Int64(bitPattern: value)
        }

        mutating func readString() throws -> String {
            let length = Int(UInt16(bitPattern: try readInt16()))
            guard offset + length <= buf.count else { throw NBTError.unexpectedEOF }
            let slice = buf[offset..<(offset + length)]
            offset += length
            guard let str = String(bytes: slice, encoding: .utf8) else {
                throw NBTError.invalidUTF8
            }
            return str
        }

        mutating func readPayload(tagType: UInt8) throws -> NBTTag {
            switch tagType {
            case 1:
                return .byte(Int8(bitPattern: try readUInt8()))
            case 2:
                return .short(try readInt16())
            case 3:
                return .int(try readInt32())
            case 4:
                return .long(try readInt64())
            case 5:
                return .float(Float(bitPattern: UInt32(bitPattern: try readInt32())))
            case 6:
                return .double(Double(bitPattern: UInt64(bitPattern: try readInt64())))
            case 7:
                let count = Int(try readInt32())
                guard count >= 0, offset + count <= buf.count else { throw NBTError.unexpectedEOF }
                var arr = [Int8]()
                arr.reserveCapacity(count)
                for i in 0..<count {
                    arr.append(Int8(bitPattern: buf[offset + i]))
                }
                offset += count
                return .byteArray(arr)
            case 8:
                return .string(try readString())
            case 9:
                let elemType = try readUInt8()
                let count = Int(try readInt32())
                guard count >= 0 else { throw NBTError.unexpectedEOF }
                var items = [NBTTag]()
                items.reserveCapacity(count)
                for _ in 0..<count {
                    items.append(try readPayload(tagType: elemType))
                }
                return .list(items)
            case 10:
                var dict = [String: NBTTag]()
                while true {
                    let childType = try readUInt8()
                    if childType == 0 { break }
                    let name = try readString()
                    dict[name] = try readPayload(tagType: childType)
                }
                return .compound(dict)
            case 11:
                let count = Int(try readInt32())
                guard count >= 0, offset + count * 4 <= buf.count else { throw NBTError.unexpectedEOF }
                var arr = [Int32]()
                arr.reserveCapacity(count)
                for _ in 0..<count {
                    arr.append(try readInt32())
                }
                return .intArray(arr)
            case 12:
                let count = Int(try readInt32())
                guard count >= 0, offset + count * 8 <= buf.count else { throw NBTError.unexpectedEOF }
                var arr = [Int64]()
                arr.reserveCapacity(count)
                for _ in 0..<count {
                    arr.append(try readInt64())
                }
                return .longArray(arr)
            default:
                throw NBTError.invalidTagType(tagType)
            }
        }
    }
}
