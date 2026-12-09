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

    struct ApprovedRow: Codable, Equatable, Sendable {
        let name: String
        let rank: String
        let amount: Decimal
        var withheld: Decimal? = nil
        var nominal: Decimal? = nil
    }
    var bankManaged: Bool? = nil
    var approvedRows: [ApprovedRow]? = nil
    var namesTotal: Decimal { basis + entries.reduce(Decimal(0)) { $0 + ($1.revised - $1.original) } }
    var canApprove: Bool { approvedRows == nil && general == 0 && actual == namesTotal }

    enum Failure: LocalizedError {
        case invalid, stale
        var errorDescription: String? { self == .invalid ? "راجع المبلغ وبيانات الأسماء في تسوية الضمان." : "تغيّر أساس التسوية. راجع التسوية المحفوظة قبل إلغائها واستبدالها." }
    }
    static func sourceAmount(_ n: Decimal) -> Bool { n >= 0 && n <= 9_007_199_254_740_991 }
    static func money(_ n: Decimal) -> Bool {
        var number=n, rounded=Decimal()
        NSDecimalRound(&rounded,&number,3,.plain)
        return sourceAmount(n) && n == rounded
    }
    var valid: Bool {
        if let approvedRows {
            guard general == 0, namesTotal == actual, approvedRows.count == count,
                  approvedRows.allSatisfy({ !$0.name.isEmpty && Self.sourceAmount($0.amount) && ($0.withheld.map(Self.sourceAmount) ?? true) && ($0.nominal.map(Self.sourceAmount) ?? true) }),
                  approvedRows.reduce(Decimal(0), { $0 + $1.amount }) == actual else { return false }
        }
        return Self.money(actual) && Self.sourceAmount(abs(general)) && Self.sourceAmount(basis) && count > 0 &&
        entries.allSatisfy { !$0.name.isEmpty && Self.sourceAmount($0.original) && Self.money($0.revised) } &&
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
    static func edit(_ people: [ContractGuaranteeRow], previous: Self?, actual: Decimal, person: ContractGuaranteeRow?, revised: Decimal?, allocateGeneral: Bool = false) throws -> Self {
        guard previous?.approvedRows == nil, money(actual), !people.isEmpty, people.allSatisfy({ $0.original != nil }) else { throw Failure.invalid }
        if let previous, !previous.current(people) { throw Failure.stale }
        let basis = people.reduce(Decimal(0)) { $0 + ($1.original ?? 0) }
        var entries = previous?.entries ?? []
        var general = previous?.general ?? 0
        if let person {
            guard let value = revised, money(value), value >= (person.retirement ?? 0), let original = person.original,
                  people.filter({ $0.name == person.name && $0.workplace == person.workplace }).count == 1,
                  people.contains(where: { $0.name == person.name && $0.workplace == person.workplace && $0.original == original }) else { throw Failure.invalid }
            if allocateGeneral {
                let prior = entries.first { $0.name == person.name && $0.workplace == person.workplace }?.revised ?? original
                let assigned = value - prior
                guard assigned != 0, (assigned > 0) == (general > 0), abs(assigned) <= abs(general) else { throw Failure.invalid }
                general -= assigned
            }
            entries.removeAll { $0.name == person.name && $0.workplace == person.workplace }
            if value != original { entries.append(.init(name: person.name, workplace: person.workplace, original: original, revised: value)) }
        } else {
            general = actual - basis - entries.reduce(Decimal(0)) { $0 + ($1.revised - $1.original) }
        }
        let next = Self(actual: actual, general: general, basis: basis, count: people.count, entries: entries, bankManaged:previous?.bankManaged)
        guard next.valid, next.net >= 0 else { throw Failure.invalid }
        return next
    }
    struct Suggestion: Equatable, Sendable {
        let person:ContractGuaranteeRow
        let before:Decimal
        let after:Decimal
        let remaining:Decimal
        var adjustment:Decimal { after-before }
    }
    func suggestion(month:String,people:[ContractGuaranteeRow]) -> Suggestion? {
        let period=MonthName.sortKey(month)
        let difference=actual-namesTotal
        guard period>0, approvedRows==nil, difference != 0, current(people) else { return nil }
        let revised=Dictionary(uniqueKeysWithValues:entries.map { ([$0.name,$0.workplace],$0.revised) })
        var offers=[Suggestion]()
        for (key,group) in Dictionary(grouping:people,by:{ [$0.name,$0.workplace] }) {
            guard group.count==1,let person=group.first,!person.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  let before=revised[key] ?? person.original,before>0 else { continue }
            let after=max(person.retirement ?? 0,before+difference)
            let change=after-before
            if change != 0, (change>0)==(difference>0), abs(change)<=abs(difference), Self.money(after) {
                offers.append(.init(person:person,before:before,after:after,remaining:difference-(after-before)))
            }
        }
        func distance(_ offer:Suggestion) -> Decimal {
            let available=difference<0 ? offer.before-(offer.person.retirement ?? 0) : offer.before
            return abs(available-abs(difference))
        }
        return offers.min {
            if abs($0.remaining) != abs($1.remaining) { return abs($0.remaining)<abs($1.remaining) }
            if distance($0) != distance($1) { return distance($0)<distance($1) }
            if $0.person.name != $1.person.name { return $0.person.name.utf16.lexicographicallyPrecedes($1.person.name.utf16) }
            return $0.person.workplace.utf16.lexicographicallyPrecedes($1.person.workplace.utf16)
        }
    }
    func accepting(_ offer:Suggestion,month:String,people:[ContractGuaranteeRow]) throws -> Self {
        guard suggestion(month:month,people:people)==offer else { throw Failure.stale }
        let draft=try Self.edit(people,previous:self,actual:actual,person:nil,revised:nil)
        return try Self.settle(people,previous:draft,actual:actual,person:offer.person,revised:offer.after,allocate:true,approveWhenMatched:true)
    }
    static func chooseSource(_ people:[ContractGuaranteeRow],previous:Self?,amount:Decimal,fromLetter:Bool) throws -> Self {
        var draft=previous
        draft?.approvedRows=nil
        draft?.bankManaged=fromLetter
        if draft?.entries.isEmpty==true { draft=nil }
        var next=try edit(people,previous:draft,actual:amount,person:nil,revised:nil)
        next.bankManaged=fromLetter
        return next.canApprove ? try next.approved(for:people) : next
    }
    static func settle(_ people:[ContractGuaranteeRow],previous:Self?,actual:Decimal,person:ContractGuaranteeRow?,
                       revised:Decimal?,allocate:Bool,approveWhenMatched:Bool) throws -> Self {
        var next=try edit(people,previous:previous,actual:actual,person:person,revised:revised,allocateGeneral:allocate)
        if person != nil && !allocate { next=try edit(people,previous:next,actual:actual,person:nil,revised:nil) }
        return approveWhenMatched && next.canApprove ? try next.approved(for:people) : next
    }
    func approved(for people: [ContractGuaranteeRow]) throws -> Self {
        guard canApprove, current(people) else { throw Failure.stale }
        let edited = Dictionary(uniqueKeysWithValues: entries.map { ([$0.name,$0.workplace], $0.revised) })
        let sorted = people.sorted { $0.name.compare($1.name, locale: Locale(identifier: "ar_IQ")) == .orderedAscending }
        var next = self
        next.approvedRows = try sorted.map { person in
            guard let amount = edited[[person.name,person.workplace]] ?? person.original else { throw Failure.invalid }
            return ApprovedRow(name: person.name, rank: person.rank, amount: amount, withheld:person.retirement ?? 0, nominal:person.nominalSalary)
        }
        guard next.valid else { throw Failure.invalid }
        return next
    }
    var net: Decimal { namesTotal + general }
}
