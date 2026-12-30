import SwiftUI
import UniformTypeIdentifiers

struct MobileTaxView: View {
    let referenceMonth: String?
    let hasSource: Bool?

    init(referenceMonth: String? = nil, hasSource: Bool? = nil) {
        self.referenceMonth = referenceMonth
        self.hasSource = hasSource
    }
    @AppStorage(BankReconciliation.settingsKey) private var stored = Data()
    @LedgerStorage(MonthlyTransferApproval.key) private var approvalData = Data()
    @State private var awaitingApproval: [String] = []
    @State private var rows: [MobileTaxMonth] = []
    @State private var first = 0
    @State private var last = 0
    @State private var year = 0
    @State private var importing = false
    @State private var busy = false
    @State private var pending: [MobileTaxMonth] = []
    @State private var error: String?
    @State private var preview: Export?

    private struct Export: Identifiable {
        let pdf, excel: URL
        var id: URL { pdf }
    }
    private var visible: [MobileTaxMonth] { rows.filter { $0.period >= first && $0.period <= last } }
    private var years: [Int] { Set(rows.map { $0.period / 100 }).sorted() }
    private var headers: [String] {
        [tr("المبلغ الكلي","Gross amount"), tr("صندوق الشهداء","Martyrs fund"), tr("حساب البنك","Bank account"),
         tr("ضريبة ١٫٨٪","Tax 1.8%"), tr("الطابع المالي","Fiscal stamp"), tr("الطابع العدلي","Judicial stamp"), tr("صافي عراق الجوال","Iraq Mobile net")]
    }
    private func formatted(_ value: Decimal) -> String {
        var source = value, rounded = Decimal.zero
        NSDecimalRound(&rounded, &source, 0, .plain)
        return rounded.formatted(.number.grouping(.automatic).precision(.fractionLength(0)))
    }
    var body: some View {
        List {
            if !awaitingApproval.isEmpty {
                Section("بانتظار إعادة الاعتماد") { ForEach(awaitingApproval, id: \.self) { Text($0) } }
            }
            if let referenceMonth, !rows.contains(where: { $0.period == MonthName.sortKey(referenceMonth) }) {
                Text(hasSource == false ? tr("كشف عراق الجوال غير متوفر لشهر \(referenceMonth).", "Iraq Mobile report unavailable for \(referenceMonth).") :
                    tr("لا يوجد قيد محفوظ لشهر \(referenceMonth). يُثبّت المبلغ عند اعتماد الدفعة الشاملة.", "No saved entry for \(referenceMonth). The amount is recorded when the transfer batch is approved."))
                    .foregroundStyle(.secondary)
            }
            if !rows.isEmpty {
                Section(tr("الفترة", "Period")) {
                    Picker(tr("السنة","Year"), selection: $year) {
                        Text(tr("كل السنوات","All years")).tag(0)
                        ForEach(years,id: \.self) { Text(String($0)).tag($0) }
                    }.onChange(of: year) {
                        let choices = rows.filter { year == 0 || $0.period / 100 == year }
                        first = choices.first?.period ?? 0; last = choices.last?.period ?? 0
                    }
                    monthPicker(tr("من شهر","From month"), $first)
                    monthPicker(tr("إلى شهر","Through month"), $last)
                }
                Section(tr("عقد الإطعام · شركة عراق الجوال","Food contract · Iraq Mobile")) {
                    ForEach(visible) { row in
                        DisclosureGroup {
                            ForEach(headers.indices,id: \.self) { c in
                                LabeledContent(headers[c], value: formatted(row.amounts[c]))
                            }
                        } label: { LabeledContent(SalaryTrust.monthLabel(row.period), value: formatted(row.company)) }
                    }
                    if visible.isEmpty {
                        Text(tr("راجع بداية الفترة ونهايتها.","Check the selected dates."))
                    } else {
                        LabeledContent(tr("مجموع صافي الشركة","Total company net"), value: formatted(visible.reduce(Decimal.zero) { $0 + $1.company }))
                    }
                }
                Button { export() } label: { Label(tr("معاينة الكشف","Preview report"),systemImage:"doc.text.magnifyingglass") }
                    .disabled(visible.isEmpty || busy)
            } else {
                Text(tr("تُضاف مبالغ عراق الجوال عند اعتماد الدفعة الشاملة للشهر. يمكنك أيضاً استيراد السجل السابق.",
                        "Amounts are recorded when the monthly transfer batch is approved. You can also import the historical register."))
            }
            Button { importing = true } label: { Label(tr("استيراد السجل السابق","Import historical register"),systemImage:"square.and.arrow.down") }
                .disabled(busy)
            if busy { ProgressView() }
        }
        .navigationTitle(WorkReport.mobileTax.title)
        .task(id: [stored, approvalData]) {
            do {
                let ledger = try MonthlyTransferApproval.taxRegister(history: MonthlyTransferApproval.read(approvalData),
                    saved: BankReconciliation.decode(stored).taxMonths ?? [])
                rows = ledger.rows
                awaitingApproval = ledger.pending
                if !rows.contains(where: { $0.period == first }) { first = rows.first?.period ?? 0 }
                if !rows.contains(where: { $0.period == last }) { last = rows.last?.period ?? 0 }
            } catch { rows = []; self.error = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension:"xlsx") ?? .spreadsheet]) { result in
            guard case .success(let url) = result else { return }
            busy = true
            Task {
                defer { busy = false }
                do {
                    let imported = try await Task.detached { try MobileTaxMonth.readWorkbook(url) }.value
                    let existing = Set((try BankReconciliation.decode(stored).taxMonths ?? []).map(\.period))
                    pending = imported.filter { !existing.contains($0.period) }
                    if pending.isEmpty { error = tr("كل أشهر الملف محفوظة مسبقاً.","All months in this file are already saved.") }
                } catch { self.error = error.localizedDescription }
            }
        }
        .alert(tr("استيراد السجل السابق","Import historical register"), isPresented: Binding(get: { !pending.isEmpty },set: { _ in })) {
            Button(tr("حفظ","Save")) {
                defer { pending = [] }
                do {
                    var ledger = try BankReconciliation.decode(stored)
                    let saved = ledger.taxMonths ?? []
                    let ids = Set(saved.map(\.period))
                    ledger.taxMonths = saved + pending.filter { !ids.contains($0.period) }
                    try MobileTaxMonth.validate(ledger.taxMonths ?? [])
                    stored = try JSONEncoder().encode(ledger)
                    first = 0; last = 0; year = 0
                    BackupManager.shared.markChanged()
                } catch { self.error = error.localizedDescription }
            }
            Button(tr("إلغاء","Cancel"),role:.cancel) { pending = [] }
        } message: { Text(tr("تُضاف \(pending.count) أشهر بقيمها المسجّلة.","Add \(pending.count) months with their recorded amounts.")) }
        .alert(tr("أمانات ضريبية","Tax deposits"),isPresented: Binding(get: { error != nil },set: { if !$0 { error = nil } })) {
            Button(tr("حسناً","OK")) { error = nil }
        } message: { Text(error ?? "") }
        .fullScreenCover(item: $preview) { item in
            NavigationStack {
                PDFPreview(url:item.pdf)
                    .navigationTitle(WorkReport.mobileTax.title).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement:.cancellationAction) { Button(tr("إغلاق","Close")) { preview = nil } }
                        ToolbarItem(placement: .primaryAction) { PrintPreviewButton(url: item.pdf) }
                        ToolbarItem(placement: .primaryAction) {
                            ReportShareMenu(pdf: { ActivityShare.present([item.pdf]) },
                                            excel: { ActivityShare.present([item.excel]) })
                        }
                    }
            }.onDisappear { try? FileManager.default.removeItem(at:item.pdf.deletingLastPathComponent()) }
        }
    }
    private func monthPicker(_ title: String, _ binding: Binding<Int>) -> some View {
        Picker(title, selection:binding) {
            ForEach(rows.filter { year == 0 || $0.period / 100 == year }) { Text(SalaryTrust.monthLabel($0.period)).tag($0.period) }
        }
    }
    private func export() {
        let chosen = visible
        guard !chosen.isEmpty else { return }
        let totals = headers.indices.map { c in chosen.reduce(Decimal.zero) { $0 + $1.amounts[c] } }
        let values = chosen.map(\.amounts) + [totals]
        let months = chosen.map { SalaryTrust.monthLabel($0.period) } + [tr("مجموع الفترة","Period total")]
        let labels = [tr("ت","No."),tr("الشهر","Month")] + headers
        let columns = labels.enumerated().map { ReportSheet.Column(title:$0.element,width:$0.offset == 0 ? max(6, Double(String(chosen.count).count) * 1.6 + 3) : 20,kind:.text) }
        let lines = values.indices.map { i in [i < chosen.count ? String(i+1) : "", months[i]] + values[i].map(formatted) }
        let header = UserDefaults.standard.string(forKey:ReportSheet.headerKey) ?? ReportSheet.defaultHeader
        let startMonth = SalaryTrust.monthLabel(first), endMonth = SalaryTrust.monthLabel(last)
        let period = first == last ? startMonth : tr("من \(startMonth) إلى \(endMonth)", "From \(startMonth) to \(endMonth)")
        let title = tr("شركة عراق الجوال عقد الاطعام المرقم 3 في 20/6/2022",
                       "Iraq Mobile Company Food Contract No. 3 dated 20/6/2022") + " · " + period
        var report = ReportSheet(header:header,title:title,columns:columns,rows:lines,amounts:Array(repeating:0,count:lines.count),showTotal:false, highlightLastRow:true, wholeDinarWorkbookNumbers:true)
        for c in headers.indices { report.workbookNumbers[c+2] = values.map { NSDecimalNumber(decimal:$0[c]).doubleValue } }
        let sheet = report
        busy = true
        Task {
            defer { busy = false }
            do {
                let files = try await PDFWork.run {
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                    let base = folder.appendingPathComponent("أمانات ضريبية")
                    let pdf = base.appendingPathExtension("pdf"), excel = base.appendingPathExtension("xlsx")
                    do { try XLSXWriter.write(sheet,to:excel); try PDFReportWriter.write(sheet,to:pdf); return (pdf,excel) }
                    catch { try? FileManager.default.removeItem(at:folder); throw error }
                }
                preview = Export(pdf:files.0,excel:files.1)
            } catch { self.error = error.localizedDescription }
        }
    }
}
