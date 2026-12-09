import Foundation

nonisolated struct MonthlyTransferApproval: Codable, Identifiable {
    static let key = "monthlyTransferApprovalsV1"
    let id: UUID
    let period: Int
    let month: String
    let approvedAt: Int64
    var cancelledAt: Int64?
    let required: Double
    let rows: [TransferBookCoverage.Line]
    let warnings: [String]
    let payer: String
    let payerAccount: String
    let entries: [Entry]
    let tax: MobileTaxMonth?
    var files: [File]
    struct Entry: Codable {
        let title: String
        let beneficiary: String?
        let account: SavedExecutionAccount?
        let amount: Double
        let category: TransferCategory
    }
    struct File: Codable {
        let title: String
        let ext: String
        let data: Data
    }
    var report: TransferBookCoverage { .init(required: required, rows: rows, warnings: warnings) }
    static func read(_ data: Data) throws -> [Self] {
        guard !data.isEmpty else { return [] }
        let all = try JSONDecoder().decode([Self].self, from: data)
        let active = all.filter { $0.cancelledAt == nil }
        guard Set(active.map(\.period)).count == active.count, Set(all.map(\.id)).count == all.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return all
    }
    static func taxRegister(history: [Self], saved: [MobileTaxMonth]) -> (rows: [MobileTaxMonth], pending: [String]) {
        let latest = Dictionary(grouping: history.filter { $0.period > 202611 }, by: \.period).compactMapValues(\.last)
        let retained = saved.filter { latest[$0.period] == nil }
        let approved = latest.values.compactMap { $0.cancelledAt == nil ? $0.tax : nil }
        let pending = latest.values.filter { $0.cancelledAt != nil && $0.tax != nil }.sorted { $0.period > $1.period }.map(\.month)
        return ((retained + approved).sorted { $0.period < $1.period }, pending)
    }
    @MainActor static func change(month:String,_ operation: (inout [Self]) throws -> Void) async throws {
        let revision=BankStatementCache.shared.revision(for:month)
        let summary=ContractBankMonth.usesBank(month) ? try await ContractEditorRequest.summary(month) : nil
        guard revision==BankStatementCache.shared.revision(for:month) else { throw TransferWordDraftGenerator.Failure.sourceChanged }
        guard !ContractBatchStore.busy else { throw TransferWordDraftGenerator.Failure.sourceChanged }
        let defaults = UserDefaults.standard
        var all = try read(defaults.data(forKey: key) ?? Data())
        try operation(&all)
        let data = try JSONEncoder().encode(all)
        var settings = try BackupFormat.captureSettings()
        settings.removeValue(forKey: SalaryTrust.settingsKey)
        settings[key] = try PropertyListSerialization.data(fromPropertyList: data, format: .binary, options: 0)
        let bankKey = BankReconciliation.settingsKey
        var bank = try BankReconciliation.decode(defaults.data(forKey: bankKey) ?? Data())
        bank.taxMonths = taxRegister(history: all, saved: bank.taxMonths ?? []).rows
        let bankData = try JSONEncoder().encode(bank)
        settings[bankKey] = try PropertyListSerialization.data(fromPropertyList: bankData, format: .binary, options: 0)
        var contractChanges=[String:Data]()
        if let summary {
            let original=try ContractSettlement.stored()
            var book=original
            try ContractBankMonth.update(&book,bank:summary,amounts:ContractBankMonth.approvedAmounts(all))
            if book != original {
                var archive=try ContractArchive.stored()
                archive.remember(original)
                archive.remember(book)
                contractChanges[ContractArchive.key]=try JSONEncoder().encode(archive)
                contractChanges[ContractSettlement.key]=try JSONEncoder().encode(book)
                for (key,bytes) in contractChanges {
                    settings[key]=try PropertyListSerialization.data(fromPropertyList:bytes,format:.binary,options:0)
                }
            }
        }
        guard try JSONEncoder().encode(settings).count <= 64_000_000 else { throw CheckedArchive.Failure.tooLarge }
        guard let domain = Bundle.main.bundleIdentifier else { throw CocoaError(.fileWriteUnknown) }
        var values = defaults.persistentDomain(forName: domain) ?? [:]
        values[key] = data
        values[bankKey] = bankData
        for (key,bytes) in contractChanges { values[key]=bytes }
        defaults.setPersistentDomain(values, forName: domain)
        for key in contractChanges.keys { BackupManager.shared.markSettingChanged(key) }
        BackupManager.shared.markSettingChanged(bankKey)
        BackupManager.shared.markSettingChanged(key)
    }
    static func stamp(_ seconds: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ar_IQ")
        formatter.timeZone = TimeZone(identifier: "Asia/Baghdad")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: Double(seconds)))
    }
}
