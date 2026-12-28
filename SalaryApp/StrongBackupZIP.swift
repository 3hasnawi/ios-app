import Foundation
import zlib

/// Export-only ZIP writer. ZIPFoundation's Apple encoder has a fixed level.
/// Use raw DEFLATE, bounded buffers and deterministic headers for resumable uploads.
nonisolated final class StrongBackupZIP {
    private let file: FileHandle
    private var directory = Data()
    private var count: UInt64 = 0
    private var names = Set<String>()
    private let max32 = UInt64(UInt32.max)
    private let bufferSize = 256 * 1024

    private init(_ file: FileHandle) { self.file = file }

    static func create(at url: URL, write: (StrongBackupZIP) throws -> Void) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            let zip = StrongBackupZIP(handle)
            try write(zip)
            try Task.checkCancellation()
            try zip.finish()
            try handle.synchronize()
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private func extra(_ values: [UInt64]) -> Data {
        var data = Data()
        if !values.isEmpty {
            data.word(1); data.word(UInt16(values.count * 8))
            for value in values { data.wide(value) }
        }
        return data
    }

    func add(_ path: String, size: UInt64, read: ((_ consume: (Data) throws -> Void) throws -> Void)) throws {
        try Task.checkCancellation()
        let name = Data(path.utf8)
        guard !name.isEmpty, name.count <= 4096, names.insert(path).inserted,
              size <= UInt64(Int64.max) else { throw CheckedArchive.Failure.invalid }
        let start = try file.offset()
        // Reserve both sizes before streaming if even worst-case DEFLATE could exceed ZIP32.
        let large = size >= 4_000_000_000
        let version: UInt16 = large || start >= max32 ? 45 : 20
        let headerSize = 30 + name.count + (large ? 20 : 0)
        try file.write(contentsOf: Data(count: headerSize))
        var crc: uLong = 0
        var length: UInt64 = 0
        var stream = z_stream()
        let output = UnsafeMutablePointer<Bytef>.allocate(capacity: bufferSize)
        defer { output.deallocate() }
        try withUnsafeMutablePointer(to: &stream) { s in
            guard deflateInit2_(s, Z_BEST_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY,
                                ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw CheckedArchive.Failure.invalid
            }
            defer { deflateEnd(s) }
            func pump(_ flush: Int32) throws {
                repeat {
                    try Task.checkCancellation()
                    s.pointee.next_out = output
                    s.pointee.avail_out = uInt(bufferSize)
                    let result = deflate(s, flush)
                    guard result == Z_OK || result == Z_STREAM_END else { throw CheckedArchive.Failure.invalid }
                    let produced = bufferSize - Int(s.pointee.avail_out)
                    if produced > 0 {
                        try autoreleasepool { try file.write(contentsOf: Data(bytes: output, count: produced)) }
                    }
                    if result == Z_STREAM_END { return }
                } while flush == Z_FINISH || s.pointee.avail_in > 0
            }
            try read { data in
                if data.isEmpty { return }
                guard data.count <= UInt32.max, UInt64(data.count) <= size - length else { throw CheckedArchive.Failure.invalid }
                length += UInt64(data.count)
                try data.withUnsafeBytes { raw in
                    let bytes = raw.bindMemory(to: Bytef.self).baseAddress!
                    crc = crc32(crc, bytes, uInt(data.count))
                    s.pointee.next_in = UnsafeMutablePointer(mutating: bytes)
                    s.pointee.avail_in = uInt(data.count)
                    defer { s.pointee.next_in = nil }
                    try pump(Z_NO_FLUSH)
                }
            }
            guard length == size else { throw CheckedArchive.Failure.invalid }
            try pump(Z_FINISH)
        }
        let end = try file.offset()
        let packed = end - start - UInt64(headerSize)
        guard large || packed < max32 else { throw CheckedArchive.Failure.tooLarge }
        let sizes = large ? [size, packed] : []
        let localExtra = extra(sizes)
        let centralExtra = extra(sizes + (start >= max32 ? [start] : []))
        var common = Data()
        common.word(version); common.word(0x800); common.word(8)
        common.word(0); common.word(0x21) // 1980-01-01
        common.dword(UInt32(crc)); common.dword(large ? .max : UInt32(packed))
        common.dword(large ? .max : UInt32(size)); common.word(UInt16(name.count))
        var header = Data()
        header.dword(0x04034b50); header.append(common); header.word(UInt16(localExtra.count))
        header.append(name); header.append(localExtra)
        try file.seek(toOffset: start)
        try file.write(contentsOf: header)
        try file.seek(toOffset: end)
        directory.dword(0x02014b50); directory.word(version); directory.append(common)
        directory.word(UInt16(centralExtra.count)); directory.word(0); directory.word(0)
        directory.word(0); directory.dword(0); directory.dword(UInt32(clamping: start))
        directory.append(name); directory.append(centralExtra)
        count += 1
    }

    private func finish() throws {
        let start = try file.offset()
        let bytes = UInt64(directory.count)
        try file.write(contentsOf: directory)
        var tail = Data()
        if count >= UInt16.max || start >= max32 || bytes >= max32 {
            tail.dword(0x06064b50); tail.wide(44); tail.word(45); tail.word(45)
            tail.dword(0); tail.dword(0); tail.wide(count); tail.wide(count)
            tail.wide(bytes); tail.wide(start)
            tail.dword(0x07064b50); tail.dword(0); tail.wide(start + bytes); tail.dword(1)
        }
        tail.dword(0x06054b50); tail.dword(0); tail.word(UInt16(clamping: count))
        tail.word(UInt16(clamping: count)); tail.dword(UInt32(clamping: bytes))
        tail.dword(UInt32(clamping: start)); tail.word(0)
        try file.write(contentsOf: tail)
    }
}

private extension Data {
    nonisolated mutating func word(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value)); append(UInt8(value >> 8))
    }
    nonisolated mutating func dword(_ value: UInt32) {
        word(UInt16(truncatingIfNeeded: value)); word(UInt16(value >> 16))
    }
    nonisolated mutating func wide(_ value: UInt64) {
        dword(UInt32(truncatingIfNeeded: value)); dword(UInt32(value >> 32))
    }
}
