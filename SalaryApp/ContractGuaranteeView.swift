import SwiftUI

extension BankStatementSummary {
    func contractGuaranteeSheet(header: String) -> ReportSheet {
        let people = contractPeople.sorted { $0.name.compare($1.name, locale: Locale(identifier: "ar_IQ")) == .orderedAscending }
        var rows: [[String]] = []
        var numeric: [Int: [Double?]] = [0: [], 3: [], 4: [], 5: []]
        func append(_ index: Int?, _ rank: String, _ name: String, _ share: Decimal?, _ withheld: Decimal?, _ total: Decimal?) {
            let values = [share, withheld, total].map { $0.map { NSDecimalNumber(decimal: $0).doubleValue } }
            rows.append([index.map { String($0) } ?? "", rank, name] + values.map(Money.format))
            numeric[0]?.append(index.map { Double($0) })
            for (offset, value) in values.enumerated() { numeric[offset + 3]?.append(value) }
        }
        var shares: Decimal = 0
        var withheld: Decimal = 0
        var complete = !people.isEmpty
        for (i, person) in people.enumerated() {
            let share = person.nominal.map { Decimal($0) * 12 / 100 }
            let retirement = person.withheld.map { Decimal($0) }
            let total = share.flatMap { s in retirement.map { s + $0 } }
            shares += share ?? 0
            withheld += retirement ?? 0
            if (share ?? -1) < 0 || (retirement ?? -1) < 0 { complete = false }
            append(i + 1, person.rank, person.name, share, retirement, total)
        }
        let total = complete ? shares + withheld : nil
        let difference = contractOverrideStale ? nil : total.map { Decimal(contractContribution) - $0 }
        let status = people.isEmpty ? "لا توجد عقود لهذا الشهر" : !complete ? "بيانات العقود غير مكتملة" :
            contractOverrideStale ? "اعتماد البنك يحتاج مراجعة" : difference == 0 ? "مطابق" : "يوجد فرق"
        append(nil, "", complete ? "مجموع الأسماء" : "مجموع القيم المتاحة", shares, withheld, total)
        append(nil, "", "ضمان العقود في كشف البنك", nil, nil, Decimal(contractContribution))
        let rounding = Decimal(contractNominalShare) - shares
        if complete && rounding != 0 { append(nil, "", "فرق تقريب حصة 12٪", nil, nil, rounding) }
        if let approvedContractTotal, approvedContractTotal != calculatedContractContribution {
            append(nil, "", "التعديل اليدوي في كشف البنك", nil, nil, Decimal(approvedContractTotal - calculatedContractContribution))
        }
        append(nil, "", "الفرق (البنك − القائمة) · " + status, nil, nil, difference)
        let titles = ["ت", "الرتبة", "الاسم الكامل", "حصة 12٪", "التوقيفات الفعلية", "مبلغ 17٪"]
        let widths: [Double] = [6, 13, 35, 18, 20, 18]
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
    private var key: BankStatementCache.Key { BankStatementCache.shared.key(for: month) }

    var body: some View {
        Group {
            if let preview { PDFPreview(url: preview.url) }
            else if let failure { ContentUnavailableView("تعذّر إعداد الكشف", systemImage: "doc.text", description: Text(failure)) }
            else { ProgressView("جارٍ إعداد الكشف…") }
        }
        .navigationTitle(WorkReport.contractGuarantee.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let preview { ReportFileShareMenu(pdf: { preview.url }, excel: preview.excel) }
        }
        .task(id: key) {
            preview = nil
            failure = nil
            do {
                let data = try await BankStatementEngine(modelContainer: SharedModel.container)
                    .summary(month: month.name, includingContractPeople: true)
                try Task.checkCancellation()
                let header = UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader
                let sheet = try await PDFWork.run { data.contractGuaranteeSheet(header: header) }
                let url = try await ReportFiles.table(name: sheet.title, format: .pdf) { sheet }
                try Task.checkCancellation()
                preview = StatementPDF(url: url, excel: {
                    try await ReportFiles.table(name: sheet.title, format: .excel) { sheet }
                })
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}
