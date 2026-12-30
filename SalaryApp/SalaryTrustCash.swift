import Foundation
import SwiftData

nonisolated enum SalaryTrustCash {
    static func entry(period: Int, payment: String, name: String, rank: String, workplace: String,
                      net: Double?, columns: @autoclosure () -> PayrollColumnSnapshot?) throws -> SalaryTrust.Entry? {
        let method = ArabicText.normalize(payment)
        if net == 0 { return nil }
        let cash = method.contains("كاش") || method.contains("نقد")
        let card = ["بطاق", "كارت", "ماستر"].contains(where: method.contains)
        guard cash != card,
              let net, net.isFinite, net >= 0, net <= Double(SalaryTrust.maximum), net.rounded() == net else {
            throw SalaryTrust.invalid(tr("تحقّق من طريقة الدفع وصافي راتب الكاش.", "Check the payment method and cash net salary."))
        }
        guard cash else { return nil }
        return .init(id: UUID().uuidString, name: name, rank: rank, workplace: workplace,
                     year: period / 100, month: period % 100, amount: Int64(net),
                     caseStatus: TransferCashListEngine.caseStatus(columns()) ?? "", note: "", importedStatus: "",
                     legacyPaid: false, reviewPending: false, payments: [])
    }
}

extension TransferCashListEngine {
    func auditTrust(_ ledger: SalaryTrust.Ledger) throws -> SalaryTrust.CashCheck {
        var audit = SalaryTrust.CashCheck(report: ledger)
        let months = try modelContext.fetch(FetchDescriptor<PayrollMonth>()).filter {
            $0.employeeCount > 0 && MonthName.sortKey($0.name) >= SalaryTrust.firstCashMonth
        }
        for (period, group) in Dictionary(grouping: months, by: { MonthName.sortKey($0.name) }) {
            try Task.checkCancellation()
            do {
                guard group.count == 1, let metadata = group.first else { throw SalaryTrust.invalid("تكرار الشهر") }
                let month = metadata.name
                var query = FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month })
                query.propertiesToFetch = [\.name, \.rank, \.workplace, \.netSalary, \.detailsData]
                var rows = [SalaryTrust.Entry]()
                var names = SalaryTrust.CashNames()
                var count = 0
                try modelContext.enumerate(query, batchSize: 256) { person in
                    if count.isMultiple(of: 256) { try Task.checkCancellation() }
                    count += 1
                    names.record(person.name)
                    if let row = try SalaryTrustCash.entry(period: period, payment: person.details["طريقة الدفع"] ?? "",
                        name: person.name, rank: person.rank, workplace: person.workplace, net: person.netSalary, columns: nil) {
                        rows.append(row)
                    }
                }
                guard count == metadata.employeeCount else { throw SalaryTrust.invalid("رواتب غير مكتملة") }
                try names.check(rows)
                try audit.match(rows, period: period)
            } catch is CancellationError { throw CancellationError() }
            catch {
                audit.invalidPeriods.insert(period)
                audit.warnings.append(SalaryTrust.monthLabel(period) + " · " + error.localizedDescription)
            }
        }
        return audit
    }
}
