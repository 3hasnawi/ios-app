import Foundation

// عدد محدود من الأجزاء كي يسلّم iOS نقاط تقدّم فعلية حتى عندما يعلّق خيط واجهة التطبيق.
struct DriveDownloadPart {
    let start: Int64
    let end: Int64
    let total: Int64
    init?(offset: Int64, total: Int64) {
        guard offset >= 0, total > offset else { return nil }
        let length = max(256 * 1024, 1 + (total - 1) / 12)
        start = offset
        end = offset + min(total - offset, length) - 1
        self.total = total
    }
    var length: Int64 { end - start + 1 }
    var header: String { "bytes=\(start)-\(end)" }

    static func isCurrent(range: String?, offset: Int64) -> Bool {
        guard let range else { return offset == 0 }
        return range.hasPrefix("bytes=\(offset)-")
    }

    func matches(response: HTTPURLResponse, size: Int64) -> Bool {
        response.statusCode == 206 && size == length &&
            response.value(forHTTPHeaderField: "Content-Range")?.lowercased() == "bytes \(start)-\(end)/\(total)"
    }

    // قد ينقطع التطبيق بعد الكتابة وقبل حفظ موضع الاستئناف. أعد نفس الجزء من موضعه المؤكّد.
    func append(from incoming: URL, to partial: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: partial.path) { try Data().write(to: partial, options: .completeFileProtectionUntilFirstUserAuthentication) }
        let output = try FileHandle(forWritingTo: partial)
        defer { try? output.close() }
        guard try output.seekToEnd() >= UInt64(start) else { throw CocoaError(.fileReadCorruptFile) }
        try output.truncate(atOffset: UInt64(start))
        try output.seek(toOffset: UInt64(start))
        let input = try FileHandle(forReadingFrom: incoming)
        defer { try? input.close() }
        var written: Int64 = 0
        while let bytes = try input.read(upToCount: 256 * 1024), !bytes.isEmpty {
            written += Int64(bytes.count)
            guard written <= length else { throw CocoaError(.fileReadCorruptFile) }
            try output.write(contentsOf: bytes)
        }
        guard written == length else { throw CocoaError(.fileReadCorruptFile) }
        try output.synchronize()
    }
}
