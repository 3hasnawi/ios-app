import Foundation
import CryptoKit
import ZIPFoundation

// Adapt shared Apple readers without pulling UIKit or the phone's mutable store into the viewer.
func tr(_ arabic: String, _ english: String) -> String { arabic }
enum AppSettings { static let locale = Locale(identifier: "en_US") }

enum BackupError: LocalizedError {
    case notBackup, unsupported, empty
    var errorDescription: String? {
        switch self {
        case .notBackup: return "تعذّر التحقق من سلامة النسخة أو تطابق سجلاتها."
        case .unsupported: return "إصدار النسخة غير مدعوم في قارئ الماك."
        case .empty: return "لا تتضمن النسخة رواتب أو استقطاعات."
        }
    }
}

enum BackupFormat {
    struct Manifest: Decodable {
        let version: Int
        let contentVersion: Int?
        let months: [String]
        let employees, deductions: Int
        let payrollDigest, supportingDigest: Data?
    }
    struct Month: Decodable {
        let name: String
        let employeeCount, deductionCount: Int
    }
    struct EmployeeRecord: Decodable {
        let month, name, rank, workplace: String
        let net: Double?
        let items, details: Data?
        var rawColumns: Data?
        var headerIndex, headerOffset: Int?
    }
    struct Deduction: Decodable {
        let month, name, title, rank, note: String
        let amount: Double?
    }
}

struct PayrollSnapshot: Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case salary = "الرواتب", deduction = "الاستقطاعات"
    }
    struct Row: Identifiable, Sendable {
        let id: Int
        let name, rank, place, note: String
        let amount: Double?
        let search: String
    }
    let months: [String]
    let records: [Kind: [String: [Row]]]
    let extra: MacLibrary
    let stats: [Kind:[String:MonthStats]]

    static func key(_ text: String) -> String {
        ArabicText.matchKey(ArabicText.latinDigits(text))
    }

    func filter(month: String, kind: Kind, query: String) throws -> [Row] {
        let rows = records[kind]?[month] ?? []
        let term = Self.key(query)
        if term.isEmpty { return rows }
        return try rows.filter {
            try Task.checkCancellation()
            return $0.search.contains(term)
        }
    }

    static func period(_ label: String) -> Int {
        if let p = Int(label), (190001...220012).contains(p), (1...12).contains(p%100) { return p }
        let parts = ArabicText.normalize(ArabicText.latinDigits(label))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let numbers = parts.compactMap { Int($0) }
        let year = numbers.first { (1900...2200).contains($0) } ?? 0
        let names = ["كانون الثاني","شباط","اذار","نيسان","ايار","حزيران","تموز","اب","ايلول","تشرين الاول","تشرين الثاني","كانون الاول"]
        let padded = " " + parts.joined(separator: " ") + " "
        let index = names.firstIndex { padded.contains(" " + $0 + " ") }
        return year * 100 + (index.map { $0 + 1 } ?? numbers.first { (1...12).contains($0) } ?? 0)
    }

    static func open(_ url: URL) throws -> Self {
        try Task.checkCancellation()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let archive = try Archive(url: url, accessMode: .read)
        let index = try CheckedArchive.Index(archive, backupURL: url)
        let decoder = JSONDecoder()
        func entry(_ path: String) throws -> Entry {
            guard let item = index[path] else { throw BackupError.notBackup }
            return item
        }
        let manifest = try decoder.decode(BackupFormat.Manifest.self, from:
            CheckedArchive.data(entry("manifest.json"), from: archive, limit: 8 * 1024 * 1024))
        let compact = manifest.version >= 12
        guard (1...6).contains(manifest.version) || (8...17).contains(manifest.version),
              !compact || [5,6,8,9,10,11,12,13,14,15].contains(manifest.contentVersion ?? -1)
        else { throw BackupError.unsupported }
        guard manifest.employees >= 0, manifest.deductions >= 0,
              Set(manifest.months).count == manifest.months.count,
              !compact || (manifest.payrollDigest?.count == 32 && manifest.supportingDigest?.count == 32)
        else { throw BackupError.notBackup }
        guard manifest.employees > 0 || manifest.deductions > 0 else { throw BackupError.empty }
        guard manifest.employees <= 1_500_000, manifest.deductions <= 1_500_000 - manifest.employees,
              manifest.months.count <= 2400 else { throw CheckedArchive.Failure.tooLarge }
        _ = try CheckedArchive.total(index.entries, limit: 32 * 1024 * 1024 * 1024)
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("viewer-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        func file(_ path: String) -> URL { dir.appendingPathComponent(path) }
        // Only these constant paths are written. Hash the other entries directly from the archive.
        let copied = ["months.jsonl", "deductions.jsonl"] + (compact ? [CompactPayrollBackup.schemaFile] : [])
        for path in copied {
            let limit: UInt64 = path == CompactPayrollBackup.schemaFile ? UInt64(CompactPayrollBackup.schemaFileLimit) : 4_294_967_296
            try CheckedArchive.write(entry(path), from: archive, to: file(path), limit: limit)
        }
        var fingerprints = [String:Data]()
        if compact {
            var combined = SHA256()
            for item in index.entries.sorted(by: { $0.path < $1.path }) {
                let path = item.path
                if path == "manifest.json" || path == "employees.jsonl" { continue }
                var hash = SHA256()
                if copied.contains(path) {
                    let input = try FileHandle(forReadingFrom: file(path))
                    defer { try? input.close() }
                    while let bytes = try input.read(upToCount: 262144), !bytes.isEmpty {
                        try Task.checkCancellation()
                        hash.update(data: bytes)
                    }
                } else {
                    try CheckedArchive.consume(item, from: archive, limit: item.uncompressedSize) { hash.update(data: $0) }
                }
                combined.update(data: Data(path.utf8))
                combined.update(data: Data([0]))
                let digest = Data(hash.finalize())
                fingerprints[path] = digest
                combined.update(data: digest)
            }
            guard Data(combined.finalize()) == manifest.supportingDigest else { throw BackupError.notBackup }
        }
        var expected = [String: BackupFormat.Month]()
        try BackupLineReader.read(file("months.jsonl"), maxLineBytes: CompactPayrollBackup.rowLimit) {
            let m = try decoder.decode(BackupFormat.Month.self, from: $0)
            guard !m.name.isEmpty, m.name.utf8.count <= 512, expected.count < manifest.months.count,
                  expected.updateValue(m, forKey: m.name) == nil else { throw BackupError.notBackup }
        }
        guard Set(expected.keys) == Set(manifest.months) else { throw BackupError.notBackup }
        var rows = [Kind: [String: [Row]]]()
        var remainingText = 256 * 1024 * 1024
        func append(_ id: Int, _ kind: Kind, _ month: String, _ name: String, _ rank: String,
                    _ place: String, _ note: String, _ amount: Double?) throws {
            guard month.utf8.count <= 512, expected[month] != nil, amount?.isFinite != false else { throw BackupError.notBackup }
            let size = name.utf8.count + rank.utf8.count + place.utf8.count + note.utf8.count
            guard size <= min(remainingText, 65_536) else { throw CheckedArchive.Failure.tooLarge }
            remainingText -= size
            let row = Row(id: id, name: name, rank: rank, place: place, note: note, amount: amount,
                          search: key([name, rank, place, note].joined(separator: " ")))
            rows[kind, default: [:]][month, default: []].append(row)
        }
        try CheckedArchive.write(entry("employees.jsonl"), from: archive, to: file("employees.jsonl"), limit: 16 * 1024 * 1024 * 1024)
        var extra = MacLibrary()
        try CompactPayrollBackup.read(in: dir, manifest: manifest) { id, r in
            try append(id, .salary, r.month, r.name, r.rank, r.workplace, "", r.net)
            extra.payroll(r)
        }
        var count = 0
        try BackupLineReader.read(file("deductions.jsonl"), maxLineBytes: 1024 * 1024) {
            try Task.checkCancellation()
            let r = try decoder.decode(BackupFormat.Deduction.self, from: $0)
            guard count < manifest.deductions, (r.amount ?? 0) >= 0 else { throw BackupError.notBackup }
            try append(manifest.employees + count, .deduction, r.month, r.name, r.rank, r.title, r.note, r.amount)
            count += 1
        }
        guard count == manifest.deductions else { throw BackupError.notBackup }
        for m in expected.values {
            guard m.employeeCount == (rows[.salary]?[m.name]?.count ?? 0),
                  m.deductionCount == (rows[.deduction]?[m.name]?.count ?? 0) else { throw BackupError.notBackup }
        }
        try extra.load(url, archive, index, fingerprints, manifest.months)
        extra.agencyCounts = rows[.deduction]?.mapValues { Set($0.map(\.place)).count } ?? [:]
        let months = Set(manifest.months).union(extra.periods).map { ($0, period($0)) }.sorted {
            $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1
        }.map { $0.0 }
        return Self(months: months, records: rows, extra:extra, stats:rows.mapValues { $0.mapValues(MonthStats.init) })
    }
}
