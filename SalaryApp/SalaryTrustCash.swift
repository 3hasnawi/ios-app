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
        try Task.checkCancellation()
        return SalaryTrust.CashCheck(report: ledger)
    }
}
