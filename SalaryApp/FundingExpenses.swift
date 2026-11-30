import SwiftUI
import SwiftData

/// صفوف المصروفات محسوبة مرة واحدة، مع المقارنة بمجموع كشف البنك لا بحركة تمويل خارجية.
nonisolated struct FundingExpenses: Sendable, Equatable, Codable {
    struct Row: Sendable, Identifiable, Equatable, Codable {
        let id: Int
        let title: String
        let amount: Double
        /// تُزال الإضافة المرئية فقط حتى تبقى لقطات الاعتماد القديمة مطابقة لبياناتها.
        var displayTitle: String {
            let prefix = "جهة تنفيذ: "
            return title.hasPrefix(prefix) ? String(title.dropFirst(prefix.count)) : title
        }
    }
    let month: String
    let rows: [Row]
    let bankTotal: Double
    let unclassifiedCount: Int
    let hasExecutionRows: Bool
    let missingNet: Int
    let missingContractNominal: Int
    let missingExecutionAmount: Int
    let contractOverrideStale: Bool
    var isProvisional: Bool { missingNet > 0 || missingContractNominal > 0 || missingExecutionAmount > 0 || contractOverrideStale || unclassifiedCount > 0 || !hasExecutionRows }
    var total: Double { rows.reduce(0) { $0 + $1.amount } }
    var difference: Double { bankTotal - total }

    static func build(summary: BankStatementSummary, manual: BankManualAmounts, groups: [ReportGroup]) throws -> Self {
        func fail(_ text: String) -> NSError { NSError(domain: "FundingExpenses", code: 1, userInfo: [NSLocalizedDescriptionKey: text]) }
        guard summary.payrollCount > 0 else { throw fail(tr("لا توجد رواتب محفوظة للشهر المختار.", "No payroll is saved for the selected month.")) }
        guard groups.allSatisfy({ $0.kind == .deductions && $0.month == summary.month }) else { throw fail(tr("بيانات الجهات لا تطابق الشهر المختار.", "The entity data does not match the selected month.")) }
        let values = [summary.cashNet, summary.cardNet, summary.unclassifiedNet, summary.bankDeductions,
                      summary.contractContribution, manual.accumulatedLeave, manual.employeeRewards, manual.singleList] + Array(summary.breakdown.values) + groups.map(\.total)
        guard values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 9_007_199_254_740_991 && $0.rounded() == $0 }) else { throw fail(tr("يوجد مبلغ غير صالح أو غير صحيح بالدينار؛ راجع بيانات الشهر.", "A monthly amount is invalid or not a whole dinar.")) }
        guard groups.reduce(0, { $0 + $1.total }) == summary.executionDeductions else { throw fail(tr("تغيّرت بيانات الجهات أثناء الحساب؛ أعد المحاولة.", "Entity data changed during calculation; try again.")) }
        let split = FoodContractReport.Split(total: summary.breakdown["شركة عراق الجوال"] ?? 0)
        var result: [Row] = []
        func add(_ title: String, _ amount: Double) { result.append(Row(id: result.count, title: title, amount: amount)) }
        add("رواتب البطاقة", summary.cardNet)
        add("رواتب الكاش", summary.cashNet)
        if summary.unclassifiedCount > 0 { add("رواتب غير مصنفة حسب طريقة الدفع", summary.unclassifiedNet) }
        add("الإجازات المتراكمة", manual.accumulatedLeave)
        add("مكافآت المنتسبين", manual.employeeRewards)
        add("الرعاية الصحية", summary.breakdown["الرعاية الصحية"] ?? 0)
        add("صندوق شهداء الشرطة", summary.breakdown["صندوق شهداء الشرطة"] ?? 0)
        add("الضريبة", summary.breakdown["الضريبة"] ?? 0)
        add("الحماية الاجتماعية", summary.breakdown["الحماية الاجتماعية"] ?? 0)
        add("عقد عراق الجوال - حصة صندوق الشهداء ٣٪", split.fund)
        add("عقد عراق الجوال - الضريبة ١٫٨٪ من الباقي", split.tax)
        add("عقد عراق الجوال - صافي الشركة", split.company)
        let known: Set<String> = ["الرعاية الصحية", "صندوق شهداء الشرطة", "الضريبة", "الحماية الاجتماعية", "شركة عراق الجوال"]
        for key in summary.breakdown.keys.sorted() where !known.contains(key) { add(key, summary.breakdown[key] ?? 0) }
        if summary.contractCount > 0 || summary.contractContribution != 0 { add("الضمان الاجتماعي للعقود", summary.contractContribution) }
        if manual.singleList != 0 { add("المفردة", manual.singleList) }
        for group in groups.sorted(by: { $0.total == $1.total ? $0.title < $1.title : $0.total > $1.total }) {
            add("جهة تنفيذ: \(group.title)", group.total)
        }
        let report = Self(month: summary.month, rows: result, bankTotal: summary.bankTotal + manual.total, unclassifiedCount: summary.unclassifiedCount, hasExecutionRows: summary.executionCount > 0,
                          missingNet: summary.missingNet, missingContractNominal: summary.missingContractNominal, missingExecutionAmount: summary.missingExecutionAmount, contractOverrideStale: summary.contractOverrideStale)
        guard report.total.isFinite, report.bankTotal.isFinite, report.total <= 9_007_199_254_740_991, report.bankTotal <= 9_007_199_254_740_991 else { throw fail(tr("إجمالي الكشف يتجاوز الحد المدعوم.", "The statement total exceeds the supported limit.")) }
        return report
    }

    func detailSheet(header: String? = nil, archived: Bool = false) -> ReportSheet {
        let columns: [ReportSheet.Column] = [.init(title: "ت", width: 5, kind: .serial), .init(title: "الجهة أو البند", width: 42, kind: .text), .init(title: "المبلغ", width: 20, kind: .amount)]
        let title = "المصروفات · " + month + (archived ? " · نسخة محفوظة" : "") + (isProvisional || difference != 0 ? " · بيانات تحتاج مراجعة" : "")
        return ReportSheet(header: header ?? UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader,
                           title: title, columns: columns, rows: rows.map { [String($0.id + 1), $0.displayTitle, ""] },
                           amounts: rows.map(\.amount), entityDeduction: true).fitted()
    }
}

struct FundingExpensesView: View {
    let month: String
    let revision: String
    @Query private var months: [PayrollMonth]
    @AppStorage("bankStatementManualAmounts") private var manualData = Data()
    @State private var cache = BankStatementCache.shared
    @State private var exporter = QuickExporter.shared
    @State private var preview: (sheet: ReportSheet, url: URL)?
    @State private var error: String?

    var body: some View {
        Group {
            if let preview {
                PDFPreview(url: preview.url)
                    .accessibilityIdentifier("expensesPDFPreview")
            } else if let error {
                ContentUnavailableView(error, systemImage: "doc.text")
            } else {
                ProgressView(tr("جارٍ تجهيز كشف المصروفات…", "Preparing expenses…"))
            }
        }
        .navigationTitle(WorkReport.fundingExpenses.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let preview {
                    ShareLink(item: preview.url) {
                        Label(tr("مشاركة PDF", "Share PDF"), systemImage: "square.and.arrow.up")
                    }
                }
                Button(tr("حفظ Excel", "Save Excel")) {
                    guard let sheet = preview?.sheet else { return }
                    exporter.run { try await Self.file(sheet, excel: true) }
                }
                .disabled(preview == nil || exporter.isWorking)
                .accessibilityIdentifier("fundingExpensesExcel")
            }
        }
        .task(id: "\(month)|\(revision)|\(cache.revision(for: month))|\(manualData.base64EncodedString())") { await load() }
        .onDisappear { clearPreview() }
        .alert(tr("الكشف", "Statement"), isPresented: Binding(get: { exporter.error != nil }, set: { if !$0 { exporter.error = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(exporter.error ?? "") }
    }

    private func clearPreview() {
        if let url = preview?.url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        preview = nil
    }
    private static func file(_ sheet: ReportSheet, excel: Bool) async throws -> URL {
        try await PDFWork.run {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("expenses-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(excel ? "المصروفات.xlsx" : "المصروفات.pdf")
            do {
                if excel { try XLSXWriter.writeWorkbook([(name: "المصروفات", sheet: sheet)], to: file) }
                else { try PDFReportWriter.write([sheet], to: file); try PDFDecor.apply(to: file) }
                return file
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
    }

    @MainActor private func calculate() async throws -> FundingExpenses {
        guard !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting, !BackupManager.shared.isWorking else { throw NSError(domain: "FundingExpenses", code: 2, userInfo: [NSLocalizedDescriptionKey: tr("انتظر انتهاء الاستيراد أو النسخ قبل حساب الكشف.", "Wait for import or backup to finish.")]) }
        let data = manualData
        let overrides = try ContractOverrides.currentData()
        func monthMarker() throws -> String {
            let name = month
            var request = FetchDescriptor<PayrollMonth>(predicate: #Predicate { $0.name == name })
            request.fetchLimit = 1
            guard let record = try SharedModel.container.mainContext.fetch(request).first else { throw NSError(domain: "FundingExpenses", code: 4, userInfo: [NSLocalizedDescriptionKey: tr("الشهر المختار غير موجود.", "The selected month is unavailable.")]) }
            return "\(record.importedAt.timeIntervalSince1970)|\(record.employeeCount)|\(record.deductionCount)"
        }
        let marker = try monthMarker()
        let saved = data.isEmpty ? [:] : try JSONDecoder().decode([String: BankManualAmounts].self, from: data)
        let manual = saved[month] ?? .init()
        let container = SharedModel.container
        let selectedMonth = month
        let job = Task.detached(priority: .userInitiated) {
            let summary = try await BankStatementEngine(modelContainer: container).summary(month: selectedMonth)
            let groups = try await ReportEngine(modelContainer: container).deductionGroups(month: selectedMonth, byEntity: false)
            return try FundingExpenses.build(summary: summary, manual: manual, groups: groups)
        }
        let result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
        guard !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting, !BackupManager.shared.isWorking, data == manualData, overrides == (try ContractOverrides.currentData()), marker == (try monthMarker()) else { throw NSError(domain: "FundingExpenses", code: 3, userInfo: [NSLocalizedDescriptionKey: tr("تغيّرت البيانات أثناء حساب الكشف؛ أعد المحاولة.", "Data changed during calculation; try again.")]) }
        return result
    }
    @MainActor private func load() async {
        clearPreview()
        error = nil
        do {
            let sheet: ReportSheet
            if months.first(where: { $0.name == month })?.employeeCount == 0,
               let saved = FundingApproval.latest(in: try FundingApproval.current(), month: month) {
                sheet = saved.snapshot.detailSheet(header: saved.header, archived: true)
            } else {
                let report = try await calculate()
                sheet = report.detailSheet()
            }
            try Task.checkCancellation()
            let url = try await Self.file(sheet, excel: false)
            if Task.isCancelled { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); return }
            preview = (sheet, url)
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
