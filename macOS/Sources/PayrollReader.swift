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
        case .empty: return "النسخة لا تحتوي على بيانات قابلة للاستعادة."
        }
    }
}

enum BackupFormat {
    struct Manifest: Codable, Sendable {
        var version: Int
        var createdAt: Date
        var months: [String]
        var employees: Int
        var deductions: Int
        var staff: Int
        var accounts: Int?
        var books: Int?
        var approvalCount: Int? = nil
        var taxDepositMonths: Int? = nil
        var hasAccountZeroForm: Bool? = nil
        var csvBatchCount: Int? = nil
        var leavePayments: Int? = nil
        var salaryTrustEntries: Int? = nil
        var contractBatchCount: Int? = nil
        var contractExecutionMarkers: [String]? = nil
        var refundBatchCount: Int? = nil
        var hasRefundDraft: Bool? = nil
        var contentVersion: Int? = nil
        var payrollDigest: Data? = nil
        var supportingDigest: Data? = nil

        var dataVersion: Int { version >= 12 ? contentVersion ?? -1 : version }
        var hasSeparateTrust: Bool { version == 15 || (version >= 16 && salaryTrustEntries != nil) }
        func validateFormat() throws {
            guard (1...6).contains(version) || (8...17).contains(version) else { throw BackupError.unsupported }
            if version == 16, (approvalCount ?? 0) <= 0 { throw BackupError.notBackup }
            if hasSeparateTrust, salaryTrustEntries == nil || (salaryTrustEntries ?? -1) < 0 { throw BackupError.notBackup }
            if version == 14 || (version >= 15 && refundBatchCount != nil) {
                guard let refundBatchCount, refundBatchCount >= 0, version >= 17 || refundBatchCount <= 10_000, hasRefundDraft != nil else { throw BackupError.notBackup }
            } else if refundBatchCount != nil || hasRefundDraft != nil { throw BackupError.notBackup }
            if version >= 12 {
                guard [5, 6, 8, 9, 10, 11, 12, 13, 14, 15].contains(dataVersion), payrollDigest?.count == 32, supportingDigest?.count == 32 else { throw BackupError.notBackup }
            }
        }
        var hasData: Bool {
            dataVersion == 14 || dataVersion == 15 || hasAccountZeroForm == true || (approvalCount ?? 0) > 0 || csvBatchCount != nil || !months.isEmpty || employees > 0 || deductions > 0 || staff > 0 ||
            (accounts ?? 0) > 0 || (books ?? 0) > 0 || (taxDepositMonths ?? 0) > 0 || (leavePayments ?? 0) > 0 || (salaryTrustEntries ?? 0) > 0 || (contractBatchCount ?? 0) > 0 ||
            (refundBatchCount ?? 0) > 0 || hasRefundDraft == true
        }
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
    enum Kind: String, CaseIterable, Codable, Sendable {
        case salary = "الرواتب", deduction = "الاستقطاعات"
    }
    struct Row: Identifiable, Sendable {
        let id: Int
        let name, rank, place, note: String
        let amount: Double?
        var isActiveDeduction:Bool { amount != nil || !MonthStats.isInactive(note) }
        let search: String
    }
    let months: [String]
    let records: [Kind: [String: [Row]]]
    let extra: MacLibrary
    let stats: [Kind:[String:MonthStats]]

    // Installed sessions query the verified SQLite index by month or report.
    var fetchRows: (@Sendable (Kind,String,String,String?) throws -> [Row])?
    var fetchLines: (@Sendable (Desk,String) throws -> [DeskLine])?

    // A narrow projection for quick search. Never materialize the entire payroll history.
    typealias PersonSeed = (source:Desk,name:String,rank:String,place:String,status:String,leave:[DeskLine])
    var fetchPersonLookups: (@Sendable () throws -> [String:Set<PersonLookup>])?
    var fetchPersonSeeds: (@Sendable () throws -> [PersonSeed])?

    func personSeeds() throws -> [PersonSeed] {
        if let fetchPersonSeeds {return try fetchPersonSeeds()}
        var result=[PersonSeed]()
        var seen=[Desk:Set<String>]()
        for source in [Desk.people,.salary,.deduction,.trust] {
            for label in source.global ? [""] : months {
                try Task.checkCancellation()
                if source == .salary || source == .deduction {
                    for row in records[source == .salary ? .salary:.deduction]?[label] ?? [] {
                        if seen[source,default:[]].insert(row.name).inserted {
                            result.append((source,row.name,row.rank,source == .salary ? row.place:"","",[]))
                        }
                    }
                } else {
                    for row in try lines(source,month:label) {
                        result.append((source,row.first,source == .people ? row.second:"",source == .people ? row.third:"",source == .people ? row.last:"",[]))
                    }
                }
            }
        }
        for rows in (extra.pages[.leave] ?? [:]).values {
            try Task.checkCancellation()
            for row in rows { result.append((.leave,row.first,row.second,"","",[row])) }
        }
        return result
    }

    var fetchContractPeriods: (@Sendable () throws -> Set<Int>)?

    func approvedContractPeriods() throws -> Set<Int> {
        if let fetchContractPeriods {return try fetchContractPeriods()}
        return Set((extra.pages[.contracts] ?? [:]).compactMap { month,lines in
            lines.contains(where: { $0.second == "معتمد" }) ? Self.period(month):nil
        })
    }

    func lines(_ page:Desk,month:String) throws -> [DeskLine] {
        let label=page.global ? "":month
        if let fetchLines {return try fetchLines(page,label)}
        return extra.pages[page]?[label] ?? []
    }

    static func key(_ text: String) -> String {
        ArabicText.matchKey(ArabicText.latinDigits(text))
    }

    func filter(month: String, kind: Kind, query: String, rank:String?=nil) throws -> [Row] {
        let term = Self.key(query)
        if let fetchRows{return try fetchRows(kind,month,term,rank)}
        let rows=records[kind]?[month] ?? []
        if term.isEmpty && rank==nil { return rows }
        return try rows.filter {
            try Task.checkCancellation()
            if let rank,$0.rank.trimmingCharacters(in:.whitespacesAndNewlines) != rank{return false}
            return term.isEmpty || $0.search.contains(term)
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

    static func validatedManifest(_ archive:Archive,_ index:CheckedArchive.Index)throws -> BackupFormat.Manifest {
        let decoder=JSONDecoder()
        func entry(_ path:String)throws->Entry {
            guard let item=index[path] else{throw BackupError.notBackup}
            return item
        }
        let manifest = try decoder.decode(BackupFormat.Manifest.self, from:
            CheckedArchive.data(entry("manifest.json"), from: archive, limit: 8 * 1024 * 1024))
        try manifest.validateFormat()
        var bank: Data?
        if !manifest.hasData {
            struct Settings:Decodable { let bankReconciliations:Data? }
            bank = try decoder.decode(Settings.self,from:CheckedArchive.data(entry("settings.json"),from:archive,limit:64_000_000)).bankReconciliations
        }
        guard manifest.version < 2 || manifest.accounts != nil,
              manifest.version < 3 || manifest.books != nil,
              manifest.version >= 17 || (manifest.books ?? 0) <= 10_000,
              manifest.staff >= 0, (manifest.accounts ?? 0) >= 0, (manifest.books ?? 0) >= 0,
              manifest.employees >= 0, manifest.deductions >= 0,
              Set(manifest.months).count == manifest.months.count,
              (index["ledger-parts.json"] != nil) == (manifest.version == 17),
              (index["refunds.jsonl"] != nil) == (manifest.refundBatchCount != nil)
        else { throw BackupError.notBackup }
        _ = try entry("settings.json")
        _ = try entry("staff.jsonl")
        if manifest.version >= 2 { _ = try entry("accounts.jsonl") }
        if manifest.version >= 3 { _ = try entry("books/index.json") }
        var pieces = Set(index.entries.map(\.path).filter { $0.hasPrefix("ledger-part-") })
        if let ledger = index["ledger-parts.json"] {
            struct Part:Decodable { let kind,key:String; let size:Int }
            let parts = try decoder.decode([Part].self,from:CheckedArchive.data(ledger,from:archive,limit:64_000_000))
            for (i,part) in parts.enumerated() {
                guard part.size > 0, !part.key.isEmpty, ["setting","payroll","history","settlement"].contains(part.kind),
                      (part.size-1)/8_000_000 < pieces.count else { throw BackupError.notBackup }
                let readBank = !manifest.hasData && part.kind == "setting" && part.key == "bankReconciliations"
                if readBank {
                    guard bank == nil, part.size <= 128_000_000 else { throw BackupError.notBackup }
                    bank = Data()
                }
                for j in 0...((part.size-1)/8_000_000) {
                    let name = "ledger-part-\(i)-\(j).bin"
                    if readBank { bank?.append(try CheckedArchive.data(entry(name),from:archive,limit:8_000_000)) }
                    guard pieces.remove(name) != nil,index[name]?.uncompressedSize == UInt64(min(8_000_000,part.size-j*8_000_000)) else { throw BackupError.notBackup }
                }
            }
        }
        if !manifest.hasData {
            struct Period:Decodable { let id:UUID, month:String, start:Date, end:Date }
            struct Ledger:Decodable { let version:Int, periods:[Period] }
            guard let bank, let raw = try PropertyListSerialization.propertyList(from:bank,format:nil) as? Data,
                  !raw.isEmpty else { throw BackupError.empty }
            let ledger = try decoder.decode(Ledger.self,from:raw)
            guard ledger.version == 1, !ledger.periods.isEmpty,
                  Set(ledger.periods.map(\.id)).count == ledger.periods.count,
                  ledger.periods.allSatisfy({ !$0.month.isEmpty && $0.start <= $0.end }) else { throw BackupError.notBackup }
        }
        guard pieces.isEmpty else { throw BackupError.notBackup }
        guard manifest.employees <= 1_500_000, manifest.deductions <= 1_500_000 - manifest.employees,
              manifest.months.count <= 2400 else { throw CheckedArchive.Failure.tooLarge }
        _ = try CheckedArchive.total(index.entries, limit: 32 * 1024 * 1024 * 1024)
        return manifest
    }

    static func open(_ url: URL) throws -> Self {
        try scan(url)
    }

    // Only direct previews retain rows. During installation SQLite consumes them
    // in the same pass that validates the archive and computes the monthly totals.
    static func scan(_ url:URL, rowLimit:Int? = nil, hashCache:URL? = nil,
                     consume:(Kind,String,Row)throws->Void = {_,_,_ in},
                     flush:(inout MacLibrary)throws->Void = {_ in}) throws -> Self {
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
        let manifest = try validatedManifest(archive,index)
        let compact = manifest.version >= 12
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
                try autoreleasepool {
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
            }
            guard Data(combined.finalize()) == manifest.supportingDigest else { throw BackupError.notBackup }
            // Private acceleration hint only. The helper checks it against the manifest.
            if let hashCache, fingerprints.count<60000,
               let data=try? JSONEncoder().encode(fingerprints), data.count<=8<<20 {
                try? data.write(to:hashCache,options:.atomic)
            }
        }
        var expected = [String: BackupFormat.Month]()
        try BackupLineReader.read(file("months.jsonl"), maxLineBytes: CompactPayrollBackup.rowLimit) {
            let m = try decoder.decode(BackupFormat.Month.self, from: $0)
            guard !m.name.isEmpty, m.name.utf8.count <= 512, expected.count < manifest.months.count,
                  expected.updateValue(m, forKey: m.name) == nil else { throw BackupError.notBackup }
        }
        guard Set(expected.keys) == Set(manifest.months) else { throw BackupError.notBackup }
        var rows = [Kind: [String: [Row]]]()
        struct Totals {
            var count=0, inactive=0, missing=0
            var total=Decimal.zero
            var stats:MonthStats { MonthStats(count:count-inactive,missing:missing,total:total,inactive:inactive) }
            mutating func add(_ row:Row,_ kind:Kind) {
                count += 1
                if let value=row.amount { total += MonthStats.decimal(value) }
                else if kind == .deduction && !row.isActiveDeduction { inactive += 1 }
                else { missing += 1 }
            }
        }
        var totals = [Kind:[String:Totals]]()
        var agencies = [String:Set<String>]()
        var remainingText = 256 * 1024 * 1024
        func append(_ id: Int, _ kind: Kind, _ month: String, _ name: String, _ rank: String,
                    _ place: String, _ note: String, _ amount: Double?) throws {
            guard month.utf8.count <= 512, expected[month] != nil, amount?.isFinite != false else { throw BackupError.notBackup }
            let size = name.utf8.count + rank.utf8.count + place.utf8.count + note.utf8.count
            guard size <= min(remainingText, 65_536) else { throw CheckedArchive.Failure.tooLarge }
            remainingText -= size
            let row = Row(id: id, name: name, rank: rank, place: place, note: note, amount: amount,
                          search: key([name, rank, place, note].joined(separator: " ")))
            totals[kind,default:[:]][month,default:Totals()].add(row,kind)
            if kind == .deduction {
                if row.isActiveDeduction { agencies[month,default:[]].insert(place) }
                else if agencies[month] == nil { agencies[month]=[] }
            }
            try consume(kind,month,row)
            if (rows[kind]?[month]?.count ?? 0) < (rowLimit ?? Int.max) {
                rows[kind, default: [:]][month, default: []].append(row)
            }
        }
        try CheckedArchive.write(entry("employees.jsonl"), from: archive, to: file("employees.jsonl"), limit: 16 * 1024 * 1024 * 1024)
        var extra = MacLibrary()
        try CompactPayrollBackup.read(in: dir, manifest: manifest) { id, r in
            try autoreleasepool {
                try append(id, .salary, r.month, r.name, r.rank, r.workplace, "", r.net)
                extra.payroll(r)
                if (id+1).isMultiple(of:1024) {try flush(&extra)}
            }
        }
        try flush(&extra)
        var count = 0
        try BackupLineReader.read(file("deductions.jsonl"), maxLineBytes: 1024 * 1024) { line in
            try Task.checkCancellation()
            try autoreleasepool {
                let r = try decoder.decode(BackupFormat.Deduction.self, from: line)
                guard count < manifest.deductions, (r.amount ?? 0) >= 0 else { throw BackupError.notBackup }
                try append(manifest.employees + count, .deduction, r.month, r.name, r.rank, r.title, r.note, r.amount)
                count += 1
            }
        }
        guard count == manifest.deductions else { throw BackupError.notBackup }
        for m in expected.values {
            guard m.employeeCount == (totals[.salary]?[m.name]?.count ?? 0),
                  m.deductionCount == (totals[.deduction]?[m.name]?.count ?? 0) else { throw BackupError.notBackup }
        }
        try autoreleasepool {try extra.load(url, archive, index, fingerprints, manifest)}
        extra.agencyCounts = agencies.mapValues { $0.count }
        let months = Set(manifest.months).union(extra.periods).map { ($0, period($0)) }.sorted {
            $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1
        }.map { $0.0 }
        return Self(months: months, records: rows, extra:extra, stats:[.salary:(totals[.salary] ?? [:]).mapValues { $0.stats },
              .deduction:(totals[.deduction] ?? [:]).mapValues { $0.stats }])
    }
}
