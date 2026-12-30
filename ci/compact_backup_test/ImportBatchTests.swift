import Foundation
import SwiftData

@MainActor extension SharedModel {
    private static var active: ModelContainer?
    static var container: ModelContainer { active! }
    static let health = Health()
    final class Health { var restartRequired = false }
    static func adoptPublishedStore(_ c: ModelContainer) { active = c }
}
@MainActor final class BackupManager {
    static let shared = BackupManager()
    var workSyncStamp = "initial"
    var isWorking = false
    func markChanged() { workSyncStamp = "changed" }
}
enum ContractBatchStore { static let busy = false }
struct BankStatementCache { static let shared = Self(); func invalidate() {} }

@MainActor enum ImportFixture {
    static let domain = "test.batch." + UUID().uuidString
    static let defaults = UserDefaults(suiteName: domain)!
    static func check() async throws {
        defer { defaults.removePersistentDomain(forName: domain) }
        let oldID = UUID()
        let old = try SharedModel.makeDriveStore(at: SharedModel.driveStoreURL(oldID))
        SharedModel.adoptPublishedStore(old)
        let month = "كانون الأول 2026"
        let original = PayrollMonth(name: month, employeeCount: 1, deductionCount: 1)
        let first = old.mainContext
        first.insert(original)
        first.insert(Employee(month: month, name: "تجربة", rank: "", workplace: "", netSalary: 100))
        first.insert(Deduction(month: month, employeeName: "تجربة", title: "جهة", amount: 10, note: ""))
        try first.save()
        let approval = MonthlyTransferApproval(id: UUID(), period: 202612, month: month, approvedAt: 1, required: 10, rows: [], warnings: [], payer: "", payerAccount: "", entries: [], tax: nil, files: [.init(title: "fixture", ext: "pdf", data: Data([1]))])
        let approved = try JSONEncoder().encode([approval])
        let key = MonthlyTransferApproval.key
        let trust = SalaryTrust.settingsKey
        let entry = SalaryTrust.Entry(id: UUID().uuidString, name: "تجربة", rank: "", workplace: "", year: 2026, month: 12, amount: 100, caseStatus: "", note: "", importedStatus: "", legacyPaid: false, reviewPending: false, payments: [.init(id: UUID().uuidString, amount: 20, bookNumber: "1", bookDate: "", note: "")])
        let prior = try SalaryTrust.encode(.init(entries: [entry]))
        var updated = entry
        updated.amount = 150
        let revised = try SalaryTrust.encode(.init(entries: [updated]))
        defaults.set(oldID.uuidString, forKey: "activeDriveDatabase")
        defaults.set(approved, forKey: key)
        defaults.set(prior, forKey: trust)
        let reviews = try JSONEncoder().encode(["202611":["another"],"202612":["this"]])
        defaults.set(reviews, forKey: ApprovalChecks.reviewKey)
        let noApproval = ImportBatch()
        noApproval.updates[key] = Data()
        _ = try MonthlyTransferApproval.prepareImport(period: 202612, batch: noApproval)
        precondition(ApprovalChecks.decisions(noApproval.updates[ApprovalChecks.reviewKey] as? Data) == ["202611":["another"]])
        func verifyOld() throws {
            let rows = try ModelContext(old).fetch(FetchDescriptor<Employee>())
            precondition(rows.count == 1 && rows[0].netSalary == 100)
            precondition(defaults.string(forKey: "activeDriveDatabase") == oldID.uuidString)
            precondition(defaults.data(forKey: ApprovalChecks.reviewKey) == reviews)
            precondition(defaults.data(forKey: trust) == prior && defaults.data(forKey: key) == approved)
        }
        for mode in ["failure", "concurrent", "success"] {
            let batch = ImportBatch()
            defer { batch.discard() }
            let copy = try await batch.stage()
            let context = copy.mainContext
            let rows = try context.fetch(FetchDescriptor<Employee>())
            rows[0].netSalary = 150
            try context.save()
            _ = try MonthlyTransferApproval.prepareImport(period: 202612, batch: batch)
            batch.updates[trust] = revised
            try verifyOld()
            if mode == "failure" {
                let bad = ImportedExecutionAccount(entity: "جهة", iban: "A", branch: "", swift: "")
                var other = bad
                other.iban = "B"
                do { _ = try batch.merge([bad, other]); fatalError("invalid final job") } catch {}
                continue
            }
            if mode == "concurrent" {
                original.importedAt = Date(timeIntervalSince1970: 42)
                try first.save()
                do { try batch.commit(); fatalError("concurrent source change") } catch {}
                try verifyOld()
                continue
            }
            let cuts = try context.fetch(FetchDescriptor<Deduction>())
            cuts[0].amount = 15
            try context.save()
            try batch.commit()
        }
        let selected = UUID(uuidString: defaults.string(forKey: "activeDriveDatabase")!)!
        precondition(selected != oldID && !RestoreSafety.pending)
        let reopened = try SharedModel.makeDriveStore(at: SharedModel.driveStoreURL(selected))
        let salary = try reopened.mainContext.fetch(FetchDescriptor<Employee>()).first!.netSalary
        let cut = try reopened.mainContext.fetch(FetchDescriptor<Deduction>()).first!.amount
        let history = try MonthlyTransferApproval.read(defaults.ledgerData(forKey: key)!)
        precondition(salary == 150 && cut == 15 && history[0].cancelledAt != nil && history[0].files.isEmpty)
        precondition(ApprovalChecks.decisions(defaults.data(forKey: ApprovalChecks.reviewKey)) == ["202611":["another"]])
        precondition(defaults.data(forKey: trust) == revised)
        print("PASS isolated batch, rollback on final account conflict, source mutation guard, payroll, deductions, trust payments and approval after reopen")
    }
}
