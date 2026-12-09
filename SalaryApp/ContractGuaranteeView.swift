import SwiftUI
import SwiftData
import UniformTypeIdentifiers

extension BankStatementSummary {
    func contractGuaranteeSheet(header: String, settlement: ContractSettlement? = nil, historicalPayroll:Bool = false) -> ReportSheet {
        let people = contractPeople.sorted { $0.name.compare($1.name, locale: Locale(identifier: "ar_IQ")) == .orderedAscending }
        var rows: [[String]] = []
        var numeric: [Int: [Double?]] = [0: [], 3: [], 4: [], 5: []]
        func workbookNumber(_ amount: Decimal?) -> Double? {
            amount.flatMap { Double(NSDecimalNumber(decimal: $0).stringValue) }
        }
        func append(_ index: Int?, _ rank: String, _ name: String, _ share: Decimal?, _ withheld: Decimal?, _ total: Decimal?) {
            let values = [share, withheld, total].map(workbookNumber)
            let labels = [share, withheld, total].map { amount in
                amount?.formatted(.number.precision(.fractionLength(0...8)).locale(AppSettings.locale)) ?? "—"
            }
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
            append(i + 1, person.rank, person.name, share, retirement, total)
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
            let changes = Dictionary(uniqueKeysWithValues: settlement.entries.map { ([$0.name,$0.workplace], $0.revised - $0.original) })
            func formatted(_ amount: Decimal?) -> String {
                amount?.formatted(.number.precision(.fractionLength(0...8)).locale(AppSettings.locale)) ?? "—"
            }
            func addValues(_ index: Int, _ change: Decimal?, _ value: Decimal?) {
                rows[index] += [formatted(change), formatted(value)]
                numeric[6,default: []].append(workbookNumber(change))
                numeric[7,default: []].append(workbookNumber(value))
            }
            for i in rows.indices {
                if current && i < people.count, let original=people[i].original {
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
    func approvedSheet(header:String,month:String,payroll:[ContractArchive.Row]?=nil) throws -> ReportSheet {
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
        let rows=people.enumerated().map { index,person in
            let amounts:[Decimal?]=[person.nominal,person.withheld.map { person.amount-$0 },person.withheld,person.amount]
            for (offset,value) in amounts.enumerated() {
                numeric[offset+3,default:[]].append(value.flatMap { Double(NSDecimalNumber(decimal:$0).stringValue) })
            }
            let formatted=amounts.map { value in
                value?.formatted(.number.precision(.fractionLength(0...38)).locale(AppSettings.locale)) ?? "—"
            }
            for (offset,text) in formatted.enumerated() {
                widths[offset+3]=max(widths[offset+3],ceil(Double(text.count)*1.15+2))
            }
            return [String(index+1),person.rank,person.name]+formatted
        }
        return ReportSheet(header:header,title:"ضمان العقود 17٪ · "+month,
            columns:labels.indices.map { .init(title:labels[$0],width:widths[$0],kind:$0==0 ? .serial : .text) },
            rows:rows,amounts:Array(repeating:0,count:rows.count),showTotal:false,auditLayout:true,deductionList:true,workbookNumbers:numeric,contractRoster:true)
    }
    var reviewStatus: String {
        if approvedRows != nil { return "معتمد" }
        return canApprove ? "جاهز للاعتماد" : "قيد التسوية"
    }
}

struct ContractGuaranteeView: View {
    let month: PayrollMonth?
    @Query(sort: \PayrollMonth.sortKey, order:.reverse) private var months: [PayrollMonth]
    @AppStorage(MonthlyTransferApproval.key) private var approvalLedger = Data()
    @State private var archive=ContractArchive()
    @State private var importing=false
    @State private var importYear=2025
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
    private struct RefreshKey: Equatable { let name: String; let bank: BankStatementCache.Key?; let edition: Int; let ledger: Data }
    private var key: RefreshKey {
        .init(name:active,bank:months.first(where: { $0.name == active }).map { BankStatementCache.shared.key(for:$0) },edition:edition,ledger:approvalLedger)
    }

    private var historyMonths: [String] {
        var seen=Set<Int>()
        return (Array(ledger.keys)+Array(archive.approvals.keys)+months.map(\.name)+Array(archive.sources.keys))
            .filter { seen.insert(MonthName.sortKey($0)).inserted }.sorted { MonthName.sortKey($0)>MonthName.sortKey($1) }
    }

    private var year: Int { MonthName.sortKey(active)/100 }
    private var annualRecords: [(name:String,record:ContractSettlement)] {
        ledger.compactMap { name,record in
            guard MonthName.sortKey(name)/100==year,record.approvedRows != nil else { return nil }
            return (name:name,record:record)
        }.sorted { MonthName.sortKey($0.name)<MonthName.sortKey($1.name) }
    }

    private func name(for year:Int,number:Int) -> String {
        historyMonths.first { MonthName.sortKey($0)==year*100+number } ?? (DeductionCalendar.months[number-1]+" "+String(year))
    }

    private var monthPicker: some View {
        Menu {
            ForEach(1...12,id: \.self) { number in
                let target=name(for:year,number:number)
                let title=DeductionCalendar.months[number-1]
                let record=loaded?.bank.month==target ? loaded?.saved : ledger[target]
                let status = !historyMonths.contains(target) ? "بانتظار البيانات" : record?.approvedRows != nil ? "معتمد" : record != nil ? "قيد التسوية" : "بانتظار الاعتماد"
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
        }
        .accessibilityLabel("اختيار الشهر، "+active)
    }

    private var exportMenu: some View {
        Menu {
            Button("الشهر · "+active) { if let loaded { Task { await openList(loaded) } } }
                .disabled(loaded?.bank.month != active || loaded?.saved?.approvedRows == nil)
            Button((annualRecords.count==12 ? "السنة كاملة" : "الأشهر المعتمدة")+" · "+String(annualRecords.count)+" من 12") {
                Task { await exportYear() }
            }.disabled(annualRecords.isEmpty)
        } label: { Label("معاينة وتصدير",systemImage:"square.and.arrow.up") }
    }

    private var moreMenu: some View {
        Menu {
            Menu("استيراد رواتب العقود") {
                ForEach([2025,2024],id: \.self) { year in Button(String(year)) { importYear=year; importing=true } }
            }
            if let editions=archive.approvals[active],!editions.isEmpty {
                Menu("الاعتمادات المحفوظة") {
                    ForEach(editions.indices.reversed(),id: \.self) { index in
                        Button("اعتماد "+String(index+1)+" · "+editions[index].actual.formatted()) {
                            Task { do { try await showApproved(editions[index],month:active) } catch { self.error=error.localizedDescription } }
                        }
                    }
                }
            }
        } label: { Label("المزيد",systemImage:"ellipsis.circle") }
    }

    private func namesTotal(for request: ContractEditorRequest) -> Decimal? {
        let people=request.bank.contractPeople
        if let saved=request.saved, (people.isEmpty && saved.approvedRows != nil) || saved.current(people) { return saved.namesTotal }
        guard !people.isEmpty || request.bank.contractCount>0 else { return nil }
        var total=Decimal.zero
        for person in people {
            total += person.original ?? 0
        }
        return total
    }

    private var monthSummary: some View {
        Section {
            if year>0 {
                ViewThatFits(in:.horizontal) {
                    HStack { monthPicker; Spacer(); exportMenu }
                    VStack(alignment:.leading,spacing:8) { monthPicker; exportMenu }
                }
                .buttonStyle(.borderless)
            }
            if let loaded, loaded.bank.month == active,historyMonths.contains(active) {
                LabeledContent("حالة الشهر",value:loaded.link.linked ? loaded.link.status : (loaded.saved?.reviewStatus ?? "لم تبدأ التسوية"))
                if ContractBankMonth.usesBank(active),!loaded.bank.contractPeople.isEmpty {
                    Menu("مصدر المبلغ") {
                        Button(loaded.letterAmount.map { "كتاب التحويل · "+$0.formatted() } ?? "كتاب التحويل · بانتظار الاعتماد") {
                            letterSource=loaded
                        }.disabled(loaded.link.linked)
                        Button("إدخال المحوّل يدوياً") { manualAmount="";manualSource=loaded }.disabled(!loaded.link.linked)
                    }
                }
                let namesTotal = namesTotal(for: loaded)
                let paid=loaded.link.linked ? loaded.link.transferred : loaded.saved?.actual
                let partial=loaded.bank.contractPeople.contains { $0.original==nil }
                LabeledContent(partial ? "مجموع الأسماء المقروءة" : "مجموع الأسماء",value:namesTotal?.formatted() ?? "—")
                LabeledContent(loaded.link.linked ? "مبلغ كتاب التحويل المعتمد" : "المحوّل · إدخال يدوي",value:paid?.formatted() ?? "—")
                LabeledContent(partial ? "الفرق الأولي" : "فرق المحوّل عن الأسماء",value:paid.flatMap { amount in namesTotal.map { (amount-$0).formatted() } } ?? "—")
                if loaded.saved?.approvedRows != nil {
                    if !loaded.link.linked { Button("إلغاء الاعتماد",role:.destructive) { confirm = true } }
                } else {
                    Button("تسوية الضمان") { editor=loaded }.disabled(loaded.link.linked && loaded.saved == nil)
                    if !loaded.link.linked { Button("اعتماد القائمة") { confirm=true }
                        .disabled(loaded.saved?.canApprove != true || loaded.saved?.current(loaded.bank.contractPeople) != true) }
                }
            }
        }
    }

    @ViewBuilder private var settlementSuggestion: some View {
        if let request=loaded, request.bank.month==active, let offer=request.suggestion,!declinedSuggestion {
            Section("اقتراح تسوية الفرق") {
                Text([offer.person.name,offer.person.workplace].filter { !$0.isEmpty }.joined(separator:" · ")).font(.headline)
                Text("أقرب مبلغ لمعالجة الفرق").font(.caption).foregroundStyle(.secondary)
                LabeledContent(offer.adjustment>0 ? "إضافة" : "خفض",value:abs(offer.adjustment).formatted(.number.precision(.fractionLength(0...38)).locale(AppSettings.locale)))
                LabeledContent("قبل التسوية",value:offer.before.formatted(.number.precision(.fractionLength(0...38)).locale(AppSettings.locale)))
                LabeledContent("بعد التسوية",value:offer.after.formatted(.number.precision(.fractionLength(0...38)).locale(AppSettings.locale)))
                LabeledContent("الفرق المتبقي",value:offer.remaining.formatted(.number.precision(.fractionLength(0...38)).locale(AppSettings.locale)))
                Button(offer.remaining==0 ? "قبول الاقتراح واعتماد الشهر" : "قبول التسوية الجزئية") {
                    Task { await accept(offer,request:request) }
                }
                Button("رفض الاقتراح") { declinedSuggestion=true }
            }
        }
    }

    @ViewBuilder private func reviewedRows(_ loaded:ContractEditorRequest, sheet:ReportSheet) -> some View {
        DisclosureGroup("تفاصيل المطابقة والتسويات") {
            ForEach(loaded.bank.contractPeople.count..<sheet.rows.count,id: \.self) { i in
                let row=sheet.rows[i]
                let amount=row.dropFirst(3).last(where: { !$0.isEmpty && $0 != "—" }) ?? "—"
                LabeledContent(row[2],value:amount)
            }
        }
        Section("الأسماء") {
            ForEach(0..<loaded.bank.contractPeople.count,id: \.self) { i in
                let row=sheet.rows[i]
                VStack(alignment:.leading,spacing:4) {
                    Text(row[2]).font(.headline)
                    Text("حصة 12٪  "+row[3]+"   ·   التوقيفات  "+row[4]).font(.footnote)
                    LabeledContent("المبلغ",value:row.count>7 && row[7] != "—" ? row[7] : row[5])
                    if row.count>6, let change=sheet.workbookNumbers[6]?[i], change != 0 {
                        LabeledContent("تسوية الاسم",value:row[6]).font(.footnote)
                    }
                }
            }
        }
    }

    @ViewBuilder private var contractRows: some View {
        if !active.isEmpty && !historyMonths.contains(active) {
            Text("بانتظار بيانات العقود لهذا الشهر.").foregroundStyle(.secondary)
        } else if let loaded,loaded.bank.month==active,loaded.bank.contractPeople.isEmpty,let rows=loaded.saved?.approvedRows {
            Section("الأسماء المعتمدة") {
                ForEach(rows.indices,id: \.self) { i in LabeledContent(rows[i].name,value:rows[i].amount.formatted()) }
            }
        } else if let loaded, loaded.bank.month == active, let review {
            reviewedRows(loaded, sheet:review)
        } else if error == nil && !active.isEmpty { ProgressView() }
    }

    private var monthList: some View {
        List {
            monthSummary
            settlementSuggestion
            contractRows
            if let error { Text(error).foregroundStyle(.red) }
        }
    }

    var body: some View {
        monthList
        .navigationTitle(WorkReport.contractGuarantee.title)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .fileImporter(isPresented:$importing,allowedContentTypes:[UTType(filenameExtension:"xlsx") ?? .spreadsheet]) { result in
            if case .success(let url)=result { let year=importYear;Task { await importFile(url,year:year) } }
        }
        .sheet(item:$preview) { StatementPreview(file:$0) }
        .sheet(item:$editor) { request in ContractSettlementEditor(request:request) { edition += 1 } }
        .toolbar {
            ToolbarItem(placement:.topBarTrailing) { moreMenu }
            if year>0 {
                ToolbarItem(placement:.topBarTrailing) {
                    Menu {
                        ForEach(Set(historyMonths.map { MonthName.sortKey($0)/100 }).sorted(by:>),id: \.self) { y in
                            Button(String(y)) { selected=name(for:y,number:max(1,MonthName.sortKey(active)%100)) }
                        }
                    } label: { Label(String(year),systemImage:"calendar") }
                    .accessibilityLabel("السنة "+String(year))
                }
            }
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

    private func refreshMonth() async {
        loaded=nil; review=nil; error=nil; declinedSuggestion=false
        let name=active
        do {
            archive=try ContractArchive.stored()
            ledger=try ContractSettlement.stored()
            if let savedName=ledger.keys.first(where:{ MonthName.sortKey($0)==MonthName.sortKey(name) }),savedName != name {
                selected=savedName;return
            }
            if name.isEmpty {
                selected=Set(ledger.keys).union(archive.sources.keys).union(archive.approvals.keys).max { MonthName.sortKey($0)<MonthName.sortKey($1) }
                return
            }
            var revisions=[name:BankStatementCache.shared.revision(for:name)]
            let bank: BankStatementSummary = try await ContractEditorRequest.summary(name)
            let book=try ContractSettlement.stored()
            let amounts=try ContractBankMonth.amounts()
            var refreshed=book
            for other in months.map(\.name) where other != name {
                let period=MonthName.sortKey(other)
                guard period>=202610,period/100==MonthName.sortKey(name)/100,
                      amounts[period] != nil || book[other]?.bankManaged==true else { continue }
                revisions[other]=BankStatementCache.shared.revision(for:other)
                let summary=try await ContractEditorRequest.summary(other)
                try ContractBankMonth.update(&refreshed,bank:summary,amounts:amounts)
            }
            try ContractBankMonth.update(&refreshed,bank:bank,amounts:amounts)
            let previous: ContractSettlement? = book[name]
            let link: ContractBankMonth = try ContractBankMonth.resolve(bank,amounts:amounts,previous:previous)
            let saved=link.record
            let imported=archive.sources.keys.contains { MonthName.sortKey($0)==MonthName.sortKey(name) }
            let sheet=try await PDFWork.run { bank.contractGuaranteeSheet(header:"",settlement:saved,historicalPayroll:imported) }
            try Task.checkCancellation()
            let currentOverride=ContractBankMonth.usesBank(name) ? try ContractOverrides.read(month:name) : bank.manualContractOverride
            guard revisions.allSatisfy({ BankStatementCache.shared.revision(for:$0.key)==$0.value }),
                  try ContractSettlement.stored()==book, try ContractBankMonth.amounts()==amounts,
                  currentOverride==bank.manualContractOverride else { edition += 1; return }
            if refreshed != book {
                try ContractBankMonth.save(refreshed)
                archive=try ContractArchive.stored()
                ledger=refreshed
            } else { ledger=book }
            review=sheet;loaded = .init(bank:bank,saved:saved,suggestion:saved?.suggestion(month:name,people:bank.contractPeople),letterAmount:amounts[MonthName.sortKey(name)],link:link)
        } catch { if !Task.isCancelled { self.error=error.localizedDescription } }
    }

    private func exportYear() async {
        guard !busy else { return }
        busy=true;defer { busy=false }
        do {
            let chosenYear=year,records=annualRecords
            let amounts=try ContractBankMonth.amounts()
            let book=try ContractSettlement.stored()
            guard book==ledger,!records.isEmpty else { throw ContractSettlement.Failure.stale }
            for (name,record) in records where ContractBankMonth.usesBank(name) {
                let bank=try await ContractEditorRequest.summary(name)
                let link=try ContractBankMonth.resolve(bank,amounts:amounts,previous:record)
                guard let current=link.record?.approvedRows,let stored=record.approvedRows,current.count==stored.count,
                      zip(stored,current).allSatisfy({ saved,fresh in
                          saved.name==fresh.name && saved.rank==fresh.rank && saved.amount==fresh.amount &&
                          (saved.withheld==nil || saved.withheld==fresh.withheld) && (saved.nominal==nil || saved.nominal==fresh.nominal)
                      }) else { throw ContractSettlement.Failure.stale }
            }
            guard try ContractSettlement.stored()==book,try ContractBankMonth.amounts()==amounts,year==chosenYear else { throw ContractSettlement.Failure.stale }
            let header=UserDefaults.standard.string(forKey:ReportSheet.headerKey) ?? ReportSheet.defaultHeader
            let sources=archive.sources
            let sheets=try await PDFWork.run { try ContractYearFiles.sheets(records,header:header,sources:sources) }
            let title="ضمان العقود · "+(sheets.count==12 ? "سنة " : "الأشهر المعتمدة من ")+String(chosenYear)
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

    private func importFile(_ url: URL,year:Int) async {
        guard !busy else { return }
        busy=true;defer { busy=false }
        do {
            let incoming=try await PDFWork.run { try ContractWorkbook.read(url,year:year) }
            guard !BackupManager.shared.isWorking else { throw ContractSettlement.Failure.stale }
            var book=try ContractArchive.stored()
            try book.importYear(incoming,settlements:ContractSettlement.stored())
            UserDefaults.standard.set(try JSONEncoder().encode(book),forKey:ContractArchive.key)
            BackupManager.shared.markSettingChanged(ContractArchive.key)
            selected=DeductionCalendar.months[0]+" "+String(year)
            edition += 1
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
