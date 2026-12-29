import SwiftUI
import SwiftData

/// الإعدادات في صفحة واحدة بلا تمرير: الخيارات قوائم منسدلة، والتفاصيل في صفحات فرعية.
/// تبويب في الشريط السفلي.
struct SettingsView: View {
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse), SortDescriptor(\PayrollMonth.importedAt, order: .reverse)])
    private var months: [PayrollMonth]
    @State private var importState = StaffImportState.shared
    @State private var importCenter = ImportCenter.shared
    @State private var bookStore = OfficialBookStore.shared
    @Environment(\.modelContext) private var context
    @AppStorage(AppSettings.languageKey) private var language = AppLanguage.arabic.rawValue
    @AppStorage(AppSettings.appearanceKey) private var appearance = AppAppearance.system.rawValue
    @AppStorage(AppSettings.numeralsKey) private var numerals = AppNumerals.latin.rawValue
    @AppStorage(AppSettings.textSizeKey) private var textSize = -1
    @AppStorage(AppLock.enabledKey) private var lockEnabled = false
    @AppStorage(AppLock.timeoutKey) private var lockTimeout = 0
    @State private var changingLock = false
    @State private var lockMessage: String?
    @State private var storeSize: Int64?
    /// اختبار المحاكي: -openBackup YES يفتح صفحة النسخ الاحتياطي.
    @State private var showBackup = UserDefaults.standard.bool(forKey: "openBackup")
    @State private var showNotifications = UserDefaults.standard.bool(forKey: "openNotifications")
    @State private var showAccounts = UserDefaults.standard.bool(forKey: "openAccounts")
    @State private var showAbout = UserDefaults.standard.bool(forKey: "openAbout")
    @State private var showBooks = UserDefaults.standard.bool(forKey: "openBooks")

    @AppStorage(AuditNotifications.enabledKey) private var notifyOn = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        AboutView()
                    } label: {
                        SettingRow(title: tr("حول", "About"), systemImage: "info.circle.fill", color: .teal,
                                   subtitle: tr("معلومات التطبيق والمطوّر", "App and developer information")) { EmptyView() }
                    }
                    .accessibilityIdentifier("aboutRow")
                }

                Section(tr("العرض", "Display")) {
                    Picker(selection: $language) {
                        Text("العربية").tag(AppLanguage.arabic.rawValue)
                        Text("English").tag(AppLanguage.english.rawValue)
                    } label: {
                        SettingRow(title: tr("اللغة", "Language"), systemImage: "globe", color: .indigo) { EmptyView() }
                    }
                    Picker(selection: Binding(get: { appearance }, set: { value in
                        appearance = value
                        BackupManager.shared.markSettingChanged(AppSettings.appearanceKey)
                    })) {
                        Text(tr("نهاري", "Light")).tag(AppAppearance.light.rawValue)
                        Text(tr("ليلي", "Dark")).tag(AppAppearance.dark.rawValue)
                        Text(tr("النظام", "System")).tag(AppAppearance.system.rawValue)
                    } label: {
                        SettingRow(title: tr("المظهر", "Appearance"), systemImage: "moon.fill", color: Color(.darkGray)) { EmptyView() }
                    }
                    Picker(selection: Binding(get: { numerals }, set: { value in
                        numerals = value
                        BackupManager.shared.markSettingChanged(AppSettings.numeralsKey)
                    })) {
                        Text(verbatim: "123").tag(AppNumerals.latin.rawValue)
                        Text(verbatim: "١٢٣").tag(AppNumerals.arabicIndic.rawValue)
                    } label: {
                        SettingRow(title: tr("الأرقام", "Numerals"), systemImage: "number", color: .orange) { EmptyView() }
                    }
                    textSizeRow
                }

                Section {
                    Picker(selection: lockChoice) {
                        Text(tr("متوقف", "Off")).tag(-1)
                        Text(tr("فوراً", "Immediately")).tag(0)
                        Text(tr("بعد دقيقة", "After 1 minute")).tag(60)
                        Text(tr("بعد 5 دقائق", "After 5 minutes")).tag(300)
                        Text(tr("بعد 15 دقيقة", "After 15 minutes")).tag(900)
                    } label: {
                        SettingRow(title: tr("قفل التطبيق", "App lock"), systemImage: AppLock.systemImage, color: .green,
                                   subtitle: AppLock.unlockMethods) { EmptyView() }
                    }
                    .disabled(changingLock)
                    .accessibilityIdentifier("faceIDToggle")
                    NavigationLink {
                        NotificationSettingsView()
                    } label: {
                        SettingRow(title: tr("الإشعارات", "Notifications"), systemImage: "bell.badge.fill", color: .red,
                                   subtitle: notifyOn ? tr("مفعّلة بعد كل استيراد", "On after each import") : tr("متوقفة", "Off")) { EmptyView() }
                    }
                    .accessibilityIdentifier("notificationsRow")
                } header: {
                    Text(tr("الأمان والإشعارات", "Security and notifications"))
                } footer: {
                    if let lockMessage { Text(lockMessage).foregroundStyle(.red) }
                }

                Section {
                    Button {
                        importCenter.pick()
                    } label: {
                        SettingRow(title: tr("استيراد ملفات", "Import files"), systemImage: "square.and.arrow.down", color: .blue) {
                            if importCenter.isBusy { ProgressView() }
                        }
                    }
                    .accessibilityIdentifier("importFilesButton")
                    NavigationLink {
                        SavedDataView()
                    } label: {
                        SettingRow(title: tr("البيانات المحفوظة", "Saved data"), systemImage: "externaldrive.fill", color: .cyan,
                                   subtitle: dataSummary) { EmptyView() }
                    }
                    NavigationLink {
                        BackupView()
                    } label: {
                        SettingRow(title: tr("النسخ الاحتياطي", "Backup"), systemImage: "externaldrive.fill", color: .pink) { EmptyView() }
                    }
                    .accessibilityIdentifier("backupRow")
                } header: {
                    Text(tr("البيانات", "Data"))
                }

            }
            .listSectionSpacing(.compact)
            .navigationDestination(isPresented: $showBackup) { BackupView() }
            .navigationDestination(isPresented: $showNotifications) { NotificationSettingsView() }
            .navigationDestination(isPresented: $showAccounts) { ExecutionAccountsView() }
            .navigationDestination(isPresented: $showAbout) { AboutView() }
            .navigationDestination(isPresented: $showBooks) { OfficialBooksView() }
            .navigationTitle(tr("الإعدادات", "Settings"))
            // عنوان صغير حتى تتسع الصفحة كلها بلا تمرير.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(tr("الإعدادات", "Settings")).font(.headline)
                }
            }
            .task(id: "\(months.count)-\(importState.version)-\(bookStore.revision)") {
                storeSize = await SavedDataView.measureStorage(of: context.container)?.total
            }
        }
        // يُعاد رسم اللوحة فوراً عند تغيير اللغة أو الأرقام.
        .id("\(language)-\(numerals)")
    }

    /// حجم النص: شريط بسبعة مستويات (الوسط = الحجم العادي)، والضغط على "مثل الآيفون" يعيد حجم النظام.
    private var textSizeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "textformat.size")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color.teal.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text("A").font(.system(size: 12, weight: .semibold))
            Slider(value: Binding(
                get: { Double(textSize < 0 ? AppSettings.defaultTextSizeIndex : textSize) },
                set: { value in
                    textSize = Int(value.rounded())
                    BackupManager.shared.markSettingChanged(AppSettings.textSizeKey)
                }
            ), in: 0...Double(AppSettings.textSizes.count - 1), step: 1)
            .accessibilityLabel(tr("حجم النص", "Text size"))
            .accessibilityIdentifier("textSizeSlider")
            Text("A").font(.system(size: 20, weight: .semibold))
            Button {
                textSize = -1
                BackupManager.shared.markSettingChanged(AppSettings.textSizeKey)
            } label: {
                Text(textSize < 0 ? tr("الآيفون", "iPhone") : tr("إعادة", "Reset"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(textSize < 0 ? Color.secondary : Color.accentColor)
            }
            .buttonStyle(.borderless)
            .disabled(textSize < 0)
        }
        .padding(.vertical, 2)
        // الشريط نفسه لا يتغيّر حجمه مع تغيّر الحجم حتى لا يتحرك تحت الإصبع.
        .dynamicTypeSize(.large)
    }

    /// "3 أشهر · 42,108 ملاك · 48 ميغا"
    private var dataSummary: String {
        var parts = [tr("\(Num.format(months.count)) أشهر", "\(months.count) months")]
        if StaffInfo.count > 0 { parts.append(tr("\(Num.format(StaffInfo.count)) ملاك", "\(StaffInfo.count) staff")) }
        if let storeSize { parts.append(Num.bytes(storeSize)) }
        return parts.joined(separator: " · ")
    }

    /// قائمة القفل: "متوقف" أو وقت القفل. التفعيل يحتاج تحققاً ناجحاً أولاً.
    private var lockChoice: Binding<Int> {
        Binding(
            get: { lockEnabled ? lockTimeout : -1 },
            set: { value in
                guard !changingLock, value != (lockEnabled ? lockTimeout : -1) else { return }
                if lockEnabled, value >= 0, value < lockTimeout {
                    lockTimeout = value
                    return
                }
                changingLock = true
                lockMessage = nil
                Task {
                    defer { changingLock = false }
                    switch await AppLock.authenticate(reason: tr("تأكيد تغيير إعداد قفل تطبيق الرواتب", "Confirm the payroll app lock change")) {
                    case .success:
                        if value < 0 {
                            lockEnabled = false
                            AppLock.shared.disable()
                        } else {
                            lockTimeout = value
                            lockEnabled = true
                        }
                    case .failure:
                        lockMessage = tr("تعذّر التحقق لتغيير إعداد القفل. تأكد من تفعيل رمز الجهاز ثم أعد المحاولة.", "Could not verify the lock change. Check the device passcode and try again.")
                    }
                }
            }
        )
    }
}

/// البيانات المحفوظة: الأشهر، والملاك، ومساحة البيانات.
struct SavedDataView: View {
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse), SortDescriptor(\PayrollMonth.importedAt, order: .reverse)])
    private var months: [PayrollMonth]
    @AppStorage(ExecutionAccountStore.storageKey) private var accountData = Data()
    @State private var importState = StaffImportState.shared
    @State private var bookStore = OfficialBookStore.shared
    @State private var confirmStaffDelete = false
    @State private var storage: SavedDataStorage?
    @State private var measurementFailed = false
    @Environment(\.modelContext) private var context
    @State private var recentCount = RecentSearches.items.count
    @State private var confirmClearRecents = false

    var body: some View {
        Form {
            Section(tr("البحث", "Search")) {
                Menu {
                    Button(tr("مسح سجل البحث", "Clear search history"), systemImage: "trash", role: .destructive) {
                        confirmClearRecents = true
                    }
                    .disabled(recentCount == 0)
                } label: {
                    SettingRow(title: tr("سجل البحث", "Search history"), systemImage: "clock.arrow.circlepath", color: .gray) {
                        HStack(spacing: 4) {
                            Text(recentCount > 0 ? Num.format(recentCount) : tr("فارغ", "Empty"))
                            Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                    }
                }
                .tint(.primary)
            }
            Section(tr("الرواتب والاستقطاعات", "Payroll and deductions")) {
                NavigationLink {
                    SavedMonthsView()
                } label: {
                    SettingRow(title: tr("الأشهر المحفوظة", "Saved months"), systemImage: "calendar", color: .blue) {
                        Text(Num.format(months.count)).foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    ExecutionAccountsView()
                } label: {
                    SettingRow(title: tr("حسابات جهات التنفيذ", "Execution accounts"), systemImage: "building.columns.fill", color: .teal) {
                        Text(Num.format(((try? ExecutionAccountStore.decode(accountData)) ?? []).count)).foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    OfficialBooksView()
                } label: {
                    SettingRow(title: tr("الأرشيف", "Archive"), systemImage: "doc.viewfinder", color: .indigo) {
                        Text(Num.format(OfficialBookStore.shared.books.count)).foregroundStyle(.secondary)
                    }
                }
            }
            staffSection
            TransferReferenceRecoverySection()
            storageSection
        }
        .onAppear { recentCount = RecentSearches.items.count }
        .confirmationDialog(tr("مسح سجل البحث؟", "Clear search history?"), isPresented: $confirmClearRecents, titleVisibility: .visible) {
            Button(tr("مسح", "Clear"), role: .destructive) {
                RecentSearches.clear()
                recentCount = 0
            }
        } message: {
            Text(tr("تُحذف قائمة آخر من بحثت عنهم. بيانات الرواتب والملاك لا تتأثر.",
                    "The recently viewed list is removed. Payroll and staff data are not affected."))
        }
        .navigationTitle(tr("البيانات المحفوظة", "Saved data"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(months.count)-\(importState.version)-\(bookStore.revision)") {
            await updateStorage()
        }
        .refreshable { await updateStorage() }
    }

    private func updateStorage() async {
        let measured = await Self.measureStorage(of: context.container, detailed: true)
        guard !Task.isCancelled else { return }
        storage = measured
        measurementFailed = measured == nil
    }

    // MARK: - الملاك

    private var staffSection: some View {
        Section {
            if StaffInfo.count == 0 {
                Text(tr("لا توجد سجلات ملاك محفوظة. استورد ملف Access الأصلي أدناه.", "No staff records are saved. Import the original Access file below."))
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(tr("عدد الموظفين", "Employees")) {
                    Text(Num.format(StaffInfo.count))
                }
                LabeledContent(tr("الملف", "File")) {
                    Text(StaffInfo.fileName).lineLimit(1)
                }
                LabeledContent(tr("حجم الملف المستورد", "Imported file size")) {
                    Text(StaffInfo.sourceBytes.map { Num.bytes($0) } ?? tr("غير مسجّل", "Not recorded"))
                }
                if let date = StaffInfo.importedAt {
                    LabeledContent(tr("تاريخ الاستيراد", "Imported")) {
                        Text(date.formatted(.dateTime.year().month().day().locale(AppSettings.locale)))
                    }
                }
                Button(tr("حذف بيانات الملاك", "Delete staff data"), role: .destructive) {
                    confirmStaffDelete = true
                }
            }
            Button {
                ImportCenter.shared.pickStaff()
            } label: {
                Label(StaffInfo.count == 0 ? tr("استيراد ملف الملاك", "Import staff database")
                                           : tr("إعادة استيراد الملاك", "Reimport staff database"),
                      systemImage: "square.and.arrow.down")
            }
        } header: {
            Text(tr("الملاك", "Staff"))
        } footer: {
            Text(tr("اختر ملف Access الأصلي (‎.accdb أو ‎.mdb)، وليس كشف الرواتب. الاستيراد الجديد يستبدل الملاك القديم بعد نجاح القراءة فقط.",
                    "Choose the original Access file (.accdb or .mdb), not a payroll sheet. The old staff data is replaced only after a successful import."))
        }
        .id(importState.version)
        .confirmationDialog(tr("حذف بيانات الملاك؟", "Delete staff data?"), isPresented: $confirmStaffDelete, titleVisibility: .visible) {
            Button(tr("حذف", "Delete"), role: .destructive) { importState.deleteAll() }
        }
    }

    // MARK: - مساحة البيانات

    private var storageSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(tr("إجمالي البيانات المحلية", "Total local data"))
                    Spacer()
                    if let storage {
                        Text(Num.bytes(storage.total))
                            .font(.title2.weight(.bold).monospacedDigit())
                    } else {
                        if measurementFailed { Text("—") } else { ProgressView() }
                    }
                }

                StorageBar(segments: segments.filter { $0.bytes > 0 })

                ForEach(segments) { segment in
                    HStack(spacing: 10) {
                        Circle().fill(segment.color).frame(width: 10, height: 10)
                        Text(segment.name)
                        Spacer()
                        Text(Num.bytes(segment.bytes))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text(tr("مساحة البيانات", "Storage"))
        } footer: {
            if measurementFailed || (storage != nil && storage?.tables == nil) {
                Text(tr("تعذّر تفصيل المساحة الآن. اسحب لتحديث القياس.", "Storage details are unavailable. Pull to measure again."))
            } else {
                Text(tr("يشمل حجم كل فئة فهارسها. المساحة المشتركة تشمل صفحات قاعدة البيانات المتاحة لإعادة الاستخدام وملفاتها المساندة.",
                        "Each category includes its indexes. Shared database space includes reusable pages and supporting files."))
            }
        }
    }

    private var segments: [StorageSegment] {
        guard let storage else { return [] }
        var rows: [StorageSegment] = []
        if let tables = storage.tables {
            rows = [
                .init(name: tr("الرواتب", "Payroll"), bytes: tables.payroll, color: .blue),
                .init(name: tr("الاستقطاعات", "Deductions"), bytes: tables.deductions, color: .purple),
                .init(name: tr("الملاك", "Staff"), bytes: tables.staff, color: .teal),
                .init(name: tr("مساحة قاعدة البيانات المشتركة", "Shared database space"), bytes: storage.database - tables.total, color: .gray)
            ]
        } else {
            rows.append(.init(name: tr("قاعدة البيانات على الجهاز", "On-device database"), bytes: storage.database, color: .teal))
        }
        rows.append(.init(name: tr("ملفات الأرشيف", "Archive files"), bytes: storage.archive, color: .brown))
        for row in [
            StorageSegment(name: tr("إعادة المبالغ", "Refunds"), bytes: storage.refunds, color: .mint),
            StorageSegment(name: tr("بيانات الكشوف والحسابات والإعدادات", "Report data, accounts and preferences"), bytes: storage.preferences + (storage.tables?.accounts ?? 0), color: .orange),
            StorageSegment(name: tr("ملفات التخزين المؤقت", "Caches"), bytes: storage.caches, color: .pink),
            StorageSegment(name: tr("ملفات محلية أخرى", "Other local files"), bytes: storage.other, color: .cyan)
        ] where row.bytes > 0 { rows.append(row) }
        return rows
    }

    static func measureStorage(of container: ModelContainer, detailed: Bool = false) async -> SavedDataStorage? {
        guard let url = container.configurations.first?.url else { return nil }
        let job = Task.detached(priority: .utility) {
            try? SavedDataStorage(databaseURL: url, archiveURL: OfficialBookFiles.root, refundsURL: RefundStorage.local.root,
                                  library: .libraryDirectory, documents: .documentsDirectory, measureTables: detailed)
        }
        return await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
    }
}

struct StorageSegment: Identifiable {
    let name: String
    let bytes: Int64
    let color: Color
    var id: String { name }
}

/// شريط أفقي مقسّم حسب حجم قاعدة البيانات وملفات الأرشيف.
private struct StorageBar: View {
    let segments: [StorageSegment]

    var body: some View {
        GeometryReader { geo in
            let total = max(segments.reduce(Int64(0)) { $0 + $1.bytes }, 1)
            let spacing: CGFloat = 2
            let usable = geo.size.width - spacing * CGFloat(max(segments.count - 1, 0))
            HStack(spacing: spacing) {
                ForEach(segments) { segment in
                    segment.color
                        .frame(width: max(usable * CGFloat(segment.bytes) / CGFloat(total), 2))
                }
            }
        }
        .frame(height: 14)
        .background(Color(.tertiarySystemFill))
        .clipShape(Capsule())
    }
}

/// صف إعداد: أيقونة ملوّنة + عنوان (وسطر وصف اختياري) + عنصر تحكم في الطرف الآخر.
struct SettingRow<Trailing: View>: View {
    let title: String
    let systemImage: String
    let color: Color
    var subtitle: String? = nil
    var subtitleColor: Color = .secondary
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(subtitleColor).lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            trailing()
        }
    }
}

/// الأشهر المحفوظة مع عدد السجلات، والحذف بالسحب.
private struct SavedMonthsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse), SortDescriptor(\PayrollMonth.importedAt, order: .reverse)])
    private var months: [PayrollMonth]
    @State private var monthToDelete: PayrollMonth?

    var body: some View {
        List {
            ForEach(months) { month in
                VStack(alignment: .leading, spacing: 3) {
                    Text(month.name).font(.body.weight(.medium))
                    Text(tr("\(Num.format(month.employeeCount)) موظف · \(Num.format(month.deductionCount)) استقطاع",
                            "\(Num.format(month.employeeCount)) employees · \(Num.format(month.deductionCount)) deductions"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button(tr("حذف", "Delete"), systemImage: "trash", role: .destructive) {
                        monthToDelete = month
                    }
                }
                .appContextMenu(month.name, icon: "calendar") {
                    ContextAction(tr("حذف الشهر", "Delete month"), systemImage: "trash", role: .destructive) { monthToDelete = month }
                }
            }
        }
        .overlay {
            if months.isEmpty {
                ContentUnavailableView(tr("لا توجد أشهر", "No months"), systemImage: "calendar")
            }
        }
        .navigationTitle(tr("الأشهر المحفوظة", "Saved months"))
        .confirmationDialog(
            tr("حذف بيانات \(monthToDelete?.name ?? "")؟", "Delete \(monthToDelete?.name ?? "")?"),
            isPresented: Binding(get: { monthToDelete != nil }, set: { if !$0 { monthToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button(tr("حذف", "Delete"), role: .destructive) {
                guard let name = monthToDelete?.name else { return }
                guard !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else {
                    ImportCenter.shared.message = tr("انتظر انتهاء العملية الحالية قبل الحذف.", "Wait for the current operation before deleting data.")
                    return
                }
                ImportCenter.shared.isBusy = true
                let importer = DataImporter(modelContainer: context.container)
                Task {
                    defer { ImportCenter.shared.isBusy = false }
                    do {
                        await WorkspaceSync.shared.rememberPoint("delete")
                        try await importer.delete(month: name)
                        BackupManager.shared.markChanged()
                        BankStatementCache.shared.invalidate()
                        await SearchIndex.shared.invalidate()
                    } catch { ImportCenter.shared.message = error.localizedDescription }
                }
            }
        }
    }
}

/// يُقرأ الإصدار المختصر من الملف المثبّت. يُحفظ رقم البناء المستقل داخل الحزمة ومصدر AltStore.
enum AppVersion {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0" }
    static var label: String { tr("الإصدار \(version)", "Version \(version)") }
}
