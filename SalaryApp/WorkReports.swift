import SwiftUI

extension WorkReport {
    var title: String {
        switch self {
        case .accountZero: tr("تصفير حساب", "Account zeroing")
        case .bankCSV: "csv"
        case .leavePayments: tr("الإجازات المتراكمة", "Accumulated leave")
        case .archive: tr("الأرشيف", "Archive")
        case .reports: tr("التقارير", "Reports")
        case .transferFiles: tr("تحويلات مالية", "Financial transfers")
        case .deductionAudit: tr("تدقيق الاستقطاعات", "Deduction audit")
        case .salaryAudit: tr("تدقيق الرواتب", "Payroll audit")
        case .salaryTrust: tr("أمانات الرواتب", "Salary trust")
        case .expenseVariance: tr("فروقات المصروفات", "Expense comparison")
        case .fundingExpenses: tr("المصروفات", "Expenses")
        case .employeeDeductions: tr("كشف استقطاعات موظف", "Employee deduction statement")
        case .payrollItems: tr("بنود الرواتب", "Payroll items")
        case .refunds: tr("إعادة المبالغ", "Employee refunds")
        case .commandDeductions: tr("كشف استقطاعات القيادة", "Command deductions statement")
        case .transferGroupAgencies: tr("تنفيذات مجمعة", "Grouped executions")
        case .entities: tr("جهات التنفيذ", "Execution entities")
        case .mobileTax: tr("أمانات ضريبية", "Tax deposits")
        case .food: tr("شركة عراق الجوال", "Iraq Mobile")
        case .fund: tr("صندوق الشهداء", "Martyrs fund")
        case .contractGuarantee: tr("ضمان العقود 17٪", "Contract social security 17%")
        case .health: tr("الرعاية الصحية", "Health care")
        }
    }
    var icon: String {
        switch self {
        case .accountZero: "doc.text"
        case .bankCSV: "arrow.up.doc"
        case .leavePayments: "calendar.badge.clock"
        case .archive: "doc.viewfinder"
        case .reports: "doc.text"
        case .transferFiles: "arrow.left.arrow.right"
        case .deductionAudit: "checkmark.shield"
        case .salaryAudit: "checklist"
        case .salaryTrust: "tray.full"
        case .expenseVariance: "chart.bar.xaxis"
        case .fundingExpenses: "list.bullet.rectangle.portrait"
        case .employeeDeductions: "person.text.rectangle"
        case .payrollItems: "list.bullet.rectangle"
        case .refunds: "arrow.uturn.backward.circle"
        case .commandDeductions: "tablecells"
        case .transferGroupAgencies: "doc.on.doc"
        case .entities: "building.columns"
        case .mobileTax: "doc.text"
        case .food: "iphone"
        case .fund: "star"
        case .contractGuarantee: "person.text.rectangle"
        case .health: "cross.case"
        }
    }
    func group(month: String, summary: [String: PayrollItems.Summary]) -> ReportGroup? {
        let applies: (String) -> Bool
        switch self {
        case .food: applies = FoodContractReport.applies(to:)
        case .fund: applies = FundReport.applies(to:)
        case .health: applies = HealthCareReport.applies(to:)
        default: return nil
        }
        let matches = summary.keys.sorted().filter(applies)
        guard let name = matches.max(by: { summary[$0]!.total < summary[$1]!.total }), let item = summary[name] else { return nil }
        return ReportGroup(kind: .payroll, month: month, title: name, count: item.count, total: item.total, byEntity: false)
    }
}

enum PinnedEntities {
    static let key = EntityRenamePlan.pinnedKey
    static func read(_ data: Data) -> [String] { (try? JSONDecoder().decode([String].self, from: data)) ?? [] }
    static func toggle(_ title: String, in data: Data) -> Data {
        var names = read(data)
        if names.contains(title) { names.removeAll { $0 == title } } else { names.append(title) }
        return (try? JSONEncoder().encode(names)) ?? data
    }
}
