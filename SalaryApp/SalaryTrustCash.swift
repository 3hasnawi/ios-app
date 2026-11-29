import Foundation
import SwiftData

nonisolated enum SalaryTrustCash {
    static func entry(period: Int, payment: String, name: String, rank: String, workplace: String,
                      net: Double?, columns: @autoclosure () -> PayrollColumnSnapshot?) throws -> SalaryTrust.Entry? {
        let method = ArabicText.normalize(payment)
        guard method.contains("كاش") || method.contains("نقد") else { return nil }
        guard !["بطاق", "كارت", "ماستر"].contains(where: method.contains),
              let net, net.isFinite, net >= 0, net <= Double(SalaryTrust.maximum), net.rounded() == net else {
            throw SalaryTrust.invalid(tr("تحقّق من طريقة الدفع وصافي راتب الكاش.", "Check the payment method and cash net salary."))
        }
        guard net > 0 else { return nil }
        return .init(id: UUID().uuidString, name: name, rank: rank, workplace: workplace,
                     year: period / 100, month: period % 100, amount: Int64(net),
                     caseStatus: TransferCashListEngine.caseStatus(columns()) ?? "", note: "", importedStatus: "",
                     legacyPaid: false, reviewPending: false, payments: [])
    }
}

extension TransferCashListEngine {
    func trustRows(month: String) throws -> [SalaryTrust.Entry] {
        var query = FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month })
        query.propertiesToFetch = [\.name, \.rank, \.workplace, \.netSalary, \.rawColumnsData, \.detailsData]
        let period = MonthName.sortKey(month)
        return try modelContext.fetch(query).compactMap { person in
            try SalaryTrustCash.entry(period: period, payment: person.details["طريقة الدفع"] ?? "", name: person.name,
                                      rank: person.rank, workplace: person.workplace, net: person.netSalary, columns: person.rawColumns)
        }
    }
}
