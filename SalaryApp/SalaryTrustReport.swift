import SwiftUI
import UIKit
import CoreText

/// لقطة ثابتة لما تعرضه الفلاتر؛ لا تتغير أثناء إنشاء الكشف.
nonisolated struct SalaryTrustReportRequest: Identifiable, Sendable {
    let id = UUID()
    let entries: [SalaryTrust.Entry]
    let month: String
    let status: String
    let query: String
    let ledgerData: Data
    let preview: Bool
    var cashCheck: SalaryTrust.CashCheck?
    var monthlyPeriod: Int?
    var excelYear: Int?
    var fullExcel: Bool = false
    var bookTitles: [UUID: String] = [:]
}

nonisolated enum SalaryTrustReport {
    private static func verified(_ request: SalaryTrustReportRequest) throws -> SalaryTrust.Ledger {
        if let audit = request.cashCheck {
            if audit.invalidPeriods.contains(where: { $0 == request.monthlyPeriod || $0 / 100 == request.excelYear }) {
                throw SalaryTrust.invalid("راجع رواتب الشهر وطريقة الدفع قبل تصدير كشف الأمانات.")
            }
            return audit.report
        }
        return try SalaryTrust.decode(request.ledgerData)
    }
    private static func amount(_ n: Int64) -> String {
        let f = NumberFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.numberStyle = .decimal; f.maximumFractionDigits = 0
        f.usesGroupingSeparator = true; f.groupingSize = 3; f.groupingSeparator = ","
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }
    private static func clean(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
    static func sheet(_ request: SalaryTrustReportRequest) throws -> ReportSheet {
        let ledger = try SalaryTrust.decode(request.ledgerData)
        guard !request.entries.isEmpty,
              Set(request.entries.map(\.id)).count == request.entries.count else { throw SalaryTrust.invalid(tr("لا توجد قيود صالحة للتصدير.", "There are no valid entries to export.")) }
        let byID = Dictionary(uniqueKeysWithValues: ledger.entries.map { ($0.id, $0) })
        guard request.entries.allSatisfy({ byID[$0.id] == $0 }) else { throw SalaryTrust.invalid(tr("تغيّرت بيانات الأمانات؛ أعد فتح الكشف.", "Trust data changed; reopen the report.")) }
        let filters = [request.month, request.status, request.query.isEmpty ? "" : tr("بحث: \(request.query)", "Search: \(request.query)")].filter { !$0.isEmpty }.joined(separator: " · ")
        let columns: [ReportSheet.Column] = [
            .init(title: tr("ت", "No."), width: 5, kind: .text),
            .init(title: tr("الاسم", "Name"), width: 30, kind: .text),
            .init(title: tr("الشهر", "Month"), width: 15, kind: .text),
            .init(title: tr("الصرف", "Payment"), width: 17, kind: .text),
            .init(title: tr("الحالة بالملف", "File status"), width: 20, kind: .text),
            .init(title: tr("الأمانة", "Deposit"), width: 18, kind: .text),
            .init(title: tr("المصروف", "Paid"), width: 18, kind: .text),
            .init(title: tr("المتبقي", "Remaining"), width: 18, kind: .text),
            .init(title: tr("الملاحظات", "Notes"), width: 35, kind: .text),
            .init(title: tr("تاريخ الصرف", "Payment date"), width: 18, kind: .text),
        ]
        var rows = request.entries.enumerated().map { index, entry in
            [String(index + 1), clean(entry.name), SalaryTrust.monthLabel(entry.year * 100 + entry.month),
             SalaryTrust.paymentStatus(entry), clean(entry.importedStatus), amount(entry.amount),
             entry.reviewPending ? "—" : amount(entry.paid), entry.reviewPending ? "—" : amount(entry.remaining), clean(entry.displayNotes), clean(entry.displayPaymentDate)]
        }
        let reviewCount = request.entries.filter(\.reviewPending).count
        rows.append(["", tr("المتبقي المؤكد", "Confirmed outstanding"), "", reviewCount > 0 ? tr("للمراجعة: \(Num.format(reviewCount))", "Review: \(reviewCount)") : "", "", "", "", amount(SalaryTrust.outstanding(request.entries)), "", ""])
        return ReportSheet(header: UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader,
            title: tr("أمانات الرواتب · \(filters)", "Salary trust · \(filters)"), columns: columns,
            rows: rows, amounts: Array(repeating: 0, count: rows.count), showTotal: false)
    }

    static func monthlySheet(_ ledger: SalaryTrust.Ledger, period: Int, allowEmpty: Bool = false) throws -> ReportSheet {
        let saved = ledger.cashMonths?.first { $0.period == period }
        let entries = (saved?.rows ?? ledger.entries.filter { $0.year * 100 + $0.month == period && $0.cashDetached != true }).sorted {
            $0.name == $1.name ? $0.id < $1.id : $0.name < $1.name
        }
        guard allowEmpty || saved != nil || !entries.isEmpty else { throw SalaryTrust.invalid(tr("لا توجد قيود أمانات لهذا الشهر.", "There are no trust entries for this month.")) }
        let columns: [ReportSheet.Column] = [
            .init(title: tr("ت", "No."), width: 9, kind: .serial),
            .init(title: tr("الرتبة", "Rank"), width: 19, kind: .text),
            .init(title: tr("الاسم الكامل", "Full name"), width: 41, kind: .text),
            .init(title: tr("المبلغ", "Amount"), width: 24, kind: .amount),
            .init(title: tr("محل العمل", "Workplace"), width: 43, kind: .text)
        ]
        let month = SalaryTrust.monthLabel(period)
        return ReportSheet(header: UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader,
            title: tr("كشف أمانات الرواتب · \(month)", "Salary trust · \(month)"), columns: columns,
            rows: entries.map { ["", clean($0.rank), clean($0.name), "", clean($0.workplace)] },
            amounts: entries.map { Double($0.amount) }, entityDeduction: true, fitMonthlyTrustRows: true)
    }

    static func transferSheet(_ request: SalaryTrustReportRequest, period: Int) throws -> ReportSheet {
        try monthlySheet(verified(request), period: period,
                         allowEmpty: request.cashCheck?.matchedPeriods.contains(period) == true)
    }

    static func makePDF(_ request: SalaryTrustReportRequest) async throws -> URL {
        try await PDFWork.run {
            guard let period = request.monthlyPeriod else { return try SalaryTrustPDF.write(sheet(request)) }
            let report = try transferSheet(request, period: period)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trust-report-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("كشف أمانات الرواتب - \(SalaryTrust.monthLabel(period)).pdf")
            do { try PDFReportWriter.write(report, to: url); return url }
            catch { try? FileManager.default.removeItem(at: folder); throw error }
        }
    }
    static func detailWorksheet(_ entries: [SalaryTrust.Entry], bookTitles: [UUID: String], paymentsOnly: Bool = false) throws -> String {
        let headers = ["الاسم", "الشهر", "الرتبة", "محل العمل", "حالة القيد / ملاحظات الملف", "ملاحظة القيد", "حالة الصرف الأصلية", "تاريخ الصرف المستورد", "الكتب المرتبطة", "مبلغ الدفعة", "رقم الكتاب", "تاريخ الكتاب", "ملاحظة الصرف", "وضع القيد", "معرّف الحركة"]
        func row(_ number: Int, _ values: [String], payment: Int64? = nil) -> String {
            let cells = values.enumerated().map { col, text in
                let ref = XLSXWriter.letter(col) + String(number)
                if col == 9, let payment { return "<c r=\"\(ref)\" s=\"6\"><v>\(payment)</v></c>" }
                return XLSXWriter.textCell(ref, text, style: number == 1 ? 3 : 4)
            }.joined()
            return "<row r=\"\(number)\">" + cells + "</row>"
        }
        var xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView rightToLeft=\"1\" workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" state=\"frozen\"/></sheetView></sheetViews><cols><col min=\"1\" max=\"15\" width=\"24\" customWidth=\"1\"/></cols><sheetData>" + row(1, headers)
        var number = 1
        for entry in entries {
            let info = [entry.name, SalaryTrust.monthLabel(entry.year * 100 + entry.month), entry.rank, entry.workplace, entry.caseStatus, entry.note, entry.importedStatus, entry.importedPaymentDate ?? "", (entry.bookIds ?? []).map { id in UUID(uuidString: id).flatMap { bookTitles[$0] } ?? id }.joined(separator: "، ")]
            guard max(1,entry.payments.count) <= 1_048_576 - number else { throw SalaryTrust.invalid(tr("تفاصيل الدفعات تتجاوز سعة ورقة Excel.", "Payment details exceed the Excel sheet limit.")) }
            let state = entry.cashDetached == true ? "خارج الرصيد للمراجعة" : "ضمن الدفتر"
            if entry.payments.isEmpty && (!paymentsOnly || entry.legacyPaid) {
                number += 1
                xml += row(number, info + ["", "", "", entry.legacyPaid ? "صرف مستورد" : "", state, ""],
                           payment: entry.legacyPaid ? entry.amount : nil)
            }
            for payment in entry.payments {
                number += 1
                xml += row(number, info + ["", payment.bookNumber, payment.bookDate, payment.note, state, payment.id], payment: payment.amount)
            }
        }
        return xml + "</sheetData></worksheet>"
    }
    static func previewExcel(_ request: SalaryTrustReportRequest) async throws -> URL {
        if let period = request.monthlyPeriod {
            return try await ReportFiles.table(name: "كشف أمانات الرواتب - " + SalaryTrust.monthLabel(period), format: .excel) {
                try transferSheet(request, period: period)
            }
        }
        return try await makeExcel(request)
    }

    static func makeExcel(_ request: SalaryTrustReportRequest) async throws -> URL {
        try await PDFWork.run {
            if let year = request.excelYear {
                let ledger = try verified(request)
                let original = try SalaryTrust.decode(request.ledgerData)
                guard original.cashMonths?.contains(where: { $0.period / 100 == year }) == true || ledger.entries.contains(where: { $0.year == year }) || original.entries.contains(where: { $0.year == year }) else {
                    throw SalaryTrust.invalid(tr("لا توجد أمانات لهذه السنة.", "No entries for this year."))
                }
                let sheets = try (1...12).map { month -> (name: String, sheet: ReportSheet) in
                    try Task.checkCancellation()
                    let period = year * 100 + month
                    let label = SalaryTrust.monthLabel(period).split(separator: " ").dropLast().joined(separator: " ")
                    return (label, try monthlySheet(ledger, period: period, allowEmpty: true))
                }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trust-report-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent("أمانات الرواتب \(year).xlsx")
                do { try XLSXWriter.writeWorkbook(sheets, to: url); return url }
                catch { try? FileManager.default.removeItem(at: folder); throw error }
            }
            let report = try sheet(request)
            let last = XLSXWriter.letter(report.columns.count - 1)
            var body = "<row r=\"1\">" + XLSXWriter.textCell("A1", report.header, style: 1) + "</row>"
            body += "<row r=\"2\">" + XLSXWriter.textCell("A2", report.title, style: 2) + "</row>"
            body += "<row r=\"3\">" + report.columns.enumerated().map { XLSXWriter.textCell("\(XLSXWriter.letter($0.offset))3", $0.element.title, style: 3) }.joined() + "</row>"
            for (index, values) in report.rows.enumerated() {
                let row = index + 4
                var cells = ""
                for column in values.indices {
                    let reference = XLSXWriter.letter(column) + String(row)
                    var value: Int64?
                    if index < request.entries.count {
                        let entry = request.entries[index]
                        if column == 0 { value = Int64(index + 1) }
                        if column == 5 { value = entry.amount }
                        if column == 6 && !entry.reviewPending { value = entry.paid }
                        if column == 7 && !entry.reviewPending { value = entry.remaining }
                    } else if column == 7 { value = SalaryTrust.outstanding(request.entries) }
                    if let value { cells += "<c r=\"\(reference)\" s=\"6\"><v>\(value)</v></c>" }
                    else { cells += XLSXWriter.textCell(reference, values[column], style: 4) }
                }
                body += "<row r=\"\(row)\">\(cells)</row>"
            }
            let widths = report.columns.enumerated().map { "<col min=\"\($0.offset + 1)\" max=\"\($0.offset + 1)\" width=\"\($0.element.width)\" customWidth=\"1\"/>" }.joined()
            let xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
            <sheetPr><pageSetUpPr fitToPage="1"/></sheetPr><sheetViews><sheetView rightToLeft="true" workbookViewId="0"><pane ySplit="3" topLeftCell="A4" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
            <cols>\(widths)</cols><sheetData>\(body)</sheetData><mergeCells count="2"><mergeCell ref="A1:\(last)1"/><mergeCell ref="A2:\(last)2"/></mergeCells>
            <pageMargins left="0.4" right="0.4" top="0.5" bottom="0.5" header="0.3" footer="0.3"/><pageSetup paperSize="9" orientation="landscape" fitToWidth="1" fitToHeight="0"/>
            </worksheet>
            """
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trust-report-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("كشف أمانات الرواتب.xlsx")
            do {
                var sheets = [(name: "الأمانات", xml: xml)]
                if request.fullExcel {
                    sheets.append(("تفاصيل القيود والصرف", try detailWorksheet(request.entries, bookTitles: request.bookTitles)))
                    sheets.append(("حركات الصرف", try detailWorksheet(request.entries, bookTitles: request.bookTitles, paymentsOnly: true)))
                }
                try XLSXWriter.package(sheets: sheets, styles: XLSXWriter.styles, printTitles: "$1:$3", to: file); return file }
            catch { try? FileManager.default.removeItem(at: folder); throw error }
        }
    }
}

/// يظل الكشف مرتبطاً بلقطة الدفتر التي اختارها المستخدم.
struct SalaryTrustPreviewSheet: View {
    let request: SalaryTrustReportRequest
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SalaryTrust.settingsKey) private var stored = Data()
    @State private var pdf: URL?
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        NavigationStack {
            VStack {
                if stored != request.ledgerData {
                    Text(tr("تغيّرت بيانات الأمانات؛ أغلق الكشف وأعد فتحه.", "Trust data changed; close and reopen the report."))
                        .foregroundStyle(.orange).padding()
                } else if let pdf {
                    PDFPreview(url: pdf)
                } else if !message.isEmpty {
                    Text(message).foregroundStyle(.secondary).padding()
                } else {
                    ProgressView(tr("جارٍ تجهيز المعاينة…", "Preparing preview…"))
                }
            }
            .navigationTitle(tr("معاينة الأمانات", "Trust preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إغلاق", "Close")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) { PrintPreviewButton(url: stored == request.ledgerData ? pdf : nil) }
                ToolbarItem(placement: .primaryAction) {
                    ReportShareMenu(isWorking: busy, pdf: { share(excel: false) },
                                    excel: { share(excel: true) })
                        .disabled(stored != request.ledgerData)
                }
            }
            .task {
                do { pdf = try await SalaryTrustReport.makePDF(request) }
                catch { message = error.localizedDescription }
            }
            .alert(tr("تعذّر التصدير", "Export failed"), isPresented: Binding(get: { !message.isEmpty && pdf != nil }, set: { if !$0 { message = "" } })) {
                Button(tr("حسناً", "OK"), role: .cancel) { message = "" }
            } message: { Text(message) }
        }
    }
    @MainActor private func share(excel: Bool) {
        guard !busy, stored == request.ledgerData else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let file: URL
                if excel { file = try await SalaryTrustReport.previewExcel(request) }
                else if let pdf { file = pdf }
                else { file = try await SalaryTrustReport.makePDF(request) }
                guard stored == request.ledgerData else { message = tr("تغيّرت بيانات الأمانات؛ أعد فتح الكشف.", "Trust data changed; reopen the report."); return }
                await FilePicker.waitUntilSettled()
                ActivityShare.present([file])
            } catch { message = error.localizedDescription }
        }
    }
}

struct SalaryTrustExportSheet: View {
    let request: SalaryTrustReportRequest
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SalaryTrust.settingsKey) private var stored = Data()
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        NavigationStack {
            List {
                if stored != request.ledgerData {
                    Text(tr("تغيّرت بيانات الأمانات؛ أغلق التصدير وأعد فتحه.", "Trust data changed; close and reopen export."))
                        .foregroundStyle(.orange)
                }
                if request.fullExcel || request.excelYear != nil {
                    Button("Excel", systemImage: ReportSymbols.excel) { export(excel: true) }
                } else {
                    ReportShareMenu(isWorking: busy, pdf: { export(excel: false) }, excel: { export(excel: true) })
                }
                if busy { ProgressView(tr("جارٍ تجهيز الكشف…", "Preparing report…")) }
            }
            .disabled(busy || stored != request.ledgerData)
            .task { if request.fullExcel || request.excelYear != nil { export(excel: true) } }
            .navigationTitle(tr("تصدير الأمانات", "Export trust"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("إغلاق", "Close")) { dismiss() } } }
            .alert(tr("تعذّر التصدير", "Export failed"), isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) {
                Button(tr("حسناً", "OK"), role: .cancel) { message = "" }
            } message: { Text(message) }
        }
    }
    @MainActor private func export(excel: Bool) {
        guard !busy, stored == request.ledgerData else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let file = try await (excel ? SalaryTrustReport.makeExcel(request) : SalaryTrustReport.makePDF(request))
                guard stored == request.ledgerData else { message = tr("تغيّرت بيانات الأمانات؛ أعد فتح التصدير.", "Trust data changed; reopen export."); return }
                await FilePicker.waitUntilSettled()
                ActivityShare.present([file])
            } catch { message = error.localizedDescription }
        }
    }
}
