import SwiftUI
import SwiftData
import UIKit

/// شخص في البحث الموحّد: راتبه في آخر شهر (إن وُجد) وسجله في الملاك (إن وُجد)،
/// مربوطان بالاسم بعد توحيد الهمزات وحذف المسافات.
/// البطاقة تُرسم من قيم جاهزة (تُحسب في الخلفية)، والكائنات نفسها تُجلب فقط عند فتح صفحة الشخص.
struct UnifiedPerson: Hashable, Identifiable {
    let hit: UnifiedHit

    var id: String { hit.key }
    var name: String { hit.name }
    var subtitle: String { hit.subtitle }
    var hasPayroll: Bool { hit.employeeID != nil }
    var hasStaff: Bool { hit.staffID != nil }
    var hasTrust: Bool { hit.trust != nil }

    @MainActor var employee: Employee? {
        hit.employeeID.flatMap { SharedModel.container.mainContext.model(for: $0) as? Employee }
    }
    @MainActor var staff: StaffMember? {
        hit.staffID.flatMap { SharedModel.container.mainContext.model(for: $0) as? StaffMember }
    }
}

enum UnifiedScope: String, CaseIterable, Identifiable {
    case all, payroll, staff
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: tr("الكل", "All")
        case .payroll: tr("الرواتب", "Payroll")
        case .staff: tr("الملاك", "Staff")
        }
    }
}

/// آخر عمليات البحث (الأشخاص الذين فُتحت صفحاتهم).
enum RecentSearches {
    struct Item: Codable, Hashable {
        var text: String
        var inPayroll: Bool
        var inStaff: Bool
    }

    static let key = "unifiedRecentSearches"

    static var items: [Item] {
        decode(UserDefaults.standard.data(forKey: key) ?? Data())
    }

    static func decode(_ data: Data) -> [Item] {
        data.isEmpty ? [] : (try? JSONDecoder().decode([Item].self, from: data)) ?? []
    }

    static func add(_ item: Item) {
        var list = items.filter { $0.text != item.text }
        list.insert(item, at: 0)
        if let data = try? JSONEncoder().encode(Array(list.prefix(8))) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    static func remove(_ text: String) {
        let list = items.filter { $0.text != text }
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }
}

private struct UnifiedSearchControls: ViewModifier {
    @Binding var query: String
    @FocusState private var focused: Bool
    @State private var opened = false
    @State private var fieldID = UUID()

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            content
                .toolbar(.hidden, for: .navigationBar)
                .scrollContentBackground(.hidden)
                .safeAreaInset(edge: .bottom, spacing: 0) { searchBar }
                .task {
                    guard !opened else { return }
                    opened = true
                    if query.isEmpty && ShortcutRouter.shared.pendingSearch == nil { focused = true }
                }
                .onDisappear {
                    // Recreate the input on return so UIKit does not restore a stale RTL scroll offset.
                    focused = false
                    fieldID = UUID()
                }
        } else {
            content.searchable(text: $query, prompt: Text(tr("ابحث في كل بيانات التطبيق", "Search all app data")))
        }
    }

    private var searchBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField(tr("بحث في محاسبي", "Search Mahasibi"), text: $query)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .id(fieldID)
                        .accessibilityIdentifier("unifiedSearchField")
                    if !query.isEmpty {
                        Button {
                            query = ""
                            focused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tr("مسح البحث", "Clear search"))
                    }
                }
                .padding(.leading, 18)
                .padding(.trailing, query.isEmpty ? 16 : 4)
                .frame(minHeight: 52)
                .glassEffect(.regular, in: Capsule())
                Button {
                    focused = false
                    AppRouter.shared.tab = .payroll
                } label: {
                    Image(systemName: "xmark").font(.headline).frame(width: 52, height: 52)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel(tr("إغلاق", "Close"))
                .accessibilityIdentifier("closeUnifiedSearch")
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - البحث الشامل

struct UnifiedSearchView: View {
    private static var initialSearch: String {
        LaunchOptions.startTab == "search" || !LaunchOptions.openFirst ? LaunchOptions.search : ""
    }

    @State private var search = Self.initialSearch
    @State private var appliedSearch = Self.initialSearch
    @AppStorage(SalaryTrust.settingsKey) private var trustData = Data()
    @State private var trustRevision = 0
    @State private var trustTarget: String?
    @State private var completingSearch = false
    @State private var backup = BackupManager.shared
    @AppStorage(ExecutionAccountStore.storageKey) private var accountData = Data()
    /// يتحدّث تلقائياً عند أي إضافة أو مسح (من أي شاشة).
    @AppStorage(RecentSearches.key) private var recentsData = Data()
    private var recents: [RecentSearches.Item] { RecentSearches.decode(recentsData) }
    @State private var importState = StaffImportState.shared
    @State private var bookStore = OfficialBookStore.shared
    @State private var router = ShortcutRouter.shared
    @State private var path: [UnifiedPerson] = []
    /// مشاركة تقرير الراتب من الضغط المطوّل على بطاقة النتيجة.
    @State private var salaryDocument: SalaryDocumentRequest?
    private let refundDraft = RefundDraft.shared
    @State private var refundTarget: RefundSearchTarget?
    @AppStorage("selectedMonth") private var selectedWorkMonth = ""
    @State private var quickPreview: ReportGroup?
    @State private var refundReviewMonth: String?
    @State private var preparingStaffReport = false
    @State private var staffReportError: String?
    @State private var people: [UnifiedPerson] = []
    @State private var smartResults = SmartSearchResults()
    @State private var loadedKey = ""
    @State private var recentResults: [(key: String, result: SmartSearchResults)] = []
    @State private var searchError: String?
    @State private var autopilot = AutoPilot.shared
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse), SortDescriptor(\PayrollMonth.importedAt, order: .reverse)])
    private var months: [PayrollMonth]

    /// يشمل البحث الصوتي: تُحذف النقطة وعلامات الترقيم التي يضيفها الإملاء.
    private var trimmed: String { ArabicText.cleanQuery(appliedSearch) }

    private var workMonth: PayrollMonth? { months.first { $0.name == selectedWorkMonth } ?? months.first }
    private func matchesTask(_ label: String, query: AutomaticSearchQuery) -> Bool {
        let name = AutomaticSearchQuery.normalize(label)
        return query.tokens.allSatisfy { name.contains($0) }
    }
    private var matchingReports: [WorkReport] {
        let query = AutomaticSearchQuery(trimmed)
        guard !query.isEmpty, query.digits == nil, trimmed.count >= 3 else { return [] }
        return WorkReport.statements.filter { $0 != .entities && $0 != .leavePayments && $0 != .bankCSV && matchesTask(tr("معاينة كشف ", "Preview report ") + $0.title, query: query) }
    }
    private var matchesRefund: Bool {
        let query = AutomaticSearchQuery(trimmed)
        guard !query.isEmpty, query.digits == nil, trimmed.count >= 3 else { return false }
        return matchesTask(tr("إعادة مبالغ دفعة إعادة المبالغ", "Refund batch"), query: query) && (refundDraft.month != nil || months.contains { $0.employeeCount > 0 })
    }
    @ViewBuilder private var workActions: some View {
        if let month = workMonth {
            ForEach(matchingReports) { report in
                if report == .accountZero {
                    NavigationLink { AccountZeroView(initialMonth: month.name) } label: { Label(report.title, systemImage: report.icon) }
                } else if report == .transferGroupAgencies {
                    NavigationLink { GroupedExecutionsView(initialMonth: month.name) } label: {
                        Label(report.title + " · " + month.name, systemImage: report.icon)
                    }
                } else if report == .contractGuarantee {
                    NavigationLink { ContractGuaranteeView(month: month) } label: { Label(report.title, systemImage: report.icon) }
                } else if report == .commandDeductions {
                    NavigationLink {
                        CommandDeductionReportView(month: month)
                    } label: {
                        Label(report.title + " · " + month.name, systemImage: ReportSymbols.preview)
                    }
                } else {
                    let group = report.group(month: month.name, summary: PayrollItems.decodeSummary(month.itemSummaryData) ?? [:])
                    Button { quickPreview = group } label: {
                        Label(report.title + " · " + month.name, systemImage: ReportSymbols.preview)
                    }.disabled(group == nil)
                }
            }
        }
        if matchesRefund {
            Button { refundReviewMonth = refundDraft.month ?? months.first(where: { $0.employeeCount > 0 })?.name } label: {
                Label(tr("إعادة المبالغ", "Refund batch"), systemImage: "arrow.uturn.backward.circle")
            }
        }
    }

    /// كل الأشهر من الأحدث: لكل شخص يُعرض آخر شهر يوجد فيه اسمه، والشهر يظهر في بطاقته
    /// ويُختار غيره من صفحة الشخص.
    private var queryKey: String {
        let revision = months.map { "\($0.name)@\($0.importedAt.timeIntervalSince1970)" }.joined(separator: ",")
        return "\(trimmed)|\(revision)|\(accountData.hashValue)|\(trustRevision)|\(backup.version)|\(importState.version)|\(bookStore.revision)|\(AppSettings.locale.identifier)"
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let month = refundDraft.month {
                    Button {
                        refundReviewMonth = month
                    } label: {
                        Label(tr("عرض الدفعة (\(Num.format(refundDraft.rows.count)))", "View batch (\(refundDraft.rows.count))"), systemImage: "tray.full")
                    }
                    .accessibilityIdentifier("viewSearchRefundBatch")
                }
                if !trimmed.isEmpty { workActions }
                if trimmed.isEmpty {
                    emptyState
                } else if loadedKey == queryKey, let searchError {
                    Section {
                        ContentUnavailableView(tr("تعذّر البحث", "Search failed"), systemImage: "magnifyingglass",
                                               description: Text(searchError))
                            .listRowBackground(Color.clear)
                    }
                } else if loadedKey != queryKey {
                    Section { ProgressView().frame(maxWidth: .infinity) }
                } else if loadedKey == queryKey && smartResults.isEmpty && !completingSearch {
                    if (workMonth == nil || matchingReports.isEmpty) && !matchesRefund {
                        Section { ContentUnavailableView.search(text: trimmed).listRowBackground(Color.clear) }
                    }
                } else {
                    if completingSearch {
                        Section { ProgressView(tr("جارٍ البحث في بقية الحقول…", "Searching remaining fields…")).font(.caption) }
                    }
                    ForEach([smartResults.trustError, smartResults.leaveError].compactMap { $0 }, id: \.self) { error in
                        Section { Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange) }
                    }
                    if !smartResults.leave.isEmpty {
                        Section(WorkReport.leavePayments.title) {
                            ForEach(smartResults.leave) { LeavePaymentLabel(row: $0) }
                        }
                    }
                    if !people.isEmpty {
                        Section {
                            ForEach(people) { person in
                                VStack(alignment: .leading, spacing: 10) {
                                    NavigationLink(value: person) {
                                        UnifiedCard(person: person, query: trimmed)
                                    }
                                    .accessibilityIdentifier("resultCard")
                                    .personMenu(person.name, month: person.hit.month ?? "") {
                                        if let id = person.hit.employeeID, let month = person.hit.month {
                                            let target = RefundSearchTarget(id: id, key: person.hit.key, month: month)
                                            ContextAction(target.isIn(refundDraft)
                                                ? tr("تعديل مبلغ الإعادة", "Edit refund amount")
                                                : tr("إضافة إلى دفعة إعادة المبالغ", "Add to refund batch"), systemImage: "plus.circle") {
                                                refundTarget = target
                                            }
                                            .disabled(refundDraft.working)
                                            .accessibilityIdentifier("searchRefundAction")
                                        }
                                        if person.hasTrust {
                                            ContextAction(tr("عرض الأمانات", "View salary trust"), systemImage: "tray.full") { trustTarget = person.hit.key }
                                        }
                                        if let employee = person.employee {
                                            SalaryDocumentActions(employee: employee) { salaryDocument = $0 }
                                        }
                                        if person.hasStaff {
                                            ReportShareMenu(title: tr("مشاركة تقرير الملاك", "Share staff report"),
                                                            pdf: { shareStaffReport(person.staff, format: .pdf) },
                                                            excel: { shareStaffReport(person.staff, format: .excel) })
                                            .disabled(preparingStaffReport)
                                        }
                                        ContextAction(tr("نسخ الاسم", "Copy name"), systemImage: "doc.on.doc") { copyToClipboard(person.name) }
                                    }
                                    if let summary = person.hit.trust {
                                        VStack(alignment: .leading) {
                                            Button { trustTarget = person.hit.key } label: {
                                                TrustSearchSummaryView(summary: summary)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityIdentifier("searchPersonTrust")
                                        }
                                        .accessibilityElement(children: .contain)
                                        .accessibilityIdentifier("searchTrustSummary")
                                    }
                                }
                            }
                        } header: {
                            if loadedKey == queryKey {
                                Text(tr("\(Num.format(people.count)) شخص", "\(Num.format(people.count)) people"))
                            } else {
                                ProgressView()
                            }
                        } footer: {
                            if people.count >= 100 { Text(tr("تظهر أول ١٠٠ نتيجة للأشخاص؛ أضف كلمات لتضييق البحث.", "Showing the first 100 people. Add words to narrow the search.")) }
                        }
                    }
                    Group {
                        if !smartResults.books.isEmpty {
                            Section(tr("الأرشيف", "Archive")) {
                                ForEach(smartResults.books) { book in
                                    NavigationLink {
                                        OfficialBookDetailView(id: book.id)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(book.title).font(.body.weight(.semibold))
                                            if let number = book.number {
                                                Text(tr("رقم الكتاب", "Document number") + " " + number).font(.caption)
                                            }
                                            Text("\(book.month) · \(tr("\(Num.format(book.pages)) صفحات", "\(book.pages) pages"))")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                        if !smartResults.groups.isEmpty {
                            Section(tr("جهات التنفيذ وبنود الرواتب", "Entities and payroll items")) {
                                ForEach(smartResults.groups) { group in
                                    NavigationLink {
                                        ReportDetailView(group: group)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(group.title).font(.body.weight(.semibold))
                                            Text("\(group.kind == .deductions ? tr("جهة تنفيذ", "Execution entity") : tr("بند راتب", "Payroll item")) · \(group.month) · \(Money.format(group.total))")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .accessibilityIdentifier("smartReportResult")
                                    .amountMenu(group.total)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button(tr("مشاركة PDF", "Share PDF"), systemImage: ReportSymbols.export) {
                                            QuickExporter.shared.sharePreview(group)
                                        }.tint(.teal).disabled(QuickExporter.shared.isWorking)
                                        Button(tr("معاينة", "Preview"), systemImage: ReportSymbols.preview) { quickPreview = group }.tint(.blue)
                                    }
                                }
                            }
                        }
                        if !smartResults.accounts.isEmpty {
                            Section(tr("حسابات جهات التنفيذ", "Execution accounts")) {
                                ForEach(smartResults.accounts) { account in
                                    NavigationLink {
                                        SmartAccountDetailView(account: account)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(account.entity).font(.body.weight(.semibold))
                                            Text(account.iban).accountMenu(account.iban).font(.caption.monospaced())
                                                .foregroundStyle(.secondary).privacySensitive()
                                        }
                                    }
                                    .accessibilityIdentifier("smartAccountResult")
                                }
                            }
                        }
                        if !smartResults.months.isEmpty {
                            Section(tr("الأشهر", "Months")) {
                                ForEach(smartResults.months, id: \.self) { month in
                                    Button {
                                        UserDefaults.standard.set(month, forKey: "selectedMonth")
                                        AppRouter.shared.tab = .payroll
                                    } label: {
                                        Label(month, systemImage: "calendar")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .accessibilityIdentifier("searchList")
            .scrollDismissesKeyboard(.immediately)
            .modifier(UnifiedSearchControls(query: $search))
            .onChange(of: trustData) { _, _ in trustRevision += 1 }
            .onSubmit(of: .search) { appliedSearch = search }
            .task(id: search) {
                if !search.isEmpty {
                    try? await Task.sleep(for: .milliseconds(search.count == 1 ? 120 : 65))
                    guard !Task.isCancelled else { return }
                }
                if appliedSearch != search { appliedSearch = search }
            }
            // البحث نفسه: يُحسب عند تغيّر النص أو الخيارات.
            .task(id: queryKey) {
                let key = queryKey
                guard !trimmed.isEmpty else {
                    people = []; smartResults = SmartSearchResults(); searchError = nil; completingSearch = false; loadedKey = key; return
                }
                if let recent = recentResults.first(where: { $0.key == key }) {
                    people = recent.result.people; smartResults = recent.result
                    searchError = nil; completingSearch = false; loadedKey = key
                    return
                }
                let started = Date()
                completingSearch = true
                do {
                    let found = try await SmartSearch.find(trimmed, months: months, accountData: accountData, trustData: trustData) { partial in
                        guard !Task.isCancelled, key == queryKey else { return }
                        smartResults = partial; people = partial.people; loadedKey = key; searchError = nil
                    }
                    guard !Task.isCancelled, key == queryKey else { return }
                    smartResults = found; people = found.people; searchError = nil
                    if found.trustError == nil && found.leaveError == nil {
                        recentResults.insert((key, found), at: 0)
                        if recentResults.count > 4 { recentResults.removeLast() }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, key == queryKey else { return }
                    people = []; smartResults = SmartSearchResults(); searchError = error.localizedDescription
                }
                completingSearch = false
                loadedKey = key
                PerfLog.record("search", since: started)
                if LaunchOptions.openPerson, path.isEmpty, let first = people.first { path = [first] }
            }
            .onChange(of: autopilot.openRequest) {
                if autopilot.openIndex < people.count { path = [people[autopilot.openIndex]] }
            }
            .onChange(of: autopilot.backRequest) { path = [] }
            .onChange(of: router.pendingSearch, initial: true) { _, name in
                guard let name else { return }
                router.pendingSearch = nil
                path = []
                search = name
                appliedSearch = name
            }
            .navigationTitle(tr("بحث", "Search"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $refundReviewMonth) { month in EmployeeRefundView(month: month) }
            .sheet(item: $refundTarget) { target in RefundSearchEntrySheet(target: target) }
            .fullScreenCover(item: $salaryDocument) { SalaryDocumentPreview(request: $0) }
            .fullScreenCover(item: $quickPreview) { ReportPreviewLoader(group: $0) }
            .alert(tr("تقرير الملاك", "Staff report"), isPresented: Binding(
                get: { staffReportError != nil }, set: { if !$0 { staffReportError = nil } })) {
                Button(tr("حسناً", "OK"), role: .cancel) {}
            } message: { Text(staffReportError ?? "") }
            .navigationDestination(for: UnifiedPerson.self) { person in
                Group {
                    if !person.hasPayroll && !person.hasStaff && person.hasTrust && !person.hit.hasDeduction {
                        SalaryTrustPersonView(personID: person.hit.key, stored: $trustData)
                    } else {
                        PersonFile(name: person.name, month: person.hit.month ?? "", preferStaff: LaunchOptions.personPart == "staff" && person.hasStaff)
                    }
                }
                    .onAppear {
                        RecentSearches.add(.init(text: person.name, inPayroll: person.hasPayroll, inStaff: person.hasStaff))
                    }
            }
            .navigationDestination(item: $trustTarget) { key in
                SalaryTrustPersonView(personID: key, stored: $trustData)
            }
        }
    }

    private func shareStaffReport(_ record: StaffMember?, format: ExportFormat) {
        guard let member = record else {
            staffReportError = tr("لم يعد سجل الملاك متاحاً.", "The staff record is no longer available.")
            return
        }
        guard !preparingStaffReport else { return }
        let data = StaffReportData(member)
        let logo = UIImage(named: "HomeLogo")?.pngData()
        preparingStaffReport = true
        Task {
            defer { preparingStaffReport = false }
            do {
                let url: URL
                if format == .pdf { url = try await StaffReport.make(data, logo: logo) }
                else {
                    url = try await ReportFiles.table(name: "تقرير الملاك - " + data.name, format: .excel) {
                        let rows = data.sections.flatMap { section in section.fields.map { [section.title, $0.label, $0.value] } }
                        return ReportSheet(header: data.name + " · " + data.subtitle, title: "تقرير الملاك · " + data.status,
                                           columns: [.init(title: "القسم", width: 26, kind: .text), .init(title: "الحقل", width: 30, kind: .text),
                                                     .init(title: "القيمة", width: 50, kind: .text)],
                                           rows: rows, amounts: Array(repeating: 0, count: rows.count), showTotal: false)
                    }
                }
                ActivityShare.present([url])
            } catch {
                staffReportError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !recents.isEmpty {
            Section {
                ForEach(recents, id: \.self) { item in
                    Button {
                        search = item.text
                        appliedSearch = item.text
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                            Text(Num.digits(item.text)).foregroundStyle(.primary).lineLimit(1)
                            Spacer()
                            if item.inPayroll { SourceTag(kind: .payroll) }
                            if item.inStaff { SourceTag(kind: .staff) }
                        }
                    }
                }
            } header: {
                HStack {
                    Text(tr("عمليات البحث الأخيرة", "Recent searches"))
                    Spacer()
                    Button(tr("مسح", "Clear")) {
                        RecentSearches.clear()
                    }
                    .font(.footnote)
                    .textCase(nil)
                }
            }
        } else {
            Section {
                ContentUnavailableView(
                    tr("ابحث في بيانات التطبيق", "Search app data"),
                    systemImage: "magnifyingglass",
                    description: Text(tr("ابحث بالاسم أو اسم الأم أو الرقم الإحصائي والموحد، أو ابحث عن أمانات وجهة تنفيذ وكتاب وحساب وبند راتب وشهر؛ يتعرف البحث على الحقول تلقائياً.",
                                         "Search names, mothers’ names, statistical or unified numbers, salary trust, entities, documents, accounts, payroll items or months. Fields are matched automatically."))
                )
                .listRowBackground(Color.clear)
            }
        }
    }
}

enum SourceKind { case payroll, staff }

private struct SmartAccountDetailView: View {
    let account: SavedExecutionAccount

    var body: some View {
        List {
            Section(tr("حساب جهة التنفيذ", "Execution account")) {
                LabeledContent(tr("الجهة", "Entity"), value: account.entity)
                LabeledContent("IBAN") {
                    Text(account.iban).accountMenu(account.iban).monospaced().textSelection(.enabled).privacySensitive()
                }
                if !account.branch.isEmpty { LabeledContent(tr("الفرع", "Branch"), value: account.branch) }
                if !account.swift.isEmpty { LabeledContent("SWIFT", value: account.swift) }
                Button(tr("نسخ IBAN", "Copy IBAN"), systemImage: "doc.on.doc") {
                    copyToClipboard(account.iban)
                }
            }
        }
        .navigationTitle(account.entity)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SourceTag: View {
    let kind: SourceKind

    var body: some View {
        let isPayroll = kind == .payroll
        Text(isPayroll ? tr("رواتب", "Payroll") : tr("ملاك", "Staff"))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(isPayroll ? Color.blue : Color.green)
            .background((isPayroll ? Color.blue : Color.green).opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - النتائج

/// نتيجة البحث كما تخرج من الخلفية: معرّفات فقط (آمنة للنقل بين الخيوط).
nonisolated struct UnifiedHit: Sendable, Hashable {
    let key: String
    let name: String
    let subtitle: String
    let employeeID: PersistentIdentifier?
    let staffID: PersistentIdentifier?
    /// ما تعرضه البطاقة.
    let month: String?
    let netSalary: Double?
    let staffStatus: String?
    var matchLabel: String? = nil
    var trust: SalaryTrustSearchSummary? = nil
    var hasDeduction = false
}

/// البحث الموحّد يعمل على سياق خاص في الخلفية حتى تبقى الكتابة والتمرير سلسة.
@ModelActor
actor UnifiedSearchActor {
    func find(_ search: String, mode: StaffSearchMode, scope: UnifiedScope, months: [String]) throws -> [UnifiedHit] {
        try UnifiedFinder.hits(search, mode: mode, scope: scope, months: months, context: modelContext)
    }
}

enum UnifiedFinder {
    /// يبحث في الخلفية، ثم يجلب الكائنات الناتجة (150 كحد أقصى) في سياق الواجهة.
    @MainActor
    static func find(_ search: String, mode: StaffSearchMode, scope: UnifiedScope, months: [String]) async throws -> [UnifiedPerson] {
        let container = SharedModel.container
        // استعلام محدود في الخلفية، وتُعاد النتائج الحديثة من الذاكرة.
        let hits = try await SearchIndex.shared.hits(search, mode: mode, scope: scope, months: months, container: container)
        try Task.checkCancellation()
        return hits.map(UnifiedPerson.init)
    }

    /// يبحث في الملاك وفي رواتب الأشهر المختارة، ويربط الطرفين بالاسم (بلا مسافات).
    static func hits(_ search: String, mode: StaffSearchMode, scope: UnifiedScope, months: [String], context: ModelContext) throws -> [UnifiedHit] {
        let tokens = tokens(search, mode: mode)
        guard !tokens.isEmpty else { return [] }
        let order = Dictionary(months.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })

        var staff: [StaffMember] = []
        var employees: [Employee] = []
        // عدّاد الملاك في الإعدادات قد يغيب بعد الاسترجاع؛ قاعدة البيانات هي المرجع.
        if scope != .payroll || mode != .name {
            var d = FetchDescriptor<StaffMember>(predicate: StaffResultsList.predicate(mode: mode, tokens: tokens), sortBy: [SortDescriptor(\.name)])
            d.fetchLimit = 200
            d.propertiesToFetch = [\.name, \.nameKey, \.motherKey, \.statNumber, \.unifiedNumber, \.rank, \.workplace, \.status]
            // نقرأ على دفعات حتى نجد النتائج، مع إبقاء جميع كلمات البحث معتبرة.
            while staff.count < 150 {
                try Task.checkCancellation()
                let page = try context.fetch(d)
                staff += page.filter { matches($0, tokens: tokens, mode: mode) }.prefix(150 - staff.count)
                if page.count < 200 { break }
                d.fetchOffset = (d.fetchOffset ?? 0) + page.count
            }
        }
        if scope != .staff, mode == .name, !months.isEmpty {
            // لكل شخص: أحدث شهر من الأشهر المختارة.
            var seen = Set<String>()
            for month in months {
                try Task.checkCancellation()
                for e in try EmployeeLookup.find(search, in: [month], context: context) where seen.insert(e.matchKey).inserted {
                    employees.append(e)
                    if employees.count >= 150 { break }
                }
                if employees.count >= 150 { break }
            }
        }

        struct Pair { var employee: Employee?; var staff: StaffMember? }
        var byKey: [String: Pair] = [:]
        var keys: [String] = []
        for s in staff {
            let key = s.nameKey.replacingOccurrences(of: " ", with: "")
            if byKey[key] == nil { keys.append(key); byKey[key] = Pair() }
            if byKey[key]!.staff == nil { byKey[key]!.staff = s }
        }
        for e in employees {
            let key = e.matchKey
            if byKey[key] == nil { keys.append(key); byKey[key] = Pair() }
            if byKey[key]!.employee == nil { byKey[key]!.employee = e }
        }
        // من وُجد في الملاك فقط: البحث عن راتبه بالاسم الكامل في الأشهر المختارة.
        let missingPay = keys.filter { byKey[$0]!.employee == nil }
        if !missingPay.isEmpty, !months.isEmpty {
            try Task.checkCancellation()
            var d = FetchDescriptor<Employee>(predicate: #Predicate { months.contains($0.month) && missingPay.contains($0.matchKey) })
            d.propertiesToFetch = [\.name, \.nameKey, \.matchKey, \.month, \.rank, \.workplace, \.netSalary]
            let found = try context.fetch(d).sorted { (order[$0.month] ?? .max) < (order[$1.month] ?? .max) }
            for e in found where byKey[e.matchKey] != nil && byKey[e.matchKey]!.employee == nil {
                byKey[e.matchKey]!.employee = e
            }
        }
        // ربط الأسماء الناقصة باستعلام واحد بدل استعلام منفصل لكل بطاقة.
        if !keys.isEmpty {
            try Task.checkCancellation()
            let names = keys.compactMap { key -> String? in
                guard byKey[key]!.staff == nil else { return nil }
                return byKey[key]!.employee?.nameKey
            }
            if !names.isEmpty {
                var d = FetchDescriptor<StaffMember>(predicate: #Predicate { names.contains($0.nameKey) }, sortBy: [SortDescriptor(\.name)])
                d.propertiesToFetch = [\.name, \.nameKey, \.rank, \.workplace, \.status]
                for s in try context.fetch(d) {
                    let key = ArabicText.matchKey(s.name)
                    if byKey[key] != nil, byKey[key]!.staff == nil { byKey[key]!.staff = s }
                }
            }
        }
        try Task.checkCancellation()

        return keys.compactMap { key -> UnifiedHit? in
            guard let pair = byKey[key] else { return nil }
            switch scope {
            case .all: break
            case .payroll: if pair.employee == nil { return nil }
            case .staff: if pair.staff == nil { return nil }
            }
            let name = pair.staff?.name ?? pair.employee?.name ?? ""
            let subtitle = pair.staff.map { [$0.rank, $0.workplace] } ?? pair.employee.map { [$0.rank, $0.workplace] } ?? []
            var hit = UnifiedHit(
                key: key, name: name,
                subtitle: subtitle.filter { !$0.isEmpty }.joined(separator: " · "),
                employeeID: pair.employee?.persistentModelID, staffID: pair.staff?.persistentModelID,
                month: pair.employee?.month, netSalary: pair.employee?.netSalary, staffStatus: pair.staff?.status
            )
            if mode == .mother, let member = pair.staff {
                hit.matchLabel = tr("تطابق اسم الأم · \(member.motherKey)", "Mother’s name match · \(member.motherKey)")
            }
            return hit
        }
        .sorted(by: preferredHit)
    }

    static func preferredHit(_ lhs: UnifiedHit, _ rhs: UnifiedHit) -> Bool {
        // من في الطرفين أولاً، ثم بالاسم.
        let l = (lhs.employeeID != nil ? 1 : 0) + (lhs.staffID != nil ? 1 : 0)
        let r = (rhs.employeeID != nil ? 1 : 0) + (rhs.staffID != nil ? 1 : 0)
        return l != r ? l > r : lhs.name < rhs.name
    }

    static func tokens(_ search: String, mode: StaffSearchMode) -> [String] {
        if mode == .statNumber || mode == .unifiedNumber {
            // الرقم بالصوت قد يُكتب بمسافات أو بأرقام هندية: تبقى الأرقام فقط.
            let t = ArabicText.latinDigits(search).filter(\.isNumber)
            return t.isEmpty ? [] : [t]
        }
        return ArabicText.normalize(ArabicText.cleanQuery(search)).split(separator: " ").map(String.init)
    }

    static func matches(_ m: StaffMember, tokens: [String], mode: StaffSearchMode) -> Bool {
        tokens.allSatisfy { t in
            switch mode {
            case .name: m.nameKey.contains(t)
            case .mother: m.motherKey.contains(t)
            case .statNumber: m.statNumber.contains(t)
            case .unifiedNumber: m.unifiedNumber.contains(t)
            }
        }
    }
}

/// بطاقة نتيجة: الاسم، وراتب آخر شهر، والحالة في الملاك.
struct UnifiedCard: View {
    let person: UnifiedPerson
    var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(highlightedName).font(.body.weight(.semibold)).layoutPriority(1)
                if let status = person.hit.staffStatus, !status.isEmpty {
                    StatusChip(status: status)
                }
            }
            if !person.subtitle.isEmpty { Text(person.subtitle).font(.subheadline).foregroundStyle(.secondary) }
            if let label = person.hit.matchLabel { Text(label).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
    }

    private var highlightedName: AttributedString {
        var name = AttributedString(person.name)
        for token in query.split(separator: " ") {
            if let range = name.range(of: String(token), options: [.diacriticInsensitive, .caseInsensitive]) {
                name[range].backgroundColor = Color.accentColor.opacity(0.14)
            }
        }
        return name
    }
}

// MARK: - صفحة الشخص الموحّدة

struct PersonFile: View {
    let name: String
    let key: String
    @State private var hasTrust = false
    @State private var trustFailure = false
    @LedgerStorage(LeaveRegister.key) private var leaveData = Data()
    @State private var leave: [LeavePayment] = []
    @AppStorage(SalaryTrust.settingsKey) private var trustData = Data()

    /// "staff" للملاك، وإلا اسم الشهر.
    private static let staffTag = "staff"

    @State private var deductionPerson: DeductionPerson?
    @State private var selection: String
    @State private var autopilot = AutoPilot.shared
    @State private var salaryDocument: SalaryDocumentRequest?
    @Query private var records: [Employee]
    @Query private var staffCandidates: [StaffMember]
    @State private var showConflicts = true
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse), SortDescriptor(\PayrollMonth.importedAt, order: .reverse)])
    private var months: [PayrollMonth]

    init(name: String, month: String, preferStaff: Bool = false) {
        self.name = name
        let key = ArabicText.matchKey(name)
        self.key = key
        // Match the payroll key even when the staff file spaces a compound name differently.
        let first = String(key.prefix(2))
        let spaced = first.map(String.init).joined(separator: " ")
        let end = first + "\u{10FFFF}"
        let spacedEnd = spaced + "\u{10FFFF}"
        _staffCandidates = Query(filter: #Predicate<StaffMember> {
            ($0.nameKey >= first && $0.nameKey < end) || ($0.nameKey >= spaced && $0.nameKey < spacedEnd)
        })
        _records = Query(filter: #Predicate<Employee> { $0.matchKey == key })
        _selection = State(initialValue: preferStaff ? Self.staffTag : month)
    }

    /// رواتب الشخص من الأحدث إلى الأقدم.
    private var sortedRecords: [Employee] {
        let order = Dictionary(months.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        return records.sorted { (order[$0.month] ?? .max) < (order[$1.month] ?? .max) }
    }

    private var selectedRecord: Employee? {
        let selected = records.filter { $0.month == selection }
        return selected.count == 1 ? selected.first : nil
    }

    var body: some View {
        let members = staffCandidates.filter { $0.nameKey.replacingOccurrences(of: " ", with: "") == key }
        let identity = ProfileIdentity(pay: sortedRecords.map { ($0.month, $0.details["الرقم الموحد"] ?? "") })
        let staff = members.count == 1 ? members.first : nil
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(name).font(.headline).accessibilityIdentifier("profileName")
                    if let number = identity.number, let month = identity.numberMonth {
                        LabeledContent(tr("الرقم الموحّد", "Unified number")) {
                            Text(verbatim: number).monospacedDigit().textSelection(.enabled)
                        }.accessibilityIdentifier("profileUnifiedNumber")
                        Text(tr("رواتب ", "Payroll ") + month).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(tr("لا يوجد رقم موحّد مؤكّد من الرواتب", "No confirmed payroll number")).font(.caption).foregroundStyle(.secondary)
                    }
                }.privacySensitive()
            }
            if !identity.notes.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showConflicts) {
                        ForEach(identity.notes.indices, id: \.self) { i in Text(identity.notes[i]).font(.subheadline) }
                    } label: {
                        Label(tr("عرض منفصل · تفاصيل التعارض", "Separate records · View conflicts"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
            }
            if selection == Self.staffTag {
                ForEach(members) { staff in
                    Section {
                        staffHeader(staff)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                    StaffSectionsContent(sections: staff.sections)
                }
            } else if identity.duplicates.contains(selection) {
                ForEach(records.filter { $0.month == selection }) { row in
                    Section(row.month) {
                        Text([row.name, row.rank, row.workplace, row.details["الرقم الموحد"] ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        if let net = row.netSalary { LabeledContent(tr("الصافي", "Net"), value: Money.format(net)).amountMenu(net) }
                    }
                }
            } else if let record = selectedRecord {
                Section {
                    PersonPayslip(employee: record, staff: staff)
                        .id(record.persistentModelID)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("personPayslip")
                        .appContextMenu(record.name, icon: "person.fill", detail: record.month) {
                            CopyAmount(record.netSalary)
                            SalaryDocumentActions(employee: record) { salaryDocument = $0 }
                            ContextAction(tr("كشف استقطاعات المنتسب", "Employee deduction statement"), systemImage: "list.bullet.rectangle") {
                                deductionPerson = DeductionPerson(key: record.matchKey, name: record.name, detail: "")
                            }
                            .accessibilityIdentifier("payslipDeductionAction")
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            Section {
                    NavigationLink {
                        EmployeeDeductionsView(initialPerson: DeductionPerson(key: key, name: name, detail: ""))
                    } label: { Label(tr("كشف استقطاعات المنتسب", "Employee deduction statement"), systemImage: "list.bullet.rectangle") }
            }
            if trustFailure { Text(tr("تعذّرت قراءة الأمانات", "Could not read trust entries")) }
            if hasTrust && !identity.duplicates.isEmpty {
                Section(tr("أمانات بالاسم فقط، دون جمع", "Trust entries by name only, without totals")) {
                    if let ledger = try? SalaryTrust.decode(trustData) {
                        ForEach(ledger.entries.filter { $0.cashDetached != true && ArabicText.matchKey($0.name) == key }) { entry in
                            LabeledContent(SalaryTrust.monthLabel(entry.year * 100 + entry.month),
                                           value: SalaryTrust.paymentStatus(entry) + " · " + Money.format(Double(entry.amount)))
                        }
                    } else {
                        Text(tr("تعذّرت قراءة الأمانات", "Could not read trust entries"))
                    }
                }
            } else if hasTrust {
                Section {
                    NavigationLink {
                        SalaryTrustPersonView(personID: key, stored: $trustData)
                    } label: { Label(tr("عرض أمانات الرواتب", "View salary trust"), systemImage: "tray.full") }
                }
            }
            if !leave.isEmpty {
                Section(tr("الإجازات المتراكمة", "Accumulated leave")) {
                    ForEach(leave) { LeavePaymentLabel(row: $0) }
                }
            }
        }
        .task(id: trustData) {
            do {
                let result = try await SalaryTrustSearch.shared.summaries(keys: [key], data: trustData)
                guard !Task.isCancelled else { return }
                hasTrust = result[key] != nil
                trustFailure = false
            } catch { if !Task.isCancelled { trustFailure = true; hasTrust = false } }
        }
        .task(id: leaveData) {
            let rows = try? await LeavePaymentSearch.shared.forPerson(key, data: leaveData)
            if !Task.isCancelled { leave = rows ?? [] }
        }
        .onChange(of: monthChoices, initial: true) {
            if selection != Self.staffTag && !monthChoices.contains(selection) {
                selection = monthChoices.first ?? Self.staffTag
            }
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, 4, for: .scrollContent)
        .navigationTitle(members.isEmpty && records.isEmpty ? name : (selection == Self.staffTag ? tr("الملاك", "Staff") : tr("قسيمة الراتب", "Payslip")))
        .navigationBarTitleDisplayMode(.inline)
        // الأشهر والملاك قائمة منسدلة بجانب العنوان، فتبدأ القسيمة من أعلى الصفحة.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !members.isEmpty || !sortedRecords.isEmpty { partMenu(staff: members.first) }
            }
        }
        .navigationDestination(item: $deductionPerson) { EmployeeDeductionsView(initialPerson: $0) }
        .fullScreenCover(item: $salaryDocument) { SalaryDocumentPreview(request: $0) }
        .onAppear {
            if LaunchOptions.share, LaunchOptions.openPerson, let record = selectedRecord {
                salaryDocument = .init(employee: record, kind: LaunchOptions.salaryDocumentKind)
            }
        }
        .onChange(of: sortedRecords.count, initial: true) {
            // اختبار المحاكي: -personPart months يفتح الشهر السابق.
            if LaunchOptions.personPart == "months", sortedRecords.count > 1, selection == sortedRecords[0].month {
                selection = sortedRecords[1].month
            }
        }
        .onChange(of: autopilot.partRequest) {
            let list = sortedRecords
            switch autopilot.part {
            case "months" where list.count > 1: selection = list[1].month
            case "salary" where !list.isEmpty: selection = list[0].month
            default: break
            }
        }
    }

    /// قائمة منسدلة: كل شهر له راتب للشخص (الأحدث أولاً)، ثم الملاك.
    private var monthChoices: [String] {
        var seen = Set<String>()
        return sortedRecords.map(\.month).filter { seen.insert($0).inserted }
    }

    private func partMenu(staff: StaffMember?) -> some View {
        Menu {
            Picker(tr("العرض", "Show"), selection: $selection) {
                ForEach(monthChoices, id: \.self) { month in
                    Label(month, systemImage: "calendar").tag(month)
                }
                if staff != nil {
                    Label(tr("الملاك", "Staff"), systemImage: "person.text.rectangle").tag(Self.staffTag)
                }
            }
        } label: {
            Image(systemName: selection == Self.staffTag ? "person.text.rectangle" : "calendar")
                .accessibilityLabel(tr("اختيار الشهر أو الملاك: \(selection == Self.staffTag ? tr("الملاك", "Staff") : selection)",
                                       "Choose month or staff: \(selection == Self.staffTag ? tr("الملاك", "Staff") : selection)"))
        }
        .glassButtonStyle()
        .buttonBorderShape(.circle)
        .accessibilityIdentifier("personPartPicker")
    }

    private func staffHeader(_ staff: StaffMember) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(staff.name).font(.title3.bold())
            let line = [staff.rank, staff.workplace].filter { !$0.isEmpty }.joined(separator: " · ")
            if !line.isEmpty { Text(line).font(.subheadline).foregroundStyle(.secondary) }
            if !staff.status.isEmpty { StatusChip(status: staff.status) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }

}

/// القسيمة الرسمية لشهر واحد (الاستقطاعات من نفس الشهر).
private struct PersonPayslip: View {
    let employee: Employee
    let staff: StaffMember?
    @Query private var deductions: [Deduction]

    init(employee: Employee, staff: StaffMember?) {
        self.employee = employee
        self.staff = staff
        let key = employee.matchKey
        let month = employee.month
        _deductions = Query(filter: #Predicate { $0.month == month && $0.matchKey == key }, sort: \Deduction.title)
    }

    var body: some View {
        PayslipDocument(style: .screen, employee: employee, staff: staff, deductions: deductions.filter { DeductionStatus.read($0.note, amount: $0.amount) == nil })
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
    }
}

/// استقطاعات الموظف في شهره.
struct PersonDeductionsSection: View {
    @Query private var deductions: [Deduction]

    init(employee: Employee) {
        let key = employee.matchKey
        let month = employee.month
        _deductions = Query(filter: #Predicate { $0.month == month && $0.matchKey == key }, sort: \Deduction.title)
    }

    var body: some View {
        Section(tr("الاستقطاعات", "Deductions")) {
            if deductions.isEmpty {
                Label(tr("لا توجد استقطاعات", "No deductions"), systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(deductions) { d in
                    LabeledContent {
                        Text(DeductionStatus.read(d.note, amount: d.amount) ?? Money.format(d.amount)).amountMenu(d.amount).monospacedDigit().foregroundStyle(.red)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(d.title.orDash)
                            if !d.note.isEmpty && DeductionStatus.read(d.note, amount: d.amount) == nil { Text(d.note).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                LabeledContent {
                    Text(Money.format(deductions.total)).amountMenu(deductions.total).bold().monospacedDigit().foregroundStyle(.red)
                } label: {
                    Text(tr("المجموع", "Total")).bold()
                }
            }
        }
    }
}

/// رواتب الشخص في كل الأشهر المحفوظة.
struct PersonMonthsSection: View {
    @Query private var records: [Employee]
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse), SortDescriptor(\PayrollMonth.importedAt, order: .reverse)])
    private var months: [PayrollMonth]

    init(matchKey: String) {
        _records = Query(filter: #Predicate { $0.matchKey == matchKey })
    }

    var body: some View {
        let order = Dictionary(months.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        let sorted = records.sorted { (order[$0.month] ?? .max) < (order[$1.month] ?? .max) }
        Section(tr("الرواتب حسب الشهر", "Salary by month")) {
            ForEach(sorted) { record in
                NavigationLink(value: record) {
                    LabeledContent(record.month) {
                        Text(Money.format(record.netSalary)).amountMenu(record.netSalary).monospacedDigit().fontWeight(.semibold)
                    }
                }
            }
        }
    }
}
