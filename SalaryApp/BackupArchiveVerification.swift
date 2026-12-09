import Foundation
import ZIPFoundation
import CryptoKit

nonisolated enum BackupArchiveVerification {
    static func create(at url: URL, source: URL, files: [String], manifest: BackupFormat.Manifest) throws {
        do {
            let archive = try Archive(url: url, accessMode: .create)
            for name in files {
                try Task.checkCancellation()
                try archive.addEntry(with: name, relativeTo: source, compressionMethod: .deflate)
            }
        }
        try verify(url, source: source, files: files, manifest: manifest)
    }

    static func supportingPaths(bookIDs: [UUID], refunds: Bool = false, trust: Bool = false) -> [String] {
        ["settings.json", "months.jsonl", "deductions.jsonl", "staff.jsonl", "accounts.jsonl",
         CompactPayrollBackup.schemaFile, "books/index.json"] + bookIDs.map { "books/\($0.uuidString).pdf" } + (refunds ? [RefundBackup.file] : []) + (trust ? [BackupFormat.trustFile] : [])
    }

    private static func fileDigest(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 256 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return Data(hash.finalize())
    }

    private static func combined(_ names: [String], digest: (String) throws -> Data) rethrows -> Data {
        var hash = SHA256()
        for name in names.sorted() {
            hash.update(data: Data(name.utf8))
            hash.update(data: Data([0]))
            hash.update(data: try digest(name))
        }
        return Data(hash.finalize())
    }

    static func supportingDigest(in source: URL, paths: [String], expected: [String: Data] = [:]) throws -> Data {
        try combined(paths) { name in
            if let original = expected[name] { return original }
            return try fileDigest(source.appendingPathComponent(name))
        }
    }

    /// نعيد فتح الناتج ونقارن محتوى كل جزء بالمصدر المستقل، بما فيه ملفات PDF وحركات البنك.
    static func verify(_ url: URL, source: URL, files: [String], manifest: BackupFormat.Manifest) throws {
        let archive = try Archive(url: url, accessMode: .read)
        let entries = try CheckedArchive.Index(archive, backupURL: url)
        guard Set(entries.entries.map(\.path)) == Set(files) else { throw BackupError.notBackup }
        func archiveDigest(_ name: String) throws -> Data {
            guard let entry = entries[name] else { throw BackupError.notBackup }
            var hash = SHA256()
            try CheckedArchive.consume(entry, from: archive, limit: manifest.entryLimit(name, index: entries)) { hash.update(data: $0) }
            return Data(hash.finalize())
        }
        let separate = ["manifest.json", "employees.jsonl"]
        for name in separate {
            guard try archiveDigest(name) == fileDigest(source.appendingPathComponent(name)) else { throw BackupError.notBackup }
        }
        guard try combined(files.filter { !separate.contains($0) }, digest: archiveDigest) == manifest.supportingDigest else {
            throw BackupError.notBackup
        }
        // بعد إثبات تطابق أجزاء الملف نختبر مسار الاسترجاع نفسه مقابل بصمة كل الرواتب قبل الاختزال.
        try CompactPayrollBackup.read(in: source, manifest: manifest)
    }
}

nonisolated struct BackupSizes: Codable, Equatable {
    var total: Int64
    var payroll: Int64 = 0
    var deductions: Int64 = 0
    var staff: Int64 = 0
    var books: Int64 = 0
    var settings: Int64?
    var accounts: Int64?
    var refunds: Int64?
    var months: Int64?
    var trust: Int64?
    var trustBeforeCompression: Int64?
    var createdAt: Date?
    var other: Int64 { total - payroll - deductions - staff - books - (settings ?? 0) - (accounts ?? 0) - (refunds ?? 0) - (months ?? 0) - (trust ?? 0) }

    private struct TrustSetting: Decodable { var salaryTrustLedgerV1: Data? }
    private struct Header: Decodable { var createdAt: Date? }
    static let receipt = "local-backup-sizes.json"

    static func read(_ file: URL) throws -> Self {
        guard let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0 else { throw BackupError.notBackup }
        let archive = try Archive(url: file, accessMode: .read)
        var result = Self(total: Int64(bytes))
        result.settings = 0
        result.months = 0
        result.accounts = 0
        result.refunds = 0
        result.trustBeforeCompression = 0
        var remaining = UInt64(bytes)
        let index = try CheckedArchive.Index(archive, backupURL: file)
        for entry in index.entries {
            guard entry.compressedSize <= remaining else { throw BackupError.notBackup }
            remaining -= entry.compressedSize
            let size = Int64(entry.compressedSize)
            switch entry.path {
            case "employees.jsonl", CompactPayrollBackup.schemaFile: result.payroll += size
            case "deductions.jsonl": result.deductions += size
            case BackupFormat.trustFile: result.trust = size
            case "months.jsonl": result.months = size
            case "accounts.jsonl": result.accounts = size
            case RefundBackup.file: result.refunds = size
            case "manifest.json":
                let data = try CheckedArchive.data(entry, from: archive, limit: index.manifestLimit)
                result.createdAt = try JSONDecoder().decode(Header.self, from: data).createdAt
            case "settings.json":
                result.settings = (result.settings ?? 0) + size
                let data = try CheckedArchive.data(entry, from: archive, limit: 64_000_000)
                result.trustBeforeCompression = Int64(try JSONDecoder().decode(TrustSetting.self, from: data).salaryTrustLedgerV1?.count ?? 0)
            case let path where path.hasPrefix(BackupLedgerPart.prefix) || path == BackupLedgerPart.indexName: result.settings = (result.settings ?? 0) + size
            case "staff.jsonl": result.staff += size
            case let path where path.hasPrefix("books/"): result.books += size
            default: break
            }
        }
        if let marker = index[BackupFormat.trustFile], marker.uncompressedSize == 0, let entry = index[BackupLedgerPart.indexName] {
            let data = try CheckedArchive.data(entry, from: archive, limit: index.ledgerIndexLimit)
            let parts = try JSONDecoder().decode([BackupLedgerPart].self, from: data)
            _ = try BackupLedgerPart.paths(parts, available: index.entries.count)
            for (i, part) in parts.enumerated() where part.kind == "setting" && part.key == SalaryTrust.settingsKey {
                var compressed: Int64 = 0
                for j in 0..<part.count {
                    guard let piece = index[part.name(i,j)] else { throw BackupError.notBackup }
                    compressed += Int64(piece.compressedSize)
                }
                result.trust = (result.trust ?? 0) + compressed
                result.settings = (result.settings ?? 0) - compressed
                result.trustBeforeCompression = Int64(part.size)
            }
        }
        return result
    }
}
