import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation
import CryptoKit

/// النسخ الاحتياطي: ملف zip واحد فيه كل البيانات (الأشهر، الرواتب، الاستقطاعات، الملاك، الكتب المصوّرة) والإعدادات.
/// يختار المستخدم مكان حفظه في نافذة «الملفات» عند كل تصدير.
nonisolated enum BackupFormat {
    // تمنع الإصدارات القديمة من استرجاع نسخة تحوي حسابات محلية ثم إسقاطها بصمت.
    static let trustFile = "salary-trust.plist"
    static let version = 12
    static let approvalVersion = 16
    /// الإصدار ٧ صيغة رواتب تجريبية مختلفة ولم يُفعّل استرجاعها.
    static func supports(_ version: Int) -> Bool { (1...6).contains(version) || (8...BackupLedgerPart.version).contains(version) }
    static func exportVersion(for settings: [String: Data]) -> Int {
        if settings[ContractArchive.key] != nil { return 15 }
        if settings["contractGuaranteeSettlementsV1"] != nil { return 14 }
        if settings[BankCSVLibrary.key] != nil { return 13 }
        if settings[LeaveRegister.key] != nil { return 12 }
        // تمنع الصيغة الجديدة إسقاط تاريخ الصرف أو تعديل دفتر الملف بتطبيق قديم.
        if let raw = settings[SalaryTrust.settingsKey],
           let data = try? PropertyListSerialization.propertyList(from: raw, format: nil) as? Data,
           let ledger = try? SalaryTrust.decode(data), ledger.version == 2 { return 11 }
        if let raw = settings[TransferLetterCustomizationStore.settingsKey],
           let data = try? PropertyListSerialization.propertyList(from: raw, format: nil) as? Data, !data.isEmpty {
            guard let store = try? JSONDecoder().decode(TransferLetterCustomizationStore.self, from: data) else { return 10 }
            if store.hasUnifiedTemplates { return 10 }
        }
        return settings[CustomTransferTemplate.settingsKey] != nil ? 9 : (settings[FundingApproval.settingsKey] != nil ? 8 : (settings[ContractOverrides.settingsKey] == nil ? 5 : 6))
    }
    static func validateTrust(_ ledger: SalaryTrust.Ledger?, manifest: Manifest) throws {
        if let ledger {
            guard manifest.salaryTrustEntries == nil || manifest.salaryTrustEntries == ledger.entries.count,
                  ledger.version < 2 || manifest.dataVersion >= 11,
                  manifest.dataVersion != 11 || (ledger.version == 2 && manifest.salaryTrustEntries == ledger.entries.count) else { throw BackupError.notBackup }
        } else if manifest.dataVersion == 11 || (manifest.salaryTrustEntries ?? 0) > 0 { throw BackupError.notBackup }
    }
    static let approvalKey = "monthlyTransferApprovalsV1"
    static func approvalCount(_ data: Data?) throws -> Int? {
        guard let data, !data.isEmpty else { return nil }
        struct Header: Decodable { let id: UUID; let period: Int; let cancelledAt: Int64? }
        let records = try JSONDecoder().decode([Header].self, from: data)
        let active = records.filter { $0.cancelledAt == nil }
        guard Set(records.map(\.id)).count == records.count, Set(active.map(\.period)).count == active.count else { throw BackupError.notBackup }
        return records.count
    }
    static func archivedApprovalCount(_ settings: [String: Data]) throws -> Int? {
        guard let plist = settings[approvalKey] else { return nil }
        guard let bytes = try PropertyListSerialization.propertyList(from: plist, format: nil) as? Data else { throw BackupError.notBackup }
        return try approvalCount(bytes)
    }
    static let prefix = "نسخة الرواتب"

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

        func entryLimit(_ path: String, index: CheckedArchive.Index) -> UInt64 {
            func budget(_ count: UInt64, _ unit: UInt64) -> UInt64 {
                let (size, overflow) = count.multipliedReportingOverflow(by: unit)
                return overflow ? .max : size
            }
            switch path {
            case let name where name.hasPrefix(BackupLedgerPart.prefix): return UInt64(BackupLedgerPart.chunk)
            case BackupLedgerPart.indexName: return index.ledgerIndexLimit
            case "manifest.json": return index.manifestLimit
            case "refunds.jsonl":
                if version >= BackupLedgerPart.version { return budget(UInt64(clamping: refundBatchCount ?? 0) + 1, UInt64(RefundBackup.rowLimit + 1)) }
                return 512 * 1024 * 1024
            case "settings.json", BackupFormat.trustFile: return 64_000_000
            case "books/index.json": return version >= BackupLedgerPart.version ? max(10_000_000, budget(UInt64(clamping: books ?? 0), 10_000_000)) : 10_000_000
            case "payroll-headers.json": return 48 * 1024 * 1024
            case let name where name.hasPrefix("books/"): return 60_000_000
            default: return .max
            }
        }
        var dataVersion: Int { version >= 12 ? contentVersion ?? -1 : version }
        var hasSeparateTrust: Bool { version == 15 || (version >= BackupFormat.approvalVersion && salaryTrustEntries != nil) }
        func validateFormat() throws {
            guard BackupFormat.supports(version) else { throw BackupError.newerVersion }
            if version == BackupFormat.approvalVersion, (approvalCount ?? 0) <= 0 { throw BackupError.notBackup }
            if hasSeparateTrust, salaryTrustEntries == nil || (salaryTrustEntries ?? -1) < 0 { throw BackupError.notBackup }
            if version == 14 || (version >= 15 && refundBatchCount != nil) {
                guard let refundBatchCount, refundBatchCount >= 0, version >= BackupLedgerPart.version || refundBatchCount <= 10_000, hasRefundDraft != nil else { throw BackupError.notBackup }
            } else if refundBatchCount != nil || hasRefundDraft != nil { throw BackupError.notBackup }
            if version >= 12 {
                guard [5, 6, 8, 9, 10, 11, 12, 13, 14, 15].contains(dataVersion), payrollDigest?.count == 32, supportingDigest?.count == 32 else { throw BackupError.notBackup }
            }
        }
        func requireContents(in folder: URL) throws {
            if hasData { return }
            guard try BankBackupContents.preview(in: folder, version: version).periods > 0 else { throw BackupError.emptyRestore }
        }
        var hasData: Bool {
            dataVersion == 14 || dataVersion == 15 || hasAccountZeroForm == true || (approvalCount ?? 0) > 0 || csvBatchCount != nil || !months.isEmpty || employees > 0 || deductions > 0 || staff > 0 ||
            (accounts ?? 0) > 0 || (books ?? 0) > 0 || (taxDepositMonths ?? 0) > 0 || (leavePayments ?? 0) > 0 || (salaryTrustEntries ?? 0) > 0 || (contractBatchCount ?? 0) > 0 ||
            (refundBatchCount ?? 0) > 0 || hasRefundDraft == true
        }
    }

    struct MonthRecord: Codable { var name: String; var importedAt: Date; var employeeCount: Int; var deductionCount: Int; var summary: Data? }
    struct EmployeeRecord: Codable { var month: String; var name: String; var rank: String; var workplace: String; var net: Double?; var items: Data?; var details: Data?; var rawColumns: Data?; var headerIndex: Int? = nil; var headerOffset: Int? = nil }
    struct DeductionRecord: Codable { var month: String; var name: String; var title: String; var amount: Double?; var note: String; var rank: String }
    struct StaffRecord: Codable { var name: String; var mother: String; var stat: String; var unified: String; var rank: String; var status: String; var workplace: String; var details: Data }
    struct AccountRecord: Codable { var entity: String; var iban: String; var branch: String; var swift: String; var localAccount: String? = nil }

    /// مفاتيح البيانات المحاسبية ومحتوى المستندات المشتركة بين الجهازين.
    static let settingsKeys = [approvalKey, "deductionNameReviewsV1", AccountZeroForm.key, "foodContractNotesV1", "contractGuaranteeSettlementsV1", ContractArchive.key, BankCSVLibrary.key, LeaveRegister.key, ContractTransferArchive.key,
                               "staffCount", "staffImportedAt", "staffFileName", "staffStatuses", StaffInfo.sourceSizeKey,
                               SalaryTrust.settingsKey, FundingApproval.settingsKey, CustomTransferTemplate.settingsKey,
                               "bankStatementAccountName", "bankStatementIBAN", "bankStatementBranch", "bankStatementLocalAccount", "bankStatementManualAmounts",
                               ContractOverrides.settingsKey, BankReconciliation.settingsKey, TransferRules.settingsKey, "transferPayrollAccountLinks",
                               TransferIssuance.settingsKey, TransferReferencePack.settingsKey, TransferLetterCustomizationStore.settingsKey,
                               TransferLetterEntityLinks.settingsKey, TransferHeaderFont.boldSettingsKey, TransferHeaderFont.regularSettingsKey, ReportSheet.headerKey]

    static func removeExport(_ file: URL) {
        let parent = file.deletingLastPathComponent()
        guard file.lastPathComponent == fileName(), parent.lastPathComponent.hasPrefix("payroll-export-"),
              parent.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: parent)
    }

    /// اسم ثابت: كل نسخة جديدة تحلّ محل السابقة (تاريخ النسخة محفوظ داخلها).
    static func fileName() -> String { "\(prefix).zip" }
}

enum BackupError: LocalizedError {
    case notBackup, unavailableArchive, newerVersion, folderUnavailable, noFolder, emptyArchive, emptyData, emptyRestore, dataLossRisk, sourceChanged
    var errorDescription: String? {
        switch self {
        case .notBackup: tr("الملف ليس نسخة احتياطية من تطبيق الرواتب.", "This file isn't a payroll app backup.")
        case .unavailableArchive: tr("تعذّر التحقق من النسخة السابقة لأن حجمها غير متاح. لم تُستبدل؛ تأكد من توفر الملف ثم أعد المحاولة.", "The previous backup could not be verified because its size is unavailable. It was preserved; make it available and retry.")
        case .newerVersion: tr("النسخة من إصدار أحدث من التطبيق. حدّث التطبيق ثم أعد المحاولة.", "The backup is from a newer app version. Update the app first.")
        case .folderUnavailable: tr("تعذّر الوصول إلى ملف النسخة. اختره من جديد في الإعدادات ← النسخ الاحتياطي.", "The backup file can't be reached. Choose it again in Settings › Backup.")
        case .noFolder: tr("لم يُختر ملف النسخة بعد. اختره من الإعدادات ← النسخ الاحتياطي.", "No backup file chosen yet. Choose it in Settings › Backup.")
        case .emptyArchive: tr("النسخة الناتجة فارغة؛ لم يُستبدل الملف السابق.", "The new backup is empty; the previous file was preserved.")
        case .emptyData: tr("لا توجد بيانات محفوظة للنسخ؛ لم يُستبدل ملف النسخة السابقة.", "There is no saved data to back up; the previous backup was preserved.")
        case .emptyRestore: tr("النسخة المختارة لا تحتوي بيانات؛ لم تُستبدل بيانات التطبيق.", "The selected backup contains no data; app data was preserved.")
        case .sourceChanged: tr("تغيّرت البيانات أثناء تجهيز النسخة. أعد النسخ بعد اكتمال التعديلات.", "The data changed while preparing the backup. Retry once the changes are complete.")
        case .dataLossRisk: tr("النسخة السابقة تحتوي بيانات غير موجودة الآن. لم تُستبدل؛ استرجع البيانات أولاً أو احفظ النسخة الجديدة في مجلد آخر.", "The previous backup contains data missing from this app. It was preserved; restore first or save the new backup in another folder.")
        }
    }
}

/// القراءة والكتابة في الخلفية.
@ModelActor
actor BackupActor {
    func restoreInventory(settings: [String: Data], accounts: Data, books: URL) throws -> RestoreInventory {
        var result = RestoreInventory()
        try result.settings(settings)
        for row in try ExecutionAccountStore.decode(accounts) {
            try result.account(["entity":row.entity,"iban":row.iban,"localAccount":row.localAccount ?? "",
                                "branch":row.branch,"swift":row.swift])
        }
        let index = OfficialBookFiles.index(in: books)
        if FileManager.default.fileExists(atPath: index.path) {
            try result.books(Data(contentsOf: index)) { id in
                try RestoreInventory.hashFile(OfficialBookFiles.file(id, in: books))
            }
        }
        try modelContext.enumerate(FetchDescriptor<Employee>(), batchSize: 512) { row in
            try Task.checkCancellation()
            result.payroll(row.month, deduction: false, name: row.name, rank: row.rank, place: row.workplace,
                           note: "", amount: row.netSalary)
        }
        try modelContext.enumerate(FetchDescriptor<Deduction>(), batchSize: 512) { row in
            try Task.checkCancellation()
            result.payroll(row.month, deduction: true, name: row.employeeName, rank: row.rank, place: row.title,
                           note: row.note, amount: row.amount)
        }
        return result
    }

    /// فهرس صغير يُقرأ من قاعدة البيانات دون نسخ السجلات أو الملفات.
    func safetyManifest() throws -> BackupFormat.Manifest {
        let months = try modelContext.fetch(FetchDescriptor<PayrollMonth>()).map(\.name)
        let employees = try modelContext.fetchCount(FetchDescriptor<Employee>())
        let deductions = try modelContext.fetchCount(FetchDescriptor<Deduction>())
        let staff = try modelContext.fetchCount(FetchDescriptor<StaffMember>())
        let batchArchive = try ContractTransferArchive.read(UserDefaults.standard.ledgerData(forKey: ContractTransferArchive.key) ?? Data())
        let refunds = try RefundBackup.inventory(at: RefundStorage.local.root)
        return BackupFormat.Manifest(version: refunds.count == nil ? BackupFormat.version : 14, createdAt: .now, months: months,
                                     employees: employees, deductions: deductions, staff: staff,
                                     accounts: try ExecutionAccountStore.load().count,
                                     books: try OfficialBookFiles.read().count,
                                     approvalCount: try BackupFormat.approvalCount(UserDefaults.standard.ledgerData(forKey: BackupFormat.approvalKey)),
                                     taxDepositMonths: try BankReconciliation.decode(UserDefaults.standard.data(forKey: BankReconciliation.settingsKey) ?? Data()).taxMonths?.count,
                                     hasAccountZeroForm: UserDefaults.standard.data(forKey: AccountZeroForm.key).map { _ in true },
                                     csvBatchCount: try UserDefaults.standard.data(forKey: BankCSVLibrary.key).map { try BankCSVLibrary.read($0).batches.count },
                                     leavePayments: try LeaveRegister.decode(UserDefaults.standard.ledgerData(forKey: LeaveRegister.key) ?? Data()).rows.count,
                                     salaryTrustEntries: try SalaryTrust.decode(UserDefaults.standard.data(forKey: SalaryTrust.settingsKey) ?? Data()).entries.count,
                                     contractBatchCount: batchArchive.records.count, contractExecutionMarkers: batchArchive.executionMarkers,
                                     refundBatchCount: refunds.count, hasRefundDraft: refunds.draft)
    }

    /// يكتب ملف النسخة (zip) ويعيد رابطه ووصفه.
    func export(settings suppliedSettings: [String: Data], progress: ProgressSink?, validateForTransfer: Bool = false) throws -> (URL, BackupFormat.Manifest) {
        let settings = suppliedSettings.filter { BackupFormat.settingsKeys.contains($0.key) }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("backup-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let encoder = JSONEncoder()

        var expectedDigests: [String: Data] = [:]
        let pace = BackupExportPace()
        func writeLines<S: Sequence>(_ name: String, _ items: S, count: Int, from: Double, to: Double) throws where S.Element: Encodable {
            let url = dir.appendingPathComponent(name)
            _ = fm.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            var hash = SHA256()
            var buffer = Data()
            for (i, item) in items.enumerated() {
                if i.isMultiple(of: 256) { try pace.checkpoint() }
                buffer.append(try encoder.encode(item))
                buffer.append(0x0A)
                if buffer.count > 1_000_000 { hash.update(data: buffer); try handle.write(contentsOf: buffer); buffer.removeAll(keepingCapacity: true) }
                if i % 2000 == 0 { progress?(from + (to - from) * Double(i) / Double(max(1, count))) }
            }
            hash.update(data: buffer)
            try handle.write(contentsOf: buffer)
            try handle.close()
            expectedDigests[name] = Data(hash.finalize())
        }

        let months = try modelContext.fetch(FetchDescriptor<PayrollMonth>())
        try writeLines("months.jsonl", months.lazy.map {
            BackupFormat.MonthRecord(name: $0.name, importedAt: $0.importedAt, employeeCount: $0.employeeCount,
                                     deductionCount: $0.deductionCount, summary: $0.itemSummaryData)
        }, count: months.count, from: 0, to: 0.02)
        func writeModels<T: PersistentModel, R: Encodable>(_ type: T.Type, file: String, from: Double, to: Double, convert: (T) throws -> R) throws -> Int {
            let count = try modelContext.fetchCount(FetchDescriptor<T>())
            let target = dir.appendingPathComponent(file)
            _ = fm.createFile(atPath: target.path, contents: nil)
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            var hash = SHA256()
            var written = 0
            var buffer = Data()
            func flush() throws {
                guard !buffer.isEmpty else { return }
                hash.update(data: buffer)
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: buffer.count <= 2_097_152)
            }
            // SwiftData enumerate can materialize every blob before the first callback.
            // Fetch only IDs up front and reject skipped, repeated or unexpected records.
            var ids = Set(try modelContext.fetchIdentifiers(FetchDescriptor<T>()))
            guard ids.count == count else { throw BackupError.sourceChanged }
            while written < count {
                try pace.checkpoint()
                try autoreleasepool {
                    var request = FetchDescriptor<T>()
                    request.fetchOffset = written
                    request.fetchLimit = min(1024, count - written)
                    let context = ModelContext(modelContainer)
                    context.autosaveEnabled = false
                    let page = try context.fetch(request)
                    guard page.count == request.fetchLimit else { throw BackupError.sourceChanged }
                    for item in page {
                        guard ids.remove(item.persistentModelID) != nil else { throw BackupError.sourceChanged }
                        if written.isMultiple(of: 128) { try pace.checkpoint() }
                        buffer.append(try encoder.encode(convert(item)))
                        buffer.append(0x0A)
                        if buffer.count >= 524_288 { try flush() }
                        written += 1
                    }
                }
                progress?(from + (to - from) * Double(written) / Double(count))
            }
            guard ids.isEmpty, try modelContext.fetchCount(FetchDescriptor<T>()) == count else { throw BackupError.sourceChanged }
            try flush()
            try handle.close()
            expectedDigests[file] = Data(hash.finalize())
            progress?(to)
            return count
        }
        var payroll = CompactPayrollBackup.Writer()
        let employeeCount = try writeModels(Employee.self, file: "employees.jsonl", from: 0.02, to: 0.31) {
            try payroll.pack(BackupFormat.EmployeeRecord(month: $0.month, name: $0.name, rank: $0.rank, workplace: $0.workplace, net: $0.netSalary, items: $0.itemsData, details: $0.detailsData, rawColumns: $0.rawColumnsData))
        }
        let deductionCount = try writeModels(Deduction.self, file: "deductions.jsonl", from: 0.31, to: 0.37) {
            BackupFormat.DeductionRecord(month: $0.month, name: $0.employeeName, title: $0.title, amount: $0.amount, note: $0.note, rank: $0.rank)
        }
        let staffCount = try writeModels(StaffMember.self, file: "staff.jsonl", from: 0.37, to: 0.43) {
            BackupFormat.StaffRecord(name: $0.name, mother: $0.motherKey, stat: $0.statNumber, unified: $0.unifiedNumber,
                                     rank: $0.rank, status: $0.status, workplace: $0.workplace, details: $0.detailsData)
        }
        let accounts = try ExecutionAccountStore.load()
        try writeLines("accounts.jsonl", accounts.lazy.map {
            BackupFormat.AccountRecord(entity: $0.entity, iban: $0.iban, branch: $0.branch, swift: $0.swift, localAccount: $0.localAccount)
        }, count: accounts.count, from: 0.43, to: 0.44)
        let books = try OfficialBookFiles.stage(into: dir.appendingPathComponent("books", isDirectory: true))
        var trustCount: Int?
        if let serialized = settings[SalaryTrust.settingsKey] {
            guard let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            let ledger = try SalaryTrust.decode(data)
            try SalaryTrust.validateBooks(ledger, available: Set(books.map(\.id)))
            trustCount = ledger.entries.count
        }

        if let serialized = settings[ContractOverrides.settingsKey] {
            guard let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            _ = try ContractOverrides.decode(data)
        }
        if let serialized = settings[FundingApproval.settingsKey] {
            guard let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            _ = try FundingApproval.decode(data)
        }
        if let serialized = settings[CustomTransferTemplate.settingsKey] {
            guard let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            _ = try CustomTransferTemplate.decode(data)
        }
        if let serialized = settings[TransferLetterCustomizationStore.settingsKey] {
            guard let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            if !data.isEmpty { try JSONDecoder().decode(TransferLetterCustomizationStore.self, from: data).validateUnifiedTemplates() }
        }
        if let encoded = settings[ContractArchive.key] {
            guard let bytes = try PropertyListSerialization.propertyList(from:encoded,format:nil) as? Data else { throw BackupError.notBackup }
            _ = try ContractArchive.decode(bytes)
        }
        if let encoded = settings["contractGuaranteeSettlementsV1"] {
            guard let bytes = try PropertyListSerialization.propertyList(from: encoded, format: nil) as? Data else { throw BackupError.notBackup }
            _ = try ContractSettlement.decode(bytes)
        }
        let formatVersion = BackupFormat.exportVersion(for: settings)
        let headerEncoder = JSONEncoder()
        headerEncoder.outputFormatting = [.withoutEscapingSlashes]
        try headerEncoder.encode(payroll.headers).write(to: dir.appendingPathComponent(CompactPayrollBackup.schemaFile))
        let batchArchive = try ContractTransferArchive.fromSettings(settings)
        var archiveSettings = settings
        if let trust = archiveSettings[SalaryTrust.settingsKey] {
            // A zero-length marker means the verified ledger pieces hold the exact plist.
            let separate = trust.count <= 64_000_000
            if separate { archiveSettings.removeValue(forKey: SalaryTrust.settingsKey) }
            try (separate ? trust : Data()).write(to: dir.appendingPathComponent(BackupFormat.trustFile))
        }
        let (parts,settingsFile) = try BackupLedgerPart.split(&archiveSettings) { name,data in try data.write(to:dir.appendingPathComponent(name)) }
        try settingsFile.write(to: dir.appendingPathComponent("settings.json"))
        let refunds = try RefundBackup.write(from: RefundStorage.local.root, to: dir.appendingPathComponent(RefundBackup.file))
        let includesRefunds = refunds.present
        let baseVersion = settings[ContractTransferArchive.key] == nil ? BackupFormat.version : 13
        let bookBytes = try dir.appendingPathComponent("books/index.json").resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        let refundBytes = try dir.appendingPathComponent(RefundBackup.file).resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        let inventoryBytes = try JSONEncoder().encode([months.map(\.name), batchArchive.executionMarkers]).count
        let expanded = inventoryBytes >= 990_000 || !parts.isEmpty || books.count > 10_000 || bookBytes >= 10_000_000 || refunds.count > 10_000 || refundBytes > 512 * 1024 * 1024
        if expanded { try JSONEncoder().encode(parts).write(to:dir.appendingPathComponent(BackupLedgerPart.indexName)) }
        let supporting = BackupArchiveVerification.supportingPaths(bookIDs: books.map(\.id), refunds: includesRefunds, trust: trustCount != nil) + (expanded ? [BackupLedgerPart.indexName] : []) + (try BackupLedgerPart.paths(parts, available: fm.contentsOfDirectory(atPath: dir.path).count))
        let approvalCount = try BackupFormat.archivedApprovalCount(settings)
        let ordinaryVersion = trustCount != nil ? 15 : (includesRefunds ? 14 : baseVersion)
        let manifest = BackupFormat.Manifest(version: expanded ? BackupLedgerPart.version : ((approvalCount ?? 0) > 0 ? BackupFormat.approvalVersion : ordinaryVersion), createdAt: .now,
                                             months: months.sorted { $0.sortKey > $1.sortKey }.map(\.name),
                                             employees: employeeCount, deductions: deductionCount, staff: staffCount,
                                             accounts: accounts.count, books: books.count, approvalCount: approvalCount, taxDepositMonths: try BankBackupContents(settings: settings).taxMonths, hasAccountZeroForm: settings[AccountZeroForm.key].map { _ in true }, csvBatchCount: try BankCSVLibrary.backupCount(settings), leavePayments: try LeaveRegister.backupCount(settings), salaryTrustEntries: trustCount,
                                             contractBatchCount: batchArchive.records.count, contractExecutionMarkers: batchArchive.executionMarkers,
                                             refundBatchCount: includesRefunds ? refunds.count : nil, hasRefundDraft: includesRefunds ? refunds.draft : nil,
                                             contentVersion: formatVersion, payrollDigest: payroll.fingerprint.digest,
                                             supportingDigest: try BackupArchiveVerification.supportingDigest(in: dir, paths: supporting, expected: expectedDigests))
        try JSONEncoder().encode(manifest).write(to: dir.appendingPathComponent("manifest.json"))
        let outputDirectory = fm.temporaryDirectory.appendingPathComponent("payroll-export-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let out = outputDirectory.appendingPathComponent(BackupFormat.fileName())
        let files = ["manifest.json", "employees.jsonl"] + supporting
        do {
            try BackupArchiveVerification.create(at: out, source: dir, files: files, manifest: manifest,
                                                 employeeDigest: expectedDigests["employees.jsonl"], pace: pace) { value in
                progress?(0.48 + value * (validateForTransfer ? 0.42 : 0.51))
            }
            if validateForTransfer {
                // تحققت بصمات محتوى ZIP مقابل مجلد التصدير، فنفحص قابلية استرجاع نفس الملفات قبل تنظيفه.
                _ = try restore(from: dir, progress: nil, validateOnly: true)
            }
        } catch {
            try? fm.removeItem(at: outputDirectory)
            throw error
        }
        progress?(1)
        return (out, manifest)
    }

    static func rehearseUpload(from folder: URL) async throws {
        try Task.checkCancellation()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("UploadCheck-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("validation.store")
        let attachments = scratch.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: false)
        do {
            let candidate = try SharedModel.makeDriveStore(at: url)
            let settings = try await BackupActor(modelContainer: candidate).restore(from: folder, progress: nil, staging: attachments)
            for bytes in settings.values {
                try Task.checkCancellation()
                _ = try PropertyListSerialization.propertyList(from: bytes, format: nil)
            }
        }
        try Task.checkCancellation()
        let reopened = try SharedModel.makeDriveStore(at: url)
        let context = ModelContext(reopened)
        let manifest = try JSONDecoder().decode(BackupFormat.Manifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        guard try context.fetchCount(FetchDescriptor<Employee>()) == manifest.employees,
              try context.fetchCount(FetchDescriptor<Deduction>()) == manifest.deductions,
              try context.fetchCount(FetchDescriptor<StaffMember>()) == manifest.staff,
              try context.fetch(FetchDescriptor<PayrollMonth>()).map(\.name).sorted() == manifest.months.sorted()
        else { throw BackupError.notBackup }
    }

    /// يستبدل كل البيانات بمحتوى النسخة. يعيد الإعدادات المحفوظة فيها.
    func restore(from folder: URL, progress: ProgressSink?, recoverable: Bool = false, validateOnly: Bool = false, staging: URL? = nil) throws -> [String: Data] {
        let decoder = JSONDecoder()
        let manifest = try decoder.decode(BackupFormat.Manifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        try manifest.validateFormat()
        try manifest.requireContents(in: folder)
        // Modern archives carry a payroll digest. A private candidate can verify it while writing.
        let verifyPayrollDuringInsert = staging != nil && !validateOnly && manifest.version >= 12
        let passes = validateOnly ? 1.0 : 2.0
        let steps = (verifyPayrollDuringInsert ? 1.0 : passes) * Double(manifest.employees)
            + passes * (Double(manifest.deductions) + Double(manifest.staff))
        var processed = 0
        func processedRecord() {
            processed += 1
            if processed.isMultiple(of: 256), steps > 0 { progress?(Double(processed) / steps) }
        }
        func records<T: Decodable>(_ name: String, _ type: T.Type) throws -> [T] {
            var result: [T] = []
            try BackupLineReader.read(folder.appendingPathComponent(name), maxLineBytes: 64 * 1024 * 1024) { line in
                result.append(try decoder.decode(type, from: line))
            }
            return result
        }
        // فحص كامل بالتدفق قبل حذف أي سجل. البصمة تُقارَن أثناء القراءة الثانية قبل حفظ المعاملة.
        func validate<T: Decodable>(_ name: String, _ type: T.Type) throws -> (count: Int, hash: Data) {
            var count = 0
            var hash = SHA256()
            try BackupLineReader.read(folder.appendingPathComponent(name), maxLineBytes: 64 * 1024 * 1024, onChunk: { hash.update(data: $0) }) { line in
                // Private staging decodes these records on insertion and compares this byte digest.
                if staging == nil || validateOnly { _ = try decoder.decode(type, from: line) }
                count += 1
                processedRecord()
            }
            return (count, Data(hash.finalize()))
        }
        func insertRecords<T: Decodable>(_ name: String, _ type: T.Type, expected: (count: Int, hash: Data),
                                          insert: (Int, T) throws -> Void) throws {
            var count = 0
            var hash = SHA256()
            try BackupLineReader.read(folder.appendingPathComponent(name), maxLineBytes: 64 * 1024 * 1024, onChunk: { hash.update(data: $0) }) { line in
                try insert(count, decoder.decode(type, from: line))
                count += 1
            }
            guard count == expected.count, Data(hash.finalize()) == expected.hash else { throw BackupError.notBackup }
        }
        if manifest.version >= 12 {
            let archivedBooks = try OfficialBookFiles.read(in: folder.appendingPathComponent("books"))
            let paths = BackupArchiveVerification.supportingPaths(bookIDs: archivedBooks.map(\.id), refunds: manifest.refundBatchCount != nil, trust: manifest.hasSeparateTrust) + (manifest.version == BackupLedgerPart.version ? [BackupLedgerPart.indexName] : []) + (try BackupLedgerPart.paths(BackupLedgerPart.index(in:folder,version:manifest.version) ?? [], available: FileManager.default.contentsOfDirectory(atPath: folder.path).count))
            guard try BackupArchiveVerification.supportingDigest(in: folder, paths: paths) == manifest.supportingDigest else {
                throw BackupError.notBackup
            }
        }
        let months = try records("months.jsonl", BackupFormat.MonthRecord.self)
        let employeeDigest: Data?
        if verifyPayrollDuringInsert {
            employeeDigest = manifest.payrollDigest
        } else {
            employeeDigest = try CompactPayrollBackup.read(in: folder, manifest: manifest) { _, _ in processedRecord() }
        }
        let deductions = try validate("deductions.jsonl", BackupFormat.DeductionRecord.self)
        let staff = try validate("staff.jsonl", BackupFormat.StaffRecord.self)
        let accounts: [BackupFormat.AccountRecord]
        if manifest.version >= 2 {
            accounts = try records("accounts.jsonl", BackupFormat.AccountRecord.self)
        } else {
            accounts = []
        }
        guard months.map(\.name).sorted() == manifest.months.sorted(),
              deductions.count == manifest.deductions,
              staff.count == manifest.staff, manifest.version < 2 || manifest.accounts != nil,
              accounts.count == (manifest.accounts ?? 0) else { throw BackupError.notBackup }
        var settings = try BackupLedgerPart.read(from:folder,version:manifest.version)
        if manifest.hasSeparateTrust {
            let trust = try Data(contentsOf:folder.appendingPathComponent(BackupFormat.trustFile))
            if manifest.version >= BackupLedgerPart.version && trust.isEmpty {
                guard settings[SalaryTrust.settingsKey] != nil else { throw BackupError.notBackup }
            } else {
                guard settings[SalaryTrust.settingsKey] == nil else { throw BackupError.notBackup }
                settings[SalaryTrust.settingsKey] = trust
            }
        } else if manifest.version >= 15, settings[SalaryTrust.settingsKey] != nil { throw BackupError.notBackup }
        if let encoded = settings[ContractArchive.key] {
            guard let bytes = try PropertyListSerialization.propertyList(from:encoded,format:nil) as? Data else { throw BackupError.notBackup }
            _ = try ContractArchive.decode(bytes)
        }
        if let encoded = settings["contractGuaranteeSettlementsV1"] {
            guard let bytes = try PropertyListSerialization.propertyList(from: encoded, format: nil) as? Data else { throw BackupError.notBackup }
            _ = try ContractSettlement.decode(bytes)
        }
        if manifest.version >= 12, manifest.dataVersion != BackupFormat.exportVersion(for: settings) { throw BackupError.notBackup }
        for data in settings.values { _ = try PropertyListSerialization.propertyList(from: data, format: nil) }
        let batches = try ContractTransferArchive.fromSettings(settings)
        guard (manifest.version >= 14 || ((manifest.version == 13) == !batches.records.isEmpty)), manifest.contractBatchCount ?? 0 == batches.records.count,
              manifest.contractExecutionMarkers ?? [] == batches.executionMarkers else { throw BackupError.notBackup }
        let existing = try ContractTransferArchive.read(UserDefaults.standard.ledgerData(forKey: ContractTransferArchive.key) ?? Data())
        try batches.checkRestore(over: existing)

        if let serialized = settings[FundingApproval.settingsKey] {
            guard (8...15).contains(manifest.dataVersion), let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            _ = try FundingApproval.decode(data)
        } else if manifest.dataVersion == 8 { throw BackupError.notBackup }
        if let serialized = settings[CustomTransferTemplate.settingsKey] {
            guard (9...15).contains(manifest.dataVersion), let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            _ = try CustomTransferTemplate.decode(data)
        } else if manifest.dataVersion == 9 { throw BackupError.notBackup }
        if let serialized = settings[TransferLetterCustomizationStore.settingsKey] {
            guard let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            let templates = try (data.isEmpty ? TransferLetterCustomizationStore() : JSONDecoder().decode(TransferLetterCustomizationStore.self, from: data))
            try templates.validateUnifiedTemplates()
            if templates.hasUnifiedTemplates && manifest.dataVersion < 10 { throw BackupError.notBackup }
            if !templates.hasUnifiedTemplates && manifest.dataVersion == 10 { throw BackupError.notBackup }
        } else if manifest.dataVersion == 10 { throw BackupError.notBackup }
        if settings[ContractOverrides.settingsKey] == nil,
           let current = try ContractOverrides.currentData(), !(try ContractOverrides.decode(current)).isEmpty {
            throw NSError(domain: "ContractOverride", code: 3, userInfo: [NSLocalizedDescriptionKey: tr("النسخة المختارة لا تحتوي تعديلات العقود الموجودة على الجهاز. احفظ نسخة شاملة وراجع التعديلات قبل الاسترجاع.", "The selected backup does not contain this device’s contract adjustments. Save a full backup and review the adjustments before restoring.")])
        }
        if let serialized = settings[ContractOverrides.settingsKey] {
            guard manifest.dataVersion >= 6, let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            _ = try ContractOverrides.decode(data)
        }
        if settings[SalaryTrust.settingsKey] == nil,
           let saved = UserDefaults.standard.data(forKey: SalaryTrust.settingsKey),
           try SalaryTrust.decode(saved).hasTrustHistory {
            throw SalaryTrust.invalid(tr("النسخة المختارة لا تحتوي دفتر الأمانات الموجود على الجهاز. لم تُستبدل البيانات؛ احفظ نسخة شاملة أولاً واسترجع نسخة تحتوي الدفتر.", "The selected backup does not contain this device’s trust ledger. Data was not replaced; save a full backup and restore one containing the ledger."))
        }
        let restoredTrust: SalaryTrust.Ledger?
        if let serialized = settings[SalaryTrust.settingsKey] {
            guard let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            restoredTrust = try SalaryTrust.decode(data)
        } else { restoredTrust = nil }
        try BackupFormat.validateTrust(restoredTrust, manifest: manifest)
        guard (settings[AccountZeroForm.key] != nil) == (manifest.hasAccountZeroForm == true) else { throw BackupError.notBackup }
        if let plist = settings[AccountZeroForm.key] {
            guard let bytes = try PropertyListSerialization.propertyList(from: plist, format: nil) as? Data else { throw BackupError.notBackup }
            _ = try AccountZeroForm.decode(bytes)
        }
        guard try BankCSVLibrary.backupCount(settings) == manifest.csvBatchCount, (manifest.dataVersion >= 14 || (manifest.dataVersion == 13) == (manifest.csvBatchCount != nil)) else { throw BackupError.notBackup }
        guard (try LeaveRegister.backupCount(settings) ?? 0) == (manifest.leavePayments ?? 0) else { throw BackupError.notBackup }
        guard try BackupFormat.archivedApprovalCount(settings) == manifest.approvalCount else { throw BackupError.notBackup }
        let bankContents = try BankBackupContents(settings: settings)
        if let count = manifest.taxDepositMonths, count != bankContents.taxMonths { throw BackupError.notBackup }
        if let serialized = settings[TransferReferencePack.settingsKey] {
            guard let data = try PropertyListSerialization.propertyList(from: serialized, format: nil) as? Data else { throw BackupError.notBackup }
            _ = try TransferReferencePack.validateData(data)
        }
        let accountData = try ExecutionAccountStore.encode(accounts.map {
            SavedExecutionAccount(entity: $0.entity, iban: $0.iban, branch: $0.branch, swift: $0.swift, localAccount: $0.localAccount)
        })
        let booksFolder = folder.appendingPathComponent("books", isDirectory: true)
        if manifest.version >= 3 {
            guard let expected = manifest.books else { throw BackupError.notBackup }
            let archivedBooks = try OfficialBookFiles.validateArchive(in: booksFolder, expected: expected)
            if let restoredTrust {
                try SalaryTrust.validateBooks(restoredTrust, available: Set(archivedBooks.map(\.id)))
            }
        } else {
            if let restoredTrust {
                try SalaryTrust.validateBooks(restoredTrust, available: [])
            }
            try OfficialBookFiles.write([], in: booksFolder)
        }
        let preparedRefunds: URL?
        if let count = manifest.refundBatchCount, let draft = manifest.hasRefundDraft {
            preparedRefunds = try RefundBackup.prepare(from: folder.appendingPathComponent(RefundBackup.file),
                                                       beside: RefundStorage.local.root, count: count, draft: draft)
        } else { preparedRefunds = nil }
        defer { if let preparedRefunds { try? FileManager.default.removeItem(at: preparedRefunds) } }

        if validateOnly { return settings }
        let preparedBooks = try OfficialBookFiles.prepareReplacement(from: booksFolder)
        var booksInstalled = false
        var previousBooks: URL?
        defer { if !booksInstalled { try? FileManager.default.removeItem(at: preparedBooks) } }

        if recoverable {
            guard let store = modelContainer.configurations.first?.url else { throw BackupError.folderUnavailable }
            try RestoreSafety.prepare(store: store, includeRefunds: preparedRefunds != nil)
        }
        modelContext.autosaveEnabled = false
        var committed = false
        defer {
            if !committed {
                modelContext.rollback()
                if booksInstalled { OfficialBookFiles.rollBackInstallation(previousBooks) }
            }
        }
        // الواجهة تستخدم دفعات صغيرة مع نقطة رجوع على القرص؛ الاختبارات المعزولة تحتفظ بالمعاملة الواحدة.
        let batched = recoverable || staging != nil
        func remove<T: PersistentModel>(_ type: T.Type) throws {
            var descriptor = FetchDescriptor<T>()
            if batched { descriptor.fetchLimit = 256 }
            while true {
                let context = batched ? ModelContext(modelContainer) : modelContext
                context.autosaveEnabled = false
                let items = try context.fetch(descriptor)
                if items.isEmpty { break }
                for item in items { context.delete(item) }
                if batched { try context.save() } else { break }
            }
        }
        try remove(Employee.self); try remove(Deduction.self)
        try remove(PayrollMonth.self); try remove(StaffMember.self)
        var destination = batched ? ModelContext(modelContainer) : modelContext
        destination.autosaveEnabled = false
        func flush() throws {
            try destination.save()
            if batched { destination = ModelContext(modelContainer); destination.autosaveEnabled = false }
            if staging != nil {
                try Task.checkCancellation()
                switch ProcessInfo.processInfo.thermalState {
                case .serious: Thread.sleep(forTimeInterval: 0.06)
                case .critical: Thread.sleep(forTimeInterval: 0.2)
                default: break
                }
                try Task.checkCancellation()
            }
        }
        for r in months {
            let m = PayrollMonth(name: r.name, employeeCount: r.employeeCount, deductionCount: r.deductionCount)
            m.importedAt = r.importedAt
            m.itemSummaryData = r.summary
            destination.insert(m)
        }
        let insertedDigest = try CompactPayrollBackup.read(in: folder, manifest: manifest) { i, r in
            let e = Employee(month: r.month, name: r.name, rank: r.rank, workplace: r.workplace, netSalary: r.net)
            e.itemsData = r.items
            e.detailsData = r.details
            e.rawColumnsData = r.rawColumns
            destination.insert(e)
            if batched && i % 256 == 255 { try flush() }
            processedRecord()
        }
        guard insertedDigest == employeeDigest else { throw BackupError.notBackup }
        try insertRecords("deductions.jsonl", BackupFormat.DeductionRecord.self, expected: deductions) { i, r in
            destination.insert(Deduction(month: r.month, employeeName: r.name, title: r.title, amount: r.amount, note: r.note, rank: r.rank))
            if batched && i % 256 == 255 { try flush() }
            processedRecord()
        }
        try insertRecords("staff.jsonl", BackupFormat.StaffRecord.self, expected: staff) { i, r in
            let s = StaffMember(name: r.name, mother: "", statNumber: r.stat, unifiedNumber: r.unified,
                                rank: r.rank, status: r.status, workplace: r.workplace, sections: [])
            s.motherKey = r.mother
            s.detailsData = r.details
            destination.insert(s)
            if batched && i % 256 == 255 { try flush() }
            processedRecord()
        }
        if let staging {
            try destination.save()
            if let preparedRefunds {
                try RefundPayrollSearch.relinkDraft(in: RefundStorage(root: preparedRefunds), context: destination)
                try FileManager.default.moveItem(at: preparedRefunds, to: staging.appendingPathComponent("refunds"))
            }
            try accountData.write(to: staging.appendingPathComponent("accounts"), options: .atomic)
            try FileManager.default.moveItem(at: preparedBooks, to: staging.appendingPathComponent("books"))
            progress?(1)
            committed = true
            return settings.filter { BackupFormat.settingsKeys.contains($0.key) }
        }
        previousBooks = try OfficialBookFiles.installPrepared(preparedBooks)
        booksInstalled = true
        try destination.save()
        if let preparedRefunds {
            try RefundPayrollSearch.relinkDraft(in: RefundStorage(root: preparedRefunds), context: destination)
            try RefundBackup.install(preparedRefunds, at: RefundStorage.local.root)
        }
        ExecutionAccountStore.saveEncoded(accountData)
        if let previousBooks { try? FileManager.default.removeItem(at: previousBooks) }
        progress?(1)
        committed = true
        return settings.filter { BackupFormat.settingsKeys.contains($0.key) }
    }
}

enum BackupSchedule: String, CaseIterable {
    case off, hourly, daily

    var interval: TimeInterval? {
        switch self {
        case .off: nil
        case .hourly: 60 * 60
        case .daily: 24 * 60 * 60
        }
    }
}

@MainActor @Observable
final class BackupManager {
    static let shared = BackupManager()
    static let autoKey = "autoBackupEnabled"
    static let scheduleKey = "backupSchedule"
    /// رابط محفوظ (bookmark) لملف النسخة الذي حفظه المستخدم في iCloud Drive: كل نسخة جديدة تُكتب فوقه.
    private static let fileKey = "autoBackupFile"
    private static let folderKey = "autoBackupFolder"
    static let subfolder = "نسخ الرواتب"
    private static let lastKey = "autoBackupLast"
    private static let sizesKey = "backupSectionSizes"
    private static let previousSizesKey = "previousBackupSectionSizes"
    private static let previousSizeKey = "previousBackupFileSize"
    var sizes: BackupSizes? { Self.savedSizes(Self.sizesKey) }
    var previousSizes: BackupSizes? { Self.savedSizes(Self.previousSizesKey) }
    var previousSize: Int64 { Int64(UserDefaults.standard.integer(forKey: Self.previousSizeKey)) }
    private static func savedSizes(_ key: String) -> BackupSizes? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(BackupSizes.self, from: $0) }
    }
    private static func recordSizes(_ sizes: BackupSizes) {
        let defaults = UserDefaults.standard
        defaults.set(defaults.data(forKey: sizesKey), forKey: previousSizesKey)
        defaults.set(defaults.integer(forKey: lastSizeKey), forKey: previousSizeKey)
        defaults.set(try? JSONEncoder().encode(sizes), forKey: sizesKey)
        defaults.set(Int(sizes.total), forKey: lastSizeKey)
    }
    private static let detailsKey = "currentArchiveDetailsV1"
    private static let importedKey = "localArchiveImportedAt"
    var details: BackupSizes? {
        _ = version
        return Self.savedSizes(Self.detailsKey) ?? sizes
    }
    var importedAt: Date? {
        _ = version
        return UserDefaults.standard.object(forKey: Self.importedKey) as? Date
    }
    func rememberArchive(_ sizes: BackupSizes) {
        UserDefaults.standard.set(try? JSONEncoder().encode(sizes), forKey: Self.detailsKey)
        version += 1
    }
    func rememberTransfer(from folder: URL, imported: Bool = false) {
        let defaults = UserDefaults.standard
        if imported { defaults.set(Date(), forKey: Self.importedKey) }
        if let data = try? Data(contentsOf: folder.appendingPathComponent(BackupSizes.receipt)),
           let sizes = try? JSONDecoder().decode(BackupSizes.self, from: data) {
            rememberArchive(sizes)
        } else if imported {
            defaults.removeObject(forKey: Self.detailsKey)
            defaults.removeObject(forKey: Self.sizesKey)
            version += 1
        }
    }
    private(set) var measuringDetails = false
    private(set) var measurementMessage: String?
    func measureExistingDataIfNeeded() async {
        guard details?.settings == nil, !measuringDetails, workSyncAvailable, !WorkspaceSync.shared.busy else { return }
        isWorking = true
        measuringDetails = true
        measurementMessage = nil
        defer { measuringDetails = false; isWorking = false }
        let revision = version
        do {
            let (file, _) = try await makeBackup(title: "", forCloudTransfer: true)
            defer { BackupFormat.removeExport(file) }
            var measured = try await Task.detached(priority: .utility) { try BackupSizes.read(file) }.value
            guard revision == version, details?.settings == nil, !Task.isCancelled else { return }
            // تاريخ ملف القياس المؤقت ليس تاريخ النسخة التي استوردها المستخدم.
            measured.createdAt = nil
            rememberArchive(measured)
        } catch BackupError.emptyData {
            measurementMessage = tr("لا توجد بيانات محفوظة للنسخ بعد.", "There is no saved data to back up yet.")
        } catch {
            measurementMessage = tr("تعذّر قياس حجم البيانات الحالية.", "Could not measure the current data.")
        }
    }
    private static let lastSizeKey = "autoBackupLastSize"
    private static let lastPlaceKey = "autoBackupLastPlace"
    private static let errorKey = "autoBackupLastError"
    private static let errorAtKey = "autoBackupLastErrorAt"
    /// آخر تغيير في البيانات (استيراد أو حذف): إذا كان بعد آخر نسخة ناجحة تُعاد المحاولة تلقائياً.
    private static let changedKey = "backupDataChangedAt"
    private static var backupChangeDate: Date? {
        UserDefaults.standard.object(forKey: changedKey) as? Date
    }
    /// آخر تغيير شملته نسخة ناجحة أو أزاله استرجاع مؤكد؛ لا يغيّر تاريخ النسخة المعروض.
    private static let acknowledgedChangeKey = "backupAcknowledgedChangeAt"
    /// فهرس آخر نسخة ناجحة أو مسترجعة؛ لا يحتوي أسماء أشخاص أو مبالغ.
    private static let safetyManifestKey = "backupSafetyManifestV1"
    /// اختبار المحاكي: مسار ملف بدل iCloud.
    private static let testFileKey = "backupTestFile"

    var isWorking = false
    var message: String?
    /// تحذير محلي يعتمد على فهرس سابق، ولا يغيّر البيانات أو النسخة.
    var integrityWarning = false
    private var checkingIntegrity = false
    /// نسخة تنتظر تأكيد الاسترجاع.
    var pendingRestore: (folder: URL, manifest: BackupFormat.Manifest, bank: BankBackupContents?)?
    var version = 0
    /// القيم المستعادة تمنع احتساب إشعارات AppStorage المتأخرة كتعديل يدوي.
    private var restoredSettingValues: [String: Data] = [:]

    var lastBackup: Date? { UserDefaults.standard.object(forKey: Self.lastKey) as? Date }
    var hasUnbackedChanges: Bool {
        return Self.hasPendingChange(Self.backupChangeDate,
                                     acknowledged: UserDefaults.standard.object(forKey: Self.acknowledgedChangeKey) as? Date,
                                     lastBackup: lastBackup)
    }
    private static func hasPendingChange(_ changed: Date?, acknowledged: Date?, lastBackup: Date?) -> Bool {
        guard let changed else { return false }
        return changed > (acknowledged ?? lastBackup ?? .distantPast)
    }
    var lastSize: Int64 { Int64(UserDefaults.standard.integer(forKey: Self.lastSizeKey)) }
    var lastPlace: String { UserDefaults.standard.string(forKey: Self.lastPlaceKey) ?? "" }
    var lastError: String? { UserDefaults.standard.string(forKey: Self.errorKey) }
    var lastErrorAt: Date? { UserDefaults.standard.object(forKey: Self.errorAtKey) as? Date }
    static var autoEnabled: Bool { UserDefaults.standard.bool(forKey: autoKey) }
    nonisolated static var manualOnly: Bool {
        #if targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "autoBackupTest") { return false }
        #endif
        return true
    }
    static var schedule: BackupSchedule {
        BackupSchedule(rawValue: UserDefaults.standard.string(forKey: scheduleKey) ?? "") ?? .off
    }

    /// "iCloud Drive › نسخ الرواتب"، أو nil إذا لم يُختر مكان.
    var folderName: String? {
        _ = version
        return resolveFile().map { Self.placeName($0.deletingLastPathComponent()) }
    }

    /// سطر الحالة في صفحة الإعدادات.
    var statusLine: String {
        _ = version
        if integrityWarning { return tr("⚠️ تعذّر التحقق من اكتمال البيانات", "⚠️ Data completeness could not be verified") }
        guard let lastBackup else { return tr("لم تُحفظ نسخة بعد", "No backup saved yet") }
        if hasUnbackedChanges { return tr("تغيّرت البيانات منذ آخر نسخة", "Data changed since the last backup") }
        return tr("آخر نسخة: \(Self.relative(lastBackup))", "Last backup: \(Self.relative(lastBackup))")
    }

    var statusColor: Color {
        _ = version
        if integrityWarning || (lastBackup != nil && hasUnbackedChanges) { return .orange }
        return lastBackup == nil ? .secondary : .green
    }

    static func relative(_ date: Date) -> String {
        date.formatted(.relative(presentation: .named).locale(AppSettings.locale))
    }

    /// "iCloud Drive › نسخ الرواتب" أو مسار المجلد.
    nonisolated static func placeName(_ url: URL) -> String {
        let parts = url.pathComponents
        if let i = parts.firstIndex(where: { $0.hasPrefix("com~apple~CloudDocs") }) {
            return (["iCloud Drive"] + parts[(i + 1)...]).joined(separator: " › ")
        }
        if url.path.contains("Mobile Documents") { return "iCloud Drive › " + parts.suffix(2).joined(separator: " › ") }
        return parts.suffix(2).joined(separator: " › ")
    }

    // MARK: - مكان النسخة

    /// تصدير نسخة مستقلة يفتح نافذة «حفظ» التي يختار منها المستخدم المكان.
    func chooseLocation() {
        guard !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else {
            message = tr("انتظر انتهاء الاستيراد قبل إنشاء نسخة احتياطية.", "Wait for the import to finish before creating a backup.")
            return
        }
        guard workSyncAvailable, !WorkspaceSync.shared.busy else { return }
        isWorking = true
        let changeWatermark = Self.backupChangeDate
        Task {
            defer { isWorking = false; version += 1 }
            let work = LocalBackupWork.shared
            work.begin(.preparing)
            var openingFiles = false
            do {
                let preparing = Task { try await makeBackup(title: work.title, forCloudTransfer: true, transferProgress: work.sink()) }
                work.cancelWork = { preparing.cancel() }
                let url = try await preparing.value.0
                defer { BackupFormat.removeExport(url) }
                try work.check()
                let measuring = Task.detached(priority: .utility) { try BackupSizes.read(url) }
                work.cancelWork = { measuring.cancel() }
                let sizes = try await measuring.value
                try work.check()
                work.finish(success: true)
                openingFiles = true
                while UIApplication.shared.applicationState != .active || AppLock.shared.isLocked || AppLock.shared.pendingForegroundCheck {
                    try await Task.sleep(for: .seconds(1))
                }
                guard let saved = try await FilePicker.saveCopy(url) else { return }
                let defaults = UserDefaults.standard
                // التصدير يحفظ نسخة، ولا يضمن صلاحية تحديثها بعد إغلاق نافذة الملفات.
                defaults.removeObject(forKey: Self.fileKey)
                defaults.removeObject(forKey: Self.folderKey)
                rememberArchive(sizes)
                defaults.set(Date(), forKey: Self.lastKey)
                defaults.set(changeWatermark ?? Date.distantPast, forKey: Self.acknowledgedChangeKey)
                Self.recordSizes(sizes)
                defaults.set(Self.placeName(saved.deletingLastPathComponent()), forKey: Self.lastPlaceKey)
                defaults.removeObject(forKey: Self.errorKey)
                defaults.removeObject(forKey: Self.errorAtKey)
                BackupBackground.schedule()
                await FilePicker.waitUntilSettled()
                message = tr("حُفظت النسخة في المكان الذي اخترته.", "Backup saved to the location you chose.")
            } catch {
                let step = openingFiles ? tr("فتح نافذة الملفات", "Opening Files") : work.title
                if !openingFiles { work.finish(success: false) }
                let reason: String
                if error is CancellationError {
                    reason = tr("توقّف تجهيز النسخة. أعد المحاولة وأبقِ التطبيق مفتوحاً.", "Preparation stopped. Retry with the app open.")
                } else if error is FilePicker.ExportError {
                    reason = tr("تعذّر فتح نافذة الحفظ. أغلق النوافذ المفتوحة وأعد المحاولة.", "Could not open the save dialog. Close open dialogs and retry.")
                } else if Self.outOfSpace(error) {
                    reason = tr("المساحة المتاحة لا تكفي. حرّر مساحة على الآيفون وأعد المحاولة.", "Not enough storage. Free space on the iPhone and retry.")
                } else if let known = error as? BackupError {
                    reason = known.localizedDescription
                } else {
                    let code = (error as NSError).code
                    reason = tr("تعذّر إكمال الحفظ. رمز الخطأ \(code).", "Could not finish saving. Error code \(code).")
                }
                message = step + "\n" + reason
            }
        }
    }

    private static func outOfSpace(_ error: Error) -> Bool {
        var cause: NSError? = error as NSError
        for _ in 0..<5 {
            guard let current = cause else { break }
            if (current.domain == NSCocoaErrorDomain && current.code == NSFileWriteOutOfSpaceError) ||
                (current.domain == NSPOSIXErrorDomain && current.code == Int(ENOSPC)) { return true }
            cause = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    private func resolveBookmark(_ key: String) -> URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale {
            let granted = url.startAccessingSecurityScopedResource()
            if let fresh = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(fresh, forKey: key)
            }
            if granted { url.stopAccessingSecurityScopedResource() }
        }
        return url
    }

    private func resolveFile() -> URL? {
        if let test = UserDefaults.standard.string(forKey: Self.testFileKey) { return URL(fileURLWithPath: test) }
        if let folder = resolveBookmark(Self.folderKey) { return folder.appendingPathComponent(BackupFormat.fileName()) }
        return resolveBookmark(Self.fileKey)
    }

    // MARK: - إنشاء نسخة

    private func makeBackup(title: String, forCloudTransfer: Bool = false, validateForTransfer: Bool = false, transferProgress: ProgressSink? = nil) async throws -> (URL, BackupFormat.Manifest) {
        RefundDraft.shared.flushAmount()
        if let error = RefundDraft.shared.storageError { throw NSError(domain: "RefundBackup", code: 1, userInfo: [NSLocalizedDescriptionKey: error]) }
        let revision = Self.backupChangeDate
        let staffRevision = StaffImportState.shared.version
        let progress = forCloudTransfer ? nil : ImportProgress.shared
        progress?.begin(title)
        defer { progress?.end() }
        let sink = transferProgress ?? progress?.sink(0, 1, tr("تجهيز النسخة", "Preparing backup"))
        let container = SharedModel.container
        let export = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let settings = try BackupFormat.captureSettings()
            return try await BackupActor(modelContainer: container).export(settings: settings, progress: sink, validateForTransfer: validateForTransfer)
        }
        let result = try await withTaskCancellationHandler {
            try await export.value
        } onCancel: { export.cancel() }
        guard revision == Self.backupChangeDate,
              staffRevision == StaffImportState.shared.version, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else {
            BackupFormat.removeExport(result.0)
            throw BackupError.sourceChanged
        }
        // حاوية جديدة فارغة بعد إعادة تثبيت التطبيق لا يجوز أن تمحو آخر نسخة صالحة.
        guard result.1.hasData || (try? BankReconciliation.decode(UserDefaults.standard.data(forKey: BankReconciliation.settingsKey) ?? Data()).periods.isEmpty) == false else {
            BackupFormat.removeExport(result.0)
            throw BackupError.emptyData
        }
        return result
    }

    nonisolated static func replaceVerifiedArchive(_ url: URL, size preparedSize: Int64, manifest: BackupFormat.Manifest, at file: URL) throws {
        var coordinationError: NSError?
        var writeError: Error?
        var didWrite = false
        // تنسيق الاستبدال مع مزود الملفات يحافظ على صلاحية الوصول المختارة.
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordinationError) { target in
            do {
                try Self.checkReplacement(manifest, at: target)
                // تُكتب النسخة إلى ملف مجاور ثم تُستبدل دفعة واحدة؛ تبقى القديمة عند فشل الكتابة.
                let contents = try Data(contentsOf: url, options: .mappedIfSafe)
                guard contents.count > 0, Int64(contents.count) == preparedSize else { throw BackupError.emptyArchive }
                try contents.write(to: target, options: .atomic)
                didWrite = true
            } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError {
            if !FileManager.default.fileExists(atPath: file.path) { throw BackupError.folderUnavailable }
            throw error
        }
        guard didWrite else { throw BackupError.folderUnavailable }
    }

    /// يمنع تحديث حاوية ناقصة من محو أشهر أو ملاك أو حسابات كانت في نسخة iCloud السابقة.
    nonisolated static func checkReplacement(_ current: BackupFormat.Manifest, at file: URL) throws {
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: file.path) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError) { return }
        // حجم iCloud قد يكون صفراً لملف لم يُنزّل؛ لا نعتبر ذلك إذناً بمحو النسخة.
        if (attributes[.size] as? NSNumber)?.intValue == 0 { throw BackupError.unavailableArchive }
        let archive = try Archive(url: file, accessMode: .read)
        let entries = try CheckedArchive.Index(archive, backupURL: file)
        guard let entry = entries["manifest.json"] else { throw BackupError.notBackup }
        let data = try CheckedArchive.data(entry, from: archive, limit: entries.manifestLimit)
        let previous = try JSONDecoder().decode(BackupFormat.Manifest.self, from: data)
        try previous.validateFormat()
        try checkMissingData(current, previous: previous)
    }

    nonisolated static func checkMissingData(_ current: BackupFormat.Manifest, previous: BackupFormat.Manifest) throws {
        let lostMonth = !Set(previous.months).isSubset(of: Set(current.months))
        let lostRows = previous.employees > 0 && current.employees == 0 ||
            previous.deductions > 0 && current.deductions == 0 ||
            previous.staff > 0 && current.staff == 0 ||
            (previous.accounts ?? 0) > 0 && (current.accounts ?? 0) == 0 ||
            (previous.books ?? 0) > 0 && (current.books ?? 0) == 0 ||
            (previous.salaryTrustEntries ?? 0) > 0 && (current.salaryTrustEntries ?? 0) == 0
        guard previous.hasAccountZeroForm != true || current.hasAccountZeroForm == true else { throw BackupError.dataLossRisk }
        guard previous.csvBatchCount == nil || current.csvBatchCount != nil else { throw BackupError.dataLossRisk }
        guard previous.refundBatchCount == nil || current.refundBatchCount != nil else { throw BackupError.dataLossRisk }
        guard !lostMonth && !lostRows, Set(previous.contractExecutionMarkers ?? []).isSubset(of: Set(current.contractExecutionMarkers ?? [])) else { throw BackupError.dataLossRisk }
    }

    /// يسجل خط الأساس لأول مرة فقط بعد التأكد من وجود بيانات في القاعدة.
    func establishSafetyBaseline() async {
        guard UserDefaults.standard.data(forKey: Self.safetyManifestKey) == nil else { return }
        let container = SharedModel.container
        do {
            let manifest = try await Task.detached(priority: .utility) {
                try await BackupActor(modelContainer: container).safetyManifest()
            }.value
            guard UserDefaults.standard.data(forKey: Self.safetyManifestKey) == nil,
                  manifest.hasData || (try? BankReconciliation.decode(UserDefaults.standard.data(forKey: BankReconciliation.settingsKey) ?? Data()).periods.isEmpty) == false else { return }
            Self.rememberSafetyManifest(manifest)
            integrityWarning = false
        } catch { /* لا ننشئ خط أساس من قراءة ناقصة. */ }
    }

    /// فحص القراءة فقط عند فتح التطبيق؛ لا نعتمد نتيجة تزامنت مع استيراد أو استرجاع.
    func refreshIntegrityWarning() async {
        guard !checkingIntegrity, !isWorking, pendingRestore == nil,
              !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting,
              let data = UserDefaults.standard.data(forKey: Self.safetyManifestKey) else { return }
        guard let previous = try? JSONDecoder().decode(BackupFormat.Manifest.self, from: data) else {
            integrityWarning = true
            return
        }
        checkingIntegrity = true
        defer { checkingIntegrity = false }
        let originalVersion = version
        let staffVersion = StaffImportState.shared.version
        let container = SharedModel.container
        do {
            let current = try await Task.detached(priority: .utility) {
                try await BackupActor(modelContainer: container).safetyManifest()
            }.value
            guard !isWorking, pendingRestore == nil, !ImportCenter.shared.isBusy,
                  !StaffImportState.shared.isImporting, version == originalVersion,
                  StaffImportState.shared.version == staffVersion,
                  UserDefaults.standard.data(forKey: Self.safetyManifestKey) == data else { return }
            integrityWarning = (try? Self.checkMissingData(current, previous: previous)) == nil
        } catch {
            // لا نعتبر فشل القراءة دليلاً على سلامة البيانات.
            integrityWarning = true
        }
    }

    /// حماية مستقلة عن مزود التخزين، حتى لو فُقد الوصول للنسخة السابقة.
    private static func checkSafetyManifest(_ current: BackupFormat.Manifest) throws {
        guard let data = UserDefaults.standard.data(forKey: safetyManifestKey) else { return }
        let previous: BackupFormat.Manifest
        do { previous = try JSONDecoder().decode(BackupFormat.Manifest.self, from: data) }
        catch { throw BackupError.dataLossRisk }
        try checkMissingData(current, previous: previous)
    }

    private static func rememberSafetyManifest(_ manifest: BackupFormat.Manifest) {
        guard let data = try? JSONEncoder().encode(manifest) else { return }
        UserDefaults.standard.set(data, forKey: safetyManifestKey)
    }

    func markChanged() {
        UserDefaults.standard.set(Date(), forKey: Self.changedKey)
        version += 1
    }

    /// قد يصل إشعار إعداد مستعاد لاحقاً، حتى بعد انتهاء تطبيق قيم النسخة.
    func markSettingChanged(_ key: String) {
        guard BackupFormat.settingsKeys.contains(key) else { return }
        if let restored = restoredSettingValues[key],
           Self.isRestoredSetting(try? UserDefaults.standard.ledgerObject(forKey: key), equalTo: restored) { return }
        restoredSettingValues.removeValue(forKey: key)
        markChanged()
    }

    private static func isRestoredSetting(_ value: Any?, equalTo restored: Data) -> Bool {
        guard let value,
              let current = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) else { return false }
        return current == restored
    }

    /// بيانات تغيّرت بعد آخر نسخة ناجحة أو حان موعد النسخة الدورية.
    var needsBackup: Bool {
        guard !Self.manualOnly, resolveFile() != nil else { return false }
        // لا نحاول كل دقيقة عند تعذّر الاتصال بمزود iCloud.
        if let lastErrorAt, Date().timeIntervalSince(lastErrorAt) < 10 * 60 { return false }
        let changed = Self.backupChangeDate
        let acknowledged = UserDefaults.standard.object(forKey: Self.acknowledgedChangeKey) as? Date
        let pendingChange = Self.hasPendingChange(changed, acknowledged: acknowledged, lastBackup: lastBackup) &&
            changed.map { Date().timeIntervalSince($0) >= 120 } == true
        let afterImport = Self.autoEnabled && (pendingChange || lastError != nil)
        let periodic = Self.schedule.interval.map { Date().timeIntervalSince(lastBackup ?? .distantPast) >= $0 } ?? false
        return afterImport || periodic
    }

    /// عند فتح التطبيق أو الخروج منه: يكمل نسخة فاتت (مثلاً أُغلق التطبيق أثناء النسخ أو فشلت المحاولة).
    func autoBackupIfNeeded() async {
        guard needsBackup, !isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else { return }
        _ = await backupToDestination()
    }

    /// نسخ تلقائي بعد الاستيراد. يعيد سطر النتيجة لرسالة الاستيراد.
    func autoBackup() async -> String? {
        markChanged()
        guard Self.autoEnabled, !Self.manualOnly else { return nil }
        guard resolveFile() != nil else { return "⚠️ " + BackupError.noFolder.localizedDescription }
        return await backupToDestination()
    }

    /// يكتب النسخة فوق ملف النسخة المحفوظ في iCloud (نسخة واحدة دائماً) ويحفظ النتيجة نجاحاً أو فشلاً.
    @discardableResult
    private func backupToDestination() async -> String? {
        guard !isWorking else { return nil }
        guard !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else {
            return tr("⚠️ انتظر انتهاء الاستيراد قبل النسخ.", "⚠️ Wait for the import to finish before backing up.")
        }
        if Self.manualOnly { return tr("استخدم حفظ نسخة للخدمة المختارة.", "Use Save backup for the selected service.") }
        guard let file = resolveFile() else {
            message = BackupError.noFolder.localizedDescription
            return "⚠️ " + BackupError.noFolder.localizedDescription
        }
        isWorking = true
        let changeWatermark = Self.backupChangeDate
        defer { isWorking = false; version += 1 }
        // يكمل النسخ حتى لو خرج المستخدم من التطبيق أثناءه.
        let task = UIApplication.shared.beginBackgroundTask(withName: "backup")
        defer { if task != .invalid { UIApplication.shared.endBackgroundTask(task) } }
        do {
            let (url, manifest) = try await makeBackup(title: tr("نسخ احتياطي", "Backing up"))
            defer { BackupFormat.removeExport(url) }
            try Self.checkSafetyManifest(manifest)
            let sizes = try await Task.detached { try BackupSizes.read(url) }.value
            let scope = resolveBookmark(Self.folderKey) ?? file
            let refreshedBookmark = try await Task.detached(priority: .utility) { () throws -> Data? in
                let granted = scope.startAccessingSecurityScopedResource()
                defer { if granted { scope.stopAccessingSecurityScopedResource() } }
                try Self.replaceVerifiedArchive(url, size: sizes.total, manifest: manifest, at: file)
                // حجم مزود iCloud الوصفي قد يبقى صفراً مؤقتاً بعد الكتابة؛ نعتمد حجم البيانات المكتوبة.
                let bookmark = try? file.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
                return bookmark
            }.value
            if UserDefaults.standard.data(forKey: Self.folderKey) == nil,
               UserDefaults.standard.string(forKey: Self.testFileKey) == nil,
               let refreshedBookmark {
                UserDefaults.standard.set(refreshedBookmark, forKey: Self.fileKey)
            }
            let place = Self.placeName(file.deletingLastPathComponent())
            let defaults = UserDefaults.standard
            defaults.set(Date(), forKey: Self.lastKey)
            defaults.set(changeWatermark ?? Date.distantPast, forKey: Self.acknowledgedChangeKey)
            Self.recordSizes(sizes)
            rememberArchive(sizes)
            defaults.set(place, forKey: Self.lastPlaceKey)
            Self.rememberSafetyManifest(manifest)
            integrityWarning = false
            defaults.removeObject(forKey: Self.errorKey)
            defaults.removeObject(forKey: Self.errorAtKey)
            BackupBackground.schedule()
            return tr("☁️ حُفظت نسخة احتياطية: \(place).", "☁️ Backup saved: \(place).")
        } catch {
            let reason = (error as? BackupError)?.localizedDescription ?? error.localizedDescription
            UserDefaults.standard.set(reason, forKey: Self.errorKey)
            UserDefaults.standard.set(Date(), forKey: Self.errorAtKey)
            return tr("⚠️ تعذّر النسخ الاحتياطي التلقائي: \(reason)", "⚠️ Auto backup failed: \(reason)")
        }
    }

    /// اختبار المحاكي (-autoBackupTest YES): ملف تجريبي بدل iCloud، نسختان فوق نفس الملف.
    func autoBackupSelfTest() async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("icloud-test", isDirectory: true).appendingPathComponent(Self.subfolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(BackupFormat.fileName())
        UserDefaults.standard.set(file.path, forKey: Self.testFileKey)
        UserDefaults.standard.set(true, forKey: Self.autoKey)
        let line = await autoBackup() ?? "nil"
        let firstSize = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        let again = await backupToDestination() ?? "nil"
        let replacementSize = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        // نسخة دورية بلا استيراد جديد: الموعد وحده يكفي لتشغيلها.
        UserDefaults.standard.set(BackupSchedule.hourly.rawValue, forKey: Self.scheduleKey)
        UserDefaults.standard.set(Date().addingTimeInterval(-2 * 60 * 60), forKey: Self.lastKey)
        let periodicDue = needsBackup
        await autoBackupIfNeeded()
        let periodicSize = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        let count = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).count
        let valid = (try? Archive(url: file, accessMode: .read))?["manifest.json"] != nil
        // Report independent failures separately; never hide a failing component behind another.
        #if targetEnvironment(simulator)
        let scanOK: Bool, decorOK: Bool
        var diagnostic = ""
        do { scanOK = try OfficialBookScanEnhancement.selfTest() }
        catch { scanOK = false; diagnostic += " scanError=\(error.localizedDescription)" }
        do { decorOK = try PDFDecor.selfTest() }
        catch { decorOK = false; diagnostic += " decorError=\(error.localizedDescription)" }
        #else
        let scanOK = true, decorOK = true
        let diagnostic = ""
        #endif
        let trustOK = SalaryTrustSelfTest.run()
        let trustPDFOK = await SalaryTrustSelfTest.pdf()
        let breakdownOK = sizes?.total == Int64(periodicSize) && previousSizes?.total == Int64(replacementSize)
        let measuredArchiveOK = details?.createdAt != nil && details?.settings != nil && (details?.trust != nil || details?.trustBeforeCompression != nil)
        let passed = measuredArchiveOK && breakdownOK && firstSize > 0 && replacementSize > 0 && periodicSize > 0 && lastSize == Int64(periodicSize)
            && periodicDue && valid && lastError == nil && count == 1 && trustOK && trustPDFOK && scanOK && decorOK
        LaunchOptions.writeReport("autobackup=\(passed ? "ok" : "failed") sizeBreakdown=\(breakdownOK) measuredArchive=\(measuredArchiveOK) trust=\(trustOK) trustPDF=\(trustPDFOK) scan=\(scanOK) decor=\(decorOK) size=\(periodicSize) recorded=\(lastSize) due=\(periodicDue) zip=\(valid) files=\(count) line=\(line) again=\(again)\(diagnostic)")
    }

    // MARK: - الاسترجاع

    func pickRestore() {
        guard !isWorking, pendingRestore == nil else { return }
        FilePicker.present(types: [.zip], multiple: false) { [weak self] urls in
            guard let self, let url = urls.first, !self.isWorking, self.pendingRestore == nil else { return }
            Task { await self.openPickedBackup(url) }
        }
    }

    func openPickedBackup(_ url: URL) async {
        defer { ImportCenter.removeCopy(url) }
        guard workSyncAvailable, !WorkspaceSync.shared.busy else {
            message = tr("انتظر انتهاء العملية الجارية ثم اختر النسخة.", "Wait for the current operation, then select the backup.")
            return
        }
        isWorking = true
        let work = LocalBackupWork.shared
        work.begin(.checking)
        let inspection = Task { await open(url) }
        work.cancelWork = { inspection.cancel() }
        await inspection.value
        work.finish(success: pendingRestore != nil)
        isWorking = false
    }

    /// قد يُرفع الملف بعد فحصه؛ الجهة التي جهّزته تتولى تنظيفه.
    nonisolated static func extractForRestore(_ url: URL) async throws -> URL {
        let extraction = Task.detached(priority: .utility) { () throws -> URL in
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }

            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var extracted = false
            defer { if !extracted { try? FileManager.default.removeItem(at: dir) } }
            guard let archive = try? Archive(url: url, accessMode: .read) else { throw BackupError.notBackup }
            let entries = try CheckedArchive.Index(archive, backupURL: url)
            guard let metadata = entries["manifest.json"] else { throw BackupError.notBackup }
            let data = try CheckedArchive.data(metadata, from: archive, limit: entries.manifestLimit)
            let manifest = try JSONDecoder().decode(BackupFormat.Manifest.self, from: data)
            try manifest.validateFormat()
            try data.write(to: dir.appendingPathComponent("manifest.json"))
            var required = ["settings.json", "months.jsonl", "employees.jsonl", "deductions.jsonl", "staff.jsonl"]
            if manifest.hasSeparateTrust { required.append(BackupFormat.trustFile) }
            else if entries[BackupFormat.trustFile] != nil { throw BackupError.notBackup }
            if manifest.refundBatchCount != nil { required.append(RefundBackup.file) }
            else if entries[RefundBackup.file] != nil { throw BackupError.notBackup }
            if manifest.version >= 12 { required.append(CompactPayrollBackup.schemaFile) }
            if manifest.version >= 2 || entries["accounts.jsonl"] != nil { required.append("accounts.jsonl") }
            let index = entries[BackupLedgerPart.indexName]
            guard (index != nil) == (manifest.version == BackupLedgerPart.version) else { throw BackupError.notBackup }
            if let index {
                try CheckedArchive.write(index,from:archive,to:dir.appendingPathComponent(BackupLedgerPart.indexName),limit:manifest.entryLimit(BackupLedgerPart.indexName, index: entries))
            }
            let pieces = try BackupLedgerPart.paths(BackupLedgerPart.index(in:dir,version:manifest.version) ?? [], available: entries.entries.count)
            guard Set(pieces) == Set(entries.entries.map(\.path).filter { $0.hasPrefix(BackupLedgerPart.prefix) }) else { throw BackupError.notBackup }
            required += pieces
            for name in required {
                guard let entry = entries[name] else { throw BackupError.notBackup }
                try CheckedArchive.write(entry, from: archive, to: dir.appendingPathComponent(name),
                                         limit: manifest.entryLimit(name, index: entries))
            }
            try manifest.requireContents(in: dir)
            if manifest.version >= 3 {
                guard let expected = manifest.books, expected >= 0 && expected <= entries.entries.count, manifest.version >= BackupLedgerPart.version || expected <= 10_000,
                      let index = entries["books/index.json"], index.type == .file,
                      index.uncompressedSize <= manifest.entryLimit("books/index.json", index: entries) else { throw BackupError.notBackup }
                let booksDir = dir.appendingPathComponent("books", isDirectory: true)
                try FileManager.default.createDirectory(at: booksDir, withIntermediateDirectories: true)
                try CheckedArchive.write(index, from: archive, to: booksDir.appendingPathComponent("index.json"), limit: manifest.entryLimit("books/index.json", index: entries))
                let books = try OfficialBookFiles.read(in: booksDir)
                guard books.count == expected, Set(books.map(\.id)).count == expected else { throw BackupError.notBackup }
                for book in books {
                    let name = "books/\(book.id.uuidString).pdf"
                    guard let entry = entries[name], entry.type == .file,
                          entry.uncompressedSize <= 60_000_000 else { throw BackupError.notBackup }
                    try CheckedArchive.write(entry, from: archive, to: OfficialBookFiles.file(book.id, in: booksDir), limit: 60_000_000)
                }
                _ = try OfficialBookFiles.validateArchive(in: booksDir, expected: expected)
            }
            // نحتفظ بقياس الملف المختار مع مجلد الفحص إلى أن ينجح الاستيراد.
            if let sizes = try? BackupSizes.read(url), let receipt = try? JSONEncoder().encode(sizes) {
                try? receipt.write(to: dir.appendingPathComponent(BackupSizes.receipt), options: .atomic)
            }
            extracted = true
            return dir

        }
        return try await withTaskCancellationHandler {
            try await extraction.value
        } onCancel: { extraction.cancel() }
    }

    private func open(_ url: URL) async {
        do {
            let folder = try await Self.extractForRestore(url)
            var handedOff = false
            defer { if !handedOff { try? FileManager.default.removeItem(at: folder) } }
            let preview = Task.detached(priority: .utility) {
                let manifest = try JSONDecoder().decode(BackupFormat.Manifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
                try manifest.validateFormat()
                return (manifest, try BankBackupContents.preview(in: folder, version: manifest.version))
            }
            let (manifest, bank) = try await withTaskCancellationHandler {
                try await preview.value
            } onCancel: { preview.cancel() }
            if manifest.version >= 2, !FileManager.default.fileExists(atPath: folder.appendingPathComponent("accounts.jsonl").path) {
                throw BackupError.notBackup
            }
            if manifest.version >= 3, !FileManager.default.fileExists(atPath: folder.appendingPathComponent("books/index.json").path) {
                throw BackupError.notBackup
            }
            await FilePicker.waitUntilSettled()
            try Task.checkCancellation()
            pendingRestore = (folder, manifest, bank)
            handedOff = true
        } catch {
            message = error.localizedDescription
        }
    }

    private var restoreSourceStamp: String?
    private var syncTransaction: String?
    private var syncCompletion: CheckedContinuation<String, Error>?

    var workSyncStamp: String {
        let defaults = UserDefaults.standard
        var hash = SHA256()
        for key in (BackupFormat.settingsKeys + [ExecutionAccountStore.storageKey, "oneDriveRestoredRevision"]).sorted() {
            guard let value = defaults.object(forKey: key),
                  let bytes = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) else { continue }
            hash.update(data: Data(key.utf8))
            hash.update(data: Data(SHA256.hash(data: bytes)))
        }
        let changed = defaults.object(forKey: Self.changedKey) as? Date
        return String(changed?.timeIntervalSince1970 ?? 0) + ":" + Data(hash.finalize()).base64EncodedString()
    }

    private var wifiSession: UUID?
    private var wifiInstallSession: UUID?
    private var wifiInstallProgress: ProgressSink?
    @ObservationIgnored private var cancelWiFiStaging: (() -> Void)?

    func authorizeWiFi(_ session: UUID) throws {
        guard workSyncAvailable, !AppLock.shared.pendingForegroundCheck, !SharedModel.container.mainContext.hasChanges
        else { throw BackupError.sourceChanged }
        wifiSession = session
    }

    func endWiFi(_ session: UUID) {
        if wifiSession == session {
            wifiSession = nil
            cancelWiFiStaging?()
        }
    }

    var workSyncAvailable: Bool { transferAvailable(for: nil) }

    private func transferAvailable(for session: UUID?) -> Bool {
        wifiSession == session && (session != nil || !AppLock.shared.isLocked) &&
        !isWorking && pendingRestore == nil && !SharedModel.health.restoring && !SharedModel.health.restartRequired &&
        !ImportCenter.shared.isBusy && !StaffImportState.shared.isImporting
    }

    func workSyncExport(wifi session: UUID? = nil, progress: ProgressSink? = nil) async throws -> URL {
        guard transferAvailable(for: session) else { throw BackupError.sourceChanged }
        isWorking = true
        defer { isWorking = false }
        return try await makeBackup(title: tr("تجهيز النسخة الكاملة", "Preparing full backup"), forCloudTransfer: true, validateForTransfer: session != nil, transferProgress: progress).0
    }

    func workSyncValidate(_ file: URL, progress: ProgressSink? = nil, rehearse: Bool = false) async throws -> URL {
        let folder = try await Self.extractForRestore(file)
        do {
            let container = SharedModel.container
            let validation = Task.detached(priority: .utility) {
                _ = try await BackupActor(modelContainer: container).restore(from: folder, progress: progress, validateOnly: true)
                if rehearse { try await BackupActor.rehearseUpload(from: folder) }
            }
            try await withTaskCancellationHandler {
                try await validation.value
            } onCancel: { validation.cancel() }
            return folder
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    func workSyncApply(_ folder: URL, expected: String, transaction: String? = nil, wifi session: UUID? = nil, progress: ProgressSink? = nil) async throws -> String {
        guard transferAvailable(for: session), workSyncStamp == expected else { throw BackupError.sourceChanged }
        let manifest = try JSONDecoder().decode(BackupFormat.Manifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        return try await withCheckedThrowingContinuation { continuation in
            restoreSourceStamp = expected
            syncTransaction = transaction
            wifiInstallSession = session
            wifiInstallProgress = progress
            syncCompletion = continuation
            pendingRestore = (folder, manifest, nil)
            confirmRestore()
        }
    }

    private func restorePresenter() async throws -> UIViewController {
        await FilePicker.waitUntilSettled()
        guard !AppLock.shared.isLocked, !AppLock.shared.pendingForegroundCheck,
              let presenter = FilePicker.topController(), presenter.viewIfLoaded?.window != nil,
              presenter.presentedViewController == nil, !presenter.isBeingDismissed,
              !presenter.isBeingPresented, !(presenter is UIAlertController) else {
            throw BackupError.sourceChanged
        }
        return presenter
    }

    private func approveRestoreLoss(_ review: TrustRestoreReview) async throws {
        guard review.needsDecision else { return }
        let presenter = try await restorePresenter()
        let choice: RestoreComparisonSheet.Decision = await withCheckedContinuation { answer in
            let view = RestoreComparisonSheet(review: review) { [weak presenter] decision in
                guard let presenter else { answer.resume(returning: .cancel); return }
                presenter.dismiss(animated: true) { answer.resume(returning: decision) }
            }
            let controller = UIHostingController(rootView: view.environment(\.layoutDirection, .rightToLeft))
            controller.isModalInPresentation = true
            presenter.present(controller, animated: true)
        }
        guard choice != .cancel, !AppLock.shared.isLocked, !AppLock.shared.pendingForegroundCheck else { throw CancellationError() }
        guard choice == .save else { return }
        guard restoreSourceStamp == workSyncStamp else { throw BackupError.sourceChanged }
        let (file, _) = try await makeBackup(title: "حفظ نسخة قبل الاسترجاع", forCloudTransfer: true, validateForTransfer: true)
        defer { BackupFormat.removeExport(file) }
        let saved = try await Task.detached(priority: .userInitiated) {
            try RestoreInventory.keepExport(file, in: URL.documentsDirectory.appendingPathComponent("نسخ قبل الاسترجاع", isDirectory: true))
        }.value
        let parent = try await restorePresenter()
        let accepted: Bool = await withCheckedContinuation { answer in
            let alert = UIAlertController(title: "حُفظت النسخة الحالية وتحقّقنا منها",
                message: "الملفات ← على جهازي ← محاسبي ← نسخ قبل الاسترجاع\n\(saved.lastPathComponent)\nهل تريد الآن استرجاع النسخة المختارة؟", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "إلغاء الاسترجاع", style: .cancel) { _ in answer.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "متابعة الاسترجاع", style: .destructive) { _ in answer.resume(returning: true) })
            parent.present(alert, animated: true)
        }
        guard accepted, !AppLock.shared.isLocked, !AppLock.shared.pendingForegroundCheck else { throw CancellationError() }
    }

    func confirmRestore() {
        guard let pending = pendingRestore else { return }
        guard !isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else {
            cancelRestore()
            message = tr("انتظر انتهاء العملية الحالية، ثم اختر النسخة مجدداً للاسترجاع.", "Wait for the current operation to finish, then select the backup again to restore.")
            return
        }
        RefundDraft.shared.flushAmount()
        pendingRestore = nil
        isWorking = true
        let local = syncCompletion == nil
        let work = LocalBackupWork.shared
        if local {
            restoreSourceStamp = workSyncStamp
            work.begin(.restoring)
        }
        Task {
            defer {
                isWorking = false
                restoreSourceStamp = nil
                SharedModel.health.restoring = false
                version += 1
                let finishedFolder = pending.folder
                Task.detached(priority: .background) { try? FileManager.default.removeItem(at: finishedFolder) }
            }
            if local { await WorkspaceSync.shared.rememberPoint("import") }
            let sink: ProgressSink
            if let wifiInstallProgress {
                sink = wifiInstallProgress
            } else if let transaction = syncTransaction {
                sink = ProgressSink(start: 0, end: 1, detail: "") { fraction in
                    DriveTransfer.shared.updateRestore(fraction, transaction: transaction)
                }
            } else {
                sink = work.sink()
            }
            let container = SharedModel.container
            do {
                let settings: [String: Data]
                let normalizedSettings: [String: Data]
                let id = UUID()
                let storeURL = SharedModel.driveStoreURL(id)
                let staging = pending.folder.appendingPathComponent("installation-" + id.uuidString, isDirectory: true)
                let candidate: ModelContainer
                do {
                    if local { try work.check() }
                    let preparation = Task.detached(priority: .utility) {
                        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                        let candidate = try SharedModel.makeDriveStore(at: storeURL)
                        let settings = try await BackupActor(modelContainer: candidate).restore(
                            from: pending.folder, progress: sink, staging: staging)
                        let normalized = try settings.mapValues { bytes in
                            try Task.checkCancellation()
                            let value = try PropertyListSerialization.propertyList(from: bytes, format: nil)
                            return try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
                        }
                        return (candidate, settings, normalized)
                    }
                    if local { work.cancelWork = { preparation.cancel() } }
                    if wifiInstallSession != nil { cancelWiFiStaging = { preparation.cancel() } }
                    defer { cancelWiFiStaging = nil }
                    let result = try await preparation.value
                    if local { try work.check() }
                    candidate = result.0
                    settings = result.1
                    normalizedSettings = result.2
                    let localTrust = UserDefaults.standard.data(forKey: SalaryTrust.settingsKey)
                    let review = try await Task.detached(priority: .userInitiated) {
                        let active = try BackupFormat.captureSettings()
                        var replacing = settings
                        // Local backups leave omitted optional preferences untouched.
                        if local {
                            for key in RestoreInventory.keys.subtracting([SalaryTrust.settingsKey, BackupFormat.approvalKey, ApprovalChecks.reviewKey, ContractTransferArchive.key])
                            where replacing[key] == nil { replacing[key] = active[key] }
                        }
                        let current = try await BackupActor(modelContainer: container).restoreInventory(settings: active,
                            accounts: UserDefaults.standard.data(forKey: ExecutionAccountStore.storageKey) ?? Data(),
                            books: OfficialBookFiles.root)
                        let next = try await BackupActor(modelContainer: candidate).restoreInventory(settings: replacing,
                            accounts: Data(contentsOf: staging.appendingPathComponent("accounts")), books: staging.appendingPathComponent("books"))
                        return try TrustRestoreReview(local: current, replacement: next)
                    }.value
                    try await approveRestoreLoss(review)
                    try Task.checkCancellation()
                    if local { try work.check() }
                    guard localTrust == UserDefaults.standard.data(forKey: SalaryTrust.settingsKey) else { throw BackupError.sourceChanged }
                    guard restoreSourceStamp == workSyncStamp, !container.mainContext.hasChanges,
                          !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting,
                          (local || (wifiInstallSession.map { $0 == wifiSession } ?? (!AppLock.shared.isLocked && !AppLock.shared.pendingForegroundCheck))) else { throw BackupError.sourceChanged }
                    // تبقى القاعدة الحالية صالحة للقراءة حتى تجهيز آخر سجل وملف.
                    SharedModel.health.restoring = true
                    guard let oldStore = container.configurations.first?.url else { throw BackupError.folderUnavailable }
                    let stagedRefunds = staging.appendingPathComponent("refunds")
                    let hasRefunds = FileManager.default.fileExists(atPath: stagedRefunds.path)
                    let accounts = try Data(contentsOf: staging.appendingPathComponent("accounts"))
                    try RestoreSafety.prepareSwitch(store: oldStore, includeRefunds: hasRefunds)
                    _ = try OfficialBookFiles.installPrepared(staging.appendingPathComponent("books"))
                    if hasRefunds { try RefundBackup.install(stagedRefunds, at: RefundStorage.local.root) }
                    ExecutionAccountStore.saveEncoded(accounts)
                } catch {
                    try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent())
                    throw error
                }
                BankStatementCache.shared.invalidate()
                restoredSettingValues = normalizedSettings
                if syncCompletion != nil {
                    for key in BackupFormat.settingsKeys where settings[key] == nil { UserDefaults.standard.removeObject(forKey: key) }
                }
                for key in [BackupFormat.approvalKey, "deductionNameReviewsV1", AccountZeroForm.key, "foodContractNotesV1", "contractGuaranteeSettlementsV1", ContractArchive.key, BankCSVLibrary.key, LeaveRegister.key, SalaryTrust.settingsKey, "pendingTrustPayrollMonths", "pendingTrustPayrollStarted", ContractTransferArchive.key] where settings[key] == nil {
                    UserDefaults.standard.removeObject(forKey: key)
                }
                try BackupFormat.installSettings(settings)
                if pending.manifest.refundBatchCount != nil { RefundDraft.shared.reloadAfterRestore() }
                SharedModel.selectDriveStore(candidate, id: id)
                guard UserDefaults.standard.synchronize(),
                      UserDefaults.standard.string(forKey: "activeDriveDatabase") == id.uuidString else {
                    throw CocoaError(.fileWriteUnknown)
                }
                var installedStamp: String?
                if let syncTransaction {
                    UserDefaults.standard.set(UUID().uuidString, forKey: "oneDriveRestoredRevision")
                    let stamp = workSyncStamp
                    UserDefaults.standard.set(["transaction": syncTransaction, "stamp": stamp], forKey: "oneDriveInstallReceipt")
                    UserDefaults.standard.synchronize()
                    installedStamp = stamp
                }
                try RestoreSafety.finish()
                if local { work.finish(success: true) }
                for key in ["homeStatsCache", "homeOverviewCache", "homeAuditCache"] { UserDefaults.standard.removeObject(forKey: key) }
                rememberTransfer(from: pending.folder, imported: true)
                Self.rememberSafetyManifest(pending.manifest)
                integrityWarning = false
                SharedModel.health.restoring = false
                await StaffImportState.shared.refreshStoredCount()
                await SearchIndex.shared.invalidate()
                await SmartGroupCatalog.shared.invalidate()
                await AuditResults.shared.invalidate()
                OfficialBookStore.shared.reload()
                StaffImportState.shared.version += 1
                if installedStamp == nil { UserDefaults.standard.set(UUID().uuidString, forKey: "oneDriveRestoredRevision") }
                if let continuation = syncCompletion {
                    syncCompletion = nil
                    syncTransaction = nil
                    wifiInstallSession = nil
                    wifiInstallProgress = nil
                    continuation.resume(returning: installedStamp ?? workSyncStamp)
                    return
                }
                message = tr("تم الاسترجاع: \(pending.manifest.months.count) أشهر، \(Num.format(pending.manifest.staff)) في الملاك.",
                             "Restored: \(pending.manifest.months.count) months, \(pending.manifest.staff) staff.")
            } catch {
                if RestoreSafety.pending { SharedModel.health.restartRequired = true }
                BankStatementCache.shared.invalidate()
                if local { work.finish(success: false) }
                if let continuation = syncCompletion {
                    syncCompletion = nil
                    syncTransaction = nil
                    wifiInstallSession = nil
                    wifiInstallProgress = nil
                    continuation.resume(throwing: error)
                    return
                }
                if error is CancellationError { message = "أُلغي الاسترجاع. بقيت بيانات الجهاز كما هي."; return }
                message = tr("تعذّر الاسترجاع: \(error.localizedDescription)", "Restore failed: \(error.localizedDescription)")
            }
        }
    }

    #if targetEnvironment(simulator)
    // Replacing the container recreates RootView and cancels its .task.
    // Keep one independent round trip per simulator launch.
    private static var startedBackupTest = false
    func selfTest() async {
        guard !Self.startedBackupTest else { return }
        Self.startedBackupTest = true
        await Task { await runBackupTest() }.value
    }

    /// اختبار المحاكي (-backupTest YES): نسخ ثم استرجاع ثم مقارنة الأعداد.
    private func runBackupTest() async {
        func counts() -> String {
            let context = ModelContext(SharedModel.container)
            let e = (try? context.fetchCount(FetchDescriptor<Employee>())) ?? -1
            let d = (try? context.fetchCount(FetchDescriptor<Deduction>())) ?? -1
            let m = (try? context.fetchCount(FetchDescriptor<PayrollMonth>())) ?? -1
            let s = (try? context.fetchCount(FetchDescriptor<StaffMember>())) ?? -1
            let a = (try? ExecutionAccountStore.load().count) ?? -1
            return "employees=\(e) deductions=\(d) months=\(m) staff=\(s) accounts=\(a)"
        }
        let before = counts()
        let previousTemplate = UserDefaults.standard.object(forKey: CustomTransferTemplate.settingsKey)
        let previousUnified = UserDefaults.standard.object(forKey: TransferLetterCustomizationStore.settingsKey)
        defer {
            if let previousTemplate { UserDefaults.standard.set(previousTemplate, forKey: CustomTransferTemplate.settingsKey) }
            else { UserDefaults.standard.removeObject(forKey: CustomTransferTemplate.settingsKey) }
            if let previousUnified { UserDefaults.standard.set(previousUnified, forKey: TransferLetterCustomizationStore.settingsKey) }
            else { UserDefaults.standard.removeObject(forKey: TransferLetterCustomizationStore.settingsKey) }
        }
        var fixtureTemplate = CustomTransferTemplate()
        fixtureTemplate.title = "قالب وهمي للنسخة"
        fixtureTemplate.openingText = "افتتاحية تجريبية"; fixtureTemplate.closingText = ""
        fixtureTemplate.body = "مبلغ وهمي {{المبلغ}}"
        guard let fixtureTemplateData = try? CustomTransferTemplate.encode([fixtureTemplate]) else {
            LaunchOptions.writeReport("backup=failed customTemplateSetup=failed"); return
        }
        UserDefaults.standard.set(fixtureTemplateData, forKey: CustomTransferTemplate.settingsKey)
        var unifiedFixture = CustomTransferTemplate()
        unifiedFixture.title = "كتاب وهمي"; unifiedFixture.header = "ترويسة وهمية"; unifiedFixture.number = "عدد وهمي"
        unifiedFixture.recipient = "جهة وهمية"; unifiedFixture.subject = "موضوع وهمي"; unifiedFixture.footer = "هامش وهمي"
        unifiedFixture.body = TransferLetterBody.template(for: "food_tax") ?? ""
        unifiedFixture.openingText = ""; unifiedFixture.closingText = "ختامية تجريبية"
        unifiedFixture.firstSigner = "صفة وهمية\nاسم وهمي\nمنصب وهمي"; unifiedFixture.signatureHorizontalOffset = 10
        var unifiedStore = TransferLetterCustomizationStore()
        unifiedStore.apply(.init(letterTemplate: unifiedFixture), to: "food_tax")
        guard let unifiedFixtureData = try? JSONEncoder().encode(unifiedStore) else {
            LaunchOptions.writeReport("backup=failed unifiedTemplateSetup=failed"); return
        }
        UserDefaults.standard.set(unifiedFixtureData, forKey: TransferLetterCustomizationStore.settingsKey)
        do {
            let old = Date(timeIntervalSince1970: 100), newer = Date(timeIntervalSince1970: 200)
            let restored = try PropertyListSerialization.data(fromPropertyList: "قيمة وهمية", format: .binary, options: 0)
            guard !Self.hasPendingChange(old, acknowledged: old, lastBackup: .distantPast),
                  Self.hasPendingChange(newer, acknowledged: old, lastBackup: newer),
                  !Self.hasPendingChange(old, acknowledged: nil, lastBackup: newer),
                  Self.hasPendingChange(newer, acknowledged: nil, lastBackup: old),
                  Self.isRestoredSetting("قيمة وهمية", equalTo: restored),
                  !Self.isRestoredSetting("تعديل وهمي", equalTo: restored),
                  !Self.isRestoredSetting(nil, equalTo: restored) else {
                LaunchOptions.writeReport("backup=failed changeWatermark=failed")
                return
            }
            let previous = BackupFormat.Manifest(version: 4, createdAt: .now, months: ["شهر تجريبي"], employees: 2, deductions: 1, staff: 2, accounts: 1, books: 1)
            var lostMonth = previous; lostMonth.months = []
            var lostEmployees = previous; lostEmployees.employees = 0
            var lostDeductions = previous; lostDeductions.deductions = 0
            var lostStaff = previous; lostStaff.staff = 0
            var lostAccounts = previous; lostAccounts.accounts = 0
            var lostBooks = previous; lostBooks.books = 0
            let missingCases = [lostMonth, lostEmployees, lostDeductions, lostStaff, lostAccounts, lostBooks]
            guard missingCases.allSatisfy({ (try? Self.checkMissingData($0, previous: previous)) == nil }),
                  (try? Self.checkMissingData(previous, previous: previous)) != nil else {
                LaunchOptions.writeReport("backup=failed missingDataGuard=failed")
                return
            }
            let start = Date()
            let (url, testManifest) = try await makeBackup(title: "test")
            defer { BackupFormat.removeExport(url) }
            guard [12, 15].contains(testManifest.version) && [10, 11, 12].contains(testManifest.dataVersion) else { LaunchOptions.writeReport("backup=failed unifiedTemplateVersion=failed"); return }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            await open(url)
            guard let pending = pendingRestore else { LaunchOptions.writeReport("backup=failed open \(message ?? "")"); return }
            // سجل تالف متأخر يجب ألا يحذف أو يغيّر البيانات الحالية.
            let employeesFile = pending.folder.appendingPathComponent("employees.jsonl")
            let original = try Data(contentsOf: employeesFile)
            var damaged = original
            damaged.append(contentsOf: "\n{invalid-json}\n".utf8)
            try damaged.write(to: employeesFile)
            let container = SharedModel.container
            var rejected = false
            do {
                _ = try await Task.detached {
                    try await BackupActor(modelContainer: container).restore(from: pending.folder, progress: nil)
                }.value
            } catch { rejected = true }
            let preserved = rejected && counts() == before
            try original.write(to: employeesFile)
            guard preserved else {
                cancelRestore()
                LaunchOptions.writeReport("backup=failed corruptRestore=failed")
                return
            }
            // مرجع كتاب تالف يجب أن يُرفض قبل استبدال أي بيانات رواتب أو كتب.
            let settingsFile = pending.folder.appendingPathComponent("settings.json")
            let originalSettings = try Data(contentsOf: settingsFile)
            var damagedSettings = try JSONDecoder().decode([String: Data].self, from: originalSettings)
            damagedSettings[TransferReferencePack.settingsKey] = try PropertyListSerialization.data(fromPropertyList: Data("invalid reference".utf8), format: .binary, options: 0)
            try JSONEncoder().encode(damagedSettings).write(to: settingsFile)
            var referenceRejected = false
            do {
                _ = try await Task.detached {
                    try await BackupActor(modelContainer: container).restore(from: pending.folder, progress: nil)
                }.value
            } catch { referenceRejected = true }
            let referencesPreserved = referenceRejected && counts() == before
            try originalSettings.write(to: settingsFile)
            guard referencesPreserved else {
                cancelRestore()
                LaunchOptions.writeReport("backup=failed corruptReferenceGuard=failed")
                return
            }
            // قالب تالف يجب رفضه قبل استبدال البيانات، ثم استرجاع النسخة السليمة.
            var damagedTemplateSettings = try JSONDecoder().decode([String: Data].self, from: originalSettings)
            damagedTemplateSettings[CustomTransferTemplate.settingsKey] = try PropertyListSerialization.data(fromPropertyList: Data("invalid template".utf8), format: .binary, options: 0)
            try JSONEncoder().encode(damagedTemplateSettings).write(to: settingsFile)
            var templateRejected = false
            do {
                _ = try await Task.detached {
                    try await BackupActor(modelContainer: container).restore(from: pending.folder, progress: nil)
                }.value
            } catch { templateRejected = true }
            try originalSettings.write(to: settingsFile)
            guard templateRejected, counts() == before else {
                cancelRestore(); LaunchOptions.writeReport("backup=failed corruptTemplateGuard=failed"); return
            }
            var damagedUnifiedSettings = try JSONDecoder().decode([String: Data].self, from: originalSettings)
            damagedUnifiedSettings[TransferLetterCustomizationStore.settingsKey] = try PropertyListSerialization.data(fromPropertyList: Data("invalid unified template".utf8), format: .binary, options: 0)
            try JSONEncoder().encode(damagedUnifiedSettings).write(to: settingsFile)
            var unifiedRejected = false
            do {
                _ = try await Task.detached {
                    try await BackupActor(modelContainer: container).restore(from: pending.folder, progress: nil)
                }.value
            } catch { unifiedRejected = true }
            try originalSettings.write(to: settingsFile)
            guard unifiedRejected, counts() == before else {
                cancelRestore(); LaunchOptions.writeReport("backup=failed corruptUnifiedTemplateGuard=failed"); return
            }
            UserDefaults.standard.removeObject(forKey: CustomTransferTemplate.settingsKey)
            UserDefaults.standard.removeObject(forKey: TransferLetterCustomizationStore.settingsKey)
            confirmRestore()
            while isWorking || pendingRestore != nil { try? await Task.sleep(for: .milliseconds(200)) }
            guard SharedModel.container !== container, !SharedModel.health.restartRequired else {
                LaunchOptions.writeReport("backup=failed installation=failed \(message ?? "")"); return
            }
            guard UserDefaults.standard.data(forKey: CustomTransferTemplate.settingsKey) == fixtureTemplateData else {
                LaunchOptions.writeReport("backup=failed customTemplateRestore=failed"); return
            }
            guard UserDefaults.standard.data(forKey: TransferLetterCustomizationStore.settingsKey) == unifiedFixtureData else {
                LaunchOptions.writeReport("backup=failed unifiedTemplateRestore=failed"); return
            }
            let after = counts()
            LaunchOptions.writeReport("backup=\(before == after ? "ok" : "mismatch") corruptRestore=ok corruptReferenceGuard=ok letterPhrases=ok before[\(before)] after[\(after)] size=\(size) seconds=\(Int(Date().timeIntervalSince(start)))")
        } catch {
            LaunchOptions.writeReport("backup=failed \(error.localizedDescription)")
        }
    }

    #endif

    func cancelRestore() {
        if let folder = pendingRestore?.folder { try? FileManager.default.removeItem(at: folder) }
        pendingRestore = nil
    }
}

// MARK: - صفحة النسخ الاحتياطي

enum BackupOperation: Hashable {
    case upload, restore
    var title: String {
        self == .upload ? tr("رفع نسخة", "Upload backup") : tr("استيراد نسخة", "Import backup")
    }
}

struct BackupView: View {
    @State private var manager = BackupManager.shared
    @State private var launcher = CloudBackupLauncher()
    @State private var showHistory = false
    @State private var wifi: BackupOperation?

    private func backupMenu(_ operation: BackupOperation) -> some View {
        Menu {
            Button("OneDrive", systemImage: "cloud") {
                if operation == .upload { launcher.start() }
                else { showHistory = true }
            }
            Button(tr("محلي", "Local"), systemImage: "folder") {
                if operation == .upload {
                    manager.chooseLocation()
                } else {
                    Task {
                        await FilePicker.waitUntilSettled()
                        manager.pickRestore()
                    }
                }
            }
            Button(tr("عبر الواي فاي", "Via Wi-Fi"), systemImage: "wifi") { wifi = operation }
        } label: {
            SettingRow(title: operation.title,
                       systemImage: operation == .upload ? "square.and.arrow.up" : "square.and.arrow.down",
                       color: operation == .upload ? .blue : .indigo) { EmptyView() }
        }
        .accessibilityIdentifier(operation == .upload ? "saveBackup" : "restoreBackup")
    }

    private func dateLabel(_ date: Date?) -> String {
        date?.formatted(.dateTime.year().month().day().hour().minute().locale(AppSettings.locale))
            ?? tr("غير مسجّل", "Not recorded")
    }

    private func sizeRow(_ title: String, _ size: Int64) -> some View {
        LabeledContent(title, value: Num.bytes(size))
    }

    @ViewBuilder private var archiveDetails: some View {
        Section(tr("تفاصيل النسخة الحالية", "Current backup details")) {
            if let sizes = manager.details {
                sizeRow(tr("الحجم الكلي", "Total size"), sizes.total).fontWeight(.semibold)
                LabeledContent(tr("تاريخ إنشاء النسخة", "Backup created"), value: dateLabel(sizes.createdAt))
            }
            LabeledContent(tr("آخر استيراد على الآيفون", "Last imported on iPhone"), value: dateLabel(manager.importedAt))
            if manager.measuringDetails {
                ProgressView(tr("قياس حجم بيانات الجهاز…", "Measuring local data…"))
            } else if manager.details?.settings == nil {
                Button(tr("قياس حجم النسخة", "Measure backup size")) {
                    Task { await manager.measureExistingDataIfNeeded() }
                }.disabled(manager.isWorking || manager.pendingRestore != nil || WorkspaceSync.shared.busy || WiFiTransfer.shared.active)
                Text(manager.measurementMessage ?? tr("يظهر الحجم بعد الحفظ. القياس الآن يجهّز نسخة مؤقتة كاملة.", "Saving shows the size. Measuring now creates a full temporary backup."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        if let sizes = manager.details {
            Section(tr("تفصيل المساحة", "Storage breakdown")) {
                sizeRow(tr("الرواتب", "Payroll"), sizes.payroll)
                sizeRow(tr("الاستقطاعات", "Deductions"), sizes.deductions)
                sizeRow(tr("الملاك", "Staff"), sizes.staff)
                sizeRow(tr("الكتب والمرفقات", "Books and attachments"), sizes.books)
                if let accounts = sizes.accounts { sizeRow(tr("حسابات الجهات", "Agency accounts"), accounts) }
                if let refunds = sizes.refunds { sizeRow(tr("دفعات إعادة المبالغ", "Refund batches"), refunds) }
                if let months = sizes.months { sizeRow(tr("بيانات الأشهر", "Month records"), months) }
                if let settings = sizes.settings {
                    sizeRow(tr("الإعدادات والدفاتر", "Settings and ledgers"), settings)
                    if let trust = sizes.trust {
                        sizeRow(tr("أمانات الرواتب", "Salary trusts"), trust)
                    } else if let trust = sizes.trustBeforeCompression, trust > 0 {
                        sizeRow(tr("منها الأمانات قبل الضغط", "Including salary trusts before compression"), trust)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                sizeRow(sizes.settings == nil ? tr("بنود أخرى", "Other items") : tr("فهرس النسخة وبنية ZIP", "Manifest and ZIP structure"), sizes.other)
            }
        }
    }

    var body: some View {
        List {
            Section {
                backupMenu(.upload)
                backupMenu(.restore)
            }
            .disabled(manager.isWorking || manager.pendingRestore != nil || WorkspaceSync.shared.busy || WiFiTransfer.shared.active)
            if LocalBackupWork.shared.active && LocalBackupWork.shared.stage == .preparing {
                ProgressView(value: LocalBackupWork.shared.fraction) {
                    Text(LocalBackupWork.shared.title)
                }
            }
            archiveDetails
        }
        .navigationTitle(tr("النسخ الاحتياطي", "Backup"))
        .navigationBarTitleDisplayMode(.inline)
        .cloudBackupErrors(launcher)
        .navigationDestination(isPresented: $showHistory) {
            OneDriveBackupView { point in
                showHistory = false
                launcher.start(point: point)
            }
        }
        .navigationDestination(item: $wifi) { operation in WiFiBackupView(operation: operation) }
    }
}


private struct RestoreComparisonSheet: View {
    enum Decision { case cancel, save, replace }
    let review: TrustRestoreReview
    let finish: (Decision) -> Void
    @State private var details = false
    @State private var decided = false
    @State private var confirm = false
    private func choose(_ decision: Decision) {
        guard !decided else { return }
        decided = true
        finish(decision)
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("الاسترجاع يستبدل البيانات المحلية. هذه السجلات ستُفقد أو تتغيّر، حتى لو كان تاريخ النسخة أحدث.")
                    if !review.cancellations.isEmpty {
                        Label("قد يعود صرف أُلغي سابقاً.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    Toggle("عرض التفاصيل", isOn: $details)
                }
                ForEach(review.sections, id: \.title) { group in
                    Section {
                        LabeledContent(group.title, value: "\(group.lines.count)").bold()
                        if details {
                            ForEach(group.lines.indices, id: \.self) { i in
                                Text(group.lines[i]).font(.callout).privacySensitive()
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack {
                    Button("حفظ نسخة حالية أولاً", systemImage: "square.and.arrow.down") { choose(.save) }
                        .buttonStyle(.borderedProminent)
                    Button("استرجاع رغم الفروقات", role: .destructive) { confirm = true }
                }.padding().frame(maxWidth: .infinity).background(.regularMaterial)
            }
            .navigationTitle(review.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { choose(.cancel) } } }
            .alert("متابعة الاسترجاع بدون حفظ نسخة حالية؟", isPresented: $confirm) {
                Button("رجوع", role: .cancel) {}
                Button("استرجاع", role: .destructive) { choose(.replace) }
            }
        }
    }
}
