import SwiftUI
import Foundation

enum LinkedLetterTransfers {
    static func sourceID(_ entry: TransferEntity) -> String {
        entry.payrollRecipient.map { "payroll|" + $0 } ?? "deduction|" + entry.group.title
    }

    static func matches(_ template: CustomTransferTemplate, _ entry: TransferEntity) -> Bool {
        guard let link = template.transferLink, let account = entry.account, account.key == ArabicText.normalize(link.entity) else { return false }
        let number = TransferLetterCustomValues.normalizedAccount(template.account)
        return !number.isEmpty && [account.iban, account.localAccount ?? ""].contains {
            TransferLetterCustomValues.normalizedAccount($0) == number
        }
    }

    static func resolve(_ template: CustomTransferTemplate, in entries: [TransferEntity]) throws -> TransferEntity {
        let matches = entries.filter { entry in
            Self.matches(template, entry) && (template.transferLink?.entryId == nil || template.transferLink?.entryId == sourceID(entry))
        }
        guard matches.count == 1, let entry = matches.first, entry.category != .unresolved, TransferRules.issues(entry).isEmpty else {
            throw CustomTransferTemplate.invalid(tr("راجع قيد المستفيد في تبويب ربط لهذا الشهر.", "Review the beneficiary entry in the Link section for this month."))
        }
        return entry
    }

    @MainActor static func entries(_ month: PayrollMonth, phase: ContractTransferPhase = .current) async throws -> [TransferEntity] {
        let defaults = UserDefaults.standard
        let name = month.name, stamp = month.importedAt
        let data = defaults.data(forKey: ContractTransferArchive.key) ?? Data()
        let frozen = try await Task.detached {
            guard let record = try ContractTransferArchive.read(data).activeRecord(for: name) else { return nil as [TransferEntity]? }
            guard record.importedAt == stamp || record.reviewedImport == stamp else { throw CustomTransferTemplate.invalid(tr("تغيّر استيراد الشهر بعد اعتماد الفصل.", "The month was imported again after the split.")) }
            return try record.batch().parts.compactMap { $0.portion(phase) }
        }.value
        if let frozen { return frozen }
        guard phase == .current else { throw CustomTransferTemplate.invalid(tr("لم تعد الدفعة المؤجلة معتمدة.", "The deferred batch is no longer active.")) }
        let cache = BankStatementCache.shared, key = cache.key(for: month)
        let (groups, missing) = try await cache.groups(for: key)
        let figures = month.employeeCount > 0 ? try await cache.figures(for: key) : nil
        let categories = defaults.data(forKey: TransferRules.settingsKey) ?? Data()
        return try TransferEntityResolution.make(groups: groups, missing: missing, figures: figures, accounts: ExecutionAccountStore.load(),
            categories: categories.isEmpty ? [:] : JSONDecoder().decode([String: String].self, from: categories),
            payrollLinks: TransferAccountLinks.decode(defaults.data(forKey: "transferPayrollAccountLinks") ?? Data()), linksValid: true)
    }
}


struct LinkedTransferLettersSection: View {
    let month: String
    let entries: [TransferEntity]
    var phase: ContractTransferPhase = .current
    @AppStorage(CustomTransferTemplate.settingsKey) private var library = Data()
    var body: some View {
        let letters = ((try? CustomTransferTemplate.decode(library)) ?? []).filter { template in
            guard let link = template.transferLink else { return false }
            return entries.contains { LinkedLetterTransfers.matches(template, $0) && (link.entryId == nil || link.entryId == LinkedLetterTransfers.sourceID($0)) }
        }
        if !letters.isEmpty {
            Section(tr("الكتب المرتبطة", "Linked letters")) {
                ForEach(letters) { template in
                    NavigationLink {
                        CustomTransferLetterView(template: template, monthName: month, phase: phase)
                    } label: { Label(template.title, systemImage: "doc.text") }
                }
            }
        }
    }
}
