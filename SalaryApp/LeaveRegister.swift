import Foundation

nonisolated struct LeavePayment: Codable, Identifiable, Hashable, Sendable {
    var id: String
    let name, rank: String
    let amount: Int64
    let month: String
    let year: Int
    let note: String

    func validate() throws {
        guard !id.isEmpty, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !month.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (1900...2200).contains(year), (1...999_999_999_999_999).contains(amount) else { throw LeaveRegister.Failure.invalid }
    }
}

nonisolated struct LeaveRegister: Codable, Sendable {
    static let key = "accumulatedLeavePaymentsV1"
    enum Failure: LocalizedError {
        case invalid, changed
        var errorDescription: String? {
            switch self {
            case .invalid: tr("راجع اسم المنتسب والمبلغ الصحيح بالدينار والشهر والسنة.", "Check the name, whole-dinar amount, month and year.")
            case .changed: tr("تغيّرت البيانات. أعد فتح الكشف.", "The data changed. Reopen the register.")
            }
        }
    }
    var version = 1
    var rows: [LeavePayment] = []

    static func decode(_ data: Data) throws -> Self {
        if data.isEmpty { return Self() }
        let result = try JSONDecoder().decode(Self.self, from: data)
        try result.validate()
        return result
    }
    func importing(_ fileRows: [LeavePayment], replacing: Bool) throws -> Self {
        guard !fileRows.isEmpty else { throw Failure.invalid }
        var result = self
        if replacing {
            result.rows = fileRows
        } else {
            var ids = Set(rows.map(\.id))
            result.rows += fileRows.filter { ids.insert($0.id).inserted }
        }
        try result.validate()
        return result
    }
    static func backupCount(_ settings: [String: Data]) throws -> Int? {
        guard let wrapped = settings[key] else { return nil }
        guard let bytes = try PropertyListSerialization.propertyList(from: wrapped, format: nil) as? Data else { throw Failure.invalid }
        return try decode(bytes).rows.count
    }
    func validate() throws {
        guard version == 1, Set(rows.map(\.id)).count == rows.count else { throw Failure.invalid }
        for row in rows { try row.validate() }
    }
}

actor LeavePaymentSearch {
    static let shared = LeavePaymentSearch()
    private var source: Data?
    private var entries: [(String, LeavePayment)] = []

    private func prepare(_ data: Data) throws {
        if source != data {
            entries = try LeaveRegister.decode(data).rows.sorted { $0.year > $1.year }.map { (ArabicText.normalize($0.name), $0) }
            source = data
        }
    }

    func forPerson(_ key: String, data: Data) throws -> [LeavePayment] {
        try prepare(data)
        return entries.compactMap { $0.0.replacingOccurrences(of: " ", with: "") == key ? $0.1 : nil }
    }

    func find(_ query: String, data: Data) throws -> [LeavePayment] {
        try prepare(data)
        let tokens = ArabicText.normalize(query).split(separator: " ")
        return entries.compactMap { key, row in tokens.allSatisfy { key.contains($0) } ? row : nil }
    }
}
