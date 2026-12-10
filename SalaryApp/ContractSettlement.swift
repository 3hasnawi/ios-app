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

    struct ApprovedRow: Codable, Hashable, Sendable {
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
        matches(people,raw:false) || (approvedRows != nil && matches(people,raw:true))
    }
    private func matches(_ people:[ContractGuaranteeRow],raw:Bool) -> Bool {
        func amount(_ row:ContractGuaranteeRow) -> Decimal? { raw ? row.rawOriginal : row.original }
        guard count == people.count, people.allSatisfy({ amount($0) != nil }),
              people.reduce(Decimal(0), { $0 + (amount($1) ?? 0) }) == basis else { return false }
        let groups = Dictionary(grouping: people) { [$0.name,$0.workplace] }
        return entries.allSatisfy { e in
            let group = groups[[e.name,e.workplace]]
            return group?.count == 1 && group?.first.flatMap(amount) == e.original
        }
    }
    func matchesLegacyApproval(_ people:[ContractGuaranteeRow]) -> Bool {
        guard let approvedRows, !matches(people,raw:false), matches(people,raw:true) else { return false }
        let revised=Dictionary(uniqueKeysWithValues:entries.map { ([$0.name,$0.workplace],$0.revised) })
        var counts=Dictionary(grouping:approvedRows,by:{ $0 }).mapValues(\.count)
        for p in people {
            guard let original=p.rawOriginal else { return false }
            let row=ApprovedRow(name:p.name,rank:p.rank,amount:revised[[p.name,p.workplace]] ?? original,withheld:p.retirement ?? 0,nominal:p.nominalSalary)
            guard let count=counts[row],count>0 else { return false }
            counts[row]=count-1
        }
        return true
    }
    func atCurrencyPrecision(_ people:[ContractGuaranteeRow]) -> Self {
        guard approvedRows==nil, !matches(people,raw:false), matches(people,raw:true) else { return self }
        let groups=Dictionary(grouping:people) { [$0.name,$0.workplace] }
        let updated=entries.map { entry in
            Entry(name:entry.name,workplace:entry.workplace,original:groups[[entry.name,entry.workplace]]!.first!.original!,revised:entry.revised)
        }
        let total=people.reduce(Decimal(0)) { $0 + ($1.original ?? 0) }
        let remaining=actual-total-updated.reduce(Decimal(0)) { $0+($1.revised-$1.original) }
        return Self(actual:actual,general:remaining,basis:total,count:count,entries:updated,bankManaged:bankManaged)
    }
    static func edit(_ people: [ContractGuaranteeRow], previous: Self?, actual: Decimal, person: ContractGuaranteeRow?, revised: Decimal?, allocateGeneral: Bool = false) throws -> Self {
        guard previous?.approvedRows == nil, money(actual), !people.isEmpty, people.allSatisfy({ $0.original != nil }) else { throw Failure.invalid }
        let previous=previous?.atCurrencyPrecision(people)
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
    struct Allocation: Equatable, Sendable {
        let person:ContractGuaranteeRow
        let before:Decimal
        var after:Decimal
        var adjustment:Decimal { after-before }
    }
    struct Suggestion: Equatable, Sendable {
        let lines:[Allocation]
        let remaining:Decimal
        var adjustment:Decimal { lines.reduce(0) { $0+$1.adjustment } }
    }
    func suggestion(month:String,people:[ContractGuaranteeRow]) -> Suggestion? {
        let difference=actual-namesTotal
        guard MonthName.sortKey(month)>0, approvedRows==nil, difference != 0, current(people) else { return nil }
        let revised=Dictionary(uniqueKeysWithValues:entries.map { ([$0.name,$0.workplace],$0.revised) })
        func whole(_ amount:Decimal,_ mode:NSDecimalNumber.RoundingMode) -> Decimal {
            var value=amount, rounded=Decimal()
            NSDecimalRound(&rounded,&value,0,mode)
            return rounded
        }
        func byName(_ a:Allocation,_ b:Allocation) -> Bool {
            if a.person.name != b.person.name { return a.person.name.utf16.lexicographicallyPrecedes(b.person.name.utf16) }
            return a.person.workplace.utf16.lexicographicallyPrecedes(b.person.workplace.utf16)
        }
        func distance(_ offer:Allocation) -> Decimal {
            let available=difference<0 ? offer.before-(offer.person.retirement ?? 0) : offer.before
            return abs(available-abs(difference))
        }
        var offers=[Allocation]()
        for (key,group) in Dictionary(grouping:people,by:{ [$0.name,$0.workplace] }) {
            guard group.count==1,let person=group.first,!person.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  let before=revised[key] ?? person.original,before>0 else { continue }
            let after=min(9_007_199_254_740_991,max(person.withholdingFloor,before+difference))
            if after != before, Self.money(after) { offers.append(.init(person:person,before:before,after:after)) }
        }
        offers.sort {
            let a=abs(difference-$0.adjustment), b=abs(difference-$1.adjustment)
            if a != b { return a<b }
            let x=abs($0.after-whole($0.after,.plain)), y=abs($1.after-whole($1.after,.plain))
            if (x==0) != (y==0) { return x==0 }
            if abs(difference)<1 {
                let f=$0.before != whole($0.before,.down), g=$1.before != whole($1.before,.down)
                if f != g { return f }
            }
            if x != y { return x<y }
            if distance($0) != distance($1) { return distance($0)<distance($1) }
            return byName($0,$1)
        }
        guard let first=offers.first else { return nil }
        if first.adjustment==difference, first.after==whole(first.after,.down) { return .init(lines:[first],remaining:0) }
        var rounded=offers.filter { $0.before != whole($0.before,.down) }.sorted {
            let a=$0.before-whole($0.before,.down), b=$1.before-whole($1.before,.down)
            return a==b ? byName($0,$1) : a>b
        }
        if abs(difference)<1, rounded.count>1 {
            let target=(1000-NSDecimalNumber(decimal:difference*1000).intValue)%1000
            var reached=[0], path=[Int:(previous:Int,line:Allocation)]()
            for line in rounded {
                let lower=whole(line.before,.down)
                guard lower >= (line.person.retirement ?? 0) else { continue }
                let fils=NSDecimalNumber(decimal:(line.before-lower)*1000).intValue
                for i in reached.indices.reversed() {
                    let previous=reached[i], next=(previous+fils)%1000
                    if next != 0, path[next]==nil {
                        path[next]=(previous,line)
                        reached.append(next)
                    }
                }
                if path[target] != nil { break }
            }
            if path[target] != nil {
                var selected=Set<ContractGuaranteeRow>(), key=target
                while key != 0, let step=path[key] { selected.insert(step.line.person); key=step.previous }
                rounded.removeAll { !selected.contains($0.person) }
            }
        }
        for i in rounded.indices {
            rounded[i].after=max(whole(rounded[i].before,.down),whole(rounded[i].person.retirement ?? 0,.up))
        }
        var rises=difference-rounded.reduce(0) { $0+$1.adjustment }
        if !rounded.isEmpty, rises>=0, rises==whole(rises,.down), rises<=Decimal(rounded.filter { $0.after<$0.before }.count) {
            for i in rounded.indices where rises>0 && rounded[i].after<rounded[i].before {
                rounded[i].after+=1
                rises-=1
            }
            if rounded.allSatisfy({ Self.money($0.after) }) { return .init(lines:rounded,remaining:0) }
        }
        var remaining=difference, lines=[Allocation]()
        for var line in offers {
            let part=min(abs(remaining),abs(line.adjustment))*(remaining<0 ? -1 : 1)
            line.after=line.before+part
            lines.append(line)
            remaining-=part
            if remaining==0 { break }
        }
        return .init(lines:lines,remaining:remaining)
    }
    func accepting(_ offer:Suggestion,month:String,people:[ContractGuaranteeRow]) throws -> Self {
        guard suggestion(month:month,people:people)==offer else { throw Failure.stale }
        var updated=Dictionary(uniqueKeysWithValues:entries.map { ([$0.name,$0.workplace],$0) })
        for line in offer.lines {
            let p=line.person, key=[p.name,p.workplace]
            guard let original=p.original else { throw Failure.invalid }
            updated[key]=line.after==original ? nil : Entry(name:p.name,workplace:p.workplace,original:original,revised:line.after)
        }
        let sorted=updated.values.sorted { $0.name==$1.name ? $0.workplace<$1.workplace : $0.name<$1.name }
        let next=Self(actual:actual,general:offer.remaining,basis:basis,count:count,entries:sorted,bankManaged:bankManaged)
        guard next.valid, actual-next.namesTotal==offer.remaining else { throw Failure.invalid }
        return next.canApprove ? try next.approved(for:people) : next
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
