import SwiftData
import Foundation

@ModelActor actor ContractPaymentReader {
    func load(ledger: [String:ContractSettlement], archive: ContractArchive, exactName: String? = nil) throws -> [ContractPaymentPerson] {
        var index = try ContractPaymentIndex(ledger: ledger, archive: archive, exactName: exactName)
        guard !index.payments.isEmpty else { return [] }
        var query = FetchDescriptor<Employee>(predicate: #Predicate { $0.rank.contains("ع") })
        if let exactName {
            query.predicate = #Predicate { $0.name.contains(exactName) && $0.rank.contains("ع") }
        }
        query.propertiesToFetch = [\.month, \.rank, \.name, \.workplace]
        try modelContext.enumerate(query, batchSize: 500) { employee in
            try Task.checkCancellation()
            guard ArabicText.normalize(employee.rank) == "عقود" else { return }
            let key = MonthName.sortKey(employee.month)
            if !index.historical.contains(key) {
                index.salary(employee.name, key, employee.workplace)
            }
        }
        return index.people
    }
}

// The current approval has a final amount and a name, but no personnel identifier.
// Keep the exact spelling for joins. Normalization is for the search field only.
nonisolated struct ContractPaymentIndex {
    private(set) var payments: [String:[Int:Decimal]] = [:]
    private(set) var historical = Set<Int>()
    private var ranks = [String:String]()
    private var jobs = [String:[Int:String]]()
    private var ambiguous = Set<String>()

    init(ledger: [String:ContractSettlement], archive: ContractArchive, exactName: String? = nil) throws {
        var seen = Set<Int>()
        for (month, entry) in ledger.sorted(by: { MonthName.sortKey($0.key) < MonthName.sortKey($1.key) }) {
            guard let rows = entry.approvedRows else { continue }
            let key = MonthName.sortKey(month)
            guard (100001...999912).contains(key), (1...12).contains(key % 100), seen.insert(key).inserted else {
                throw ContractSettlement.Failure.invalid
            }
            for row in rows {
                let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, exactName == nil || name == exactName else { continue }
                if payments[name]?[key] != nil { ambiguous.insert(name); continue }
                payments[name,default:[:]][key] = row.amount
                ranks[name] = row.rank
            }
        }
        for (month, rows) in archive.sources {
            let key = MonthName.sortKey(month)
            historical.insert(key)
            for row in rows { salary(row.name, key, row.workplace) }
        }
    }

    mutating func salary(_ raw: String, _ key: Int, _ place: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key > 0, payments[name] != nil else { return }
        if jobs[name]?[key] != nil { ambiguous.insert(name) }
        jobs[name,default:[:]][key] = place
    }

    var people: [ContractPaymentPerson] {
        let locale = Locale(identifier:"ar_IQ")
        return payments.map { name, amounts in
            let months = jobs[name] ?? [:]
            let place = months.keys.sorted(by: >).compactMap { months[$0] }.first { !$0.isEmpty }
            return ContractPaymentPerson(name:name,rank:ranks[name] ?? "",workplace:place ?? "—",
                first:ContractPaymentPerson.label(months.keys.min() ?? 0),
                last:ContractPaymentPerson.label(months.keys.max() ?? 0),
                payments:amounts,ambiguous:ambiguous.contains(name))
        }.sorted { $0.name.compare($1.name,locale:locale) == .orderedAscending }
    }
}

extension ContractPaymentPerson {
    func statement(_ start: Int, _ end: Int, five: [Int:Decimal]? = nil) throws -> EmployeeDeductionStatement {
        let values = selected(start,end)
        guard !ambiguous, let firstKey = values.keys.min(), let lastKey = values.keys.max() else {
            throw ContractSettlement.Failure.invalid
        }
        let all = start == 0 && end == 0
        let span = try DeductionCalendar.span(from:all ? firstKey:start,to:all ? lastKey:end)
        let rows = span.map { year,month in
            let amount = values[year * 100 + month]
            return DeductionPeriodRow(year:year,month:month,state:amount.map { .amount(NSDecimalNumber(decimal:$0).doubleValue) } ?? .none)
        }
        let label = all ? "كل السنوات" : "من " + Self.label(start) + " إلى " + Self.label(end)
        return EmployeeDeductionStatement(person:.init(key:name,name:name,detail:workplace),rank:rank,
            workplace:workplace,entity:"",rows:rows,contractInfo:.init(period:label,first:first,last:last,amounts:values,five:five))
    }
}
