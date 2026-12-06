import Foundation

nonisolated struct AccountZeroForm: Codable, Sendable {
    static let key = "accountZeroFormV1"
    static let fields = ["ت", "اسم الوزارة", "اسم الدائرة", "اسم المصرف", "رقم الحساب", "اسم الفرع", "رقم الفرع", "الايبان", "نوع التمويل", "نوع الحساب", "الرصيد", "نوع العملة", "طبيعة الحساب", "تاريخ فتح الحساب", "أول إيداع", "آخر عملية سحب"]
    var title: String
    var month: String
    var accounts: [[String]]

    static func blank(_ month: String) -> Self {
        Self(title: "قيادة شرطة محافظة الانبار", month: month,
             accounts: [Array(repeating: "", count: fields.count)])
    }
    func validate() throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !accounts.isEmpty,
              accounts.allSatisfy({ $0.count == Self.fields.count }) else { throw CocoaError(.fileReadCorruptFile) }
    }
    static func decode(_ data: Data) throws -> Self {
        let form = try JSONDecoder().decode(Self.self, from: data)
        try form.validate()
        return form
    }
}
