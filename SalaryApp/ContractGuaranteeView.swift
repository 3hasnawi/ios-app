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
        var complete = !people.isEmpty
        for (i, person) in people.enumerated() {
            let share = person.share
            let retirement = person.retirement
            let total = share.flatMap { s in retirement.map { s + $0 } }
            shares += share ?? 0
            withheld += retirement ?? 0
            if (share ?? -1) < 0 || (retirement ?? -1) < 0 { complete = false }
            append(i + 1, person.rank, person.name, share, retirement, total)
        }
        let total = complete ? shares + withheld : nil
        let bankAmount = ContractGuaranteeRow.decimal(contractContribution)
        let difference = contractOverrideStale ? nil : bankAmount.flatMap { bank in total.map { bank - $0 } }
        let status = people.isEmpty ? "لا توجد عقود لهذا الشهر" : !complete ? "بيانات العقود غير مكتملة" :
            contractOverrideStale ? "اعتماد البنك يحتاج مراجعة" : difference == 0 ? "مطابق" : "يوجد فرق"
        append(nil, "", complete ? "مجموع الأسماء" : "مجموع القيم المتاحة", shares, withheld, total)
        if !complete && !people.isEmpty {
            append(nil,"","أسماء تحتاج إكمال الاسمي أو التوقيفات",nil,nil,Decimal(people.filter { $0.original==nil }.count))
        }
        append(nil, "", historicalPayroll ? "ضمان العقود المحتسب" : "ضمان العقود في كشف البنك", nil, nil, bankAmount)
        let rounding = Decimal(contractNominalShare) - shares
        if complete && rounding != 0 { append(nil, "", "فرق تقريب حصة 12٪", nil, nil, rounding) }
        if let approvedContractTotal, approvedContractTotal != calculatedContractContribution {
            append(nil, "", "التعديل اليدوي في كشف البنك", nil, nil, Decimal(approvedContractTotal - calculatedContractContribution))
        }
        append(nil, "", (historicalPayroll ? "فرق التقريب · " : "الفرق (البنك − القائمة) · ") + status, nil, nil, difference)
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
            line("المحوّل فعلياً",nil,settlement.actual)
            if current {
                line("تسوية عامة للشهر",settlement.general,nil)
                line("الإجمالي بعد التسوية",nil,settlement.net)
                let label = settlement.general != 0 ? "فرق المحوّل عن صافي الشهر" : settlement.actual == settlement.net ? "فرق المحوّل عن الأسماء · مطابق" : "فرق المحوّل عن الأسماء"
                line(label,nil,settlement.actual-settlement.net)
            } else { line("تغيّر أساس التسوية · تحتاج مراجعة",nil,nil) }
        }
        return ReportSheet(header: header, title: "ضمان العقود 17٪ · " + month,
            columns: zip(titles, widths).map { .init(title: $0.0, width: $0.1, kind: .text) },
            rows: rows, amounts: Array(repeating: 0, count: rows.count), showTotal: false,
            auditLayout: true, deductionList: true, highlightLastRow: true, workbookNumbers: numeric)
    }
}

extension ContractSettlement {
    func approvedSheet(header: String, month: String) throws -> ReportSheet {
        guard valid, let approvedRows else { throw Failure.invalid }
        let labels = ["ت", "الرتبة", "الاسم الكامل", "مبلغ 17٪"]
        let widths = [6.0,14,46,21]
        let rows = approvedRows.enumerated().map { index, row in
            [String(index+1),row.rank,row.name,row.amount.formatted(.number.precision(.fractionLength(0...8)).locale(AppSettings.locale))]
        }
        return ReportSheet(header:header,title:"ضمان العقود 17٪ · "+month,
            columns:zip(labels,widths).map { .init(title:$0.0,width:$0.1,kind:.text) },
            rows:rows,amounts:Array(repeating:0,count:rows.count),showTotal:false,auditLayout:true,deductionList:true,
            workbookNumbers:[0:rows.indices.map { Double($0+1) },3:approvedRows.map { Double(NSDecimalNumber(decimal:$0.amount).stringValue) }])
    }
    var reviewStatus: String {
        if approvedRows != nil { return "معتمد" }
        return canApprove ? "جاهز للاعتماد" : "قيد التسوية"
    }
}

struct ContractGuaranteeView: View {
    let month: PayrollMonth?
    @Query(sort: \PayrollMonth.sortKey, order:.reverse) private var months: [PayrollMonth]
    @AppStorage(BankReconciliation.settingsKey) private var bankLedger = Data()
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
    @State private var history = false
    @State private var confirm = false
    @State private var busy = false

    private var active: String { selected ?? month?.name ?? "" }
    private struct RefreshKey: Equatable { let name: String; let bank: BankStatementCache.Key?; let edition: Int; let ledger: Data }
    private var key: RefreshKey {
        .init(name:active,bank:months.first(where: { $0.name == active }).map { BankStatementCache.shared.key(for:$0) },edition:edition,ledger:bankLedger)
    }

    private var historyMonths: [String] {
        var seen=Set<Int>()
        return (Array(ledger.keys)+Array(archive.approvals.keys)+months.map(\.name)+Array(archive.sources.keys))
            .filter { seen.insert(MonthName.sortKey($0)).inserted }.sorted { MonthName.sortKey($0)>MonthName.sortKey($1) }
    }

    var body: some View {
        List {
            Section {
                Button { history = true } label: { LabeledContent("سجل الأشهر",value:active) }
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
                if let loaded, loaded.bank.month == active {
                    LabeledContent("حالة الشهر",value:loaded.link.linked ? loaded.link.status : (loaded.saved?.reviewStatus ?? "لم تبدأ التسوية"))
                    if let paid=loaded.link.transferred { LabeledContent("المحوّل من كشف المصرف",value:paid.formatted()) }
                    if loaded.saved?.approvedRows != nil {
                        Button("معاينة القائمة المعتمدة") { Task { await openList(loaded) } }
                        if !loaded.link.linked { Button("إلغاء الاعتماد",role:.destructive) { confirm = true } }
                    } else {
                        Button("تسوية الضمان") { editor=loaded }.disabled(loaded.link.linked && loaded.saved == nil)
                        if !loaded.link.linked { Button("اعتماد القائمة") { confirm=true }
                            .disabled(loaded.saved?.canApprove != true || loaded.saved?.current(loaded.bank.contractPeople) != true) }
                    }
                }
            }
            if let loaded,loaded.bank.month==active,loaded.bank.contractPeople.isEmpty,let rows=loaded.saved?.approvedRows {
                Section("الأسماء المعتمدة") {
                    ForEach(rows.indices,id: \.self) { i in LabeledContent(rows[i].name,value:rows[i].amount.formatted()) }
                }
            } else if let loaded, loaded.bank.month == active, let review {
                Section("المطابقة والتسويات") {
                    if let saved=loaded.saved {
                        LabeledContent("فرق المحوّل عن الأسماء",value:(saved.actual-saved.namesTotal).formatted())
                    }
                    ForEach(loaded.bank.contractPeople.count..<review.rows.count,id: \.self) { i in
                        let row=review.rows[i]
                        let amount=row.dropFirst(3).last(where: { !$0.isEmpty && $0 != "—" }) ?? "—"
                        LabeledContent(row[2],value:amount)
                    }
                }
                Section("الأسماء") {
                    ForEach(0..<loaded.bank.contractPeople.count,id: \.self) { i in
                        let row=review.rows[i]
                        VStack(alignment:.leading,spacing:4) {
                            Text(row[2]).font(.headline)
                            Text("حصة 12٪  "+row[3]+"   ·   التوقيفات  "+row[4]).font(.footnote)
                            LabeledContent("المبلغ",value:row.count>6 && row[7] != "—" ? row[7] : row[5])
                            if row.count>6, let change=review.workbookNumbers[6]?[i], change != 0 {
                                LabeledContent("تسوية الاسم",value:row[6]).font(.footnote)
                            }
                        }
                    }
                }
            } else if error == nil && !active.isEmpty { ProgressView() }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle(WorkReport.contractGuarantee.title)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .fileImporter(isPresented:$importing,allowedContentTypes:[UTType(filenameExtension:"xlsx") ?? .spreadsheet]) { result in
            if case .success(let url)=result { let year=importYear;Task { await importFile(url,year:year) } }
        }
        .sheet(item:$preview) { StatementPreview(file:$0) }
        .sheet(item:$editor) { request in ContractSettlementEditor(request:request) { edition += 1 } }
        .sheet(isPresented:$history) {
            NavigationStack {
                List(historyMonths,id: \.self) { name in
                    Button { selected=name;history=false } label: {
                        VStack(alignment:.leading) {
                            LabeledContent(name,value:monthStatus(name))
                            if let record=ledger[name], record.approvedRows == nil, record.actual != record.namesTotal {
                                LabeledContent("فرق الأسماء",value:(record.actual-record.namesTotal).formatted()).font(.footnote)
                            }
                        }
                    }
                }.navigationTitle("سجل الأشهر")
            }
        }
        .confirmationDialog(loaded?.saved?.approvedRows == nil ? "اعتماد قائمة هذا الشهر؟" : "إعادة فتح هذا الشهر للتعديل؟",isPresented:$confirm,titleVisibility:.visible) {
            Button(loaded?.saved?.approvedRows == nil ? "اعتماد القائمة" : "إلغاء الاعتماد") {
                if let loaded { Task { await changeApproval(loaded) } }
            }
        }
        .task(id:key) {
            loaded=nil; review=nil; error=nil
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
                let bank=try await ContractEditorRequest.summary(name)
                let book=try ContractSettlement.stored()
                let periods=try ContractBankMonth.periods()
                let link=try ContractBankMonth.resolve(bank,periods:periods,previous:book[name])
                let saved=link.record
                let imported=archive.sources.keys.contains { MonthName.sortKey($0)==MonthName.sortKey(name) }
                let sheet=try await PDFWork.run { bank.contractGuaranteeSheet(header:"",settlement:saved,historicalPayroll:imported) }
                try Task.checkCancellation()
                let currentOverride=ContractBankMonth.usesBank(name) ? try ContractOverrides.read(month:name) : bank.manualContractOverride
                guard try ContractSettlement.stored()[name]==book[name], try ContractBankMonth.periods()==periods,
                      currentOverride==bank.manualContractOverride else { edition += 1; return }
                if let updated=try ContractBankMonth.updatedBook(bank,periods:periods) {
                    try ContractBankMonth.save(updated)
                    archive=try ContractArchive.stored()
                    ledger=updated
                } else { ledger=book }
                review=sheet;loaded = .init(bank:bank,saved:saved,link:link)
            } catch { if !Task.isCancelled { self.error=error.localizedDescription } }
        }
    }

    private func monthStatus(_ name: String) -> String {
        guard ContractBankMonth.usesBank(name) else { return ledger[name]?.reviewStatus ?? "لم تبدأ التسوية" }
        if let loaded, loaded.bank.month==name { return loaded.link.status }
        if let record=ledger[name], record.bankManaged==true, record.approvedRows != nil { return "معتمد من كشف البنك" }
        return "قيد المطابقة المصرفية"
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
            let current=try ContractBankMonth.resolve(fresh,periods:ContractBankMonth.periods(),previous:ContractSettlement.stored()[name])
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
            let sheet=try saved.approvedSheet(header:header,month:month)
            let url=try await ReportFiles.table(name:sheet.title,format:.pdf) { sheet }
            preview=StatementPDF(url:url,excel:{ try await ReportFiles.table(name:sheet.title,format:.excel) { sheet } })
    }
}
