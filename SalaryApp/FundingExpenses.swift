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
        for item in manual.additions { add(item.label, item.amount) }
        for group in groups.sorted(by: { $0.total == $1.total ? $0.title < $1.title : $0.total > $1.total }) {
            add("جهة تنفيذ: \(group.title)", group.total)
        }
        let report = Self(month: summary.month, rows: result, bankTotal: summary.bankTotal + manual.total, unclassifiedCount: summary.unclassifiedCount, hasExecutionRows: summary.executionCount > 0,
                          missingNet: summary.missingNet, missingContractNominal: summary.unreviewedContractNominal, missingExecutionAmount: summary.missingExecutionAmount, contractOverrideStale: summary.contractOverrideStale)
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

    func varianceSheet(to current: Self, all: Bool, previousArchive: Bool, currentArchive: Bool) -> ReportSheet {
        func amounts(_ report: Self) -> [String: Double] {
            Dictionary(report.rows.map { ($0.title, $0.amount) }, uniquingKeysWith: +)
        }
        let before = amounts(self), after = amounts(current)
        let incomplete = isProvisional || difference != 0
        let currentIncomplete = current.isProvisional || current.difference != 0
        let keys = Set(before.keys).union(after.keys)
        func delta(_ key: String) -> Double { (after[key] ?? 0) - (before[key] ?? 0) }
        let ordered = keys.sorted {
            let a = abs(delta($0)), b = abs(delta($1))
            return a == b ? $0 < $1 : a > b
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        func formatted(_ amount: Double?) -> String {
            amount.flatMap { formatter.string(from: NSNumber(value: $0)) } ?? "—"
        }
        var rows: [[String]] = [], differences: [Double] = []
        var oldAmounts: [Double?] = [], newAmounts: [Double?] = []
        func append(_ title: String, _ old: Double?, _ new: Double?, _ status: String) {
            rows.append([title, formatted(old), formatted(new), "", status])
            oldAmounts.append(old); newAmounts.append(new)
            differences.append((new ?? 0) - (old ?? 0))
        }
        for key in ordered where all || delta(key) != 0 {
            let name = Row(id: 0, title: key, amount: 0).displayTitle
            let status: String
            if delta(key) == 0 { status = "ثابت" }
            else if incomplete || currentIncomplete { status = "للمراجعة" }
            else if before[key] == nil { status = "ظهرت" }
            else if after[key] == nil { status = "توقفت" }
            else { status = delta(key) > 0 ? "زيادة" : "انخفاض" }
            append(name != key && keys.contains(name) ? key : name, before[key], after[key], status)
        }
        var title = "فروقات المصروفات"
        if rows.isEmpty { title += " · لا توجد فروقات في البيانات المتوفرة" }
        let issues = [(month, incomplete), (current.month, currentIncomplete)].filter { $0.1 }.map { $0.0 }
        if !issues.isEmpty { title += " · بيانات غير مكتملة: " + issues.joined(separator: "، ") }
        append("صافي التغيّر", total, current.total, issues.isEmpty ? "" : "حسب المتوفر")
        let columns: [ReportSheet.Column] = [
            .init(title: "الجهة أو البند", width: 35, kind: .text),
            .init(title: month + (previousArchive ? " (محفوظ)" : ""), width: 20, kind: .text),
            .init(title: current.month + (currentArchive ? " (محفوظ)" : ""), width: 20, kind: .text),
            .init(title: "الفرق", width: 20, kind: .amount), .init(title: "الحالة", width: 15, kind: .text)]
        return ReportSheet(header: UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader,
                           title: title, columns: columns, rows: rows, amounts: differences, showTotal: false, highlightLastRow: true,
                           workbookNumbers: [1: oldAmounts, 2: newAmounts])
    }

}

struct FundingExpensesView: View {
    let month: String
    let revision: String
    var comparing = false
    @State private var selectedFrom: String?
    @State private var selectedTo: String?
    @AppStorage("phone.expenses.includeAll") private var includeAll = false
    @Query(sort: \PayrollMonth.sortKey, order: .reverse) private var months: [PayrollMonth]
    @AppStorage("bankStatementManualAmounts") private var manualData = Data()
    @State private var cache = BankStatementCache.shared
    @State private var exporter = QuickExporter.shared
    @State private var preview: (key: String, sheet: ReportSheet, url: URL)?
    @State private var error: String?

    private var endMonth: String { selectedTo ?? month }
    private var startMonth: String {
        selectedFrom ?? months.first(where: { $0.sortKey == BankReconciliation.previousMonthKey(month) })?.name ?? ""
    }
    private var reportName: String { (comparing ? WorkReport.expenseVariance : .fundingExpenses).title }
    private var requestKey: String {
        "\(endMonth)|\(revision)|\(cache.revision(for: endMonth))|\(manualData.base64EncodedString())" +
        (comparing ? "|\(startMonth)|\(cache.revision(for: startMonth))|\(includeAll)" : "")
    }
    private func monthMenu(_ title: String, value: String, select: @escaping (String) -> Void) -> some View {
        CompactFilter(title: title, values: months.map(\.name), selection: Binding(get: { value }, set: select),
                      reset: month, text: { $0 }) {
            VStack(alignment: .leading) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value.isEmpty ? tr("اختر شهراً", "Choose month") : value)
            }
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            if comparing {
                HStack {
                    monthMenu(tr("من شهر", "From"), value: startMonth) { selectedFrom = $0 }
                    Spacer()
                    monthMenu(tr("إلى شهر", "To"), value: endMonth) { selectedTo = $0 }
                }.padding(.horizontal)
                Toggle(tr("عرض الكل", "Show all"), isOn: $includeAll).padding(.horizontal)
            }
            if let preview, preview.key == requestKey {
                PDFPreview(url: preview.url)
                    .accessibilityIdentifier("expensesPDFPreview")
            } else if let error {
                ContentUnavailableView(error, systemImage: "doc.text")
            } else {
                ProgressView(tr("جارٍ تجهيز كشف المصروفات…", "Preparing expenses…"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: comparing ? .top : .center)
        .navigationTitle(reportName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                PrintPreviewButton(url: preview?.key == requestKey ? preview?.url : nil)
            }
            ToolbarItem(placement: .topBarTrailing) {
                ReportShareMenu(isWorking: exporter.isWorking, pdf: {
                    guard let preview, preview.key == requestKey else { return }
                    ActivityShare.present([preview.url])
                }, excel: {
                    guard let preview, preview.key == requestKey else { return }
                    let sheet = preview.sheet, name = reportName
                    exporter.run { try await Self.file(sheet, name: name, excel: true) }
                })
                .disabled(preview?.key != requestKey)
                .accessibilityIdentifier("fundingExpensesShare")
            }
        }
        .onAppear {
            guard comparing, let saved = UserDefaults.standard.stringArray(forKey: "phone.expenses.range"),
                  let pair = ReportFilterMemory.audit(saved, months: months.map(\.name), anchor: month) else { return }
            selectedFrom = pair.0
            selectedTo = pair.1
        }
        .onChange(of: [startMonth, endMonth]) { _, pair in
            if comparing, let latest = months.first, startMonth != endMonth, !startMonth.isEmpty {
                UserDefaults.standard.set([month, latest.name] + pair, forKey: "phone.expenses.range")
            }
        }
        .task(id: requestKey) { await load() }
        .onDisappear { clearPreview() }
        .alert(tr("الكشف", "Statement"), isPresented: Binding(get: { exporter.error != nil }, set: { if !$0 { exporter.error = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(exporter.error ?? "") }
    }

    private func clearPreview() {
        if let url = preview?.url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        preview = nil
    }
    private static func file(_ sheet: ReportSheet, name: String, excel: Bool) async throws -> URL {
        try await PDFWork.run {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("expenses-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(name + (excel ? ".xlsx" : ".pdf"))
            do {
                if excel { try XLSXWriter.writeWorkbook([(name: name, sheet: sheet)], to: file) }
                else { try PDFReportWriter.write([sheet], to: file); try PDFDecor.apply(to: file) }
                return file
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
    }

    @MainActor private func calculate(_ month: String) async throws -> FundingExpenses {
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
        let key = requestKey, from = startMonth, to = endMonth
        func source(_ name: String) async throws -> (report: FundingExpenses, saved: FundingApproval.Record?) {
            if months.first(where: { $0.name == name })?.employeeCount == 0 {
                if let saved = FundingApproval.latest(in: try FundingApproval.current(), month: name) { return (saved.snapshot, saved) }
                throw NSError(domain: "FundingExpenses", code: 8, userInfo: [NSLocalizedDescriptionKey: tr("لا توجد مصروفات محفوظة لشهر \(name).", "Expense data is unavailable for \(name).")])
            }
            return (try await calculate(name), nil)
        }
        do {
            if comparing && (from.isEmpty || to.isEmpty || from == to) {
                throw NSError(domain: "FundingExpenses", code: 7, userInfo: [NSLocalizedDescriptionKey: tr("اختر شهرين مختلفين محفوظين للمقارنة.", "Select two different saved months.")])
            }
            let current = try await source(to)
            try Task.checkCancellation()
            let sheet: ReportSheet
            if comparing {
                let previous = try await source(from)
                try Task.checkCancellation()
                let all = includeAll
                sheet = try await PDFWork.run { previous.report.varianceSheet(to: current.report, all: all, previousArchive: previous.saved != nil, currentArchive: current.saved != nil) }
            } else {
                sheet = current.report.detailSheet(header: current.saved?.header, archived: current.saved != nil)
            }
            let url = try await Self.file(sheet, name: reportName, excel: false)
            if Task.isCancelled { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); return }
            preview = (key, sheet, url)
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
