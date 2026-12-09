import Foundation

nonisolated struct ContractBankMonth {
    let linked: Bool
    let transferred: Decimal?
    let record: ContractSettlement?
    let status: String

    static func usesBank(_ month: String) -> Bool { MonthName.sortKey(month)>=202611 }

    static func resolve(_ bank: BankStatementSummary, periods: [BankReconciliation.Period],
                        previous: ContractSettlement?) throws -> Self {
        guard usesBank(bank.month) else {
            return Self(linked:false,transferred:nil,record:previous,status:"")
        }
        if bank.payrollCount==0,bank.contractPeople.isEmpty,let previous,previous.approvedRows != nil {
            return Self(linked:true,transferred:previous.actual,record:previous,status:"قائمة معتمدة محفوظة")
        }
        let source = bank.month + "|contracts"
        let keys: Set<String> = [source, source+"|current", source+"|deferred"]
        let movements = periods.flatMap(\.movements).filter { $0.sourceID.map(keys.contains) == true }
        guard !movements.isEmpty, movements.allSatisfy({ $0.matched && $0.direction == .debit }) else {
            return Self(linked:true,transferred:nil,record:nil,status:"بانتظار مطابقة حركة ضمان العقود في كشف المصرف")
        }
        guard Set(movements.compactMap(\.sourceID)).count == movements.count,
              movements.count == 1 || !movements.contains(where:{ $0.sourceID == source }) else {
            return Self(linked:true,transferred:nil,record:nil,status:"راجع تكرار حركة ضمان العقود في كشف المصرف")
        }
        let actual = movements.reduce(Decimal(0)) { $0 + Decimal($1.amount) }
        let people = bank.contractPeople
        if let previous, previous.bankManaged == true, previous.approvedRows != nil, previous.actual == actual,
           (people.isEmpty ? ContractGuaranteeRow.decimal(bank.manualContractOverride?.total) == actual :
            ContractGuaranteeRow.decimal(bank.approvedContractTotal) == actual && previous.current(people)) {
            return Self(linked:true,transferred:actual,record:previous,status:"معتمد من كشف البنك")
        }
        guard !people.isEmpty, people.allSatisfy({ $0.original != nil }) else {
            return Self(linked:true,transferred:actual,record:nil,status:"بيانات أسماء العقود غير مكتملة")
        }
        var prior = previous
        prior?.approvedRows=nil
        prior?.bankManaged=true
        if let draft = prior, !draft.current(people) {
            if !draft.entries.isEmpty {
                let stale = ContractSettlement(actual:actual,general:draft.general,basis:draft.basis,count:draft.count,entries:draft.entries,bankManaged:true)
                return Self(linked:true,transferred:actual,record:stale,status:"تغيّر أساس تسويات الأسماء؛ راجعها قبل الاعتماد")
            }
            prior=nil
        }
        var next = try ContractSettlement.edit(people,previous:prior,actual:actual,person:nil,revised:nil)
        next.bankManaged=true
        guard ContractGuaranteeRow.decimal(bank.approvedContractTotal) == actual else {
            let status = bank.approvedContractTotal == nil ? "بانتظار اعتماد مبلغ العقود في كشف البنك" : "المحوّل في كشف المصرف يختلف عن المبلغ المعتمد في كشف البنك"
            return Self(linked:true,transferred:actual,record:next,status:status)
        }
        if next.canApprove {
            return try Self(linked:true,transferred:actual,record:next.approved(for:people),status:"معتمد من كشف البنك")
        }
        return Self(linked:true,transferred:actual,record:next,status:"وزّع الفرق على الأسماء لإكمال المطابقة")
    }

    @MainActor static func periods() throws -> [BankReconciliation.Period] {
        try BankReconciliation.decode(UserDefaults.standard.data(forKey:BankReconciliation.settingsKey) ?? Data()).periods
    }
    @MainActor static func save(_ book: [String:ContractSettlement]) throws {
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
    }
    @MainActor static func updatedBook(_ bank: BankStatementSummary, periods: [BankReconciliation.Period]) throws -> [String:ContractSettlement]? {
        guard usesBank(bank.month) else { return nil }
        var book = try ContractSettlement.stored()
        let old = book[bank.month]
        let link = try resolve(bank,periods:periods,previous:old)
        guard link.linked else { return nil }
        var next = link.record
        if next == nil, old?.bankManaged == true { next=old; next?.approvedRows=nil }
        guard let next, next != old else { return nil }
        book[bank.month]=next
        return book
    }
}
