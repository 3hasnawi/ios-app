enum WorkReport: String, CaseIterable, Identifiable {
    case accountZero, bankCSV, leavePayments, entities, food, mobileTax, fund, health, commandDeductions
    case contractGuarantee, transferGroupAgencies
    case reports, transferFiles, deductionAudit, salaryAudit, archive
    case salaryTrust, fundingExpenses, expenseVariance, employeeDeductions, payrollItems, refunds
    static let statements: [Self] = [.entities, .food, .mobileTax, .fund, .health, .commandDeductions, .transferGroupAgencies, .leavePayments, .bankCSV, .accountZero, .contractGuarantee]
    static let sections: [Self] = [
        .reports, .transferFiles, .deductionAudit, .salaryAudit, .salaryTrust,
        .fundingExpenses, .expenseVariance, .employeeDeductions, .payrollItems, .refunds, .archive
    ]
    static let pinsKey = "homePinnedWorkItems"

    // تستمر قراءة خيارات الإصدارات السابقة حتى يعدّل المستخدم القائمة الموحّدة.
    static func pins(saved: String?, legacyHidden: String) -> [Self] {
        func entries(_ raw: String) -> [Self] {
            raw.split(separator: "|").compactMap { Self(rawValue: String($0)) }
        }
        var seen = Set<Self>()
        if let saved { return entries(saved).filter { seen.insert($0).inserted } }
        let hidden = Set(entries(legacyHidden))
        return (statements + [.archive]).filter { !hidden.contains($0) }
    }

    static func saving(_ reports: [Self], previous: String?) -> String {
        var selected = reports.map(\.rawValue).makeIterator()
        var saved: [String] = []
        for token in (previous ?? "").split(separator: "|") {
            let id = String(token)
            if Self(rawValue: id) == nil { saved.append(id) }
            else if let next = selected.next() { saved.append(next) }
        }
        while let next = selected.next() { saved.append(next) }
        return saved.joined(separator: "|")
    }

    var id: Self { self }
}
