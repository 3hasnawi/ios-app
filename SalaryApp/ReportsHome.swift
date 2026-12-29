import SwiftUI
import SwiftData

/// صفحات التقارير داخل التبويب.
enum ReportsRoute: Hashable {
    /// كل بنود ورقة الرواتب.
    case items
    /// كل جهات التنفيذ بمبالغها وعدد موظفيها.
    case entities
    /// التدقيق: فحوص الشهر ومقارنة الأشهر.
    case audit
    case deductionComparison
    case employeeDeductions
    case salaryAudit
    case salaryTrust(SalaryTrust.PaymentFilter)
    case transferFiles
    case refunds(String)
    case fundingExpenses, expenseVariance
    case group(ReportGroup)
}

extension PayrollMonth {
    var payrollReportGroups: [ReportGroup]? {
        guard let summary = PayrollItems.decodeSummary(itemSummaryData) else { return nil }
        return summary.map { ReportGroup(kind: .payroll, month: name, title: $0.key, count: $0.value.count, total: $0.value.total, byEntity: false) }
            .sorted { $0.total > $1.total }
    }
}

// MARK: - تبويب التقارير

/// بطاقات للكشوف الخاصة (صندوق الشهداء، عقد الإطعام، الرعاية الصحية، بنود الرواتب) مع زر تصدير سريع في كل بطاقة،
/// ثم جهات التنفيذ مع البحث، وزر "تصدير" واحد يفتح نافذة التصدير (جهة واحدة أو مجموعة جهات).
struct ReportsView: View {
    var presentedFromHome = false
    @State var directMonth: String? = nil
    /// Use the parent stack for all pushes, including back-swipe bookkeeping.
    var homePath: Binding<NavigationPath>? = nil
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse), SortDescriptor(\PayrollMonth.importedAt, order: .reverse)])
    private var months: [PayrollMonth]
    @AppStorage("reportMonth") private var monthName = ""
    /// تبقى الجهات والفروع كما وردت في ملف الاستقطاعات.
    private let byEntity = false
    @State private var deductionGroups: [ReportGroup] = []
    @State private var loadedKey = ""
    @State private var deductionsError: String?
    @State private var loadRequest = UUID()
    @State private var path: [ReportsRoute] = []
    @State private var homeDepth: Int?
    @State private var showExport = false
    @State private var exporter = QuickExporter.shared
    @State private var appliedLaunchOptions = false
    @State private var router = AppRouter.shared
    /// كشف يُعرض في نافذة المعاينة مباشرة من بطاقته.
    @State private var previewGroup: ReportGroup?
    @State private var simulatorWordPreview = false
    @State private var simulatorWordFailed = false
    /// عدد ملاحظات التدقيق للشهر المختار (لبطاقة التدقيق).
    @State private var auditIssues: Int?

    private var month: PayrollMonth? {
        if let directMonth { return months.first { $0.name == directMonth } }
        return months.first { $0.name == monthName } ?? months.first
    }

    private var payrollGroups: [ReportGroup]? { month?.payrollReportGroups }

    private var loadKey: String { "\(month?.name ?? "")|\(month?.deductionCount ?? 0)|\(month?.importedAt.timeIntervalSince1970 ?? 0)|\(byEntity)" }

    private var auditPrevious: PayrollMonth? {
        guard let name = month?.name, let index = months.firstIndex(where: { $0.name == name }) else { return nil }
        return months.dropFirst(index + 1).first
    }

    var body: some View {
        Group {
            if directMonth != nil {
                if let month {
                    destination(.entities)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { filters } }
                        .sheet(isPresented: $showExport) {
                            DeductionExportSheet(month: month.name, byEntity: byEntity, groups: deductionGroups)
                        }
                        .alert(tr("التصدير", "Export"), isPresented: Binding(get: { exporter.error != nil }, set: { if !$0 { exporter.error = nil } })) {
                            Button(tr("حسناً", "OK"), role: .cancel) {}
                        } message: { Text(exporter.error ?? "") }
                        .task(id: loadKey) { await loadDeductions() }
                } else {
                    ContentUnavailableView(tr("لا توجد بيانات لهذا الشهر", "No data for this month"), systemImage: "calendar")
                }
            } else if let route = router.pendingReport, presentedFromHome {
                NavigationStack {
                    destination(route)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(tr("إغلاق", "Close"), systemImage: "xmark") { dismiss() }
                            }
                        }
                }
            } else { NavigationStack(path: $path) { reportsContent } }
        }
    }
    private func open(_ route: ReportsRoute) {
        if let homePath { homePath.wrappedValue.append(route) } else { path.append(route) }
    }
    private func openRoot(_ route: ReportsRoute) {
        if let homePath {
            let depth = homeDepth ?? homePath.wrappedValue.count
            if homePath.wrappedValue.count > depth {
                homePath.wrappedValue.removeLast(homePath.wrappedValue.count - depth)
            }
            homePath.wrappedValue.append(route)
        } else { path = [route] }
    }
    @ViewBuilder private func destination(_ route: ReportsRoute) -> some View {
        switch route {
        case .items: PayrollItemsView(groups: payrollGroups ?? [], month: month?.name ?? "")
        case .deductionComparison: DeductionAuditView(months: months.map(\.name), to: month?.name ?? "")
        case .employeeDeductions: EmployeeDeductionsView()
        case .salaryAudit: SalaryAuditView(months: months.map(\.name), to: month?.name ?? "")
        case .audit: AuditView(month: month?.name ?? "", months: months.map(\.name))
        case .salaryTrust(let status): SalaryTrustView(initialStatus: status)
        case .transferFiles: TransferFilesView()
        case .refunds(let month): RefundHomeView(month: month)
        case .expenseVariance: FundingExpensesView(month: month?.name ?? "", revision: loadKey, comparing: true)
        case .fundingExpenses: FundingExpensesView(month: month?.name ?? "", revision: loadKey)
        case .entities: EntitiesView(month: month?.name ?? "", groups: deductionGroups, loaded: deductionsReady, loadError: deductionsError, showExport: $showExport, onRename: { await loadDeductions() })
        case .group(let group): ReportDetailView(group: group)
        }
    }
    private var reportsContent: some View {
            ScrollView {
                if months.isEmpty {
                    VStack(spacing: 16) {
                        ContentUnavailableView(tr("لا توجد بيانات", "No data"), systemImage: "chart.bar.doc.horizontal",
                                               description: Text(tr("استورد ملفات الرواتب والاستقطاعات أولاً.", "Import payroll and deduction files first.")))
                        salaryTrustCard
                    }.padding(.horizontal, 16).padding(.top, 32)
                } else {
                    VStack(spacing: 12) {
                        summaryCard
                        expenseCard(comparing: false)
                        expenseCard(comparing: true)
                        auditCard
                        employeeDeductionsCard
                        entitiesCard
                        salaryTrustCard
                        specialCards
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(tr("التقارير", "Reports"))
            // عنوان صغير وزر الشهر في شريط العنوان (مثل الرئيسية) حتى تبدأ البطاقات من أعلى الشاشة.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if presentedFromHome {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(tr("إغلاق", "Close"), systemImage: "xmark") { dismiss() }
                            .accessibilityIdentifier("closeReports")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let month {
                        Button(WorkReport.transferFiles.title, systemImage: "arrow.left.arrow.right") {
                            monthName = month.name
                            open(.transferFiles)
                        }
                        .accessibilityIdentifier("transferFilesButton")
                        filters
                    }
                }
            }
            .navigationDestination(for: ReportsRoute.self) { route in destination(route) }
            .onAppear { if homeDepth == nil { homeDepth = homePath?.wrappedValue.count } }
            .sheet(isPresented: $showExport) {
                if let month {
                    DeductionExportSheet(month: month.name, byEntity: byEntity, groups: deductionGroups)
                }
            }
            .fullScreenCover(item: $previewGroup) { ReportPreviewLoader(group: $0) }
            .sheet(isPresented: $simulatorWordPreview) {
                let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("word-preview-fixture.docx")
                TransferWordPreview(url: url, loadFailed: $simulatorWordFailed)
            }
            .overlay { if exporter.isWorking { ExportingHUD() } }
            .alert(tr("التصدير", "Export"), isPresented: Binding(get: { exporter.error != nil }, set: { if !$0 { exporter.error = nil } })) {
                Button(tr("حسناً", "OK"), role: .cancel) {}
            } message: {
                Text(exporter.error ?? "")
            }
            .task(id: loadKey) { await loadDeductions() }
            .task {
                #if targetEnvironment(simulator)
                if UserDefaults.standard.bool(forKey: "wordPreviewTest") { simulatorWordPreview = true }
                if UserDefaults.standard.bool(forKey: "wordTransferTest") {
                    do { LaunchOptions.writeReport(try TransferWordSelfTest.run()) }
                    catch { LaunchOptions.writeReport("wordTransfers=failed stage=\(TransferWordSelfTest.phase) \(error.localizedDescription)") }
                }
                if UserDefaults.standard.bool(forKey: "contractGuaranteeTest") {
                    do { LaunchOptions.writeReport(try await TransferFilesSelfTest.contractGuarantee()) }
                    catch { LaunchOptions.writeReport("contractGuarantee=failed " + error.localizedDescription) }
                }
                if UserDefaults.standard.bool(forKey: "transferFilesTest") {
                    do { LaunchOptions.writeReport(try await TransferFilesSelfTest.run()) }
                    catch { LaunchOptions.writeReport("transferFiles=failed \(error.localizedDescription)") }
                }
                if UserDefaults.standard.bool(forKey: "annualDeductionImportTest") {
                    do { LaunchOptions.writeReport(try AnnualDeductionImportSelfTest.run()) }
                    catch { LaunchOptions.writeReport("annualDeduction=failed \(error.localizedDescription)") }
                }
                if UserDefaults.standard.bool(forKey: "employeeDeductionTest") {
                    do { LaunchOptions.writeReport(try await EmployeeDeductionSelfTest.run()) }
                    catch { LaunchOptions.writeReport("employeeDeduction=failed \(error.localizedDescription)") }
                }
                if UserDefaults.standard.bool(forKey: "deductionAuditTest") {
                    do {
                        let report = try await Task.detached(priority: .userInitiated) {
                            try await DeductionAuditSelfTest.run()
                        }.value
                        LaunchOptions.writeReport(report)
                    } catch { LaunchOptions.writeReport("deductionAudit=failed \(error.localizedDescription)") }
                }
                #endif
            }
            .onChange(of: router.pendingReport, initial: true) { _, route in
                guard let route else { return }
                openRoot(route)
                router.pendingReport = nil
            }
            .task(id: "\(loadKey)|\(auditPrevious?.importedAt.timeIntervalSince1970 ?? 0)|\(path.count)|\(homePath?.wrappedValue.count ?? 0)") {
                auditIssues = nil
                guard let name = month?.name else { return }
                let key = loadKey
                let previous = auditPrevious?.name ?? ""
                let container = SharedModel.container
                do {
                    async let salary = AuditResults.shared.salary(from: previous, to: name, container: container)
                    async let deductions = AuditResults.shared.deductionChecks(month: name, container: container)
                    let (s, d) = try await (salary, deductions)
                    guard !Task.isCancelled, key == loadKey else { return }
                    auditIssues = (s.checks + d).filter { !$0.ok }.count
                } catch { if !Task.isCancelled { auditIssues = nil } }
            }
    }

    // MARK: البطاقات

    private var deductionsReady: Bool { month != nil && loadedKey == loadKey && deductionsError == nil }

    private var summaryCard: some View {
        let total = deductionGroups.reduce(0) { $0 + $1.total }
        let people = month?.deductionCount ?? 0
        return VStack(alignment: .leading, spacing: 2) {
            Text(tr("مجموع الاستقطاعات · \(month?.name ?? "")", "Total deductions · \(month?.name ?? "")"))
                .font(.caption).opacity(0.85)
            Text(deductionsReady ? Money.format(total) : "—")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let deductionsError {
                Text(deductionsError).font(.caption)
                Button(tr("إعادة المحاولة", "Retry")) { Task { await loadDeductions() } }
            } else if !deductionsReady { ProgressView().tint(.white) } else {
            Text(tr("\(Num.format(deductionGroups.count)) جهة · \(Num.format(people)) استقطاع",
                    "\(deductionGroups.count) entities · \(people) deductions"))
                .font(.caption).opacity(0.85)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .padding(16)
        .background(Theme.salaryGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    /// الكشوف الخاصة من ورقة الرواتب، ثم بطاقة كل البنود.
    private var specialCards: some View {
        let groups = payrollGroups ?? []
        let fund = groups.first { FundReport.applies(to: $0.title) }
        let food = groups.first { FoodContractReport.applies(to: $0.title) }
        let health = groups.first { HealthCareReport.applies(to: $0.title) }
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ReportCard(title: tr("صندوق الشهداء", "Martyrs fund"), subtitle: fund.map { tr("\(Num.format($0.count)) موظف", "\($0.count) employees") },
                       total: fund?.total, systemImage: "star.fill", color: .green, group: fund, onOpen: { open(.group($0)) }, onPreview: { previewGroup = $0 })
            ReportCard(title: tr("شركة عراق الجوال", "Iraq Mobile"), subtitle: food.map { tr("عقد الإطعام · \(Num.format($0.count))", "Food contract · \($0.count)") },
                       total: food?.total, systemImage: "fork.knife", color: .orange, group: food, onOpen: { open(.group($0)) }, onPreview: { previewGroup = $0 })
            ReportCard(title: tr("الرعاية الصحية", "Health care"), subtitle: health.map { tr("\(Num.format($0.count)) مشترك", "\($0.count) subscribers") },
                       total: health?.total, systemImage: "cross.case.fill", color: .red, group: health, onOpen: { open(.group($0)) }, onPreview: { previewGroup = $0 })
            Button {
                open(.items)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    CardIcon(systemImage: "list.bullet.rectangle", color: .gray)
                    Text(tr("بنود الرواتب", "Payroll items")).font(.headline).foregroundStyle(.primary)
                    Text(tr("\(Num.format(groups.count)) بند", "\(groups.count) items")).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 2) {
                        Text(tr("عرض", "View"))
                        Image(systemName: "chevron.forward").font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("payrollItemsCard")
        }
    }

    // MARK: التدقيق

    private var auditCard: some View {
        Button {
            open(.audit)
        } label: {
            HStack(spacing: 12) {
                CardIcon(systemImage: auditIssues == 0 ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                         color: auditIssues == 0 ? .green : .orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("تدقيق \(month?.name ?? "")", "Audit · \(month?.name ?? "")")).font(.headline).foregroundStyle(.primary)
                    Group {
                        if let auditIssues {
                            Text(auditIssues == 0 ? tr("لا ملاحظات", "No issues") : tr("\(Num.format(auditIssues)) ملاحظات", "\(auditIssues) issues"))
                                .foregroundStyle(auditIssues == 0 ? Color.green : Color.red)
                                .fontWeight(.semibold)
                            + Text(tr(" · الرواتب والاستقطاعات", " · payroll and deductions")).foregroundStyle(.secondary)
                        } else {
                            Text(tr("الرواتب والاستقطاعات · آخر شهرين", "Payroll and deductions · last two months")).foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("auditCard")
        .appContextMenu(tr("حالات المراجعة", "Review cases"), icon: "checkmark.shield.fill") {
            ContextAction(tr("فتح", "Open"), systemImage: "checkmark.shield") { open(.audit) }
            ContextAction(tr("تدقيق الرواتب", "Payroll audit"), systemImage: "banknote") { open(.salaryAudit) }
            ContextAction(tr("تدقيق الاستقطاعات", "Deduction audit"), systemImage: "arrow.left.arrow.right") { open(.deductionComparison) }
        }
    }

    // MARK: جهات التنفيذ

    private var employeeDeductionsCard: some View {
        Button { open(.employeeDeductions) } label: {
            HStack(spacing: 12) {
                CardIcon(systemImage: "person.text.rectangle", color: .green)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("كشف استقطاعات موظف", "Employee deduction statement"))
                        .font(.headline).foregroundStyle(.primary)
                    Text(tr("حسب الجهة والفترة", "By entity and date range"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("employeeDeductionsCard")
    }

    /// بطاقة عريضة: عدد الجهات ومجموعها، وزر التصدير؛ الضغط يفتح قائمة الجهات.
    private var entitiesCard: some View {
        let total = deductionGroups.reduce(0) { $0 + $1.total }
        return HStack(spacing: 12) {
            Button {
                open(.entities)
            } label: {
                HStack(spacing: 12) {
                    CardIcon(systemImage: "building.columns.fill", color: .indigo)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("جهات التنفيذ", "Execution entities")).font(.headline).foregroundStyle(.primary)
                        Text(deductionsError != nil ? tr("تعذّرت قراءة الاستقطاعات", "Could not read deductions") : deductionsReady
                             ? tr("\(Num.format(deductionGroups.count)) جهة", "\(deductionGroups.count) entities")
                             : tr("جارٍ الحساب…", "Calculating…"))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text(deductionsReady ? Money.format(total) : "—")
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(.red)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("entitiesCard")
            Image(systemName: "chevron.forward").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

        .appContextMenu(tr("جهات التنفيذ", "Execution entities"), icon: "building.columns.fill") {
            ContextAction(tr("قائمة الجهات", "Entities list"), systemImage: "list.bullet") { open(.entities) }
            ContextAction(tr("مشاركة", "Share"), systemImage: ReportSymbols.export) { showExport = true }
                .disabled(deductionGroups.isEmpty)
        }
    }

    @AppStorage(SalaryTrust.settingsKey) private var trustData = Data()
    @State private var trustNoticeIndex = 0
    private var salaryTrustCard: some View {
        let ledger = try? SalaryTrust.decode(trustData)
        let entries = ledger?.entries ?? []
        let notices = [
            tr("\(Num.format(entries.filter(\.reviewPending).count)) قيد للمراجعة", "\(entries.filter(\.reviewPending).count) entries to review"),
            tr("\(Num.format(entries.filter { !$0.reviewPending && $0.paid > 0 && $0.remaining > 0 }.count)) قيد مصروف جزئياً", "\(entries.filter { !$0.reviewPending && $0.paid > 0 && $0.remaining > 0 }.count) partially paid entries")
        ]
        return VStack(alignment: .leading, spacing: 4) {
            Button { open(.salaryTrust(.all)) } label: {
                HStack(spacing: 12) {
                    CardIcon(systemImage: "banknote.fill", color: .teal)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("أمانات الرواتب", "Salary trust")).font(.headline).foregroundStyle(.primary)
                        Text(tr("الرصيد غير المصروف · كل الأشهر", "Outstanding · all months"))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text(ledger?.openingImported == true ? Money.format(Double(SalaryTrust.outstanding(ledger?.entries ?? []))) : "—")
                            .font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(.teal).lineLimit(1).minimumScaleFactor(0.7)
                        if ledger?.openingImported == true {
                            Text(notices[trustNoticeIndex % notices.count]).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            }
            .buttonStyle(.plain)
            .appContextMenu(tr("أمانات الرواتب", "Salary trust"), icon: "tray.full.fill") {
                ContextAction(tr("فتح الأمانات", "Open trust"), systemImage: "list.bullet") { open(.salaryTrust(.all)) }
                ContextAction(tr("الأمانات غير المكتملة", "Outstanding trust"), systemImage: "line.3.horizontal.decrease.circle") { open(.salaryTrust(.unfinished)) }
                ContextAction(tr("القيود للمراجعة", "Entries for review"), systemImage: "exclamationmark.circle") { open(.salaryTrust(.review)) }
            }
            .accessibilityIdentifier("reportsSalaryTrustCard")
            .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in
                trustNoticeIndex = (trustNoticeIndex + 1) % notices.count
            }
        if ledger?.openingImported == true {
            let due = SalaryTrust.filtered(entries, month: 0, status: .unfinished, search: "")
            let people = Set(due.map { ArabicText.matchKey($0.name) }).count
            let remaining = Money.format(Double(SalaryTrust.outstanding(due)))
            Button { open(.salaryTrust(.unfinished)) } label: {
                Label(tr("غير المصروفة · \(Num.format(people)) منتسب · \(remaining)",
                         "Outstanding · \(people) people · \(remaining)"), systemImage: "tray.full")
                    .font(.subheadline)
            }.padding(.horizontal)
        }
        }
    }

    private var filters: some View {
        CompactFilter(title: tr("الشهر", "Month"), values: months.map(\.name),
                      selection: Binding(get: { month?.name ?? "" }, set: { if directMonth != nil { directMonth = $0 } else { monthName = $0 } }),
                      reset: months.first?.name ?? "", text: { $0 }) {
            Image(systemName: "calendar")
                .accessibilityLabel(tr("اختيار الشهر: \(month?.name ?? "")", "Choose month: \(month?.name ?? "")"))
        }
        .accessibilityIdentifier("reportsMonthMenu")
        .glassButtonStyle()
        .buttonBorderShape(.circle)
    }

    private func expenseCard(comparing: Bool) -> some View {
        let report: WorkReport = comparing ? .expenseVariance : .fundingExpenses
        return Button { open(comparing ? .expenseVariance : .fundingExpenses) } label: {
            HStack(spacing: 14) {
                Image(systemName: report.icon)
                    .font(.title2).foregroundStyle(.teal)
                    .frame(width: 46, height: 46)
                    .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 5) {
                    Text(report.title).font(.headline).foregroundStyle(.primary)
                    Text(comparing ? tr("التغيّر حسب الجهة أو البند بين شهرين", "Changes by entity or item across two months") : tr("مصروفات الشهر حسب الجهة أو البند", "Monthly expenses by entity or item"))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.backward").foregroundStyle(.tertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(comparing ? "expenseVarianceCard" : "fundingExpensesCard")
    }

    private func loadDeductions() async {
        guard let month else { return }
        let key = loadKey
        let name = month.name
        let entity = byEntity
        let container = SharedModel.container
        let request = UUID()
        loadRequest = request
        loadedKey = ""
        deductionsError = nil
        deductionGroups = []
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try await ReportEngine(modelContainer: container).deductionGroups(month: name, byEntity: entity)
            }.value
            guard !Task.isCancelled, request == loadRequest, key == loadKey else { return }
            deductionGroups = result
            loadedKey = key
        } catch {
            guard !Task.isCancelled, request == loadRequest, key == loadKey else { return }
            deductionsError = error.localizedDescription
            return
        }
        if directMonth == nil { await applyLaunchOptions() }
    }

    /// اختبار المحاكي: -reportKind payroll يفتح البنود، -openReport يفتح أول مجموعة (أو -openReportTitle)،
    /// -exportSheet single|group يفتح نافذة التصدير، -bulkExport directorates يكتب ملفي التصدير المجمّع.
    private func applyLaunchOptions() async {
        guard !appliedLaunchOptions else { return }
        appliedLaunchOptions = true
        let defaults = UserDefaults.standard
        let payroll = defaults.string(forKey: "reportKind") == "payroll"
        if payroll { openRoot(.items) }
        #if targetEnvironment(simulator)
        if defaults.bool(forKey: "refundPreview"), let payroll = months.first(where: { $0.employeeCount > 0 }) { openRoot(.refunds(payroll.name)) }
        #endif
        if defaults.bool(forKey: "reportsEntities") { openRoot(.entities) }
        if defaults.bool(forKey: "reportsAudit") { openRoot(.audit) }
        if defaults.bool(forKey: "compareDeductions") { openRoot(.deductionComparison) }

        if defaults.bool(forKey: "salaryAudit") { openRoot(.salaryAudit) }

        if defaults.bool(forKey: "auditTest"), months.count > 1 {
            let a = months[1].name, b = months[0].name
            let digest = await AuditDigest.run(month: b, previous: a, container: SharedModel.container)
            let checks = ((digest.salary?.checks ?? []) + (digest.salary?.staffChecks ?? []) + digest.deductionChecks)
                .map { "\($0.id)=\($0.ok ? "ok" : String($0.rows.count))" }.joined(separator: " ")
            let s = digest.salary
            let kinds = SalaryChangeKind.allCases.map { "\($0.rawValue)=\(s?.rows($0).count ?? -1)" }.joined(separator: " ")
            let d = digest.deductions
            let dk = DeductionGroupKind.allCases.map { "\($0.rawValue)=\(d?.rows($0).count ?? -1)" }.joined(separator: " ")
            LaunchOptions.writeReport("audit=\(s == nil || d == nil ? "failed" : "ok") issues=\(digest.issues) \(checks) salary \(kinds) deductions \(dk)")
        }
        if LaunchOptions.openReport, let first = testGroup(payroll ? payrollGroups : deductionGroups) {
            open(.group(first))
        }
        if defaults.string(forKey: "exportSheet") != nil { showExport = true }
        if let raw = defaults.string(forKey: "bulkExport"), let category = EntityCategory(rawValue: raw), let month {
            let report = await QuickExporter.selfTest(category: category, month: month.name, byEntity: byEntity, groups: deductionGroups)
            LaunchOptions.writeReport(report)
        }
    }

    private func testGroup(_ groups: [ReportGroup]?) -> ReportGroup? {
        guard let groups else { return nil }
        if let wanted = UserDefaults.standard.string(forKey: "openReportTitle"), !wanted.isEmpty {
            return groups.first { ArabicText.normalize($0.title).contains(ArabicText.normalize(wanted)) }
        }
        return groups.first
    }
}

// MARK: - بطاقة كشف خاص

private struct CardIcon: View {
    let systemImage: String
    let color: Color
    var body: some View {
        Image(systemName: systemImage)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// زر دائري صغير في زاوية البطاقة.
private struct CircleIcon: View {
    let systemImage: String
    var body: some View {
        Image(systemName: systemImage)
            .font(.footnote.weight(.bold))
            .foregroundStyle(Color.accentColor)
            .frame(width: 32, height: 32)
            .background(Color.accentColor.opacity(0.12), in: Circle())
    }
}

private struct ReportCard: View {
    let title: String
    let subtitle: String?
    let total: Double?
    let systemImage: String
    let color: Color
    let group: ReportGroup?
    let onOpen: (ReportGroup) -> Void
    var onPreview: (ReportGroup) -> Void = { _ in }
    @State private var exporter = QuickExporter.shared

    var body: some View {
        Button {
            if let group { onOpen(group) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    CardIcon(systemImage: systemImage, color: color)
                    Spacer()
                }
                Text(title).font(.headline).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
                Text(subtitle ?? tr("لا يوجد هذا الشهر", "Not this month")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(total.map { Money.format($0) } ?? "—")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(group == nil)
        // الضغط المطوّل: معاينة الجدول أو تصديره.
        .appContextMenu(title, icon: systemImage, detail: subtitle ?? "", enabled: group != nil) {
            if let group {
                ContextAction(tr("معاينة الجدول", "Preview table"), systemImage: ReportSymbols.preview) { onPreview(group) }
                ContextAction(tr("فتح التفاصيل", "Open details"), systemImage: "list.bullet.rectangle") { onOpen(group) }
                Divider()
                ReportShareMenu(title: tr("مشاركة", "Share"), pdf: { exporter.special(group, format: .pdf) },
                                excel: { exporter.special(group, format: .excel) })
            }
        }
    }
}

struct GroupRow: View {
    let group: ReportGroup
    let share: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.title).font(.body.weight(.semibold)).lineLimit(2)
                Spacer(minLength: 8)
                Text(Money.format(group.total))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(group.kind == .deductions ? Color.red : Color.primary)
            }
            HStack(spacing: 8) {
                Text(tr("\(Num.format(group.count)) موظف", "\(Num.format(group.count)) employees"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                GeometryReader { proxy in
                    Capsule().fill(Color(.tertiarySystemFill))
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.accentColor.opacity(0.8)).frame(width: max(4, proxy.size.width * share))
                        }
                }
                .frame(height: 6)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - بنود ورقة الرواتب

struct PayrollItemsView: View {
    let groups: [ReportGroup]
    let month: String
    @State private var search = ""
    @State private var previewGroup: ReportGroup?

    private var filtered: [ReportGroup] {
        let tokens = ArabicText.normalize(ArabicText.cleanQuery(search)).split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return groups }
        return groups.filter { g in tokens.allSatisfy { ArabicText.normalize(g.title).contains($0) } }
    }

    var body: some View {
        List {
            if groups.isEmpty {
                ContentUnavailableView(tr("أعد استيراد ملف رواتب هذا الشهر", "Re-import this month's payroll file"),
                                       systemImage: "arrow.clockwise",
                                       description: Text(tr("بنود ورقة الرواتب تُحفظ عند الاستيراد.", "Payroll-sheet items are saved on import.")))
                    .listRowBackground(Color.clear)
            } else {
                Section(tr("\(Num.format(filtered.count)) بند · \(month)", "\(filtered.count) items · \(month)")) {
                    let top = groups.map(\.total).max() ?? 1
                    ForEach(filtered) { group in
                        NavigationLink { ReportDetailView(group: group) } label: {
                            GroupRow(group: group, share: top > 0 ? group.total / top : 0)
                        }
                        .accessibilityIdentifier("reportGroup")
                        .appContextMenu(group.title, icon: "doc.text.fill", detail: group.month) {
                            CopyAmount(group.total)
                            ContextAction(tr("معاينة الجدول", "Preview table"), systemImage: ReportSymbols.preview) { previewGroup = group }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(tr("مشاركة PDF", "Share PDF"), systemImage: ReportSymbols.export) {
                                QuickExporter.shared.sharePreview(group)
                            }.tint(.teal).disabled(QuickExporter.shared.isWorking)
                            Button(tr("معاينة", "Preview"), systemImage: ReportSymbols.preview) { previewGroup = group }
                                .tint(.blue)
                        }
                    }
                }
            }
        }
        .fullScreenCover(item: $previewGroup) { ReportPreviewLoader(group: $0) }
        .adaptiveSearchable(text: $search, prompt: tr("ابحث عن بند", "Search an item"))
        .navigationTitle(tr("بنود الرواتب", "Payroll items"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - التصدير السريع

enum ExportFormat: Sendable { case excel, pdf }

/// يجهّز ملف التصدير في الخلفية ثم يفتح نافذة المشاركة.
@MainActor @Observable
final class QuickExporter {
    static let shared = QuickExporter()
    var isWorking = false
    var error: String?

    /// Match the layout opened by preview, including special payroll reports.
    func sharePreview(_ group: ReportGroup) {
        if group.kind == .payroll && (FoodContractReport.applies(to: group.title) ||
            HealthCareReport.applies(to: group.title) || FundReport.applies(to: group.title)) {
            special(group, format: .pdf)
        } else {
            single(group, format: .pdf)
        }
    }

    func single(_ group: ReportGroup, format: ExportFormat) {
        run {
            let container = SharedModel.container
            let rows = try await Task.detached(priority: .userInitiated) {
                try await ReportEngine(modelContainer: container).rows(for: group)
            }.value
            return try await ReportFiles.file(group: group, rows: rows, format: format)
        }
    }

    /// الكشوف الخاصة بشكلها المعتمد: صندوق الشهداء، عقد الإطعام، الرعاية الصحية.
    func special(_ group: ReportGroup, format: ExportFormat) {
        run {
            let files = try await Self.specialFiles(group)
            return format == .excel ? files.excel : files.pdf
        }
    }

    static func specialFiles(_ group: ReportGroup) async throws -> (excel: URL, pdf: URL) {
        let container = SharedModel.container
        if FundReport.applies(to: group.title) {
            let rows = try await Task.detached(priority: .userInitiated) {
                try await ReportEngine(modelContainer: container).fundSummary(month: group.month, title: group.title)
            }.value
            return try await FundReport.files(rows, month: group.month)
        }
        if HealthCareReport.applies(to: group.title) {
            let lists = try await Task.detached(priority: .userInitiated) {
                try await ReportEngine(modelContainer: container).healthLists(month: group.month, title: group.title)
            }.value
            return try await HealthCareReport.files(lists, month: group.month)
        }
        let rows = try await Task.detached(priority: .userInitiated) {
            try await ReportEngine(modelContainer: container).rows(for: group)
        }.value
        if FoodContractReport.applies(to: group.title) {
            return try await FoodContractReport.files(FoodContractReport.rows(from: rows, item: group.title), month: group.month)
        }
        return try await ReportFiles.make(group: group, rows: rows)
    }

    func run(_ make: @escaping () async throws -> URL) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            do {
                let url = try await make()
                isWorking = false
                ActivityShare.present([url])
            } catch {
                isWorking = false
                self.error = tr("تعذّر التصدير: \(error.localizedDescription)", "Export failed: \(error.localizedDescription)")
            }
        }
    }

    /// كل جهات النوع المختار بصفوفها.
    static func entities(category: EntityCategory, month: String, byEntity: Bool, groups: [ReportGroup]) async throws -> [BulkExport.Entity] {
        let container = SharedModel.container
        let selected = groups.filter { category.contains($0.title) }
        let titles = Set(selected.map(\.title))
        let rows = try await Task.detached(priority: .userInitiated) {
            try await ReportEngine(modelContainer: container).deductionRows(month: month, byEntity: byEntity, selected: titles)
        }.value
        return try selected.map { group in
            guard let list = rows[group.title], !list.isEmpty else { throw DirectorateExportError.incomplete }
            return BulkExport.Entity(group: group, rows: list)
        }
    }

    /// اختبار المحاكي: يكتب ملفي التصدير المجمّع ويعيد سطر النتيجة.
    static func selfTest(category: EntityCategory, month: String, byEntity: Bool, groups: [ReportGroup]) async -> String {
        do {
            let list = try await entities(category: category, month: month, byEntity: byEntity, groups: groups)
            let excel = try await BulkExport.excel(list, category: category, month: month, summary: true)
            let pdf = try await BulkExport.pdf(list, category: category, month: month, summary: true)
            let counts = EntityCategory.allCases.map { c in "\(c.rawValue)=\(groups.filter { c.contains($0.title) }.count)" }.joined(separator: " ")
            return "bulk=ok sheets=\(list.count + 1) \(counts) files=\(excel.lastPathComponent),\(pdf.lastPathComponent)"
        } catch {
            return "bulk=failed \(error.localizedDescription)"
        }
    }
}

private struct ExportingHUD: View {
    var body: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.large)
            Text(tr("جارٍ تجهيز الملف…", "Preparing the file…")).font(.subheadline.weight(.semibold))
        }
        .padding(22)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
        .accessibilityIdentifier("exportingHUD")
    }
}

// MARK: - جهات التنفيذ

/// كل جهة بمبلغها وعدد موظفيها، مع البحث وزر التصدير.
struct EntitiesView: View {
    @AppStorage(PinnedEntities.key) private var pinnedData = Data()
    let month: String
    let groups: [ReportGroup]
    let loaded: Bool
    var loadError: String? = nil
    @Binding var showExport: Bool
    var onRename: () async -> Void
    @State private var renameGroup: ReportGroup?
    @State private var renameNotice: String?
    @State private var search = UserDefaults.standard.string(forKey: "entitySearch") ?? ""
    @State private var exporter = QuickExporter.shared
    @State private var previewGroup: ReportGroup?
    @AppStorage(ExecutionAccountStore.storageKey) private var accountData = Data()
    @AppStorage("transferPayrollAccountLinks") private var accountLinksData = Data()

    private var accountsByKey: [String: SavedExecutionAccount] {
        ((try? ExecutionAccountStore.decode(accountData)) ?? []).reduce(into: [:]) { result, account in
            result[account.key] = account
        }
    }

    private var filtered: [ReportGroup] {
        let tokens = ArabicText.normalize(ArabicText.cleanQuery(search)).split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return groups }
        return groups.filter { g in tokens.allSatisfy { ArabicText.normalize(g.title).contains($0) } }
    }

    var body: some View {
        List {
            if let renameNotice {
                Section { Label(renameNotice, systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.green) }
            }
            Section {
                if let loadError {
                    Text(loadError).foregroundStyle(.secondary)
                    Button(tr("إعادة المحاولة", "Retry")) { Task { await onRename() } }
                } else if groups.isEmpty {
                    if loaded {
                        Text(tr("لا توجد استقطاعات لهذا الشهر.", "No deductions for this month.")).foregroundStyle(.secondary)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                } else if filtered.isEmpty {
                    Text(tr("لا توجد جهة بهذا الاسم.", "No entity matches.")).foregroundStyle(.secondary)
                } else {
                    let accounts = accountsByKey
                    let links = try? TransferAccountLinks.decode(accountLinksData)
                    ForEach(filtered) { group in
                        NavigationLink { ReportDetailView(group: group) } label: {
                            ExecutionEntityCard(group: group, account: links.flatMap { TransferAccountLinks.resolve(title: group.title, accounts: accounts, links: $0) })
                        }
                        .accessibilityIdentifier("reportGroup")
                        .appContextMenu(group.title, icon: "doc.text.fill", detail: group.month) {
                            CopyAmount(group.total)
                            ContextAction(PinnedEntities.read(pinnedData).contains(group.title) ? tr("إلغاء التثبيت", "Unpin") : tr("تثبيت في الرئيسية", "Pin to Home"), systemImage: "pin") {
                                pinnedData = PinnedEntities.toggle(group.title, in: pinnedData)
                            }
                            ContextAction(tr("تعديل تسمية جهة التنفيذ", "Rename execution entity"), systemImage: "pencil") { renameGroup = group }
                                .disabled(exporter.isWorking || BackupManager.shared.isWorking || ImportCenter.shared.isBusy || StaffImportState.shared.isImporting)
                                .accessibilityIdentifier("renameExecutionEntity")
                            ContextAction(tr("معاينة الجدول", "Preview table"), systemImage: ReportSymbols.preview) { previewGroup = group }
                            ReportShareMenu(title: tr("مشاركة", "Share"), pdf: { exporter.single(group, format: .pdf) },
                                            excel: { exporter.single(group, format: .excel) })
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(tr("مشاركة PDF", "Share PDF"), systemImage: ReportSymbols.export) {
                                QuickExporter.shared.sharePreview(group)
                            }.tint(.teal).disabled(QuickExporter.shared.isWorking)
                            Button(tr("معاينة", "Preview"), systemImage: ReportSymbols.preview) { previewGroup = group }
                                .tint(.blue)
                        }
                    }
                }
            } header: {
                Text(!loaded ? "" : search.isEmpty
                     ? tr("\(Num.format(groups.count)) جهة · \(Money.format(groups.reduce(0) { $0 + $1.total }))", "\(groups.count) entities")
                     : tr("\(Num.format(filtered.count)) من \(Num.format(groups.count))", "\(filtered.count) of \(groups.count)"))
                    .textCase(nil)
            }
        }
        .adaptiveSearchable(text: $search, prompt: tr("ابحث عن جهة تنفيذ", "Search an execution entity"))
        .fullScreenCover(item: $previewGroup) { ReportPreviewLoader(group: $0) }
        .sheet(item: $renameGroup) { group in
            EntityRenameSheet(source: group.title) { result in
                search = ""
                await onRename()
                renameNotice = tr("تم توحيد تسمية \(Num.format(result.records)) قيد في \(Num.format(result.months)) شهر.",
                                  "Unified \(result.records) records across \(result.months) months.")
            }
        }
        .navigationTitle(tr("جهات التنفيذ", "Execution entities"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showExport = true
                } label: {
                    ReportToolbarLabel()
                }
                .disabled(groups.isEmpty)
                .accessibilityIdentifier("deductionExportButton")
            }
        }
        .overlay { if exporter.isWorking { ExportingHUD() } }
        .task(id: loaded) {
            #if targetEnvironment(simulator)
            if loaded && UserDefaults.standard.bool(forKey: "entityRenamePreview") { renameGroup = groups.first }
            #endif
        }
    }
}

/// بيانات الحساب من السجل المحفوظ المطابق للجهة.
struct ExecutionEntityCard: View {
    let group: ReportGroup
    let account: SavedExecutionAccount?

    private var bankAndBranch: String? {
        guard let account else { return nil }
        let branch = account.branch.trimmingCharacters(in: .whitespacesAndNewlines)
        return branch.isEmpty ? nil : tr("المصرف: \(branch)", "Bank: \(branch)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "building.columns.fill")
                    .font(.body.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color.teal.gradient, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.title).font(.body.weight(.semibold)).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                    if let bankAndBranch {
                        Text(bankAndBranch).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                tile(title: tr("الشهر", "Month"), value: group.month)
                tile(title: tr("المبلغ", "Amount"), value: Money.format(group.total))
            }
            Text(tr("\(Num.format(group.count)) موظف", "\(Num.format(group.count)) employees"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func tile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
