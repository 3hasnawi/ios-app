import SwiftUI

extension BankStatementSummary {
    func contractGuaranteeSheet(header: String, settlement: ContractSettlement? = nil) -> ReportSheet {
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
        append(nil, "", "ضمان العقود في كشف البنك", nil, nil, bankAmount)
        let rounding = Decimal(contractNominalShare) - shares
        if complete && rounding != 0 { append(nil, "", "فرق تقريب حصة 12٪", nil, nil, rounding) }
        if let approvedContractTotal, approvedContractTotal != calculatedContractContribution {
            append(nil, "", "التعديل اليدوي في كشف البنك", nil, nil, Decimal(approvedContractTotal - calculatedContractContribution))
        }
        append(nil, "", "الفرق (البنك − القائمة) · " + status, nil, nil, difference)
        var titles = ["ت", "الرتبة", "الاسم الكامل", "حصة 12٪", "التوقيفات الفعلية", "مبلغ 17٪"]
        var widths: [Double] = [6, 13, 35, 18, 20, 18]
        if let settlement {
            titles += ["التسوية", "بعد التسوية"]
            widths += [16,18]
            let current = settlement.current(people)
            let changes = Dictionary(uniqueKeysWithValues: settlement.entries.map { ([$0.name,$0.workplace], $0.revised - $0.original) })
            func formatted(_ amount: Decimal?) -> String {
                amount?.formatted(.number.precision(.fractionLength(0...3)).locale(AppSettings.locale)) ?? "—"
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
                line(settlement.actual == settlement.net ? "فرق المحوّل · مطابق" : "فرق المحوّل · يوجد فرق",nil,settlement.actual-settlement.net)
            } else { line("تغيّر أساس التسوية · تحتاج مراجعة",nil,nil) }
        }
        return ReportSheet(header: header, title: "ضمان العقود 17٪ · " + month,
            columns: zip(titles, widths).map { .init(title: $0.0, width: $0.1, kind: .text) },
            rows: rows, amounts: Array(repeating: 0, count: rows.count), showTotal: false,
            auditLayout: true, deductionList: true, highlightLastRow: true, workbookNumbers: numeric)
    }
}

struct ContractGuaranteeView: View {
    let month: PayrollMonth
    @State private var preview: StatementPDF?
    @State private var failure: String?
    @State private var editor: ContractEditorRequest?
    @State private var loaded: ContractEditorRequest?
    @State private var edition = 0
    private var key: BankStatementCache.Key { BankStatementCache.shared.key(for: month) }

    private struct RefreshKey: Equatable { let bank: BankStatementCache.Key; let edition: Int }

    var body: some View {
        Group {
            if let preview { PDFPreview(url: preview.url) }
            else if let failure { ContentUnavailableView("تعذّر إعداد الكشف", systemImage: "doc.text", description: Text(failure)) }
            else { ProgressView("جارٍ إعداد الكشف…") }
        }
        .navigationTitle(WorkReport.contractGuarantee.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let loaded { Button("تسوية الضمان") { editor = loaded } }
            if let preview { ReportFileShareMenu(pdf: { preview.url }, excel: preview.excel) }
        }
        .sheet(item: $editor) { request in
            ContractSettlementEditor(request: request) { edition += 1 }
        }
        .task(id: RefreshKey(bank: key, edition: edition)) {
            loaded = nil
            preview = nil
            failure = nil
            do {
                let data = try await BankStatementEngine(modelContainer: SharedModel.container)
                    .summary(month: month.name, includingContractPeople: true)
                try Task.checkCancellation()
                let header = UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader
                let saved = try ContractSettlement.stored()[data.month]
                let sheet = try await PDFWork.run { data.contractGuaranteeSheet(header: header, settlement: saved) }
                let url = try await ReportFiles.table(name: sheet.title, format: .pdf) { sheet }
                try Task.checkCancellation()
                loaded = .init(bank: data, saved: saved)
                preview = StatementPDF(url: url, excel: {
                    try await ReportFiles.table(name: sheet.title, format: .excel) { sheet }
                })
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}
