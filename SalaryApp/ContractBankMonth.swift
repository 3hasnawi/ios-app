import Foundation

nonisolated struct ContractBankMonth {
    let linked: Bool
    let transferred: Decimal?
    let record: ContractSettlement?
    let status: String

    static func usesBank(_ month: String) -> Bool { MonthName.sortKey(month)>=202610 }

    static func resolve(_ bank: BankStatementSummary, amounts: [Int:Decimal],
                        previous: ContractSettlement?) throws -> Self {
        let previous=previous?.atCurrencyPrecision(bank.contractPeople)
        guard usesBank(bank.month), previous == nil || previous?.bankManaged == true else {
            return Self(linked:false,transferred:nil,record:previous,status:"")
        }
        if bank.payrollCount==0,bank.contractPeople.isEmpty,let previous,previous.approvedRows != nil {
            return Self(linked:true,transferred:previous.actual,record:previous,status:"قائمة معتمدة محفوظة")
        }
        guard let actual=amounts[MonthName.sortKey(bank.month)] else {
            return Self(linked:true,transferred:nil,record:nil,status:"بانتظار كتاب تحويل معتمد يتضمن مبلغ ضمان العقود لهذا الشهر")
        }
        let people=bank.contractPeople
        guard !people.isEmpty else { return Self(linked:true,transferred:actual,record:nil,status:"لا توجد مبالغ عقود لهذا الشهر") }
        guard people.allSatisfy({ $0.original != nil }) else {
            return Self(linked:true,transferred:actual,record:nil,status:"بيانات أسماء العقود غير مكتملة")
        }
        if let previous, previous.approvedRows != nil, previous.actual==actual, previous.matchesLegacyApproval(people) {
            return Self(linked:true,transferred:actual,record:previous,status:"معتمد من كتاب التحويل")
        }
        var prior = previous
        prior?.approvedRows=nil
        prior?.bankManaged=true
        prior=prior?.atCurrencyPrecision(people)
        if let draft = prior, !draft.current(people) {
            if !draft.entries.isEmpty {
                let stale = ContractSettlement(actual:actual,general:draft.general,basis:draft.basis,count:draft.count,entries:draft.entries,bankManaged:true)
                return Self(linked:true,transferred:actual,record:stale,status:"تغيّر أساس تسويات الأسماء؛ راجعها قبل الاعتماد")
            }
            prior=nil
        }
        var next = try ContractSettlement.edit(people,previous:prior,actual:actual,person:nil,revised:nil)
        next.bankManaged=true
        if next.canApprove {
            return try Self(linked:true,transferred:actual,record:next.approved(for:people),status:"معتمد من كتاب التحويل")
        }
        return Self(linked:true,transferred:actual,record:next,status:"وزّع الفرق على الأسماء لإكمال المطابقة")
    }

    static func approvedAmounts(_ history:[MonthlyTransferApproval]) -> [Int:Decimal] {
        var amounts=[Int:Decimal]()
        for approval in history where approval.cancelledAt==nil && approval.period>=202610 {
            let lines=approval.rows.filter { $0.id=="contracts" }
            guard lines.count==1,let line=lines.first,line.books.count==1,
                  let current=ContractGuaranteeRow.decimal(line.current),current>=0,
                  let deferred=ContractGuaranteeRow.decimal(line.deferred),deferred>=0 else { continue }
            let amount=current+deferred
            if amount>0,ContractSettlement.money(amount) { amounts[approval.period]=amount }
        }
        return amounts
    }
    @MainActor static func amounts() throws -> [Int:Decimal] {
        approvedAmounts(try MonthlyTransferApproval.read(UserDefaults.standard.data(forKey:MonthlyTransferApproval.key) ?? Data()))
    }
    @discardableResult @MainActor static func save(_ book: [String:ContractSettlement]) throws -> ContractArchive {
        let encoded=try JSONEncoder().encode(book)
        let original=try ContractArchive.stored()
        var archive=original
        archive.remember(try ContractSettlement.stored())
        archive.remember(book)
        if archive != original {
            UserDefaults.standard.set(try JSONEncoder().encode(archive),forKey:ContractArchive.key)
            BackupManager.shared.markSettingChanged(ContractArchive.key)
        }
        UserDefaults.standard.set(encoded,forKey:ContractSettlement.key)
        BackupManager.shared.markSettingChanged(ContractSettlement.key)
        return archive
    }
    static func update(_ book:inout [String:ContractSettlement],bank:BankStatementSummary,amounts:[Int:Decimal]) throws {
        guard usesBank(bank.month) else { return }
        apply(try resolve(bank,amounts:amounts,previous:book[bank.month]),month:bank.month,to:&book)
    }
    static func apply(_ link:Self,month:String,to book:inout [String:ContractSettlement]) {
        let old=book[month]
        guard link.linked else { return }
        var next = link.record
        if next == nil, old?.bankManaged == true { next=old; next?.approvedRows=nil }
        guard let next, next != old else { return }
        book[month]=next
    }
}
