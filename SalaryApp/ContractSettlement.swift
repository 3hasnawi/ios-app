import Foundation

nonisolated struct ContractSettlement: Codable, Equatable, Sendable {
    static let key = "contractGuaranteeSettlementsV1"
    struct Entry: Codable, Equatable, Sendable {
        let name: String
        let workplace: String
        let original: Decimal
        let revised: Decimal
    }
    let actual: Decimal
    let general: Decimal
    let basis: Decimal
    let count: Int
    let entries: [Entry]

    enum Failure: LocalizedError {
        case invalid, stale
        var errorDescription: String? { self == .invalid ? "راجع المبلغ وبيانات الأسماء في تسوية الضمان." : "تغيّر أساس التسوية. راجع التسوية المحفوظة قبل إلغائها واستبدالها." }
    }
    static func money(_ n: Decimal) -> Bool {
        var number=n, rounded=Decimal()
        NSDecimalRound(&rounded,&number,3,.plain)
        return n >= 0 && n <= 9_007_199_254_740_991 && n == rounded
    }
    var valid: Bool {
        Self.money(actual) && Self.money(abs(general)) && Self.money(basis) && count > 0 &&
        entries.allSatisfy { !$0.name.isEmpty && Self.money($0.original) && Self.money($0.revised) } &&
        Set(entries.map { [$0.name,$0.workplace] }).count == entries.count
    }
    static func decode(_ data: Data?) throws -> [String: Self] {
        guard let data else { return [:] }
        let book = try JSONDecoder().decode([String: Self].self, from: data)
        guard book.allSatisfy({ !$0.key.isEmpty && $0.value.valid }) else { throw Failure.invalid }
        return book
    }
    static func stored() throws -> [String: Self] {
        let object = UserDefaults.standard.object(forKey: key)
        if object != nil && !(object is Data) { throw Failure.invalid }
        return try decode(object as? Data)
    }
    func current(_ people: [ContractGuaranteeRow]) -> Bool {
        guard count == people.count, people.allSatisfy({ $0.original != nil }),
              people.reduce(Decimal(0), { $0 + ($1.original ?? 0) }) == basis else { return false }
        let groups = Dictionary(grouping: people) { [$0.name,$0.workplace] }
        return entries.allSatisfy { e in
            let group = groups[[e.name,e.workplace]]
            return group?.count == 1 && group?.first?.original == e.original
        }
    }
    static func edit(_ people: [ContractGuaranteeRow], previous: Self?, actual: Decimal, person: ContractGuaranteeRow?, revised: Decimal?) throws -> Self {
        guard money(actual), !people.isEmpty, people.allSatisfy({ $0.original != nil }) else { throw Failure.invalid }
        if let previous, !previous.current(people) { throw Failure.stale }
        let basis = people.reduce(Decimal(0)) { $0 + ($1.original ?? 0) }
        var entries = previous?.entries ?? []
        var general = previous?.general ?? 0
        if let person {
            guard let value = revised, money(value), let original = person.original,
                  people.filter({ $0.name == person.name && $0.workplace == person.workplace }).count == 1,
                  people.contains(where: { $0.name == person.name && $0.workplace == person.workplace && $0.original == original }) else { throw Failure.invalid }
            entries.removeAll { $0.name == person.name && $0.workplace == person.workplace }
            if value != original { entries.append(.init(name: person.name, workplace: person.workplace, original: original, revised: value)) }
        } else {
            general = actual - basis - entries.reduce(Decimal(0)) { $0 + ($1.revised - $1.original) }
        }
        let next = Self(actual: actual, general: general, basis: basis, count: people.count, entries: entries)
        guard next.valid, next.net >= 0 else { throw Failure.invalid }
        return next
    }
    var net: Decimal { basis + general + entries.reduce(Decimal(0)) { $0 + ($1.revised - $1.original) } }
}
