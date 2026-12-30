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
    static func cancelForImport(_ history: inout [Self], period: Int, now: Date = .now) -> String? {
        guard let index = history.firstIndex(where: { $0.period == period && $0.cancelledAt == nil }) else { return nil }
        history[index].files.removeAll()
        history[index].cancelledAt = Int64(now.timeIntervalSince1970)
        return history[index].month
    }

    // Stage the fallible changes in the same overlay as payroll, staff and cash.
    @MainActor static func prepareImport(period: Int, batch: ImportBatch) throws -> String? {
        let reviewKey = ApprovalChecks.reviewKey
        var decisions = ApprovalChecks.decisions(try batch.data(reviewKey))
        if decisions.removeValue(forKey: String(period)) != nil {
            batch.updates[reviewKey] = try JSONEncoder().encode(decisions)
        }
        var history = try read(batch.data(key) ?? Data())
        guard let month = cancelForImport(&history, period: period) else { return nil }
        guard !ContractBatchStore.busy else { throw CocoaError(.fileWriteUnknown) }
        batch.updates[key] = try JSONEncoder().encode(history)
        let bankKey = BankReconciliation.settingsKey
        if period > 202611, let data = try batch.data(bankKey) {
            var bank = try BankReconciliation.decode(data)
            if bank.taxMonths?.contains(where: { $0.period == period }) == true {
                bank.taxMonths?.removeAll { $0.period == period }
                batch.updates[bankKey] = try JSONEncoder().encode(bank)
            }
        }
        var book = try ContractSettlement.decode(batch.data(ContractSettlement.key))
        if book[month]?.bankManaged == true, book[month]?.approvedRows != nil {
            var archive = try ContractArchive.decode(batch.data(ContractArchive.key))
            archive.remember(book)
            book[month]?.approvedRows = nil
            batch.updates[ContractArchive.key] = try JSONEncoder().encode(archive)
            batch.updates[ContractSettlement.key] = try JSONEncoder().encode(book)
        }
        return month
    }

    @MainActor static func change(month:String,_ operation: (inout [Self]) throws -> Void) async throws {
        let revision=BankStatementCache.shared.revision(for:month)
        let summary=ContractBankMonth.usesBank(month) ? try await ContractEditorRequest.summary(month) : nil
        guard revision==BankStatementCache.shared.revision(for:month) else { throw TransferWordDraftGenerator.Failure.sourceChanged }
        guard !ImportCenter.shared.isBusy, !ContractBatchStore.busy else { throw TransferWordDraftGenerator.Failure.sourceChanged }
        let defaults = UserDefaults.standard
        var all = try read(defaults.ledgerData(forKey: key) ?? Data())
        try operation(&all)
        let data = try JSONEncoder().encode(all)
        let bankKey = BankReconciliation.settingsKey
        var bank = try BankReconciliation.decode(defaults.data(forKey: bankKey) ?? Data())
        bank.taxMonths = taxRegister(history: all, saved: bank.taxMonths ?? []).rows
        let bankData = try JSONEncoder().encode(bank)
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
            }
        }
        guard let domain = Bundle.main.bundleIdentifier else { throw CocoaError(.fileWriteUnknown) }
        var values = defaults.persistentDomain(forName: domain) ?? [:]
        values[key] = try LedgerFiles.stage(data, key: key)
        values[bankKey] = bankData
        for (key,bytes) in contractChanges { values[key] = try LedgerFiles.stage(bytes, key: key) }
        defaults.setPersistentDomain(values, forName: domain)
        guard defaults.synchronize() else { throw CocoaError(.fileWriteUnknown) }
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
