import Foundation

nonisolated struct ContractArchive: Codable, Equatable, Sendable {
    static let key = "contractPayrollArchiveV1"
    static let importYears = [2025, 2024, 2023]
    static func months(in year: Int) -> ClosedRange<Int> {
        (year == 2023 ? 11 : 1)...12
    }
    struct Row: Codable, Equatable, Sendable {
        let name: String
        let rank: String
        let workplace: String
        let nominal: Decimal?
        let withheld: Decimal?
    }
    var sources: [String:[Row]] = [:]
    var approvals: [String:[ContractSettlement]] = [:]

    static func decode(_ data: Data?) throws -> Self {
        guard let data else { return Self() }
        let book = try JSONDecoder().decode(Self.self, from: data)
        guard book.sources.allSatisfy({ month, rows in
            let period = MonthName.sortKey(month)
            return importYears.contains(period/100) && months(in: period/100).contains(period%100) && rows.allSatisfy {
                !$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
                ($0.nominal.map(ContractSettlement.sourceAmount) ?? true) && ($0.withheld.map(ContractSettlement.sourceAmount) ?? true)
            }
        }), book.approvals.allSatisfy({ month, editions in
            MonthName.sortKey(month)>0 && editions.allSatisfy { $0.valid && $0.approvedRows != nil }
        }) else { throw ContractSettlement.Failure.invalid }
        return book
    }
    static func stored() throws -> Self {
        let object = try UserDefaults.standard.ledgerObject(forKey: key)
        if object != nil && !(object is Data) { throw ContractSettlement.Failure.invalid }
        return try decode(object as? Data)
    }
    mutating func remember(_ book: [String:ContractSettlement]) {
        for (month, record) in book {
            guard let rows=record.approvedRows,
                  approvals[month]?.contains(where:{ $0.approvedRows == rows }) != true else { continue }
            approvals[month,default:[]].append(record)
        }
    }
    mutating func importYear(_ incoming: [String:[Row]], settlements: [String:ContractSettlement]) throws {
        for (month,rows) in incoming {
            if let old=sources[month], old != rows, settlements.keys.contains(where:{ MonthName.sortKey($0)==MonthName.sortKey(month) }) {
                throw NSError(domain:"ContractArchive",code:1,userInfo:[NSLocalizedDescriptionKey:"للشهر "+month+" تسوية محفوظة تختلف بياناتها عن الملف."])
            }
        }
        sources.merge(incoming) { _,new in new }
        remember(settlements)
    }
}
