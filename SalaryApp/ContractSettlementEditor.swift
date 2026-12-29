import SwiftUI

struct ContractEditorRequest: Identifiable {
    let id = UUID()
    let bank: BankStatementSummary
    let saved: ContractSettlement?
    let suggestion: ContractSettlement.Suggestion?
    let letterAmount:Decimal?
    let link: ContractBankMonth
    @MainActor static func summary(_ month: String) async throws -> BankStatementSummary {
        let archive=try await PDFWork.run { try ContractArchive.stored() }
        return try await summary(month,archive:archive,cachedKey:nil)
    }
    @MainActor static func summary(_ month:String,archive:ContractArchive,cachedKey:BankStatementCache.Key?) async throws -> BankStatementSummary {
        let period=MonthName.sortKey(month)
        if let rows=archive.sources.first(where:{ MonthName.sortKey($0.key)==period })?.value {
            return try await PDFWork.run { importedSummary(month,rows:rows) }
        }
        if let cachedKey,let ready=BankStatementCache.shared.readySummary(for:cachedKey),
           ready.manualContractOverride == (try ContractOverrides.read(month:month)) { return ready }
        let container=SharedModel.container
        let work=Task.detached(priority:.userInitiated) {
            try await BankStatementEngine(modelContainer:container).summary(month:month,includingContractPeople:true,contractsOnly:true)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
    nonisolated private static func importedSummary(_ month:String,rows:[ContractArchive.Row]) -> BankStatementSummary {
        var bank=BankStatementSummary(month:month)
        bank.contractCount=rows.count
        bank.contractNominal=NSDecimalNumber(decimal:rows.reduce(Decimal(0)) { $0+($1.nominal ?? 0) }).doubleValue
        bank.contractRetirement=NSDecimalNumber(decimal:rows.reduce(Decimal(0)) { $0+($1.withheld ?? 0) }).doubleValue
        bank.missingContractNominal=rows.filter { $0.nominal==nil }.count
        bank.contractPeople=rows.map { ContractGuaranteeRow(name:$0.name,rank:$0.rank,nominal:$0.nominal.map { NSDecimalNumber(decimal:$0).doubleValue },withheld:$0.withheld.map { NSDecimalNumber(decimal:$0).doubleValue },workplace:$0.workplace,importedNominal:$0.nominal,importedWithheld:$0.withheld) }.filter(\.hasAmount)
        return bank
    }
    @MainActor func chooseSource(manual:Decimal?) async throws {
        let waiting=manual==nil && letterAmount==nil
        try await replace(waitForLetter:waiting) { fresh in
            let period=MonthName.sortKey(fresh.month)
            let amount=manual ?? letterAmount
            let available=try ContractBankMonth.amounts()[period]
            if waiting {
                guard period>=202610,available==nil,var draft=saved,draft.bankManaged != true else { throw ContractSettlement.Failure.stale }
                draft.bankManaged=true
                draft.approvedRows=nil
                return draft
            }
            guard period>=202610,let amount,manual != nil || available==amount else {
                throw ContractSettlement.Failure.stale
            }
            return try ContractSettlement.chooseSource(fresh.contractPeople,previous:ContractSettlement.stored()[fresh.month],amount:amount,fromLetter:manual==nil)
        }
    }
    @MainActor func replace(waitForLetter:Bool=false,_ transform: (BankStatementSummary) throws -> ContractSettlement?) async throws {
        let month=bank.month
        let revision=BankStatementCache.shared.revision(for:month)
        let fresh=try await ContractEditorRequest.summary(month)
        var book=try ContractSettlement.stored()
        let amounts=try ContractBankMonth.amounts()
        let current=try ContractBankMonth.resolve(fresh,amounts:amounts,previous:book[month])
        guard current.record==saved, current.transferred==link.transferred, current.linked==link.linked, revision==BankStatementCache.shared.revision(for:month),
              !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting, !BackupManager.shared.isWorking,
              fresh.contractNominal==bank.contractNominal, fresh.contractRetirement==bank.contractRetirement,
              fresh.contractCount==bank.contractCount,
              Dictionary(grouping:fresh.contractPeople,by:{ $0 }).mapValues(\.count) ==
                Dictionary(grouping:bank.contractPeople,by:{ $0 }).mapValues(\.count) else { throw ContractSettlement.Failure.stale }
        let next=try transform(fresh)
        if let next,next.bankManaged == true && !waitForLetter {
            let updated=try ContractBankMonth.resolve(fresh,amounts:amounts,previous:next)
            guard updated.transferred==next.actual,updated.record != nil else { throw ContractSettlement.Failure.stale }
            book[month]=updated.record
        } else { book[month]=next }
        try ContractBankMonth.save(book)
    }

}

struct ContractSuggestionRows: View {
    let offer:ContractSettlement.Suggestion
    let actual:Decimal
    var body: some View {
        if let withheld=offer.withholdingTarget {
            LabeledContent("المسدّد ١٢٪",value:(actual-withheld).formatted())
            LabeledContent("المسدّد ٥٪",value:withheld.formatted())
        }
        ForEach(offer.lines.indices,id: \.self) { i in
            let line=offer.lines[i]
            VStack(alignment:.leading) {
                Text([line.person.name,line.person.workplace].filter { !$0.isEmpty }.joined(separator:" · ")).font(.headline).personMenu(line.person.name)
                if let paid=line.paidWithholding,let before=line.beforeWithholding {
                    Text("١٢٪　قبل "+(line.before-before).formatted()+"　·　بعد "+(line.after-paid).formatted()).font(.subheadline)
                    Text("٥٪　قبل "+before.formatted()+"　·　بعد "+paid.formatted()).font(.subheadline)
                }
                Text("قبل　"+line.before.formatted()+"　·　بعد　"+line.after.formatted()).font(.subheadline)
            }
        }
        LabeledContent("صافي التعديل",value:offer.adjustment.formatted())
        LabeledContent("المتبقي",value:offer.remaining.formatted())
    }
}

struct ContractSettlementEditor: View {
    let request: ContractEditorRequest
    let didSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var actual = ""
    @State private var revised = ""
    @State private var portion = ""
    @State private var selected = -1
    @State private var error: String?
    @State private var working = false
    @State private var choices: [ContractGuaranteeRow] = []

    @State private var offer:ContractSettlement.Suggestion?
    @State private var applyOffer=false
    var body: some View {
        NavigationStack {
            Form {
                Section(request.bank.month) {
                    Picker("نوع التسوية",selection: $mode) {
                        Text("تسوية عامة للشهر").tag(0)
                        Text("تعديل مبلغ اسم").tag(1)
                        if let saved=request.saved, saved.general != 0 { Text("توزيع الفرق العام على اسم").tag(3) }
                        if request.saved != nil { Text(!request.link.linked && ContractBankMonth.usesBank(request.bank.month) ? "مسح تعديلات الأسماء" : "إلغاء تسويات الشهر").tag(2) }
                    }
                    if mode != 2 {
                        LabeledContent("المبلغ المحوّل فعلياً") {
                            TextField("0", text: $actual).disabled(request.link.linked || mode == 3).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                    }
                    if mode == 1 || mode == 3 {
                        Picker("الاسم ومحل العمل",selection: $selected) {
                            Text("اختر اسماً").tag(-1)
                            ForEach(choices.indices,id: \.self) { i in Text(choices[i].name+" · "+choices[i].workplace).tag(i) }
                        }
                        if choices.indices.contains(selected), let value=choices[selected].original {
                            LabeledContent("مبلغ الاسم الأصلي", value: value.formatted(.number.precision(.fractionLength(0...8)).locale(AppSettings.locale)))
                            if mode == 3 {
                                LabeledContent("حصة الاسم من الفرق") {
                                    TextField("0",text:$portion).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                }
                            } else {
                            LabeledContent("مبلغ الاسم بعد التسوية") {
                                TextField("0", text: $revised).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            }
                            }
                        }
                    }
                    if mode==0, let offer,let amount=Self.value(actual) {
                        ContractSuggestionRows(offer:offer,actual:amount)
                        Toggle("تطبيق التوزيع المقترح عند الحفظ",isOn:$applyOffer)
                    }
                    if mode==3, let saved=request.saved, saved.general != 0 { LabeledContent("الفرق العام المتبقي",value:saved.general.formatted()) }
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("تسوية ضمان العقود")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button(request.link.linked || mode==2 ? "حفظ" : "حفظ واعتماد عند المطابقة") { Task { await save() } }.disabled(working || (mode == 1 || mode == 3) && !choices.indices.contains(selected)) }
            }
        }
        .task {
            portion=NSDecimalNumber(decimal:abs(request.saved?.general ?? 0)).stringValue
            actual=(request.link.transferred ?? request.saved?.actual).map { NSDecimalNumber(decimal:$0).stringValue } ?? ""

            choices=Dictionary(grouping:request.bank.contractPeople) { [$0.name,$0.workplace] }.values
                .compactMap { $0.count == 1 && $0[0].original != nil ? $0[0] : nil }.sorted { $0.name < $1.name }
        }
        .task(id:String(mode)+"|"+actual) {
            offer=nil
            applyOffer=false
            guard mode==0,let amount=Self.value(actual) else { return }
            do {
                try await Task.sleep(for:.milliseconds(150))
                let people=request.bank.contractPeople, saved=request.saved, month=request.bank.month
                let proposal=try await PDFWork.run {
                    try ContractSettlement.edit(people,previous:saved,actual:amount,person:nil,revised:nil).suggestion(month:month,people:people)
                }
                try Task.checkCancellation()
                offer=proposal
            } catch { }
        }
        .onChange(of:selected) { _,i in
            guard choices.indices.contains(i), let original=choices[i].original else { return }
            let person=choices[i]
            let value=request.saved?.entries.first { $0.name==person.name && $0.workplace==person.workplace }?.revised ?? original
            revised=NSDecimalNumber(decimal:value).stringValue
        }
    }
    private func save() async {
        guard !working else { return }
        working=true; defer {working=false}
        do {
            try await request.replace { fresh in
                if mode == 2 {
                    if !request.link.linked,ContractBankMonth.usesBank(fresh.month),let saved=request.saved {
                        return try ContractSettlement.edit(fresh.contractPeople,previous:nil,actual:saved.actual,person:nil,revised:nil)
                    }
                    return nil
                }
                guard let amount = request.link.transferred ?? (mode == 3 ? request.saved?.actual : Self.value(actual)) else { throw ContractSettlement.Failure.invalid }
                let individual = mode == 1 || mode == 3
                let person=individual ? choices[selected] : nil
                var finalAmount=Self.value(revised)
                if mode==3, let saved=request.saved, let person {
                    guard let part=Self.value(portion), let original=person.original else { throw ContractSettlement.Failure.invalid }
                    let prior=saved.entries.first { $0.name==person.name && $0.workplace==person.workplace }?.revised ?? original
                    finalAmount=prior+(saved.general<0 ? -part : part)
                }
                let next=try ContractSettlement.settle(fresh.contractPeople,previous:request.saved,actual:amount,
                    person:person,revised:finalAmount,allocate:mode==3,approveWhenMatched:!request.link.linked)
                if mode==0,applyOffer,let offer { return try next.accepting(offer,month:fresh.month,people:fresh.contractPeople) }
                return next
            }
            didSave();dismiss()
        } catch { self.error=error.localizedDescription }
    }
    static func value(_ text: String) -> Decimal? {
        let normalized = text.trimmingCharacters(in:.whitespacesAndNewlines).map { c -> String in
            if let d=c.wholeNumberValue { return String(d) }
            return c=="٫" ? "." : String(c)
        }.joined()
        guard normalized.range(of:#"^(?:[0-9]+|[0-9]{1,3}(?:[,٬][0-9]{3})+)(?:\.[0-9]{1,3})?$"#,options:.regularExpression) != nil else { return nil }
        let digits = normalized.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "٬", with: "")
        return Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX"))
    }
}
