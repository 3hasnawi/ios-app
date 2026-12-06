import Foundation
import SQLite3

func tr(_ ar: String, _ en: String) -> String { ar }

func expectFailure(_ expected: PayrollReplacementError, _ action: () throws -> Void) {
    do {
        try action()
        fatalError("Expected a safe rejection")
    } catch let error as PayrollReplacementError {
        precondition(error == expected, "Wrong rejection: \(error)")
    } catch {
        fatalError("Unexpected error: \(error)")
    }
}

let current = ["أيلول ٢٠٢٦", "تشرين الاول ٢٠٢٦"]
let retained = try PayrollRetention.monthsToKeep(existing: current, incoming: "تشرين الثاني ٢٠٢٦")
precondition(retained == Set(current + ["تشرين الثاني ٢٠٢٦"]))
let year = (1...12).map { "2026-\($0)" }
let filled = try PayrollRetention.monthsToKeep(existing: Array(year.dropFirst().reversed()), incoming: year[0])
precondition(filled == Set(year))
let replacement = try PayrollRetention.monthsToKeep(existing: year, incoming: year[4])
precondition(replacement == Set(year))
let rolled = try PayrollRetention.monthsToKeep(existing: year, incoming: "2027-1")
precondition(rolled == Set(Array(year.dropFirst()) + ["2027-1"]))
expectFailure(.olderMonth) { _ = try PayrollRetention.monthsToKeep(existing: Array(rolled), incoming: year[0]) }
expectFailure(.ambiguousMonth) { _ = try PayrollRetention.monthsToKeep(existing: ["تشرين الاول 2026"], incoming: "أكتوبر 2026") }
expectFailure(.unknownMonth) { _ = try PayrollRetention.monthsToKeep(existing: current, incoming: "أيلول 99999999999999999999") }
precondition(MonthName.sortKey("أيلول 99999999999999999999") == 0)
precondition(MonthName.sortKey("أيلول ٢٠٢٦") == 202609)
precondition(ArabicText.cleanQuery("أحمد، علي.؟") == "أحمد علي")
precondition(ArabicText.cleanQuery("مديرية/فرع - الرمادي") == "مديرية/فرع - الرمادي")
precondition(ArabicText.normalize(ArabicText.cleanQuery("أَحمد، علي.")) == "احمد علي")
print("iOS payroll retention and voice-search normalization tests passed with fictional data")

for (input, expected) in [("٣٬٥٠٠", 3500.0), ("1,234.50", 1234.5), ("-12.5", -12.5), ("1.2e3", 1200.0)] {
    precondition(ArabicText.number(from: input) == expected)
}
for input in ["3500/7000", "3500 7000", "1,23", "inf", "nan", "1e999", "مبلغ 3500", "3500%"] {
    precondition(ArabicText.number(from: input) == nil, "Ambiguous amount accepted")
}
print("Strict monetary input tests passed")

precondition(MonthName.sortKey("رواتب ايلول", importYear: 2026) == 202609)
precondition(MonthName.sortKey("رواتب (أيلول_٢٠٢٥)", importYear: 2026) == 202509)
precondition(MonthName.sortKey("رواتب تشرين الثاني", importYear: 2027) == 202711)
precondition(MonthName.sortKey("رواتب نسخة 2", importYear: 2026) == 0)
precondition(MonthName.sortKey("أيلول تشرين الأول", importYear: 2026) == 0)

func verifySavedDataSizes() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder); StaffInfo.clear() }
    let database = folder.appendingPathComponent("default.store")
    let archive = folder.appendingPathComponent("OfficialBooks")
    for (suffix, bytes) in [("", 128), ("-wal", 32), ("-shm", 8), (".previous", 512)] {
        try Data(repeating: 0, count: bytes).write(to: folder.appendingPathComponent("default.store" + suffix))
    }
    let emptyArchive = try SavedDataStorage(databaseURL: database, archiveURL: archive)
    precondition(emptyArchive.database == 168 && emptyArchive.archive == 0)
    try fm.createDirectory(at: archive, withIntermediateDirectories: true)
    try Data(repeating: 0, count: 64).write(to: archive.appendingPathComponent("book.pdf"))
    let measured = try SavedDataStorage(databaseURL: database, archiveURL: archive)
    precondition(measured.database == 168 && measured.archive == 64 && measured.total == 232)
    StaffInfo.save(count: 2, fileName: "one", statuses: [], sourceBytes: 300)
    precondition(StaffInfo.sourceBytes == 300)
    StaffInfo.save(count: 1, fileName: "two", statuses: [], sourceBytes: 190)
    precondition(StaffInfo.sourceBytes == 190)
    UserDefaults.standard.set(Date(timeIntervalSince1970: 100), forKey: "staffImportedAt")
    precondition(StaffInfo.sourceBytes == nil)
    StaffInfo.save(count: 1, fileName: "legacy", statuses: [])
    precondition(StaffInfo.sourceBytes == nil)
    StaffInfo.save(count: 2, fileName: "three", statuses: [], sourceBytes: 20)
    StaffInfo.clear()
    precondition(StaffInfo.sourceBytes == nil)
}
try verifySavedDataSizes()
print("Measured storage, staff replacement, legacy import and deletion passed")

func verifyStorageBreakdown() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let library = root.appendingPathComponent("Library")
    let documents = root.appendingPathComponent("Documents")
    let support = library.appendingPathComponent("Application Support")
    let archive = support.appendingPathComponent("OfficialBooks")
    let refunds = support.appendingPathComponent("EmployeeRefunds/v1")
    for (directory, byteCount) in [(archive, 100), (refunds.appendingPathComponent("history"), 30),
                                   (library.appendingPathComponent("Preferences"), 16), (library.appendingPathComponent("Caches"), 20),
                                   (documents, 90), (support, 8)] {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(repeating: 0, count: byteCount).write(to: directory.appendingPathComponent("data"))
    }
    let store = support.appendingPathComponent("default.store")
    var db: OpaquePointer?
    precondition(sqlite3_open(store.path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    func run(_ sql: String) { precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK) }
    run("PRAGMA page_size=4096; PRAGMA auto_vacuum=FULL; PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0")
    run("CREATE TABLE ZPAYROLLMONTH(month); CREATE TABLE ZEMPLOYEE(name); CREATE TABLE ZDEDUCTION(value); CREATE TABLE ZSTAFFMEMBER(details); CREATE TABLE ZEXECUTIONACCOUNT(account); CREATE TABLE metadata(value)")
    run("INSERT INTO ZEMPLOYEE VALUES(zeroblob(20000)); CREATE INDEX employee_idx ON ZEMPLOYEE(name); INSERT INTO ZSTAFFMEMBER VALUES(zeroblob(80000))")
    let first = try StorageTableUsage.read(store, useDBStat: false)
    precondition(first.payroll >= 40000 && first.staff >= 80000 && first.deductions == 4096 && first.accounts == 4096)
    run("INSERT INTO ZDEDUCTION VALUES(zeroblob(40000))")
    let expected = try StorageTableUsage.read(store, useDBStat: false)
    precondition(expected.deductions > first.deductions && expected.staff == first.staff && expected.payroll == first.payroll)
    let usage = try SavedDataStorage(databaseURL: store, archiveURL: archive, refundsURL: refunds, library: library,
                                     documents: documents, measureTables: true)
    precondition(usage.tables?.deductions == expected.deductions && usage.tables?.payroll == expected.payroll && usage.tables?.staff == expected.staff)
    precondition(usage.tables!.total <= usage.database && usage.archive == 100 && usage.refunds == 30)
    precondition(usage.preferences == 16 && usage.caches == 20 && usage.other == 98)
    precondition(usage.total == usage.database + 264)
    run("INSERT INTO ZSTAFFMEMBER VALUES(zeroblob(2000))")
}
try verifyStorageBreakdown()
print("Measured table and index pages, WAL, private-clone fallback and local files without double counting")
