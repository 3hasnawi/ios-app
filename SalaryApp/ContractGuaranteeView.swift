import SwiftUI
import SwiftData

extension BankStatementSummary {
    func contractGuaranteeSheet(header: String, settlement: ContractSettlement? = nil, historicalPayroll:Bool = false, includeNames:Bool = true) -> ReportSheet {
        let sortLocale=Locale(identifier:"ar_IQ")
        let people = includeNames ? contractPeople.sorted { $0.name.compare($1.name, locale:sortLocale) == .orderedAscending } : contractPeople
        let style=Decimal.FormatStyle.number.precision(.fractionLength(0...8)).locale(AppSettings.locale)
        var labelsByAmount=[Decimal:String]()
        func formatted(_ amount:Decimal?) -> String {
            guard let amount else { return "—" }
            if let label=labelsByAmount[amount] { return label }
            let label=amount.formatted(style)
            labelsByAmount[amount]=label
            return label
        }
        var rows: [[String]] = []
        var numeric: [Int: [Double?]] = [0: [], 3: [], 4: [], 5: []]
        func workbookNumber(_ amount: Decimal?) -> Double? {
            amount.flatMap { Double(NSDecimalNumber(decimal: $0).stringValue) }
        }
        func append(_ index: Int?, _ rank: String, _ name: String, _ share: Decimal?, _ withheld: Decimal?, _ total: Decimal?) {
            let values = [share, withheld, total].map(workbookNumber)
            let labels = [share, withheld, total].map(formatted)
            rows.append([index.map { String($0) } ?? "", rank, name] + labels)
            numeric[0]?.append(index.map { Double($0) })
            for (offset, value) in values.enumerated() { numeric[offset + 3]?.append(value) }
        }
        var shares: Decimal = 0
        var withheld: Decimal = 0
        var complete = !people.isEmpty || contractCount>0
        for (i, person) in people.enumerated() {
            let share = person.share
            let retirement = person.retirement
            let total = person.original
            shares += share ?? 0
            withheld += retirement ?? 0
            if total==nil { complete = false }
            if includeNames { append(i + 1, person.rank, person.name, share, retirement, total) }
        }
        let total = complete ? shares + withheld : nil
        let bankAmount = ContractGuaranteeRow.decimal(contractContribution)
        let difference = contractOverrideStale ? nil : bankAmount.flatMap { bank in total.map { bank - $0 } }
        let status = people.isEmpty ? "لا توجد عقود لهذا الشهر" : !complete ? "بيانات العقود غير مكتملة" :
            contractOverrideStale ? "اعتماد البنك يحتاج مراجعة" : difference == 0 ? "مطابق" : "يوجد فرق"
        append(nil, "", complete ? "مجموع الأسماء" : "مجموع القيم المتاحة", shares, withheld, total)
        if !complete && !people.isEmpty {
            append(nil,"","أسماء تحتاج مراجعة قيمة غير صالحة",nil,nil,Decimal(people.filter { $0.original==nil }.count))
        }
        append(nil, "", historicalPayroll ? "ضمان العقود المحتسب" : "ضمان العقود في كشف البنك", nil, nil, bankAmount)
        let rounding = Decimal(contractNominalShare) - shares
        if complete && rounding != 0 { append(nil, "", "فرق تقريب حصة 12٪", nil, nil, rounding) }
        if let approvedContractTotal, approvedContractTotal != calculatedContractContribution {
            append(nil, "", "التعديل اليدوي في كشف البنك", nil, nil, Decimal(approvedContractTotal - calculatedContractContribution))
        }
        append(nil, "", (settlement != nil ? "الفرق قبل التسوية · " : historicalPayroll ? "فرق التقريب · " : "الفرق (البنك − القائمة) · ") + status, nil, nil, difference)
        var titles = ["ت", "الرتبة", "الاسم الكامل", "حصة 12٪", "التوقيفات الفعلية", "مبلغ 17٪"]
        var widths: [Double] = [6, 13, 35, 18, 20, 18]
        if let settlement {
            titles += ["التسوية", "بعد التسوية"]
            widths += [16,18]
            let current = settlement.current(people)
            let changes = includeNames ? Dictionary(uniqueKeysWithValues: settlement.entries.map { ([$0.name,$0.workplace], $0.revised - $0.original) }) : [:]
            func addValues(_ index: Int, _ change: Decimal?, _ value: Decimal?) {
                rows[index] += [formatted(change), formatted(value)]
                numeric[6,default: []].append(workbookNumber(change))
                numeric[7,default: []].append(workbookNumber(value))
            }
            for i in rows.indices {
                if includeNames && current && i < people.count, let original=people[i].original {
                    let change=changes[[people[i].name,people[i].workplace]] ?? 0
                    addValues(i,change,original+change)
                } else { addValues(i,nil,nil) }
            }
            func line(_ name: String, _ change: Decimal?, _ value: Decimal?) {
                append(nil,"",name,nil,nil,nil)
                addValues(rows.count-1,change,value)
            }
            line(settlement.bankManaged == true ? "مبلغ كتاب التحويل المعتمد" : "المحوّل فعلياً",nil,settlement.actual)
            if current {
                line("تسوية عامة للشهر",settlement.general,nil)
                line("الإجمالي بعد التسوية",nil,settlement.net)
                let label = settlement.general != 0 ? "الفرق المتبقي للتوزيع على الأسماء" : settlement.actual == settlement.net ? "فرق المحوّل عن الأسماء · مطابق" : "فرق المحوّل عن الأسماء"
                line(label,nil,settlement.actual-settlement.namesTotal)
            } else { line("تغيّر أساس التسوية · تحتاج مراجعة",nil,nil) }
        }
        return ReportSheet(header: header, title: "ضمان العقود 17٪ · " + month,
            columns: zip(titles, widths).map { .init(title: $0.0, width: $0.1, kind: .text) },
            rows: rows, amounts: Array(repeating: 0, count: rows.count), showTotal: false,
            auditLayout: true, deductionList: true, highlightLastRow: true, workbookNumbers: numeric)
    }
}

extension ContractSettlement {
    func approvedPeople(payroll:[ContractArchive.Row]?) throws -> [ApprovedRow] {
        guard valid,var people=approvedRows else { throw Failure.invalid }
        if people.contains(where:{ $0.withheld==nil || $0.nominal==nil }),let payroll {
            let roster=payroll.map { ContractGuaranteeRow(name:$0.name,rank:$0.rank,nominal:nil,withheld:nil,
                workplace:$0.workplace,importedNominal:$0.nominal,importedWithheld:$0.withheld) }
            var draft=self
            draft.approvedRows=nil
            if draft.current(roster),let rebuilt=try draft.approved(for:roster).approvedRows {
                struct Key:Hashable { let name:String;let rank:String;let amount:Decimal }
                func key(_ row:ApprovedRow)->Key { .init(name:row.name,rank:row.rank,amount:row.amount) }
                let candidates=Dictionary(grouping:rebuilt,by:key)
                let groups=Dictionary(grouping:people,by:key)
                if groups.allSatisfy({ candidates[$0.key]?.count==$0.value.count }) {
                    people=people.map { row in
                        guard row.withheld==nil || row.nominal==nil else { return row }
                        let matches=(candidates[key(row)] ?? []).filter {
                            (row.withheld==nil || row.withheld==$0.withheld) && (row.nominal==nil || row.nominal==$0.nominal)
                        }
                        guard let first=matches.first else { return row }
                        var result=row
                        if matches.allSatisfy({ $0.withheld==first.withheld }) { result.withheld=first.withheld }
                        if matches.allSatisfy({ $0.nominal==first.nominal }) { result.nominal=first.nominal }
                        return result
                    }
                }
            }
        }
        return people
    }

    func approvedSheet(header:String,month:String,payroll:[ContractArchive.Row]?=nil) throws -> ReportSheet {
        var people=try approvedPeople(payroll:payroll)
        // Earlier approvals stored withholding and the original total for every edited name.
        if people.contains(where:{ $0.nominal==nil && $0.withheld != nil }) {
            let counts=Dictionary(grouping:people,by:\.name).mapValues(\.count)
            let edits=Dictionary(grouping:entries,by:\.name)
            for i in people.indices where people[i].nominal==nil {
                let row=people[i]
                guard let withheld=row.withheld else { continue }
                var original=row.amount
                if let changes=edits[row.name] {
                    guard counts[row.name]==1,changes.count==1,let entry=changes.first,entry.revised==row.amount else { continue }
                    original=entry.original
                }
                let share=original-withheld
                let nominal=share*100/12
                if Self.sourceAmount(nominal),nominal*12/100==share { people[i].nominal=nominal }
            }
        }
        let labels=["ت","الرتبة","الاسم الكامل","الراتب الاسمي","مبلغ ١٢٪","مبلغ ٥٪","مبلغ ١٧٪"]
        var widths: [Double]=[Double(max(6,String(people.count).count+3)),8,34,13,11,11,11]
        var numeric=[Int:[Double?]]()
        var totals:[Decimal?]=Array(repeating:0,count:4)
        func reportRow(_ identity:[String],_ amounts:[Decimal?]) -> [String] {
            for (offset,value) in amounts.enumerated() {
                numeric[offset+3,default:[]].append(value.flatMap { Double(NSDecimalNumber(decimal:$0).stringValue) })
            }
            let formatted=amounts.map { value in
                value?.formatted(.number.precision(.fractionLength(0...38)).locale(AppSettings.locale)) ?? "—"
            }
            for (offset,text) in formatted.enumerated() {
                widths[offset+3]=max(widths[offset+3],ceil(Double(text.count)*1.15+2))
            }
            return identity+formatted
        }
        var rows=people.enumerated().map { index,person in
            let amounts:[Decimal?]=[person.nominal,person.reportedWithholding.map { person.amount-$0 },person.reportedWithholding,person.amount]
            for (c,value) in amounts.enumerated() {
                if let subtotal=totals[c],let value { totals[c]=subtotal+value }
                else { totals[c]=nil }
            }
            return reportRow([String(index+1),person.rank,person.name],amounts)
        }
        rows.append(reportRow(["","","المجموع الكلي"],totals))
        return ReportSheet(header:header,title:"ضمان العقود 17٪ · "+month,
            columns:labels.indices.map { .init(title:labels[$0],width:widths[$0],kind:$0==0 ? .serial : .text) },
            rows:rows,amounts:Array(repeating:0,count:rows.count),showTotal:false,auditLayout:true,deductionList:true,highlightLastRow:true,workbookNumbers:numeric,contractRoster:true)
    }
    var reviewStatus: String {
        if approvedRows != nil { return "معتمد" }
        return canApprove ? "جاهز للاعتماد" : "قيد التسوية"
    }
}

struct ContractGuaranteeView: View {
    let month: PayrollMonth?
    @Environment(\.modelContext) private var context
    @State private var paymentPicker = false
    @State private var paymentTarget: ContractPaymentTarget?
    @State private var paymentQuery = ""
    @State private var paymentRows: [PaymentRow] = []

    private struct PaymentRow: Identifiable, Sendable {
        let id: Int
        let name, rank, key: String
        let amount: Decimal?
        init(_ index: Int, _ name: String, _ rank: String, _ amount: Decimal?) {
            self.id = index
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.rank = rank
            self.amount = amount
            self.key = ContractPaymentTarget.searchKey(name)
        }
    }
    @Query(sort: \PayrollMonth.sortKey, order:.reverse) private var months: [PayrollMonth]
    @LedgerStorage(MonthlyTransferApproval.key) private var approvalLedger = Data()
    @State private var archive=ContractArchive()
    @State private var selected: String?
    @State private var ledger: [String:ContractSettlement] = [:]
    @State private var preview: StatementPDF?
    @State private var error: String?
    @State private var editor: ContractEditorRequest?
    @State private var loaded: ContractEditorRequest?
    @State private var review: ReportSheet?
    @State private var edition = 0
    @State private var manualSource:ContractEditorRequest?
    @State private var letterSource:ContractEditorRequest?
    @State private var manualAmount=""
    @State private var declinedSuggestion=false
    @State private var confirm = false
    @State private var busy = false

    private var active: String { selected ?? month?.name ?? "" }
    private struct RefreshKey: Equatable { let name: String; let bank: BankStatementCache.Key?; let edition: Int; let ledger: Data; let months:[String] }
    private var key: RefreshKey {
        .init(name:active,bank:months.first(where: { $0.name == active }).map { BankStatementCache.shared.key(for:$0) },edition:edition,ledger:approvalLedger,months:months.map(\.name))
    }

    @State private var periods: [Int:String] = [:]
    @State private var checkingYear=true
    @State private var namesTotal:Decimal?
    @State private var partial=false
    @State private var canApprove=false

    private var year: Int { MonthName.sortKey(active)/100 }
    private var annualRecords: [(name:String,record:ContractSettlement)] {
        ledger.compactMap { name,record in
            guard MonthName.sortKey(name)/100==year,record.approvedRows != nil else { return nil }
            return (name:name,record:record)
        }.sorted { MonthName.sortKey($0.name)<MonthName.sortKey($1.name) }
    }

    private func name(for year:Int,number:Int) -> String {
        periods[year*100+number] ?? (DeductionCalendar.months[number-1]+" "+String(year))
    }

    private var monthPicker: some View {
        Menu {
            ForEach(ContractArchive.months(in: year),id: \.self) { number in
                let target=name(for:year,number:number)
                let title=DeductionCalendar.months[number-1]
                let record=loaded?.bank.month==target ? loaded?.saved : ledger[target]
                let status = periods[year*100+number]==nil ? "بانتظار البيانات" : record?.approvedRows != nil ? "معتمد" : record != nil ? "قيد التسوية" : "بانتظار الاعتماد"
                Button { selected=target } label: {
                    if MonthName.sortKey(target)==MonthName.sortKey(active) {
                        Label(title+" · "+status,systemImage:"checkmark")
                    } else { Text(title+" · "+status) }
                }
            }
        } label: {
            let number=MonthName.sortKey(active)%100
            Label((1...12).contains(number) ? DeductionCalendar.months[number-1] : "اختيار الشهر",systemImage:"chevron.up.chevron.down")
                .font(.headline)
                .frame(minHeight:44)
        }
        .accessibilityLabel("اختيار الشهر، "+active)
    }

    private var yearPicker: some View {
        Menu {
            ForEach(Set(periods.keys.map { $0/100 }).sorted(by:>),id: \.self) { y in
                Button(String(y)) { selected=name(for:y,number:max(ContractArchive.months(in:y).lowerBound,MonthName.sortKey(active)%100)) }
            }
        } label: { Label(String(year),systemImage:"calendar").frame(minHeight:44) }
        .accessibilityLabel("السنة "+String(year))
    }

    private func amountLine(_ title:String,_ amount:String,emphasis:Bool=false) -> some View {
        let label=Text(title).font(.subheadline).foregroundStyle(.secondary)
        let value=Text(amount).font(emphasis ? .title3.weight(.semibold) : .body.weight(.medium)).monospacedDigit()
        return ViewThatFits(in:.horizontal) {
            HStack { label.fixedSize(); Spacer(minLength:12); value.fixedSize() }
            VStack(alignment:.leading,spacing:3) { label; value }
        }
        .accessibilityElement(children:.combine)
    }

    private var statisticsYears: [Int] {
        Set(ledger.compactMap { name,record in record.approvedRows == nil ? nil : MonthName.sortKey(name)/100 }).sorted(by: >)
    }

    private var exportMenu: some View {
        Menu {
            Button("الشهر · "+active) { if let loaded { Task { await openList(loaded) } } }
                .disabled(loaded?.bank.month != active || loaded?.saved?.approvedRows == nil)
            let count=ContractArchive.months(in:year).count
            Button((annualRecords.count==count ? "السنة كاملة" : "الأشهر المعتمدة")+" · "+String(annualRecords.count)+" من "+String(count)) {
                Task { await exportYear() }
            }.disabled(checkingYear || annualRecords.isEmpty)
        } label: { Label("معاينة وتصدير",systemImage:"square.and.arrow.up") }
    }

    private var moreMenu: some View {
        Menu {
            Button("البحث في تسديدات كل السنوات", systemImage:"person.text.rectangle") { paymentPicker = true }
            exportMenu
            Menu {
                ForEach(statisticsYears,id: \.self) { selectedYear in
                    Button(String(selectedYear)) { Task { await exportYear(statistics:true,selectedYear:selectedYear) } }
                }
                Button("كل السنوات") { Task { await exportYear(statistics:true) } }
            } label: { Label("احصائيات",systemImage:"chart.bar") }
            .disabled(checkingYear || statisticsYears.isEmpty)
        } label: { Label("الخيارات",systemImage:"ellipsis.circle") }
    }

    @ViewBuilder private var monthSummary: some View {
        if year>0 {
            Section {
                HStack(spacing:8) {
                    monthPicker
                    Spacer(minLength:0)
                    yearPicker
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .labelStyle(.titleAndIcon)
                .buttonStyle(.borderless)
            }
        }
        if let loaded,loaded.bank.month==active,periods[MonthName.sortKey(active)] != nil {
            let paid=loaded.link.linked ? loaded.link.transferred : loaded.saved?.actual
            let difference=paid.flatMap { amount in namesTotal.map { amount-$0 } }
            Section("مطابقة الشهر") {
                let approved=loaded.saved?.approvedRows != nil
                Label(loaded.link.linked ? loaded.link.status : (loaded.saved?.reviewStatus ?? "لم تبدأ التسوية"),
                      systemImage:approved ? "checkmark.seal.fill" : "clock")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(approved ? Color.green : Color.primary)
                amountLine(partial ? "مجموع الأسماء المقروءة" : "مجموع الأسماء",namesTotal?.formatted() ?? "—")
                amountLine(loaded.link.linked ? "مبلغ كتاب التحويل المعتمد" : "المحوّل · إدخال يدوي",paid?.formatted() ?? "—")
                amountLine(partial ? "الفرق الأولي" : "فرق المحوّل عن الأسماء",difference?.formatted() ?? "—",emphasis:true)
                if ContractBankMonth.usesBank(active),!loaded.bank.contractPeople.isEmpty {
                    Menu {
                        Button(loaded.letterAmount.map { "كتاب التحويل · "+$0.formatted() } ?? "كتاب التحويل · بانتظار الاعتماد") {
                            letterSource=loaded
                        }.disabled(loaded.link.linked)
                        Button("إدخال المحوّل يدوياً") { manualAmount="";manualSource=loaded }.disabled(!loaded.link.linked)
                    } label: { Label("مصدر المبلغ",systemImage:"arrow.left.arrow.right") }
                }
                if loaded.saved?.approvedRows != nil {
                    if !loaded.link.linked { Button("إلغاء الاعتماد",role:.destructive) { confirm = true } }
                } else {
                    Button("تسوية الضمان") { editor=loaded }.disabled(loaded.link.linked && loaded.saved == nil)
                    if !loaded.link.linked { Button("اعتماد القائمة") { confirm=true }
                        .disabled(!canApprove) }
                }
            }
        }
    }

    @ViewBuilder private var settlementSuggestion: some View {
        if let request=loaded, request.bank.month==active, let offer=request.suggestion,let saved=request.saved,!declinedSuggestion {
            Section(offer.withholdingTarget == nil ? "اقتراح تسوية الفرق" : "تقريب حصص الأسماء") {
                DisclosureGroup("تفاصيل الاقتراح") {
                    ContractSuggestionRows(offer:offer,actual:saved.actual)
                }
                Button(offer.remaining==0 ? "قبول الاقتراح واعتماد الشهر" : "قبول التسوية الجزئية") {
                    Task { await accept(offer,request:request) }
                }
                Button("رفض الاقتراح") { declinedSuggestion=true }
            }
        }
    }

    @ViewBuilder private var reconciliationDetails: some View {
        if !active.isEmpty && !checkingYear && periods[MonthName.sortKey(active)] == nil {
            Text("بانتظار بيانات العقود لهذا الشهر.").foregroundStyle(.secondary)
        } else if let loaded,loaded.bank.month==active,let review {
            if !loaded.bank.contractPeople.isEmpty || loaded.saved?.approvedRows == nil {
                DisclosureGroup("تفاصيل المطابقة والتسويات") {
                    ForEach(review.rows.indices,id: \.self) { i in
                        let row=review.rows[i]
                        let amount=row.dropFirst(3).last(where: { !$0.isEmpty && $0 != "—" }) ?? "—"
                        LabeledContent(row[2],value:amount)
                    }
                }
            }
        } else if error == nil && !active.isEmpty { ProgressView() }
    }

    @ViewBuilder private var paymentsSection: some View {
        if let loaded, loaded.bank.month == active {
            let key = ContractPaymentTarget.searchKey(paymentQuery)
            let results = key.isEmpty ? paymentRows : paymentRows.filter { $0.key.contains(key) }
            Section {
                if results.isEmpty {
                    Text(key.isEmpty ? "لا توجد أسماء لهذا الشهر" : "لا توجد نتائج لهذا الشهر").foregroundStyle(.secondary)
                    Button("البحث في كل السنوات") { paymentPicker = true }
                }
                ForEach(results) { row in
                    Button {
                        paymentTarget = ContractPaymentTarget(name:row.name)
                    } label: {
                        HStack {
                            VStack(alignment:.leading) {
                                Text(row.name).foregroundStyle(.primary)
                                Text(row.rank).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let amount=row.amount { Text(amount.formatted()).monospacedDigit() }
                            Image(systemName:"doc.text.magnifyingglass")
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(row.name.isEmpty)
                        .accessibilityHint("فتح كشف تسديدات المنتسب").personMenu(row.name, month: active)
                }
            } header: {
                Text((loaded.saved?.approvedRows == nil ? "أسماء الشهر · قبل الاعتماد" : "أسماء الشهر · معتمد") + " · " + String(results.count))
            }
        }
    }

    private var monthList: some View {
        List {
            if loaded?.bank.month == active {
                TextField("بحث باسم المنتسب في الشهر", text:$paymentQuery)
                    .autocorrectionDisabled().submitLabel(.search)
                    .overlay(alignment:.trailing) {
                        if !paymentQuery.isEmpty {
                            Button("مسح البحث",systemImage:"xmark.circle.fill"){paymentQuery=""}
                                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                        }
                    }
            }
            if !paymentQuery.isEmpty { paymentsSection }
            monthSummary
            settlementSuggestion
            reconciliationDetails
            if paymentQuery.isEmpty { paymentsSection }
            if let error { Text(error).foregroundStyle(.red) }
        }
    }

    var body: some View {
        monthList
        .navigationTitle(WorkReport.contractGuarantee.title)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .sheet(item:$paymentTarget) { target in
            SelectedContractPayments(name:target.name,ledger:ledger,archive:archive,make:personPayments)
        }
        .sheet(isPresented:$paymentPicker) {
            ContractPaymentPicker(load:{
                let container = context.container
                let book = try ContractSettlement.stored()
                let history = archive
                guard ledger == book else { throw ContractSettlement.Failure.stale }
                let reader = await Task.detached { ContractPaymentReader(modelContainer:container) }.value
                return try await reader.load(ledger:book,archive:history)
            },make:personPayments)
        }
        .fullScreenCover(item:$preview) { StatementPreview(file:$0) }
        .sheet(item:$editor) { request in ContractSettlementEditor(request:request) { edition += 1 } }
        .toolbar {
            ToolbarItem(placement:.topBarTrailing) { moreMenu }
        }
        .alert("المبلغ المحوّل يدوياً",isPresented:Binding(get:{ manualSource != nil },set:{ if !$0 { manualSource=nil } }),presenting:manualSource) { request in
            TextField("المبلغ المحوّل فعلياً",text:$manualAmount).keyboardType(.decimalPad)
            Button("حفظ واعتماد عند المطابقة") {
                if let amount=ContractSettlementEditor.value(manualAmount) { Task { await changeSource(request,manual:amount) } }
                else { error="أدخل المبلغ المحوّل فعلياً." }
            }
            Button("إلغاء",role:.cancel) {}
        } message: { request in Text(request.bank.month+" · يبقى هذا المبلغ مصدر الشهر حتى تختار كتاب التحويل.") }
        .confirmationDialog("استخدام كتاب التحويل",isPresented:Binding(get:{ letterSource != nil },set:{ if !$0 { letterSource=nil } }),titleVisibility:.visible,presenting:letterSource) { request in
            Button("اعتماد المصدر") { Task { await changeSource(request,manual:nil) } }
            Button("إلغاء",role:.cancel) {}
        } message: { request in Text(request.bank.month+" · "+(request.letterAmount.map { "مبلغ الكتاب "+$0.formatted()+" · تُعتمد القائمة عند المطابقة." } ?? "ستنتظر القائمة مبلغ الكتاب. تبقى الاعتمادات السابقة في السجل.")) }
        .confirmationDialog(loaded?.saved?.approvedRows == nil ? "اعتماد قائمة هذا الشهر؟" : "إعادة فتح هذا الشهر للتعديل؟",isPresented:$confirm,titleVisibility:.visible) {
            Button(loaded?.saved?.approvedRows == nil ? "اعتماد القائمة" : "إلغاء الاعتماد") {
                if let loaded { Task { await changeApproval(loaded) } }
            }
        }
        .task(id:key) { await refreshMonth() }
    }

    // Compare the original bytes before committing a calculation that yielded to another screen.
    private struct Inputs: Equatable, Sendable {
        var settlements:Data?
        var archive:Data?
        var letters:Data?
        nonisolated init() throws {
            func read(_ key:String) throws -> Data? {
                guard let value=try UserDefaults.standard.ledgerObject(forKey: key) else { return nil }
                guard let data=value as? Data else { throw ContractSettlement.Failure.invalid }
                return data
            }
            settlements=try read(ContractSettlement.key)
            archive=try read(ContractArchive.key)
            letters=try read(MonthlyTransferApproval.key)
        }
    }

    private func refreshMonth() async {
        loaded=nil; review=nil; error=nil; declinedSuggestion=false; checkingYear=true
        let name=active, selectionKey=key
        do {
            let initial=try Inputs()
            let (history,book,amounts)=try await PDFWork.run {
                (try ContractArchive.decode(initial.archive),try ContractSettlement.decode(initial.settlements),
                 ContractBankMonth.approvedAmounts(try MonthlyTransferApproval.read(initial.letters ?? Data())))
            }
            try Task.checkCancellation()
            guard selectionKey==key else { return }
            let known=Array(book.keys)+Array(history.approvals.keys)+selectionKey.months+Array(history.sources.keys)
            periods=Dictionary(known.map { (MonthName.sortKey($0),$0) },uniquingKeysWith:{ first,_ in first })
            archive=history;ledger=book
            if let savedName=book.keys.first(where:{ MonthName.sortKey($0)==MonthName.sortKey(name) }),savedName != name {
                selected=savedName;return
            }
            if name.isEmpty {
                selected=periods.max { $0.key<$1.key }?.value
                checkingYear=false;return
            }
            var revisions=[name:BankStatementCache.shared.revision(for:name)]
            var inputs=initial
            func stillCurrent() throws -> Bool {
                try Task.checkCancellation()
                return try selectionKey==key && revisions.allSatisfy { BankStatementCache.shared.revision(for:$0.key)==$0.value } && Inputs()==inputs
            }
            let bank=try await ContractEditorRequest.summary(name,archive:history,cachedKey:selectionKey.bank)
            try Task.checkCancellation()
            let period=MonthName.sortKey(name)
            let imported=history.sources.keys.contains { MonthName.sortKey($0)==period }
            let (link,sheet,offer,total,incomplete,approvable,rows)=try await PDFWork.run {
                let link=try ContractBankMonth.resolve(bank,amounts:amounts,previous:book[name])
                let saved=link.record,people=bank.contractPeople
                let current=saved?.current(people)==true
                let total:Decimal? = current || (people.isEmpty && saved?.approvedRows != nil) ? saved?.namesTotal :
                    (people.isEmpty && bank.contractCount==0 ? nil : people.reduce(Decimal.zero) { $0+($1.original ?? 0) })
                let rows: [PaymentRow]
                if let approved=saved?.approvedRows {
                    rows=approved.enumerated().map { PaymentRow($0.offset,$0.element.name,$0.element.rank,$0.element.amount) }
                } else {
                    rows=people.enumerated().map { PaymentRow($0.offset,$0.element.name,$0.element.rank,$0.element.original) }
                }
                return (link,bank.contractGuaranteeSheet(header:"",settlement:saved,historicalPayroll:imported,includeNames:false),
                        saved?.suggestion(month:name,people:people),total,people.contains { $0.original==nil },current && saved?.canApprove==true,rows)
            }
            guard try stillCurrent(), try !ContractBankMonth.usesBank(name) || ContractOverrides.read(month:name)==bank.manualContractOverride else { edition += 1; return }
            var refreshed=book
            ContractBankMonth.apply(link,month:name,to:&refreshed)
            if refreshed[name] != book[name] {
                archive=try ContractBankMonth.save(refreshed)
                inputs=try Inputs()
                ledger=refreshed
            }
            namesTotal=total;partial=incomplete;canApprove=approvable
            paymentRows=rows
            review=sheet
            loaded = .init(bank:bank,saved:link.record,suggestion:offer,letterAmount:amounts[period],link:link)

            // نعرض ملخص الشهر قبل فحص بقية كتب التحويل للتصدير السنوي.
            var changed=false
            for other in selectionKey.months where other != name {
                let otherPeriod=MonthName.sortKey(other)
                guard otherPeriod>=202610,otherPeriod/100==period/100,
                      amounts[otherPeriod] != nil || refreshed[other]?.bankManaged==true else { continue }
                try Task.checkCancellation()
                revisions[other]=BankStatementCache.shared.revision(for:other)
                let otherKey=months.first(where:{ $0.name==other }).map { BankStatementCache.shared.key(for:$0) }
                let summary=try await ContractEditorRequest.summary(other,archive:history,cachedKey:otherKey)
                let prior=refreshed[other]
                let next=try await PDFWork.run { try ContractBankMonth.resolve(summary,amounts:amounts,previous:prior) }
                ContractBankMonth.apply(next,month:other,to:&refreshed)
                changed = changed || refreshed[other] != prior
            }
            guard try stillCurrent() else { edition += 1; return }
            if changed { archive=try ContractBankMonth.save(refreshed);ledger=refreshed }
            checkingYear=false
        } catch { if !Task.isCancelled { self.error=error.localizedDescription } }
    }

    private func personPayments(_ person:ContractPaymentPerson,_ start:Int,_ end:Int,_ split:Bool) async throws -> StatementPDF {
        let selected = person.selected(start,end)
        let records = ledger.compactMap { name,record -> (name:String,record:ContractSettlement)? in
            guard let value = selected[MonthName.sortKey(name)], let rows = record.approvedRows else { return nil }
            let matches = rows.filter { $0.name.trimmingCharacters(in:.whitespacesAndNewlines) == person.name }
            guard matches.count == 1, matches.first?.amount == value else { return nil }
            return (name,record)
        }
        guard records.count == selected.count else { throw ContractSettlement.Failure.stale }
        try await validatePayments(records,chosenYear:year)
        var five = [Int:Decimal]()
        if split {
            for (name,record) in records {
                let key = MonthName.sortKey(name)
                let source = archive.sources.first { MonthName.sortKey($0.key) == key }?.value
                let rows = try record.approvedPeople(payroll:source)
                if let row = rows.first(where:{ $0.name.trimmingCharacters(in:.whitespacesAndNewlines) == person.name }),
                   let paid = row.reportedWithholding, paid >= 0, paid <= row.amount { five[key] = paid }
            }
        }
        let statement = try person.statement(start,end,five:split ? five : nil)
        let url = try await EmployeeDeductionPDF.make(statement,logo:nil)
        return StatementPDF(url:url,excel:{
            try await ReportFiles.table(name:"تسديدات ضمان العقود - " + person.name,format:.excel) { statement.workbookSheet() }
        })
    }

    private func validatePayments(_ records:[(name:String,record:ContractSettlement)],chosenYear:Int) async throws {
        let amounts=try ContractBankMonth.amounts()
        let book=try ContractSettlement.stored()
        guard book==ledger,!records.isEmpty else { throw ContractSettlement.Failure.stale }
        for (name,record) in records where ContractBankMonth.usesBank(name) && record.bankManaged==true {
            let cacheKey=months.first(where:{ $0.name==name }).map { BankStatementCache.shared.key(for:$0) }
            let bank=try await ContractEditorRequest.summary(name,archive:archive,cachedKey:cacheKey)
            let link=try ContractBankMonth.resolve(bank,amounts:amounts,previous:record)
            guard let current=link.record?.approvedRows,let stored=record.approvedRows,current.count==stored.count,
                  zip(stored,current).allSatisfy({ saved,fresh in
                      saved.name==fresh.name && saved.rank==fresh.rank && saved.amount==fresh.amount && saved.paidWithholding==fresh.paidWithholding &&
                      (saved.withheld==nil || saved.withheld==fresh.withheld) && (saved.nominal==nil || saved.nominal==fresh.nominal)
                  }) else { throw ContractSettlement.Failure.stale }
        }
        guard try ContractSettlement.stored()==book,try ContractBankMonth.amounts()==amounts,year==chosenYear else { throw ContractSettlement.Failure.stale }
    }

    private func exportYear(statistics:Bool=false,selectedYear:Int?=nil) async {
        guard !busy else { return }
        busy=true;defer { busy=false }
        do {
            let chosenYear=year
            let scope=statistics ? selectedYear : chosenYear
            let records=ledger.compactMap { name,record -> (name:String,record:ContractSettlement)? in
                guard record.approvedRows != nil,scope==nil || MonthName.sortKey(name)/100==scope else { return nil }
                return (name,record)
            }
            try await validatePayments(records,chosenYear:chosenYear)
            let header=UserDefaults.standard.string(forKey:ReportSheet.headerKey) ?? ReportSheet.defaultHeader
            let sources=archive.sources
            if statistics {
                let sheet=try await PDFWork.run { try ContractStatistics.sheet(records,year:scope,header:header,sources:sources) }
                let url=try await ReportFiles.table(name:"إحصائية تسديد العقود",format:.pdf) { sheet }
                preview=StatementPDF(url:url,excel:{ try await ReportFiles.table(name:"إحصائية تسديد العقود",format:.excel) { sheet } })
                return
            }
            let sheets=try await PDFWork.run { try ContractYearFiles.sheets(records,header:header,sources:sources) }
            let title="ضمان العقود · "+(sheets.count==ContractArchive.months(in:chosenYear).count ? "سنة " : "الأشهر المعتمدة من ")+String(chosenYear)
            let url=try await ContractYearFiles.file(sheets,title:title,format:.pdf)
            preview=StatementPDF(url:url,excel:{ try await ContractYearFiles.file(sheets,title:title,format:.excel) })
        } catch { self.error=error.localizedDescription }
    }

    private func changeSource(_ request:ContractEditorRequest,manual:Decimal?) async {
        guard !busy,active==request.bank.month else { return }
        busy=true;defer { busy=false }
        do {
            try await request.chooseSource(manual:manual)
            edition += 1
        } catch { self.error=error.localizedDescription }
    }

    private func accept(_ offer:ContractSettlement.Suggestion,request:ContractEditorRequest) async {
        guard !busy,let saved=request.saved else { return }
        busy=true;defer { busy=false }
        do {
            try await request.replace { bank in
                try saved.accepting(offer,month:bank.month,people:bank.contractPeople)
            }
            edition += 1
        } catch { self.error=error.localizedDescription }
    }

    private func changeApproval(_ request: ContractEditorRequest) async {
        guard !busy, var saved=request.saved else { return }
        busy=true; defer { busy=false }
        do {
            try await request.replace { bank in
                if saved.approvedRows != nil { saved.approvedRows=nil;return saved }
                return try saved.approved(for:bank.contractPeople)
            }
            edition += 1
        } catch { self.error=error.localizedDescription }
    }

    private func openList(_ request: ContractEditorRequest) async {
        guard !busy, let saved=request.saved else { return }
        busy=true;defer { busy=false }
        do {
            let name=request.bank.month
            let fresh=try await ContractEditorRequest.summary(name)
            let current=try ContractBankMonth.resolve(fresh,amounts:ContractBankMonth.amounts(),previous:ContractSettlement.stored()[name])
            guard current.record==saved else { throw ContractSettlement.Failure.stale }
            try await showApproved(saved,month:name)
        } catch { self.error=error.localizedDescription }
    }

    private func showApproved(_ saved:ContractSettlement,month:String) async throws {
            let header=UserDefaults.standard.string(forKey:ReportSheet.headerKey) ?? ReportSheet.defaultHeader
            let payroll=archive.sources.first { MonthName.sortKey($0.key)==MonthName.sortKey(month) }?.value
            let sheet=try saved.approvedSheet(header:header,month:month,payroll:payroll)
            let url=try await ReportFiles.table(name:sheet.title,format:.pdf) { sheet }
            preview=StatementPDF(url:url,excel:{ try await ReportFiles.table(name:sheet.title,format:.excel) { sheet } })
    }
}


nonisolated enum ContractYearFiles {
    static func sheets(_ records:[(name:String,record:ContractSettlement)],header:String,sources:[String:[ContractArchive.Row]]=[:]) throws -> [(name:String,sheet:ReportSheet)] {
        let sorted=records.sorted { MonthName.sortKey($0.name)<MonthName.sortKey($1.name) }
        let periods=sorted.map { MonthName.sortKey($0.name) }
        guard !periods.isEmpty,Set(periods).count==periods.count,Set(periods.map { $0/100 }).count==1,
              periods.allSatisfy({ (1...12).contains($0%100) }) else { throw ContractSettlement.Failure.invalid }
        return try sorted.map { month,record in
            let period=MonthName.sortKey(month)
            let payroll=sources.first { MonthName.sortKey($0.key)==period }?.value
            return (DeductionCalendar.months[period%100-1],try record.approvedSheet(header:header,month:month,payroll:payroll))
        }
    }

    static func file(_ sheets:[(name:String,sheet:ReportSheet)],title:String,format:ExportFormat) async throws -> URL {
        try await PDFWork.run {
            try ReportFiles.output(name:title,format:format) { url in
                if format == .excel { try XLSXWriter.writeWorkbook(sheets,to:url) }
                else { try PDFReportWriter.write(sheets.map(\.sheet),to:url);try PDFDecor.apply(to:url) }
            }
        }
    }
}

private struct SelectedContractPayments: View {
    let name: String
    let ledger: [String:ContractSettlement]
    let archive: ContractArchive
    let make: (ContractPaymentPerson,Int,Int,Bool) async throws -> StatementPDF
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var person: ContractPaymentPerson?
    @State private var failure: String?

    var body: some View {
        Group {
            if let person {
                ContractDirectPreview(name:name,periods:person.payments.keys.sorted()) { from,to,split in
                    try await make(person,from,to,split)
                }
            } else {
                VStack(spacing:16) {
                    if let failure { Text(failure).multilineTextAlignment(.center) }
                    else { ProgressView("جارٍ مراجعة الاعتمادات…") }
                    Button("إغلاق"){dismiss()}
                }.padding()
            }
        }.task {
            do {
                let container=context.container
                let reader=await Task.detached { ContractPaymentReader(modelContainer:container) }.value
                let matches=try await reader.load(ledger:ledger,archive:archive,exactName:name)
                guard let found=matches.first,found.name==name else {
                    failure="لا توجد تسديدات معتمدة لهذا الاسم.";return
                }
                guard !found.ambiguous else {
                    failure="تكرّر الاسم في الشهر نفسه. راجع القيود قبل إصدار الكشف.";return
                }
                person=found
            } catch { failure=error.localizedDescription }
        }
    }
}
