import Foundation

/// Salary and deduction rows share the normalized full name. The payroll
/// number is descriptive and never substitutes for that key.
nonisolated struct ProfileIdentity {
    let duplicates: Set<String>
    let number: String?
    let numberMonth: String?
    let notes: [String]

    static func number(_ value: String) -> String {
        let n = ArabicText.latinDigits(value).filter { !$0.isWhitespace }
        return n.allSatisfy { ("0"..."9").contains($0) } && n.contains(where: { $0 != "0" }) ? n : ""
    }

    init(pay: [(month: String, number: String)]) {
        let groups = Dictionary(grouping: pay, by: \.month)
        let repeated = Set(groups.filter { $0.value.count > 1 }.keys)
        duplicates = repeated
        let trusted = pay.compactMap { row -> (period: Int, label: String, value: String)? in
            let period = MonthName.sortKey(row.month)
            let value = Self.number(row.number)
            guard period >= 202612, !repeated.contains(row.month), !value.isEmpty else { return nil }
            return (period, row.month, value)
        }.sorted { $0.period > $1.period }
        let different = Set(trusted.map(\.value)).count > 1
        number = different ? nil : trusted.first?.value
        numberMonth = different ? nil : trusted.first?.label
        var messages = repeated.sorted().map { tr("تكرّر الاسم في سجلات رواتب ", "Multiple payroll records in ") + $0 }
        if different {
            messages.append(tr("اختلاف الرقم الموحّد", "Different unified numbers"))
            messages += trusted.map { $0.label + " — " + $0.value }
        }
        notes = messages
    }
}
