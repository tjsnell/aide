import Foundation
import Compression

/// Minimal read-only ZIP reader for Office files (.xlsx): stored and deflated entries, no ZIP64 or encryption.
/// Treats the archive as untrusted: every offset is bounds-checked and entry sizes are capped.
public struct ZipArchive: Sendable {
    public enum ZipError: Error, Equatable, LocalizedError {
        case notAZip
        case unsupported(String)
        case corrupt(String)
        case missingEntry(String)
        case tooLarge(String)

        public var errorDescription: String? {
            switch self {
            case .notAZip: return "The file isn’t a ZIP archive."
            case .unsupported(let what): return "The archive uses an unsupported feature (\(what))."
            case .corrupt(let what): return "The archive is damaged (\(what))."
            case .missingEntry(let name): return "The archive has no “\(name)”."
            case .tooLarge(let name): return "“\(name)” in the archive is too large to open."
            }
        }
    }

    struct Entry: Sendable {
        var method: UInt16
        var flags: UInt16
        var crc: UInt32
        var compressedSize: Int
        var uncompressedSize: Int
        var localHeaderOffset: Int
    }

    /// Largest single entry that will be inflated.
    public static let maxEntrySize = 256 * 1024 * 1024

    private let data: Data
    private let entries: [String: Entry]

    public var entryNames: [String] { entries.keys.sorted() }

    public init(data: Data) throws {
        self.data = data
        guard data.count >= 22 else { throw ZipError.notAZip }
        // End of central directory: last record with the signature, within the max comment length.
        let searchStart = max(0, data.count - 22 - 65_535)
        var eocd: Int?
        var i = data.count - 22
        while i >= searchStart {
            if data.u32(at: i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard let eocd else { throw ZipError.notAZip }
        guard let count = data.u16(at: eocd + 10), let cdSize = data.u32(at: eocd + 12),
              let cdOffset = data.u32(at: eocd + 16) else { throw ZipError.corrupt("directory") }
        if count == 0xFFFF || cdOffset == 0xFFFF_FFFF { throw ZipError.unsupported("ZIP64") }
        guard Int(cdOffset) + Int(cdSize) <= data.count else { throw ZipError.corrupt("directory bounds") }

        var entries: [String: Entry] = [:]
        var p = Int(cdOffset)
        for _ in 0..<Int(count) {
            guard data.u32(at: p) == 0x0201_4B50,
                  let flags = data.u16(at: p + 8), let method = data.u16(at: p + 10), let crc = data.u32(at: p + 16),
                  let compressed = data.u32(at: p + 20), let uncompressed = data.u32(at: p + 24),
                  let nameLength = data.u16(at: p + 28), let extraLength = data.u16(at: p + 30),
                  let commentLength = data.u16(at: p + 32), let localOffset = data.u32(at: p + 42),
                  p + 46 + Int(nameLength) <= data.count
            else { throw ZipError.corrupt("directory entry") }
            if compressed == 0xFFFF_FFFF || uncompressed == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                throw ZipError.unsupported("ZIP64")
            }
            let nameData = data.subdata(in: (data.startIndex + p + 46)..<(data.startIndex + p + 46 + Int(nameLength)))
            let name = String(decoding: nameData, as: UTF8.self)
            entries[name] = Entry(method: method, flags: flags, crc: crc, compressedSize: Int(compressed),
                                  uncompressedSize: Int(uncompressed), localHeaderOffset: Int(localOffset))
            p += 46 + Int(nameLength) + Int(extraLength) + Int(commentLength)
        }
        self.entries = entries
    }

    public func contains(_ name: String) -> Bool { entries[name] != nil }

    /// The entry's bytes, inflated.
    public func read(_ name: String) throws -> Data {
        guard let entry = entries[name] else { throw ZipError.missingEntry(name) }
        if entry.flags & 0x1 != 0 { throw ZipError.unsupported("encryption") }
        guard entry.uncompressedSize <= Self.maxEntrySize else { throw ZipError.tooLarge(name) }
        let h = entry.localHeaderOffset
        guard data.u32(at: h) == 0x0403_4B50, let nameLength = data.u16(at: h + 26),
              let extraLength = data.u16(at: h + 28) else { throw ZipError.corrupt("local header") }
        let start = h + 30 + Int(nameLength) + Int(extraLength)
        guard start >= 0, start + entry.compressedSize <= data.count else { throw ZipError.corrupt("entry bounds") }
        let compressed = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + entry.compressedSize))
        let contents: Data
        switch entry.method {
        case 0:
            contents = compressed
        case 8:
            contents = try Self.inflate(compressed, expectedSize: entry.uncompressedSize, name: name)
        default:
            throw ZipError.unsupported("compression method \(entry.method)")
        }
        guard contents.count == entry.uncompressedSize, Self.crc32(contents) == entry.crc else {
            throw ZipError.corrupt("“\(name)” failed its checksum")
        }
        return contents
    }

    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    /// CRC-32 (IEEE), as stored in ZIP headers.
    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { bytes in
            for b in bytes { crc = crcTable[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func inflate(_ input: Data, expectedSize: Int, name: String) throws -> Data {
        if expectedSize == 0 { return Data() }
        var output = Data(count: expectedSize)
        let written = output.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) -> Int in
            input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let dst = out.bindMemory(to: UInt8.self).baseAddress,
                      let source = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                // COMPRESSION_ZLIB is raw DEFLATE (RFC 1951), which is what ZIP stores.
                return compression_decode_buffer(dst, expectedSize, source, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { throw ZipError.corrupt("“\(name)” didn’t decompress") }
        return output
    }
}

extension Data {
    func u16(at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= count else { return nil }
        let i = startIndex + offset
        return UInt16(self[i]) | UInt16(self[i + 1]) << 8
    }

    func u32(at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        let i = startIndex + offset
        return UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }
}
