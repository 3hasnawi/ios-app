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
    @State private var selectedPerson: SalaryTrust.Person?
    @State private var selectingEntries = false
    @State private var selectedIDs = Set<String>()
    init(initialStatus: SalaryTrust.PaymentFilter = .all) {
        _filterStatus = State(initialValue: initialStatus)
    }
    private var ledger: SalaryTrust.Ledger? { try? SalaryTrust.decode(stored) }
    private var availableMonths: [Int] { Array(Set((ledger?.entries ?? []).map { $0.year * 100 + $0.month })).sorted(by: >) }
    private var visible: [SalaryTrust.Entry] {
        SalaryTrust.filtered(ledger?.entries ?? [], month: filterMonth, status: filterStatus, search: search)
    }
    var body: some View {
        List {
            if let ledger {
                let visible = SalaryTrust.filtered(ledger.entries, month: filterMonth, status: filterStatus, search: search)
                let people = SalaryTrust.people(visible)
                Section {
                    LabeledContent(tr("المتبقي حسب الفلاتر", "Outstanding for current filters"), value: Money.format(Double(SalaryTrust.outstanding(visible))))
                    LabeledContent(tr("الأسماء الظاهرة", "Visible people"), value: Num.format(people.count))
                    LabeledContent(tr("قيود الأشهر الظاهرة", "Visible monthly entries"), value: Num.format(visible.count))
                    Text("\(filterMonth == 0 ? tr("كل الأشهر", "All months") : SalaryTrust.monthLabel(filterMonth)) · \(filterStatus.title)")
                        .font(.caption).foregroundStyle(.secondary)
                    let unresolved = visible.filter(\.reviewPending).count
                    if unresolved > 0 { Text(tr("\(Num.format(unresolved)) قيد للمراجعة مستبعد من المتبقي.", "\(unresolved) entries needing review are excluded from the balance.")).font(.caption).foregroundStyle(.orange) }
                }
                Section {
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

                }
                Section {
                    Button(tr("كشف شهري", "Monthly statement"), systemImage: "doc.text.magnifyingglass") {
                        reportRequest = .init(entries: [], month: SalaryTrust.monthLabel(filterMonth), status: "", query: "",
                            ledgerData: stored, preview: true, monthlyPeriod: filterMonth)
                    }.disabled(filterMonth == 0 || !ledger.entries.contains { $0.year * 100 + $0.month == filterMonth })
                }
                Section(tr("الأسماء", "People")) {
                    ForEach(people) { person in
                        let row = HStack(alignment: .top) {
                                if selectingEntries {
                                    Image(systemName: person.entryIDs.isSubset(of: selectedIDs) ? "checkmark.circle.fill" : selectedIDs.isDisjoint(with: person.entryIDs) ? "circle" : "minus.circle.fill")
                                        .foregroundStyle(.teal)
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(person.name).font(.headline).privacySensitive()
                                    Text(tr("\(Num.format(person.entries.count)) شهر · المجموع: \(Money.format(Double(person.total)))", "\(person.entries.count) months · Total: \(Money.format(Double(person.total)))"))
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text(tr("المتبقي المؤكد: \(Money.format(Double(person.remaining)))", "Confirmed outstanding: \(Money.format(Double(person.remaining)))"))
                                        .font(.caption.weight(.semibold))
                                    if person.reviewTotal > 0 {
                                        Text(tr("توجد قيود للمراجعة مستبعدة من المتبقي.", "Entries needing review are excluded from outstanding."))
                                            .font(.caption).foregroundStyle(.orange)
                                    }
                                }
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        Group {
                            if selectingEntries {
                                Button {
                                    if person.entryIDs.isSubset(of: selectedIDs) { selectedIDs.subtract(person.entryIDs) }
                                    else { selectedIDs.formUnion(person.entryIDs) }
                                } label: { row }
                            } else { row.accessibilityAction(named: Text(tr("تعديل", "Edit"))) { selectedPerson = person } }

                        }
                        .contextMenu {
                            Button(tr("تعديل", "Edit"), systemImage: "pencil") { selectedPerson = person }
                            Button(tr("معاينة المحدد PDF", "Preview selected PDF"), systemImage: "doc.richtext") {
                                let ids = selectedIDs.isDisjoint(with: person.entryIDs) ? person.entryIDs : selectedIDs
                                reportRequest = .init(entries: visible.filter { ids.contains($0.id) }, month: tr("القيود المحددة", "Selected entries"),
                                    status: filterStatus.title, query: search, ledgerData: stored, preview: true)
                            }

                        }
                    }
                }
            } else { Text(tr("تعذّر قراءة دفتر الأمانات؛ لم تتغير البيانات.", "Could not read the trust ledger; data was not changed.")).foregroundStyle(.red) }
        }
        .searchable(text: $search, prompt: tr("البحث بالاسم", "Search by name"))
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
                    Picker(tr("الشهر", "Month"), selection: $filterMonth) {
                        Text(tr("كل الأشهر", "All months")).tag(0)
                        ForEach(availableMonths, id: \.self) { month in Text(SalaryTrust.monthLabel(month)).tag(month) }
                    }
                    Picker(tr("حالة الصرف", "Payment status"), selection: $filterStatus) {
                        ForEach(SalaryTrust.PaymentFilter.allCases) { status in Text(status.title).tag(status) }
                    }
                    if filterMonth != 0 || filterStatus != .all {
                        Button(tr("مسح الفلاتر", "Clear filters"), systemImage: "xmark.circle") { filterMonth = 0; filterStatus = .all }
                    }
                } label: {
                    Image(systemName: filterMonth != 0 || filterStatus != .all ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(tr("فلترة الشهر وحالة الصرف", "Filter month and payment status"))
                Menu {
                    Button(tr("معاينة الكشف", "Preview report"), systemImage: "doc.text.magnifyingglass") { prepareReport(preview: true) }.disabled(visible.isEmpty)
                    Button(tr("تصدير كل الأمانات إلى Excel", "Export all trusts to Excel"), systemImage: "tablecells") {
                        guard let ledger else { return }
                        reportRequest = .init(entries: SalaryTrust.filtered(ledger.entries, month: 0, status: .all, search: ""), month: tr("كل الأشهر", "All months"), status: SalaryTrust.PaymentFilter.all.title, query: "", ledgerData: stored, preview: false, fullExcel: true, bookTitles: Dictionary(uniqueKeysWithValues: OfficialBookStore.shared.books.map { ($0.id, $0.title) }))
                    }.disabled(ledger?.entries.isEmpty != false)
                    Button(tr("تصدير الكشف", "Export report"), systemImage: "square.and.arrow.up") { prepareReport(preview: false) }.disabled(visible.isEmpty)
                    Button(selectingEntries ? tr("إلغاء التحديد", "Cancel selection") : tr("تحديد للمعاينة", "Select for preview"), systemImage: selectingEntries ? "xmark.circle" : "checkmark.circle") {
                        selectingEntries.toggle(); selectedIDs.removeAll()
                    }.disabled(ledger?.entries.isEmpty != false)
                } label: { Image(systemName: "ellipsis").rotationEffect(.degrees(90)) }
                .accessibilityLabel(tr("خيارات الأمانات", "Trust options"))
            }
        }
        .sheet(item: $selectedPerson) { person in
            NavigationStack { SalaryTrustPersonView(personID: person.id, stored: $stored) }.presentationDragIndicator(.visible)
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
    private func prepareReport(preview: Bool) {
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

/// كل الأشهر تظهر عند فتح الاسم حتى لو كانت قائمة الأسماء مفلترة بشهر أو حالة.
struct SalaryTrustPersonView: View {
    let personID: String
    @Binding var stored: Data
    @Environment(\.dismiss) private var dismiss
    @State private var reportMonths = Set<String>()
    @State private var selectingPDF = false
    @State private var monthReport: SalaryTrustReportRequest?
    private var person: SalaryTrust.Person? {
        guard let ledger = try? SalaryTrust.decode(stored) else { return nil }
        return SalaryTrust.people(ledger.entries).first { $0.id == personID }
    }
    var body: some View {
        List {
            if let person {
                Section {
                    Text(person.name).font(.headline).privacySensitive()
                    LabeledContent(tr("عدد الأشهر", "Months"), value: Num.format(person.entries.count))
                    LabeledContent(tr("مجموع كل الأشهر", "Total for all months"), value: Money.format(Double(person.total)))
                    LabeledContent(tr("المصروف المؤكد", "Confirmed paid"), value: Money.format(Double(person.paid)))
                    LabeledContent(tr("المتبقي المؤكد", "Confirmed outstanding"), value: Money.format(Double(person.remaining)))
                    if person.reviewTotal > 0 {
                        LabeledContent(tr("مبالغ للمراجعة", "Amounts needing review"), value: Money.format(Double(person.reviewTotal)))
                            .foregroundStyle(.orange)
                        Text(tr("مبالغ المراجعة ضمن المجموع، ولا تدخل في المصروف أو المتبقي المؤكد.", "Review amounts are included in the total but excluded from confirmed paid and outstanding."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(tr("كل أشهر هذا الاسم، بغض النظر عن فلاتر القائمة السابقة.", "Every month for this name, regardless of the previous list filters."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                SalaryTrustMonthlyPayout(person: person, stored: $stored)
                Section(tr("تفاصيل الأشهر وتحرير القيود", "Monthly details and entry editing")) {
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
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(SalaryTrust.monthLabel(entry.year * 100 + entry.month)).font(.headline)
                                        Spacer()
                                        Text(Money.format(Double(entry.amount))).font(.headline).monospacedDigit()
                                    }
                                    Text(SalaryTrust.paymentStatus(entry)).font(.caption.weight(.semibold))
                                        .foregroundStyle(entry.reviewPending ? Color.orange : Color.secondary)
                                    Text(tr("الحالة بالملف: \(entry.importedStatus.orDash)", "File status: \(entry.importedStatus.orDash)"))
                                        .font(.caption).privacySensitive()
                                    Text(tr("تاريخ الصرف: \(entry.displayPaymentDate.orDash)", "Payment date: \(entry.displayPaymentDate.orDash)"))
                                        .font(.caption).foregroundStyle(.secondary).privacySensitive()
                                    if !entry.displayNotes.isEmpty {
                                        Text(tr("الملاحظات: \(entry.displayNotes)", "Notes: \(entry.displayNotes)"))
                                            .font(.caption).foregroundStyle(.secondary).privacySensitive()
                                    }
                                    if !(entry.bookIds ?? []).isEmpty {
                                        Label(tr("كتاب مرتبط", "Linked document"), systemImage: "paperclip").font(.caption).foregroundStyle(.teal)
                                    }
                                }
                            }
                            }
                        }
                        .contextMenu {
                            Button(tr("معاينة المحدد PDF", "Preview selected PDF"), systemImage: "doc.richtext") {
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
        .sheet(item: $monthReport) { SalaryTrustPreviewSheet(request: $0) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button(selectingPDF ? tr("إلغاء تحديد الأشهر", "Cancel month selection") : tr("تحديد أشهر للتصدير PDF", "Select months for PDF")) {
                        selectingPDF.toggle(); reportMonths.removeAll()
                    }
                } label: { Image(systemName: "doc.richtext") }
                .accessibilityLabel(tr("تصدير أشهر المنتسب", "Export selected months"))
            }
        }
        .navigationTitle(tr("أمانات المنتسب", "Person’s salary trust"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("إغلاق", "Close")) { dismiss() } } }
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
                        Button(tr("حفظ الصرف", "Save payment")) { savePayment() }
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
    private func savePayment() {
        guard let number = ArabicText.number(from: amount), number.isFinite, number > 0, number.rounded() == number,
              number <= Double(entry.remaining) else {
            problem = tr("أدخل مبلغاً لا يتجاوز المتبقي.", "Enter an amount no greater than the balance."); return
        }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Baghdad") ?? .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let stamp = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        change { $0.caseStatus = caseStatus; $0.note = entryNote; $0.payments.append(.init(id: UUID().uuidString, amount: Int64(number), bookNumber: bookNumber.trimmingCharacters(in: .whitespacesAndNewlines), bookDate: hasBookDate ? stamp : "", note: paymentNote.trimmingCharacters(in: .whitespacesAndNewlines))) }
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
