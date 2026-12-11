import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// يحفظ الدفتر كاملاً دفعة واحدة بعد الفحص، ويمنع استبداله أثناء النسخ أو الاسترجاع.
@MainActor enum SalaryTrustStore {
    static func load() throws -> SalaryTrust.Ledger { try SalaryTrust.decode(UserDefaults.standard.data(forKey: SalaryTrust.settingsKey) ?? Data()) }
    static func save(_ ledger: SalaryTrust.Ledger, expected: Data) throws {
        guard !ImportCenter.shared.isBusy else {
            throw SalaryTrust.invalid(tr("انتظر انتهاء الاستيراد قبل حفظ دفتر الأمانات.", "Wait for import to finish before saving the trust ledger."))
        }
        try persist(ledger, expected: expected)
    }
    /// يمتلك الاستيراد الموحّد القفل أثناء استبدال الدفتر المراجع؛ لا يؤخذ شهر من اسم الملف.
    static func replaceFromImport(_ incoming: SalaryTrust.Ledger, expected: Data) throws {
        guard ImportCenter.shared.isBusy else {
            throw SalaryTrust.invalid(tr("أعد مراجعة ملف الأمانات قبل الاستيراد.", "Review the trust spreadsheet again before importing."))
        }
        let replacement = try SalaryTrust.replacing(with: incoming, existing: SalaryTrust.decode(expected))
        try persist(replacement, expected: expected)
    }
    private static func persist(_ ledger: SalaryTrust.Ledger, expected: Data) throws {
        guard !BackupManager.shared.isWorking, !StaffImportState.shared.isImporting,
              (UserDefaults.standard.data(forKey: SalaryTrust.settingsKey) ?? Data()) == expected else {
            throw SalaryTrust.invalid(tr("تغيّرت البيانات أو توجد عملية جارية؛ أعد المحاولة.", "The data changed or another operation is running; try again."))
        }
        let data = try SalaryTrust.encode(ledger)
        UserDefaults.standard.set(data, forKey: SalaryTrust.settingsKey)
        BackupManager.shared.markChanged()
    }
}

extension SalaryTrustStore {
    static func addSavedCash(month: String) async throws -> Int {
        let period = MonthName.sortKey(month)
        guard period >= SalaryTrust.firstCashMonth else { return 0 }
        let expected = UserDefaults.standard.data(forKey: SalaryTrust.settingsKey) ?? Data()
        let container = SharedModel.container
        let query = FetchDescriptor<PayrollMonth>(predicate: #Predicate { $0.name == month })
        let before = try ModelContext(container).fetch(query)
        guard before.count == 1 else { throw SalaryTrust.invalid(tr("تحقّق من شهر الرواتب.", "Check the payroll month.")) }
        let stamp = before[0].importedAt
        let rows = try await TransferCashListEngine(modelContainer: container).trustRows(month: month)
        let after = try ModelContext(container).fetch(query)
        guard after.count == 1, after[0].importedAt == stamp else {
            throw SalaryTrust.invalid(tr("تغيّرت رواتب الشهر؛ أعد المحاولة.", "Payroll changed; try again."))
        }
        let old = try SalaryTrust.decode(expected)
        let ledger = try SalaryTrust.addingCash(rows, period: period, to: old)
        let count = ledger.entries.count - old.entries.count
        if count > 0 { try save(ledger, expected: expected) }
        return count
    }

    static func commitCash(_ ledger: SalaryTrust.Ledger, expected: Data) throws {
        guard ImportCenter.shared.isBusy else { throw SalaryTrust.invalid(tr("أعد استيراد الشهر.", "Retry the payroll import.")) }
        try persist(ledger, expected: expected)
    }
}

struct SalaryTrustView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Query private var payrollMonths: [PayrollMonth]
    @AppStorage(SalaryTrust.settingsKey) private var stored = Data()
    @State private var search = ""
    @State private var filterMonth = 0
    @State private var filterStatus: SalaryTrust.PaymentFilter
    @State private var reportRequest: SalaryTrustReportRequest?
    @State private var problem: String?
    @State private var preview: SalaryTrust.Ledger?
    @State private var previewBase = Data()
    @State private var showingPreview = false
    @State private var loading = false
    @State private var didLoadLedger = false
    @State private var ledger: SalaryTrust.Ledger?
    @State private var choosingReportMonth = false
    @State private var selectingEntries = false
    @State private var selectedIDs = Set<String>()
    nonisolated private struct FilterKey: Equatable, Sendable {
        let revision: UUID
        let month: Int
        let status: SalaryTrust.PaymentFilter
        let search: String
    }
    nonisolated private struct Results: Sendable {
        let visible: [SalaryTrust.Entry]
        let people: [SalaryTrust.Person]
        let remaining: Int64
    }
    @State private var revision = UUID()
    @State private var decodedData: Data?
    @State private var months: [Int] = []
    @State private var resultKey: FilterKey?
    @State private var results: Results?
    init(initialStatus: SalaryTrust.PaymentFilter = .all) {
        _filterStatus = State(initialValue: initialStatus)
    }
    var body: some View {
        let key = FilterKey(revision: revision, month: filterMonth, status: filterStatus, search: search)
        let current = decodedData == stored && key == resultKey ? results : nil
        let visible = current?.visible ?? []
        let people = current?.people ?? []
        List {
            if ledger != nil {
                Section {
                    VStack(spacing: 12) {
                        periodControls(months)
                        if let current { TrustBalanceCard(remaining: current.remaining,
                            detail: filterStatus == .all ? tr("حسب القيود المعروضة", "For the visible entries") : filterStatus.title)
                            .background(Color(uiColor: .secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous)) }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(people) { person in
                        Group {
                            if selectingEntries {
                                Button {
                                    if person.entryIDs.isSubset(of: selectedIDs) { selectedIDs.subtract(person.entryIDs) }
                                    else { selectedIDs.formUnion(person.entryIDs) }
                                } label: {
                                    HStack {
                                        Image(systemName: person.entryIDs.isSubset(of: selectedIDs) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(.teal)
                                        personRow(person)
                                    }
                                }.buttonStyle(.plain)
                            } else {
                                NavigationLink { SalaryTrustPersonView(personID: person.id, stored: $stored) } label: { personRow(person) }
                            }
                        }
                        .floatingContextMenu {
                            ContextAction(tr("معاينة المحدد PDF", "Preview selected PDF"), systemImage: "doc.richtext") {
                                let ids = selectedIDs.isDisjoint(with: person.entryIDs) ? person.entryIDs : selectedIDs
                                reportRequest = .init(entries: visible.filter { ids.contains($0.id) }, month: tr("القيود المحددة", "Selected entries"),
                                    status: filterStatus.title, query: search, ledgerData: stored, preview: true)
                            }
                        }
                    }
                    if current == nil { ProgressView() }
                    else if people.isEmpty {
                        Text(ledger?.entries.isEmpty == true ? tr("دفتر الأمانات فارغ.", "The trust ledger is empty.") : tr("لا توجد قيود تطابق البحث والفلاتر.", "No matching entries."))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    HStack { Text(tr("المنتسبون", "People")); Spacer(); Text(Num.format(people.count)) }
                }
            } else if didLoadLedger { Text(tr("تعذّر قراءة دفتر الأمانات.", "Could not read the trust ledger.")).foregroundStyle(.red) }
            else { ProgressView() }
        }
        .task(id: stored) {
            let data = stored
            ledger = nil
            didLoadLedger = false
            selectedIDs.removeAll()
            let (loaded, periods) = await Task.detached(priority: .userInitiated) {
                let loaded = try? SalaryTrust.decode(data)
                return (loaded, Set((loaded?.entries ?? []).map { $0.year * 100 + $0.month }).sorted(by: >))
            }.value
            guard !Task.isCancelled, data == stored else { return }
            months = periods
            if filterMonth != 0 && !periods.contains(filterMonth) { filterMonth = 0 }
            ledger = loaded
            decodedData = data
            revision = UUID()
            didLoadLedger = true
        }
        .task(id: key) {
            guard let ledger, decodedData == stored else { return }
            let worker = Task.detached(priority: .userInitiated) {
                let visible = try SalaryTrust.filtered(ledger.entries, month: key.month, status: key.status,
                                                       search: key.search, check: Task.checkCancellation)
                try Task.checkCancellation()
                let people = SalaryTrust.people(visible)
                try Task.checkCancellation()
                return Results(visible: visible, people: people, remaining: SalaryTrust.outstanding(visible))
            }
            let value = await withTaskCancellationHandler { try? await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let value else { return }
            results = value
            resultKey = key
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: tr("بحث باسم المنتسب", "Search by name"))
        .confirmationDialog(tr("اختر شهر الكشف", "Choose a statement month"), isPresented: $choosingReportMonth, titleVisibility: .visible) {
            ForEach(months, id: \.self) { month in Button(SalaryTrust.monthLabel(month)) { monthlyReport(month) } }
        }
        .navigationTitle(tr("أمانات الرواتب", "Salary trust"))
        .onChange(of: filterMonth) { _, _ in selectedIDs.removeAll() }
        .onChange(of: filterStatus) { _, _ in selectedIDs.removeAll() }
        .onChange(of: search) { _, _ in selectedIDs.removeAll() }
        .sheet(item: $reportRequest) { request in
            if request.preview { SalaryTrustPreviewSheet(request: request) }
            else { SalaryTrustExportSheet(request: request) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker(tr("حالة الصرف", "Payment status"), selection: $filterStatus) {
                        ForEach(SalaryTrust.PaymentFilter.allCases) { status in Text(status.title).tag(status) }
                    }
                    if filterMonth != 0 || filterStatus != .all {
                        Button(tr("مسح الفلاتر", "Clear filters"), systemImage: "xmark.circle") { filterMonth = 0; filterStatus = .all }
                    }
                } label: {
                    Image(systemName: filterMonth != 0 || filterStatus != .all ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(tr("فلترة حالة الصرف", "Filter payment status"))
                Menu {
                    Button(tr("استيراد أو تحديث ملف الأمانات", "Import or update trust spreadsheet"), systemImage: "square.and.arrow.down") { pickOpening() }
                        .disabled(loading)
                    Menu(tr("إضافة كاش شهر محفوظ", "Add cash from saved payroll")) {
                        ForEach(payrollMonths.filter { $0.employeeCount > 0 && MonthName.sortKey($0.name) >= SalaryTrust.firstCashMonth }
                            .sorted { MonthName.sortKey($0.name) > MonthName.sortKey($1.name) }) { month in
                            Button(month.name) {
                                let name = month.name
                                Task {
                                    loading = true
                                    defer { loading = false }
                                    do {
                                        let added = try await SalaryTrustStore.addSavedCash(month: name)
                                        problem = tr("عدد قيود الكاش الجديدة: \(Num.format(added))", "New cash entries: \(added)")
                                    } catch { problem = error.localizedDescription }
                                }
                            }
                        }
                    }.disabled(loading || !payrollMonths.contains { $0.employeeCount > 0 && MonthName.sortKey($0.name) >= SalaryTrust.firstCashMonth })
                    Divider()
                    Button(tr("معاينة الكشف", "Preview report"), systemImage: "doc.text.magnifyingglass") { prepareReport(visible, preview: true) }.disabled(visible.isEmpty)
                    Button(tr("تصدير كل الأمانات إلى Excel", "Export all trusts to Excel"), systemImage: "tablecells") {
                        guard let ledger else { return }
                        reportRequest = .init(entries: SalaryTrust.filtered(ledger.entries, month: 0, status: .all, search: ""), month: tr("كل الأشهر", "All months"), status: SalaryTrust.PaymentFilter.all.title, query: "", ledgerData: stored, preview: false, fullExcel: true, bookTitles: Dictionary(uniqueKeysWithValues: OfficialBookStore.shared.books.map { ($0.id, $0.title) }))
                    }.disabled(ledger?.entries.isEmpty != false)
                    Button(tr("تصدير الكشف", "Export report"), systemImage: "square.and.arrow.up") { prepareReport(visible, preview: false) }.disabled(visible.isEmpty)
                    Button(selectingEntries ? tr("إلغاء التحديد", "Cancel selection") : tr("تحديد للمعاينة", "Select for preview"), systemImage: selectingEntries ? "xmark.circle" : "checkmark.circle") {
                        selectingEntries.toggle(); selectedIDs.removeAll()
                    }.disabled(ledger?.entries.isEmpty != false)
                } label: { Image(systemName: "ellipsis").rotationEffect(.degrees(90)) }
                .accessibilityLabel(tr("خيارات الأمانات", "Trust options"))
            }
        }
        .alert(tr("اعتماد ملف الأمانات", "Confirm trust spreadsheet"), isPresented: $showingPreview) {
            Button(tr("استيراد", "Import")) {
                guard let preview else { return }
                do {
                    try SalaryTrustStore.save(preview, expected: previewBase)
                    selectedIDs.removeAll(); selectingEntries = false
                } catch { problem = error.localizedDescription }
                self.preview = nil
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) { preview = nil }
        } message: {
            if let preview {

                Text(tr("بعد الاستيراد يحتوي الدفتر على \(Num.format(preview.entries.count)) قيد. تُحفظ قيود الكاش والصرف والتعديلات المحلية.", "After import the ledger contains \(preview.entries.count) entries. Cash entries, payments and local edits are preserved."))
            }
        }
        .alert(tr("أمانات الرواتب", "Salary trust"), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) { problem = nil }
        } message: { Text(problem ?? "") }
    }
    private func periodControls(_ months: [Int]) -> some View {
        let period = filterMonth == 0 ? tr("كل الأشهر", "All months") : SalaryTrust.monthLabel(filterMonth)
        return HStack(spacing: 0) {
            Menu {
                Picker(tr("الشهر", "Month"), selection: $filterMonth) {
                    Text(tr("كل الأشهر", "All months")).tag(0)
                    ForEach(months, id: \.self) { Text(SalaryTrust.monthLabel($0)).tag($0) }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(period)
                    Image(systemName: "chevron.down").font(.caption2).accessibilityHidden(true)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(colorScheme == .dark ? Color(uiColor: .systemGray2) : .white, in: Capsule())
                .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .accessibilityLabel(tr("اختيار الشهر", "Choose month"))
            .accessibilityValue(period)

            Button {
                if filterMonth == 0 { choosingReportMonth = true } else { monthlyReport(filterMonth) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text").font(.subheadline).accessibilityHidden(true)
                    Text(tr("كشف شهري", "Monthly statement"))
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(months.isEmpty)
            .foregroundStyle(months.isEmpty ? .secondary : .primary)
        }
        .font(.callout.weight(.medium))
        .multilineTextAlignment(.center)
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .padding(3)
        .background(Color(uiColor: .systemGray5), in: Capsule())
    }

    private func monthlyReport(_ month: Int) {
        reportRequest = .init(entries: [], month: SalaryTrust.monthLabel(month), status: "", query: "", ledgerData: stored, preview: true, monthlyPeriod: month)
    }

    private func personRow(_ person: SalaryTrust.Person) -> some View {
        let entry = person.entries.first
        let identity = [entry?.rank, entry?.workplace].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let pendingOnly = person.entries.allSatisfy(\.reviewPending)
        return TrustLedgerRow(title: person.name, subtitle: identity,
            value: pendingOnly ? "—" : Money.format(Double(person.remaining)),
            caption: pendingOnly ? tr("للمراجعة", "For review") : tr("متبقٍ", "Outstanding"),
            needsReview: person.entries.contains(where: \.reviewPending))
    }

    private func prepareReport(_ visible: [SalaryTrust.Entry], preview: Bool) {
        guard !visible.isEmpty else { return }
        let month = filterMonth == 0 ? tr("كل الأشهر", "All months") : SalaryTrust.monthLabel(filterMonth)
        reportRequest = SalaryTrustReportRequest(entries: visible, month: month, status: filterStatus.title,
            query: search.trimmingCharacters(in: .whitespacesAndNewlines), ledgerData: stored, preview: preview)
    }
    private func pickOpening() {
        FilePicker.present(types: [UTType(filenameExtension: "xlsx") ?? .data], multiple: false) { urls in
            guard let file = urls.first else { return }
            loading = true; previewBase = stored
            Task {
                defer { loading = false; ImportCenter.removeCopy(file) }
                do {
                    let existing = try SalaryTrust.decode(previewBase)
                    let incoming = try await Task.detached(priority: .userInitiated) { try SalaryTrustSpreadsheet.read(file) }.value
                    preview = try SalaryTrust.replacing(with: incoming, existing: existing)
                    showingPreview = true
                } catch { problem = error.localizedDescription }
            }
        }
    }
}

private struct TrustBalanceCard: View {
    let remaining: Int64
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(tr("المتبقي المؤكد", "Confirmed outstanding")).font(.subheadline)
            Text(Money.format(Double(remaining)))
                .font(.title.bold()).monospacedDigit().privacySensitive()
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.teal.opacity(0.13))
        .accessibilityElement(children: .combine)
    }
}

private struct TrustLedgerRow: View {
    let title: String
    let subtitle: String
    let value: String
    var caption: String? = nil
    var needsReview = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                Text(value).font(.body.weight(.semibold)).monospacedDigit()
                if caption != nil || needsReview {
                    HStack(spacing: 4) {
                        if needsReview { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).accessibilityLabel(tr("توجد قيود للمراجعة", "Contains entries for review")) }
                        if let caption { Text(caption) }
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(.vertical, 4).contentShape(Rectangle()).privacySensitive().accessibilityElement(children: .combine)
    }
}

/// كل الأشهر تظهر عند فتح الاسم حتى لو كانت قائمة الأسماء مفلترة بشهر أو حالة.
struct SalaryTrustPersonView: View {
    let personID: String
    @Binding var stored: Data
    @State private var reportMonths = Set<String>()
    @State private var selectingPDF = false
    @State private var monthReport: SalaryTrustReportRequest?
    @State private var paying = false
    private var person: SalaryTrust.Person? {
        guard let ledger = try? SalaryTrust.decode(stored) else { return nil }
        return SalaryTrust.people(ledger.entries.filter { ArabicText.matchKey($0.name) == personID }).first
    }
    var body: some View {
        let current = person
        List {
            if let person = current {
                Section {
                    TrustBalanceCard(remaining: person.remaining,
                        detail: tr("المصروف المؤكد", "Confirmed paid") + " " + Money.format(Double(person.paid)))
                        .listRowInsets(EdgeInsets())
                    if person.reviewTotal > 0 {
                        Label(tr("للمراجعة", "For review") + " · " + Money.format(Double(person.reviewTotal)), systemImage: "exclamationmark.circle")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                }
                Section(tr("قيود المنتسب · كل الأشهر", "Entries · All months")) {
                    ForEach(person.entries) { entry in
                        Group {
                            if selectingPDF {
                                Button {
                                    if reportMonths.contains(entry.id) { reportMonths.remove(entry.id) } else { reportMonths.insert(entry.id) }
                                } label: {
                                    Label(SalaryTrust.monthLabel(entry.year * 100 + entry.month), systemImage: reportMonths.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                                }
                            } else {
                                NavigationLink {
                                    SalaryTrustEntryView(entry: entry, stored: $stored)
                                } label: {
                                    TrustLedgerRow(title: SalaryTrust.monthLabel(entry.year * 100 + entry.month),
                                        subtitle: SalaryTrust.paymentStatus(entry), value: Money.format(Double(entry.amount)),
                                        needsReview: entry.reviewPending)
                                }
                            }
                        }
                        .floatingContextMenu {
                            ContextAction(tr("معاينة المحدد PDF", "Preview selected PDF"), systemImage: "doc.richtext") {
                                let ids = reportMonths.contains(entry.id) ? reportMonths : [entry.id]
                                let entries = person.entries.filter { ids.contains($0.id) }
                                monthReport = .init(entries: entries, month: tr("الأشهر المحددة", "Selected months"),
                                    status: person.name, query: "", ledgerData: stored, preview: true)
                            }
                        }
                    }
                }
            } else {
                Text(tr("لا توجد قيود أمانات لهذا المنتسب.", "No trust entries for this employee."))
                    .foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let current, current.remaining > 0 && !selectingPDF {
                Button { paying = true } label: {
                    Label(tr("صرف من الأمانات", "Pay from trust"), systemImage: "banknote").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large).tint(.teal)
                    .padding(.horizontal).padding(.vertical, 6).background(.bar)
            }
        }
        .sheet(isPresented: $paying) {
            NavigationStack {
                List {
                    if let current { SalaryTrustMonthlyPayout(person: current, stored: $stored, onSaved: { paying = false }) }
                }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle(tr("تسجيل صرف", "Record payment"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { paying = false } } }
            }.presentationDragIndicator(.visible)
        }
        .sheet(item: $monthReport) { SalaryTrustPreviewSheet(request: $0) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if let current {
                        Text(tr("مجموع الأمانات", "Total deposits") + " · " + Money.format(Double(current.total)))
                    }
                    Button(selectingPDF ? tr("إلغاء تحديد الأشهر", "Cancel month selection") : tr("تحديد أشهر للتصدير PDF", "Select months for PDF")) {
                        selectingPDF.toggle(); reportMonths.removeAll()
                    }
                } label: { Image(systemName: "doc.richtext") }
                .accessibilityLabel(tr("تصدير أشهر المنتسب", "Export selected months"))
            }
        }
        .navigationTitle(current?.name ?? tr("أمانات المنتسب", "Person’s salary trust"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SalaryTrustEntryView: View {
    @State private var entry: SalaryTrust.Entry
    @Binding var stored: Data
    @Environment(\.dismiss) private var dismiss
    @State private var archive = OfficialBookStore.shared
    @State private var amount = ""
    @State private var bookNumber = ""
    @State private var paymentNote = ""
    @State private var entryNote = ""
    @State private var paymentToReview: Int64?
    @State private var confirmDelete = false
    @State private var confirmPaid = false
    @State private var caseStatus = ""
    @State private var date = Date()
    @State private var hasBookDate = false
    @State private var editPayment: SalaryTrust.Payment?
    @State private var problem: String?
    init(entry: SalaryTrust.Entry, stored: Binding<Data>) {
        _entry = State(initialValue: entry)
        _stored = stored
    }
    var body: some View {
        Form {
            Section {
                LabeledContent(tr("الاسم", "Name"), value: entry.name).privacySensitive()
                LabeledContent(tr("الرتبة", "Rank"), value: entry.rank.orDash)
                LabeledContent(tr("محل العمل", "Workplace"), value: entry.workplace.orDash)
                LabeledContent(tr("حالة الصرف", "Payment status"), value: SalaryTrust.paymentStatus(entry))
                LabeledContent(tr("تاريخ الصرف المستورد", "Imported payment date"), value: (entry.importedPaymentDate ?? "").orDash)
                LabeledContent(tr("الشهر", "Month"), value: "\(entry.month)/\(entry.year)")
                LabeledContent(tr("المبلغ", "Amount"), value: Money.format(Double(entry.amount)))
                if !entry.reviewPending { LabeledContent(tr("المتبقي", "Remaining"), value: Money.format(Double(entry.remaining))) }
                 if !entry.importedStatus.isEmpty { LabeledContent(tr("حالة الملف الأصلي", "Original file status"), value: entry.importedStatus) }
            }
            Section(tr("الحالة وملاحظات القيد", "Status and entry notes")) {
                TextField(tr("الحالة", "Status"), text: $caseStatus, axis: .vertical).privacySensitive()
                TextField(tr("أضف ملاحظات", "Add notes"), text: $entryNote, axis: .vertical).privacySensitive()
                Button(tr("حفظ الحالة والملاحظات", "Save status and notes")) { change { $0.caseStatus = caseStatus; $0.note = entryNote } }
            }
            if !(entry.bookIds ?? []).isEmpty {
                Section(tr("كتب الصرف المرتبطة", "Linked payment documents")) {
                    ForEach(entry.bookIds ?? [], id: \.self) { rawID in
                        if let uuid = UUID(uuidString: rawID), let book = archive.books.first(where: { $0.id == uuid }) {
                            NavigationLink { OfficialBookDetailView(id: uuid) } label: { Text(book.title) }
                            Button(tr("إزالة ارتباط الكتاب", "Unlink document"), role: .destructive) {
                                change { $0.bookIds = ($0.bookIds ?? []).filter { UUID(uuidString: $0) != uuid } }
                            }
                        } else { Text(tr("كتاب مرتبط غير موجود؛ راجع الأرشيف.", "A linked document is missing; check the archive.")).foregroundStyle(.red) }
                    }
                }
            }
            if entry.reviewPending {
                Section {
                    Text(tr("هذا السجل مستبعد من الرصيد حتى تحدد حالته.", "This entry is excluded from the balance until reviewed."))
                    Button(tr("اعتمادها غير مصروفة", "Mark outstanding")) { resolve(paid: false) }
                    Button(tr("اعتمادها مصروفة بالكامل", "Mark fully paid"), role: .destructive) { confirmPaid = true }
                }
            } else {
                if !entry.payments.isEmpty {
                    Section(tr("دفعات الصرف", "Payments")) {
                        ForEach(entry.payments) { p in
                            VStack(alignment: .leading) {
                                Text(([Money.format(Double(p.amount)), p.bookNumber, p.bookDate].filter { !$0.isEmpty }).joined(separator: " · "))
                                Button(tr("تعديل بيانات الكتاب", "Edit document details")) { editPayment = p }.font(.caption)
                                if !p.note.isEmpty { Text(p.note).font(.caption).privacySensitive() }
                            }
                        }
                    }
                }
                if entry.remaining > 0 {
                    Section(tr("تسجيل صرف", "Record payment")) {
                        TextField(tr("المبلغ", "Amount"), text: $amount).keyboardType(.numberPad)
                        TextField(tr("رقم الكتاب (اختياري)", "Book number (optional)"), text: $bookNumber)
                        Toggle(tr("إضافة تاريخ الكتاب (اختياري)", "Add book date (optional)"), isOn: $hasBookDate)
                        if hasBookDate { DatePicker(tr("تاريخ الكتاب", "Book date"), selection: $date, displayedComponents: .date).environment(\.timeZone, TimeZone(identifier: "Asia/Baghdad") ?? .current) }
                        TextField(tr("ملاحظات الصرف (اختياري)", "Payment notes (optional)"), text: $paymentNote, axis: .vertical)
                        Button(tr("مراجعة الصرف", "Review payout")) { reviewPayment() }
                    }
                }
            }
            Section {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label(tr("حذف القيد", "Delete entry"), systemImage: "trash")
                }
            }
        }
        .onAppear { entryNote = entry.note; caseStatus = entry.caseStatus }
        .sheet(item: $editPayment) { payment in
            SalaryTrustPaymentEditor(payment: payment) { updated in
                let expected = stored
                var ledger = try SalaryTrust.decode(expected)
                guard let index = ledger.entries.firstIndex(where: { $0.id == entry.id }), ledger.entries[index] == entry,
                      let paymentIndex = ledger.entries[index].payments.firstIndex(where: { $0.id == payment.id }),
                      ledger.entries[index].payments[paymentIndex] == payment else {
                    throw SalaryTrust.invalid(tr("تغيّرت الدفعة؛ أعد فتح القيد.", "The payment changed; reopen the entry."))
                }
                ledger.entries[index].payments[paymentIndex] = updated
                ledger.entries[index].locallyManaged = true
                try SalaryTrustStore.save(ledger, expected: expected)
                entry = ledger.entries[index]
            }
        }
        .navigationTitle(tr("تفاصيل الأمانة", "Trust details"))
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("إغلاق", "Close")) { dismiss() } } }
        .alert(tr("مراجعة الصرف", "Review payout"), isPresented: Binding(
            get: { paymentToReview != nil }, set: { if !$0 { paymentToReview = nil } }), presenting: paymentToReview) { value in
            Button(tr("تأكيد الصرف", "Confirm payout")) { savePayment(value) }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        } message: { value in
            Text(entry.name + " · " + SalaryTrust.monthLabel(entry.year * 100 + entry.month) + "\n" + Money.format(Double(value)))
        }
        .alert(tr("حذف قيد الأمانة؟", "Delete this trust entry?"), isPresented: $confirmDelete) {
            Button(tr("حذف القيد", "Delete entry"), role: .destructive) {
                do {
                    let expected = stored
                    var ledger = try SalaryTrust.decode(expected)
                    guard let index = ledger.entries.firstIndex(of: entry) else {
                        throw SalaryTrust.invalid(tr("تغيّر القيد. أعد فتح الأمانات.", "The entry changed. Reopen the trust ledger."))
                    }
                    ledger.entries.remove(at: index)
                    try SalaryTrustStore.save(ledger, expected: expected)
                    dismiss()
                } catch { problem = error.localizedDescription }
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text([entry.name, SalaryTrust.monthLabel(entry.year * 100 + entry.month), Money.format(Double(entry.amount)),
                  tr("يُحذف قيد هذا الشهر مع دفعاته المسجّلة.", "This month's entry and its recorded payments will be deleted.")].joined(separator: "\n"))
        }
        .alert(tr("تأكيد الصرف الكامل", "Confirm full payment"), isPresented: $confirmPaid) {
            Button(tr("تأكيد", "Confirm"), role: .destructive) { resolve(paid: true) }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        } message: { Text(tr("هل تؤكد أن مبلغ الأمانة صُرف بالكامل؟", "Confirm that the entire trust amount was paid?")) }
        .alert(tr("تحقق من البيانات", "Check data"), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button(tr("حسناً", "OK"), role: .cancel) {} } message: { Text(problem ?? "") }
    }
    private func change(_ body: (inout SalaryTrust.Entry) throws -> Void) {
        do {
            let expected = stored; var ledger = try SalaryTrust.decode(expected)
            guard let index = ledger.entries.firstIndex(where: { $0.id == entry.id }), ledger.entries[index] == entry else { throw SalaryTrust.invalid(tr("تغيّر السجل؛ أعد فتحه.", "The entry changed; reopen it.")) }
            try body(&ledger.entries[index]); ledger.entries[index].locallyManaged = true; try SalaryTrustStore.save(ledger, expected: expected); dismiss()
        } catch { problem = error.localizedDescription }
    }
    private func resolve(paid: Bool) { change { $0.reviewPending = false; $0.legacyPaid = paid; $0.caseStatus = caseStatus; $0.note = entryNote } }
    private func reviewPayment() {
        guard let number = ArabicText.number(from: amount), number.isFinite, number > 0, number.rounded() == number,
              number <= Double(entry.remaining) else {
            problem = tr("أدخل مبلغاً لا يتجاوز المتبقي.", "Enter an amount no greater than the balance."); return
        }
        paymentToReview = Int64(number)
    }
    private func savePayment(_ value: Int64) {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Baghdad") ?? .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let stamp = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        change { $0.caseStatus = caseStatus; $0.note = entryNote; $0.payments.append(.init(id: UUID().uuidString, amount: value, bookNumber: bookNumber.trimmingCharacters(in: .whitespacesAndNewlines), bookDate: hasBookDate ? stamp : "", note: paymentNote.trimmingCharacters(in: .whitespacesAndNewlines))) }
    }
}


/// تعديل بيانات الكتاب والملاحظة دون تغيير مبلغ الدفعة.
private struct SalaryTrustPaymentEditor: View {
    let payment: SalaryTrust.Payment
    let save: (SalaryTrust.Payment) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var number: String
    @State private var note: String
    @State private var hasDate: Bool
    @State private var date: Date
    @State private var error: String?
    init(payment: SalaryTrust.Payment, save: @escaping (SalaryTrust.Payment) throws -> Void) {
        self.payment = payment; self.save = save
        _number = State(initialValue: payment.bookNumber)
        _note = State(initialValue: payment.note)
        _hasDate = State(initialValue: !payment.bookDate.isEmpty)
        let formatter = DateFormatter(); formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(identifier: "Asia/Baghdad")
        formatter.dateFormat = "yyyy-MM-dd"
        _date = State(initialValue: formatter.date(from: payment.bookDate) ?? Date())
    }
    var body: some View {
        NavigationStack {
            Form {
                LabeledContent(tr("مبلغ الصرف", "Payment"), value: Money.format(Double(payment.amount)))
                TextField(tr("رقم الكتاب (اختياري)", "Book number (optional)"), text: $number)
                Toggle(tr("إضافة تاريخ الكتاب (اختياري)", "Add book date (optional)"), isOn: $hasDate)
                if hasDate { DatePicker(tr("تاريخ الكتاب", "Book date"), selection: $date, displayedComponents: .date).environment(\.timeZone, TimeZone(identifier: "Asia/Baghdad") ?? .current) }
                TextField(tr("ملاحظات الصرف (اختياري)", "Payment notes (optional)"), text: $note, axis: .vertical)
            }
            .navigationTitle(tr("بيانات كتاب الصرف", "Payment document details"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("حفظ", "Save")) { persist() } }
            }
            .alert(tr("تعذّر الحفظ", "Could not save"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(tr("حسناً", "OK"), role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    private func persist() {
        var updated = payment
        updated.bookNumber = number.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Baghdad") ?? .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        updated.bookDate = hasDate ? String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0) : ""
        do { try save(updated); dismiss() } catch { self.error = error.localizedDescription }
    }
}
