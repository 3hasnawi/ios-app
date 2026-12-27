import Foundation

/// يقرأ JSONL على دفعات دون تحميل الملف كله. الأسطر الفارغة تُتجاهل مثل القارئ السابق.
enum BackupLineReader {
    // Long-running export tasks may have no autorelease drain until the entire archive is verified.
    nonisolated static func chunk(from file: FileHandle, count: Int) throws -> Data? {
        #if canImport(ObjectiveC)
        return try autoreleasepool { try file.read(upToCount: count) }
        #else
        return try file.read(upToCount: count)
        #endif
    }

    static func read(_ url: URL, chunkSize: Int = 65_536, includeNewlines: Bool = false, maxLineBytes: Int? = nil,
                     onChunk: (Data) -> Void = { _ in },
                     onLine: (Data) throws -> Void) throws {
        guard chunkSize > 0, maxLineBytes == nil || maxLineBytes! > 0 else { throw CocoaError(.fileReadUnknown) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var pending = Data()
        while let chunk = try Self.chunk(from: file, count: chunkSize), !chunk.isEmpty {
            try Task.checkCancellation()
            onChunk(chunk)
            try chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                let base = bytes.bindMemory(to: UInt8.self).baseAddress!
                var start = 0
                while start < bytes.count {
                    let mark = memchr(base + start, 0x0A, bytes.count - start)
                    let end = mark.map { base.distance(to: $0.assumingMemoryBound(to: UInt8.self)) } ?? bytes.count
                    let length = end - start + (includeNewlines && mark != nil ? 1 : 0)
                    if let maxLineBytes, length > maxLineBytes - pending.count { throw CocoaError(.fileReadTooLarge) }
                    pending.append(base + start, count: length)
                    guard mark != nil else { break }
                    if !pending.isEmpty {
                        try onLine(pending)
                        pending.removeAll(keepingCapacity: true)
                    }
                    start = end + 1
                }
            }
        }
        if !pending.isEmpty { try onLine(pending) }
    }
}
