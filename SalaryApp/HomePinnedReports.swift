enum WorkReport: String, CaseIterable, Identifiable {
    case accountZero, bankCSV, leavePayments, entities, food, mobileTax, fund, health, commandDeductions
    case contractGuarantee, transferGroupAgencies
    case transferFiles, deductionAudit, salaryAudit, archive
    case salaryTrust, fundingExpenses, expenseVariance, employeeDeductions, payrollItems, refunds
    static let statements: [Self] = [.entities, .food, .mobileTax, .fund, .health, .commandDeductions, .transferGroupAgencies, .leavePayments, .bankCSV, .accountZero, .contractGuarantee]
    static let sections: [Self] = [
        .transferFiles, .deductionAudit, .salaryAudit, .salaryTrust,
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
            if id == "reports" { continue }
            if Self(rawValue: id) == nil { saved.append(id) }
            else if let next = selected.next() { saved.append(next) }
        }
        while let next = selected.next() { saved.append(next) }
        return saved.joined(separator: "|")
    }

    var id: Self { self }
}

extension WorkReport {
    static func moving(_ source: Self, to target: Self, in pins: [Self]) -> [Self] {
        guard let from = pins.firstIndex(of: source), let to = pins.firstIndex(of: target), from != to else { return pins }
        var result = pins
        result.insert(result.remove(at: from), at: to)
        return result
    }
}

enum ReportFilterMemory {
    static func audit(_ saved: [String], months: [String], anchor: String) -> (String, String)? {
        guard saved.count == 4, saved[0] == anchor, saved[1] == months.first,
              saved[2] != saved[3], months.contains(saved[2]), months.contains(saved[3]) else { return nil }
        return (saved[2], saved[3])
    }

    static func validPeriod(_ start: Int, _ end: Int, in months: [Int]) -> Bool {
        start <= end && months.contains(start) && months.contains(end)
    }
}
