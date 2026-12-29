import SwiftData
import SwiftUI

extension ReportEngine {
    func commandDeductionAmounts(month: String) throws -> [CommandDeduction: Int64] {
        var request = FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month })
        request.propertiesToFetch = [\.rawColumnsData, \.detailsData, \.itemsData]
        var totals = CommandDeductionTotals()
        try modelContext.enumerate(request, batchSize: 256) { employee in
            try Task.checkCancellation()
            try totals.add(raw: employee.rawColumns, details: employee.details, items: employee.items)
        }
        return try totals.amounts()
    }
}

struct CommandDeductionReportView: View {
    let month: PayrollMonth
    @State private var preview: StatementPDF?
    @State private var failure: String?

    var body: some View {
        Group {
            if let preview { PDFPreview(url: preview.url) }
            else if let failure {
                ContentUnavailableView(tr("تعذّر إعداد الكشف", "Could not prepare statement"),
                                       systemImage: "doc.text", description: Text(failure))
            } else { ProgressView(tr("جارٍ تجهيز الكشف…", "Preparing statement…")) }
        }
        .navigationTitle(WorkReport.commandDeductions.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let preview {
                PrintPreviewButton(url: preview.url)
                ReportFileShareMenu(pdf: { preview.url }, excel: preview.excel)
            }
        }
        .task(id: "\(month.name)|\(month.importedAt.timeIntervalSince1970)") {
            preview = nil
            failure = nil
            let name = month.name
            do {
                let container = SharedModel.container
                let worker = Task.detached(priority: .userInitiated) {
                    try await ReportEngine(modelContainer: container).commandDeductionAmounts(month: name)
                }
                let amounts = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                let url = try await PDFWork.run {
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let filename = "كشف استقطاعات القيادة - " + name.replacingOccurrences(of: "/", with: "-")
                    let url = folder.appendingPathComponent(filename).appendingPathExtension("pdf")
                    try UIGraphicsPDFRenderer(bounds: CommandDeductionPDF.page).writePDF(to: url) { context in
                        CommandDeductionPDF.render(month: name, amounts: amounts, in: context)
                    }
                    return url
                }
                try Task.checkCancellation()
                preview = StatementPDF(url: url, excel: {
                    try await ReportFiles.table(name: "كشف استقطاعات القيادة - " + name, format: .excel) {
                        CommandDeductionPDF.sheet(month: name, amounts: amounts)
                    }
                })
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

extension CommandDeductionPDF {
    static func sheet(month: String, amounts: [CommandDeduction: Int64]) -> ReportSheet {
        let kinds = CommandDeduction.allCases
        let widths: [Double] = [6, 40, 12, 12, 12, 12, 24]
        let columns = headers.enumerated().map { i, title in
            ReportSheet.Column(title: title, width: widths[i], kind: i == 0 ? .serial : .text)
        }
        let rows = kinds.map { kind in
            ["", kind.title, kind == .health ? "لكل فرد بالعائلة " + String(Int(HealthCareReport.perMember)) : "", "", "", "", ""]
        }
        var sheet = ReportSheet(header: ReportSheet.defaultHeader + " / قسم الحسابات", title: "كشف استقطاعات القيادة · " + month,
                                columns: columns, rows: rows, amounts: Array(repeating: 0, count: kinds.count), showTotal: false, auditLayout: true)
        if let health = kinds.firstIndex(of: .health) {
            let row = health + 4
            sheet.workbookMergedRanges = ["C\(row):F\(row)"]
        }
        for index in 0..<4 {
            sheet.workbookNumbers[index + 2] = kinds.map { $0 == .health ? nil : Double(rates($0)[index]) }
        }
        sheet.workbookNumbers[6] = kinds.map { amounts[$0].map { Double($0) } }
        return sheet
    }
}
