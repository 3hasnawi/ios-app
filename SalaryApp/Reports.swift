import SwiftUI
import SwiftData
import UIKit

/// نوعا التقارير: من جدول الاستقطاعات (حسب الجهة)، ومن بنود ورقة الرواتب (صندوق الشهداء، الرعاية الصحية...).
nonisolated enum ReportKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case deductions, payroll
    var id: String { rawValue }
    var title: String {
        switch self {
        case .deductions: tr("الاستقطاعات", "Deductions")
        case .payroll: tr("جدول الرواتب", "Payroll items")
        }
    }
}

/// مجموعة في التقرير: جهة استقطاع أو بند من ورقة الرواتب.
nonisolated struct ReportGroup: Codable, Hashable, Sendable, Identifiable {
    var id: String { "\(kind.rawValue)|\(month)|\(byEntity)|\(title)" }
    let kind: ReportKind
    let month: String
    let title: String
    let count: Int
    let total: Double
    /// تقرير الاستقطاعات مجمّعاً حسب الجهة الرئيسية (ما قبل "/") بدل الفرع.
    let byEntity: Bool

    /// ملخص الجهة للشهر المعروض يعتمد على الصفوف نفسها التي ستُصدَّر.
    func forMonth(_ month: String, rows: [ReportRow]) -> ReportGroup {
        ReportGroup(kind: kind, month: month, title: title,
                    count: Set(rows.map { $0.personKey.isEmpty ? ArabicText.matchKey($0.name) : $0.personKey }).count,
                    total: rows.reduce(0) { $0 + $1.amount }, byEntity: byEntity)
    }
}

nonisolated struct ReportRow: Codable, Sendable, Identifiable, Hashable {
    let id: Int
    let name: String
    let rank: String
    let workplace: String
    let amount: Double
    let note: String
    /// جهة الاستقطاع (الفرع) لهذا السطر.
    var entity: String = ""
    var personKey: String = ""

    static func nameOrder(_ left: ReportRow, _ right: ReportRow) -> Bool {
        let order = ArabicText.alphabeticalOrder(left.name, right.name)
        return order == .orderedSame ? left.id < right.id : order == .orderedAscending
    }
}

/// حسابات التقارير في الخلفية.
@ModelActor
actor ReportEngine {
    nonisolated static func entity(of title: String) -> String {
        let main = title.split(separator: "/", maxSplits: 1).first.map(String.init) ?? title
        let trimmed = main.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? title : trimmed
    }

    func deductionGroups(month: String, byEntity: Bool) throws -> [ReportGroup] {
        var d = FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == month })
        d.propertiesToFetch = [\.title, \.amount, \.matchKey, \.note]
        var totals: [String: (people: Set<String>, total: Double)] = [:]
        for item in try modelContext.fetch(d) {
            if DeductionStatus.read(item.note, amount: item.amount) != nil { continue }
            let key = byEntity ? Self.entity(of: item.title) : item.title
            totals[key, default: ([], 0)].people.insert(item.matchKey)
            totals[key]!.total += item.amount ?? 0
        }
        return totals.map { ReportGroup(kind: .deductions, month: month, title: $0.key, count: $0.value.people.count,
                                        total: $0.value.total, byEntity: byEntity) }
            .sorted { $0.total > $1.total }
    }

    func rows(for group: ReportGroup) throws -> [ReportRow] {
        let month = group.month
        var e = FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month })
        switch group.kind {
        case .deductions:
            let title = group.title
            let predicate: Predicate<Deduction>
            if group.byEntity { predicate = #Predicate { $0.month == month } }
            else { predicate = #Predicate { $0.month == month && $0.title == title } }
            var d = FetchDescriptor<Deduction>(predicate: predicate)
            d.propertiesToFetch = [\.title, \.amount, \.matchKey, \.employeeName, \.note, \.rank]
            let deductions = try modelContext.fetch(d).filter {
                DeductionStatus.read($0.note, amount: $0.amount) == nil && (group.byEntity ? Self.entity(of: $0.title) : $0.title) == group.title
            }
            // نقرأ رواتب أصحاب الكشف فقط بدل كل رواتب الشهر.
            let keys = Array(Set(deductions.map(\.matchKey)))
            var info: [String: (String, String)] = [:]
            for start in stride(from: 0, to: keys.count, by: 400) {
                let batch = Array(keys[start..<min(start + 400, keys.count)])
                e = FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month && batch.contains($0.matchKey) })
                e.propertiesToFetch = [\.matchKey, \.rank, \.workplace]
                for emp in try modelContext.fetch(e) where info[emp.matchKey] == nil {
                    info[emp.matchKey] = (emp.rank, emp.workplace)
                }
            }
            var rows: [ReportRow] = []
            for (i, item) in deductions.enumerated() {
                let (payrollRank, workplace) = info[item.matchKey] ?? ("", "")
                let rank = item.rank.isEmpty ? payrollRank : item.rank
                rows.append(ReportRow(id: i, name: item.employeeName, rank: rank, workplace: workplace,
                                      amount: item.amount ?? 0, note: item.note, entity: item.title, personKey: item.matchKey))
            }
            return rows.sorted(by: ReportRow.nameOrder)
        case .payroll:
            e.propertiesToFetch = [\.name, \.rank, \.workplace, \.itemsData]
            var rows: [ReportRow] = []
            let food = FoodContractReport.applies(to: group.title)
            if food { e.propertiesToFetch = [\.name, \.rank, \.workplace, \.itemsData, \.detailsData, \.rawColumnsData] }
            var noteHeaders: [String: FoodContractReport.NoteColumn] = [:]
            func noteColumn(_ header: String) -> FoodContractReport.NoteColumn {
                if let column = noteHeaders[header] { return column }
                let column = FoodContractReport.NoteColumn(header)
                noteHeaders[header] = column
                return column
            }
            func foodNote(_ employee: Employee) -> String {
                var settlement = "", secondName = ""
                func read(_ header: String, _ value: String) {
                    switch noteColumn(header) {
                    case .settlement where settlement.isEmpty:
                        settlement = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    case .secondDeductionName where secondName.isEmpty:
                        secondName = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    default: break
                    }
                }
                for (header, value) in employee.details { read(header, value) }
                if settlement.isEmpty, let raw = employee.rawColumns {
                    for (header, value) in zip(raw.headers, raw.values) {
                        read(header, value)
                        if !settlement.isEmpty { break }
                    }
                }
                return settlement.isEmpty ? secondName : settlement
            }
            try modelContext.enumerate(e, batchSize: 256) { emp in
                try Task.checkCancellation()
                guard let amount = PayrollItems.decode(emp.itemsData)[group.title] else { return }
                let note = food ? foodNote(emp) : ""
                rows.append(ReportRow(id: rows.count, name: emp.name, rank: emp.rank, workplace: emp.workplace, amount: amount, note: note))
            }
            return rows.sorted { $0.name < $1.name }
        }
    }
}

// MARK: - تفاصيل المجموعة

struct ReportDetailView: View {
    let group: ReportGroup
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse), SortDescriptor(\PayrollMonth.importedAt, order: .reverse)])
    private var months: [PayrollMonth]
    @AppStorage(ExecutionAccountStore.storageKey) private var accountData = Data()
    @AppStorage("transferPayrollAccountLinks") private var accountLinksData = Data()
    @State private var selectedMonth: String
    @State private var activeGroup: ReportGroup?
    @State private var rows: [ReportRow]?
    @State private var loadError: String?
    @State private var showExport = false
    @State private var showPreview = UserDefaults.standard.bool(forKey: "previewReport")
    /// لبند صندوق الشهداء: الملخّص حسب الفئة.
    @State private var fundRows: [FundReport.Row]?
    /// لبند الرعاية الصحية: المشتركون وغير المشتركين.
    @State private var healthLists: HealthCareReport.Lists?
    @State private var healthWarning = false
    private var loadKey: String {
        let revision = months.first { $0.name == selectedMonth }?.importedAt.timeIntervalSince1970 ?? 0
        return "\(selectedMonth)|\(revision)"
    }
    init(group: ReportGroup) {
        self.group = group
        _selectedMonth = State(initialValue: group.month)
        _activeGroup = State(initialValue: group)
    }
    /// لبند شركة عراق الجوال: كشف عقد الإطعام.
    private var foodRows: [FoodContractReport.Row]? {
        guard group.kind == .payroll, FoodContractReport.applies(to: group.title), let rows else { return nil }
        return FoodContractReport.rows(from: rows, item: group.title)
    }

    private var executionAccount: SavedExecutionAccount? {
        guard group.kind == .deductions else { return nil }
        let exact = ArabicText.normalize(group.title)
        let main = ArabicText.normalize(ReportEngine.entity(of: group.title))
        let executionAccounts = (try? ExecutionAccountStore.decode(accountData)) ?? []
        guard let links = try? TransferAccountLinks.decode(accountLinksData) else { return nil }
        if let linked = links[TransferAccountLinks.sourceKey(group.title)] {
            return executionAccounts.first { $0.key == linked }
        }
        return executionAccounts.first { $0.key == exact } ?? executionAccounts.first { $0.key == main }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(selectedMonth).font(.caption).foregroundStyle(.secondary)
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(tr("المجموع", "Total")).font(.caption).foregroundStyle(.secondary)
                            if let activeGroup {
                                Text(Money.format(activeGroup.total)).amountMenu(activeGroup.total)
                                    .font(.system(size: 26, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.6)
                                    .foregroundStyle(group.kind == .deductions ? Color.red : Color.primary)
                            } else if loadError != nil { Text("—").font(.title2.bold()) }
                            else { ProgressView().frame(height: 31) }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(group.kind == .deductions ? tr("عدد الموظفين", "Employee count") : tr("الموظفون", "Employees"))
                                .font(.caption).foregroundStyle(.secondary)
                            if group.kind == .deductions {
                                if loadError != nil {
                                    Text("—").font(.title2.bold())
                                } else if let rows {
                                    Text(Num.format(activeGroup?.count ?? 0)).font(.title2.bold())
                                    Text(tr("\(Num.format(rows.count)) قيد", "\(rows.count) entries"))
                                        .font(.caption2).foregroundStyle(.secondary)
                                } else {
                                    ProgressView().frame(height: 28)
                                }
                            } else {
                                Text(Num.format(group.count)).font(.title2.bold())
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            if let activeGroup, group.kind == .deductions, let rows {
                Section {
                    NavigationLink {
                        EntityWorklist(group: activeGroup, rows: rows)
                    } label: { Label(tr("قيود المنتسبين", "Employee entries"), systemImage: "person.2") }
                    .accessibilityIdentifier("entityEmployeeEntries")
                    NavigationLink {
                        OfficialBooksView(linkedEntity: group.title, suggestedMonth: selectedMonth)
                    } label: { Label(tr("الكتب المرتبطة", "Linked documents"), systemImage: "folder") }
                }
                Section(tr("مقارنة الشهر", "Month comparison")) {
                    if let index = months.firstIndex(where: { $0.name == selectedMonth }),
                       let previous = months.dropFirst(index + 1).first, previous.deductionCount > 0,
                       months[index].deductionCount > 0 {
                        EntityMonthComparison(group: activeGroup, rows: rows, previous: previous.name, revision: previous.importedAt)
                    } else {
                        let prior = months.firstIndex(where: { $0.name == selectedMonth }).flatMap { months.dropFirst($0 + 1).first }
                        let missing = months.first(where: { $0.name == selectedMonth })?.deductionCount == 0 ? selectedMonth : prior?.name
                        Text(missing.map { tr("المقارنة غير متاحة: لا توجد بيانات استقطاع في \($0)", "Comparison unavailable: no deduction data in \($0)") }
                             ?? tr("لا يوجد شهر سابق محفوظ للمقارنة", "No previous month is stored for comparison"))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let account = executionAccount {
                DisclosureGroup(tr("حساب جهة التنفيذ", "Execution account")) {
                    if ArabicText.normalize(account.entity) != ArabicText.normalize(group.title) {
                        LabeledContent(tr("الحساب المرتبط", "Linked account"), value: account.entity)
                    }
                    if !account.iban.isEmpty { LabeledContent("IBAN") { Text(account.iban).accountMenu(account.iban).monospaced().textSelection(.enabled).privacySensitive() } }
                    if let local = account.localAccount { LabeledContent(tr("الحساب المحلي", "Local account")) { Text(local).accountMenu(local).monospaced().textSelection(.enabled).privacySensitive() } }
                    if !account.branch.isEmpty { LabeledContent(tr("الفرع", "Branch"), value: account.branch) }
                    if !account.swift.isEmpty { LabeledContent("SWIFT", value: account.swift) }
                    if !account.iban.isEmpty { Button(tr("نسخ IBAN", "Copy IBAN"), systemImage: "doc.on.doc") { copyToClipboard(account.iban) } }
                }
            }

            if let fundRows { FundSummarySection(rows: fundRows) }
            if let foodRows, !foodRows.isEmpty {
                FoodContractSection(rows: foodRows, month: group.month)
                NavigationLink(WorkReport.mobileTax.title) { MobileTaxView(referenceMonth: group.month, hasSource: true) }
            }
            if let healthLists { HealthCareSection(lists: healthLists) }
            if let loadError {
                Section { Text(loadError).foregroundStyle(.red) }
            } else if group.kind == .deductions, let rows, rows.isEmpty {
                Section { Text(tr("لا توجد استقطاعات لهذه الجهة في الشهر المختار.", "No deductions for this entity in the selected month.")).foregroundStyle(.secondary) }
            }

            if group.kind == .payroll {
                Section {
                    previewButton
                        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                        .listRowBackground(Color.clear)
                } footer: {
                    if let rows, loadError == nil {
                        Text(tr("\(Num.format(rows.count)) سطر في الجدول، بالشكل المعتمد (A4).", "\(rows.count) rows, in the approved A4 layout."))
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if group.kind == .deductions { previewButton.padding(.horizontal).padding(.vertical, 6).background(.bar) }
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, 8, for: .scrollContent)
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if group.kind == .deductions {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(months.filter { $0.deductionCount > 0 || $0.name == group.month }) { month in
                            Button {
                                guard month.name != selectedMonth else { return }
                                rows = nil; activeGroup = nil; loadError = nil
                                selectedMonth = month.name
                            } label: {
                                if month.name == selectedMonth { Label(month.name, systemImage: "checkmark") }
                                else { Text(month.name) }
                            }
                        }
                    } label: {
                        Image(systemName: "calendar")
                            .accessibilityLabel(tr("اختيار الشهر: \(selectedMonth)", "Choose month: \(selectedMonth)"))
                    }
                    .glassButtonStyle()
                    .buttonBorderShape(.circle)
                    .accessibilityIdentifier("entityMonthMenu")
                }
            }
        }
        .alert(tr("تنبيه: الرعاية الصحية", "Health care warning"), isPresented: $healthWarning) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: {
            Text(tr("يوجد \(Num.format(healthLists?.irregular.count ?? 0)) مبلغ لا يقبل القسمة على \(Num.format(3500))، والكشف لا يقبل الكسور. الأسماء في أعلى الصفحة.",
                    "\(healthLists?.irregular.count ?? 0) amounts are not divisible by 3,500. The names are at the top of the page."))
        }
        .sheet(isPresented: $showExport) {
            if loadError != nil { loadingState }
            else if let rows, let activeGroup { ReportExportSheet(group: activeGroup, rows: rows, fundRows: fundRows, foodRows: foodRows, healthLists: healthLists) }
            else { loadingState }
        }
        .fullScreenCover(isPresented: $showPreview) {
            if loadError == nil, let rows, let activeGroup {
                ReportPreviewSheet(group: activeGroup, rows: rows, fundRows: fundRows, foodRows: foodRows, healthLists: healthLists)
            } else {
                VStack {
                    loadingState
                    Button(tr("إغلاق", "Close")) { showPreview = false }.buttonStyle(.glass).padding()
                }
            }
        }
        .task(id: loadKey) {
            let container = SharedModel.container
            let requestedMonth = selectedMonth
            let requestedKey = loadKey
            if group.kind == .deductions { rows = nil; activeGroup = nil; loadError = nil }
            let group = ReportGroup(kind: group.kind, month: requestedMonth, title: group.title, count: group.count, total: group.total, byEntity: group.byEntity)
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try await ReportEngine(modelContainer: container).rows(for: group)
                }.value
                if group.kind == .payroll, HealthCareReport.applies(to: group.title) {
                    healthLists = try await Task.detached(priority: .userInitiated) {
                        try await ReportEngine(modelContainer: container).healthLists(month: group.month, title: group.title)
                    }.value
                    if let count = healthLists?.irregular.count, count > 0 { healthWarning = true }
                }
                if group.kind == .payroll, FundReport.applies(to: group.title) {
                    fundRows = try await Task.detached(priority: .userInitiated) {
                        try await ReportEngine(modelContainer: container).fundSummary(month: group.month, title: group.title)
                    }.value
                }
                guard !Task.isCancelled, selectedMonth == requestedMonth, loadKey == requestedKey else { return }
                activeGroup = group.kind == .deductions ? group.forMonth(requestedMonth, rows: loaded) : group
                rows = loaded
                // "تصدير" من الضغط المطوّل على بطاقة في الرئيسية: يفتح نافذة التصدير مباشرة.
                if UserDefaults.standard.bool(forKey: "homeExportReport") {
                    UserDefaults.standard.removeObject(forKey: "homeExportReport")
                    showExport = true
                }
                // اختبار المحاكي: -exportReport YES يكتب ملفي Excel و PDF ويفتح نافذة التصدير.
                if UserDefaults.standard.bool(forKey: "exportReport") {
                    let actual = activeGroup ?? group
                    var ok = (try? await ReportFiles.make(group: actual, rows: loaded)) != nil
                    // الكشوف الخاصة بشكلها المعتمد.
                    if let fundRows, (try? await FundReport.files(fundRows, month: group.month)) == nil { ok = false }
                    if let foodRows, (try? await FoodContractReport.files(foodRows, month: group.month)) == nil { ok = false }
                    if let healthLists, (try? await HealthCareReport.files(healthLists, month: group.month)) == nil { ok = false }
                    LaunchOptions.writeReport(ok ? "export=ok rows=\(loaded.count)" : "export=failed")
                    showExport = true
                }
            } catch {
                guard !Task.isCancelled, selectedMonth == requestedMonth, loadKey == requestedKey else { return }
                loadError = error.localizedDescription
                rows = []
            }
        }
    }

    private var previewButton: some View {
        ReportActionButton(title: tr("معاينة الجدول", "Preview table"), systemImage: ReportSymbols.preview) {
            showPreview = true
        }
        .accessibilityIdentifier("previewReport")
        .disabled(rows?.isEmpty != false || loadError != nil || activeGroup == nil)
        .overlay { if rows == nil && loadError == nil { ProgressView().allowsHitTesting(false) } }
    }

    private var loadingState: some View {
        Group {
            if let loadError {
                ContentUnavailableView(tr("تعذّر تجهيز الكشف", "Couldn't prepare the report"),
                                       systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else {
                ProgressView(tr("جارٍ تجهيز الكشف…", "Preparing the report…"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

}
