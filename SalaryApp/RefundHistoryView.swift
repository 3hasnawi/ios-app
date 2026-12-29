import SwiftUI
import SwiftData

struct RefundHistoryView: View {
    let storage: RefundStorage
    var creationMonth: String? = nil
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse)]) private var months: [PayrollMonth]
    @State private var records: [RefundStorage.Archived] = []
    @State private var editor: RefundDraft?
    @State private var pendingDelete: RefundStorage.Archived?
    @State private var deleting = false
    @State private var error: String?

    var body: some View {
        List {
            if let creationMonth {
                NavigationLink { EmployeeRefundView(month: creationMonth) } label: {
                    if RefundDraft.shared.rows.isEmpty {
                        Label(tr("دفعة جديدة", "New batch"), systemImage: "plus.circle")
                    } else {
                        Label(tr("متابعة المسودة", "Resume draft"), systemImage: "square.and.pencil")
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            else if records.isEmpty { Text(tr("لا توجد دفعات محفوظة.", "No saved batches.")) }
            let grouped = Dictionary(grouping: records, by: startOfMonth)
            ForEach(grouped.keys.sorted(by: >), id: \.self) { period in
                Section(period.formatted(.dateTime.month(.wide).year())) {
                    ForEach(grouped[period] ?? []) { record in
                        historyRow(record)
                    }
                }
            }
        }
        .navigationTitle(creationMonth == nil ? tr("الدفعات المحفوظة", "Saved batches") : tr("إعادة المبالغ", "Employee refunds"))
        .disabled(deleting)
        .task {
            do { records = try await Task.detached { [storage] in try storage.archived() }.value }
            catch { self.error = error.localizedDescription }
        }
        .sheet(item: $editor) { session in
            NavigationStack {
                EmployeeRefundView(editing: session, months: months.filter { $0.employeeCount > 0 }.map(\.name)) { updated in
                    if let index = records.firstIndex(where: { $0.id == updated.id }) {
                        records[index] = updated
                        records.sort(by: RefundStorage.Archived.newestFirst)
                    }
                }
            }
        }
        .alert(tr("حذف الدفعة المحفوظة؟", "Delete saved batch?"),
               isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
               presenting: pendingDelete) { record in
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
            Button(tr("حذف الدفعة", "Delete batch"), role: .destructive) {
                deleting = true
                Task {
                    defer { deleting = false }
                    do {
                        await WorkspaceSync.shared.rememberPoint("delete")
                        try await Task.detached { [storage] in try storage.delete(record) }.value
                        BackupManager.shared.markChanged()
                        records.removeAll { $0.id == record.id }
                    } catch { self.error = error.localizedDescription }
                }
            }
        } message: { record in
            Text(tr("سيُحذف سجل الدفعة المؤرخة", "Permanently delete the batch dated") + " " + record.snapshot.date.formatted(date: .numeric, time: .omitted) + "؟")
        }
    }
    private func startOfMonth(_ item: RefundStorage.Archived) -> Date {
        Calendar.current.dateInterval(of: .month, for: item.snapshot.date)?.start ?? item.snapshot.date
    }
    private func historyRow(_ record: RefundStorage.Archived) -> some View {
        NavigationLink {
            RefundArchivedDetail(record: record, storage: storage, onDelete: {
                records.removeAll { $0.id == record.id }
            }) { updated in
                if let index = records.firstIndex(where: { $0.id == updated.id }) { records[index] = updated; records.sort(by: RefundStorage.Archived.newestFirst) }
            }
        } label: {
            VStack(alignment: .leading) {
                Text(record.snapshot.date, format: .dateTime.year().month().day())
                if let total = record.snapshot.enteredTotal {
                    Label(Money.format(Double(total)), systemImage: "checkmark.circle.fill").font(.headline.monospacedDigit()).foregroundStyle(.teal)
                } else {
                    Label(tr("مبالغ غير مكتملة", "Incomplete amounts"), systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                }
                Text([record.snapshot.source, record.snapshot.payrollMonths,
                      tr("عدد المنتسبين", "Employees") + " " + String(record.snapshot.rows.count)]
                    .filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("refundHistoryRow")
        .appContextMenu(tr("إعادة المبالغ", "Refunds"), icon: "arrow.uturn.right.circle.fill", detail: record.snapshot.source) {
            if let total = record.snapshot.enteredTotal { CopyAmount(Double(total)) }
            ContextAction(tr("تعديل الدفعة", "Edit batch"), systemImage: "pencil") {
                editor = RefundDraft(storage: storage, editing: record)
            }.accessibilityIdentifier("editSavedRefund")
            ContextAction(role: .destructive) { pendingDelete = record } label: {
                Label(tr("حذف الدفعة", "Delete batch"), systemImage: "trash")
            }.accessibilityIdentifier("deleteSavedRefund")
        }
    }
}

struct RefundArchivedDetail: View {
    @State var record: RefundStorage.Archived
    let storage: RefundStorage
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse)]) private var months: [PayrollMonth]
    @State private var editor: RefundDraft?
    @State private var confirming = false
    @State private var tab = 0
    let onSaved: (RefundStorage.Archived) -> Void
    private var snapshot: RefundSnapshot { record.snapshot }
    @State private var previewBank: Bool?
    @State private var exporting = false
    @State private var error: String?
    @State private var preview: StatementPDF?
    @State private var previewFolder: URL?

    private func output(_ batch: EmployeeRefund.Batch, _ choice: EmployeeRefundExport.Output? = nil, previewPDF: Bool = false) {
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let current = snapshot
                let urls = try await PDFWork.run { try EmployeeRefundExport.make(batch, date: current.date, letters: current.letters, only: choice) }
                guard let first = urls.first else { return }
                let folder = first.deletingLastPathComponent()
                if previewPDF {
                    if case .letter(let raf) = choice { previewBank = raf } else { previewBank = nil }
                    previewFolder = folder
                    let date = snapshot.date
                    preview = StatementPDF(url: first, excel: choice == .roster ? {
                        try await ReportFiles.table(name: "قائمة منتسبي إعادة المبالغ", format: .excel) {
                            EmployeeRefundExport.roster(batch, on: date)
                        }
                    } : nil)
                } else {
                    ActivityShare.present(urls) { _ in try? FileManager.default.removeItem(at: folder) }
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func bankFiles(_ batch: EmployeeRefund.Batch) -> some View {
        Section(tr("ملفات المصارف", "Bank files")) {
            ForEach(batch.groups, id: \.code) { group in
                let title = "\(group.bank.name) · \(group.code).csv"
                Button { output(batch, .csv(group.code)) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(title, systemImage: "square.and.arrow.up")
                        Text(Money.format(Double(group.total)) + " · " + tr("عدد المنتسبين", "Employees") + " " + Money.format(Double(group.payments.count)))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Button(tr("تصدير جميع الملفات", "Export all files"), systemImage: "square.and.arrow.up") { output(batch) }
        }
    }

    var body: some View {
        List {
            LabeledContent(tr("تاريخ الدفعة", "Batch date")) { Text(snapshot.date, format: .dateTime.year().month().day()) }
            if !snapshot.source.isEmpty { LabeledContent(tr("جهة الإعادة", "Refund source"), value: snapshot.source) }
            LabeledContent(tr("شهر الرواتب", "Payroll month"), value: snapshot.payrollMonths)
            let plan = try? snapshot.plan()
            if let batch = plan {
                LabeledContent(tr("المجموع الكلي", "Grand total"), value: Money.format(Double(batch.total)))
                Picker(tr("تفاصيل الدفعة", "Batch details"), selection: $tab) {
                    Text(tr("مصارف الدفعة", "Banks")).tag(0)
                    Text(tr("الكشف", "Statement")).tag(1)
                    Text(tr("الكتب وCSV", "Letters & CSV")).tag(2)
                }.pickerStyle(.segmented).accessibilityIdentifier("refundTabs")
                if tab == 1 {
                    Button(tr("معاينة الكشف وطباعته", "Preview and print"), systemImage: "printer") {
                        output(batch, .roster, previewPDF: true)
                    }
                }
                if tab != 2 {
                    Section(tr("ملخص المصارف", "Bank summary")) {
                        ForEach(batch.groups, id: \.code) { group in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(group.bank.name).font(.headline)
                                LabeledContent(tr("عدد المنتسبين", "Employees") + " " + String(group.payments.count),
                                               value: Money.format(Double(group.total))).monospacedDigit()
                                Text(group.bank.bic).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                } else {
                    Section(tr("كتب الدفعة", "Batch letters")) {
                        ForEach([true, false], id: \.self) { raf in
                            if batch.groups.contains(where: { $0.isRafidain == raf }) {
                                Button(raf ? tr("كتاب الرافدين", "Rafidain letter") : tr("كتاب الرشيد والمصارف الأخرى", "Other banks letter"), systemImage: "doc.text.magnifyingglass") {
                                    output(batch, .letter(rafidain: raf), previewPDF: true)
                                }
                            }
                        }
                    }
                    bankFiles(batch)
                }
            } else {
                Text(tr("راجع بيانات الدفعة من خيار التعديل لتجهيز ملفاتها.", "Review the saved batch details to generate its files.")).foregroundStyle(.secondary)
            }
            if tab == 1 || plan == nil { RefundPeople(rows: snapshot.rows) }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .toolbar {
            Menu {
                Button(tr("تعديل الدفعة", "Edit batch"), systemImage: "pencil") {
                    editor = RefundDraft(storage: storage, editing: record)
                }
                Button(tr("حذف الدفعة", "Delete batch"), systemImage: "trash", role: .destructive) { confirming = true }
            } label: { Label(tr("خيارات الدفعة", "Batch options"), systemImage: "ellipsis.circle") }
        }
        .disabled(exporting)
        .sheet(item: $editor) { session in
            NavigationStack {
                EmployeeRefundView(editing: session, months: months.filter { $0.employeeCount > 0 }.map(\.name)) {
                    record = $0
                    onSaved($0)
                }
            }
        }
        .alert(tr("حذف الدفعة المحفوظة؟", "Delete saved batch?"), isPresented: $confirming) {
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
            Button(tr("حذف الدفعة", "Delete batch"), role: .destructive) {
                exporting = true
                Task {
                    defer { exporting = false }
                    do {
                        await WorkspaceSync.shared.rememberPoint("delete")
                        try await Task.detached { [storage, record] in try storage.delete(record) }.value
                        BackupManager.shared.markChanged()
                        dismiss()
                        onDelete()
                    } catch { self.error = error.localizedDescription }
                }
            }
        } message: { Text(snapshot.date, format: .dateTime.year().month().day()) }
        .fullScreenCover(item: $preview, onDismiss: {
            if let folder = previewFolder { try? FileManager.default.removeItem(at: folder); previewFolder = nil }
        }) { file in
            if let raf = previewBank {
                RefundBookPreview(file: file, record: record, rafidain: raf, storage: storage) { record = $0; onSaved($0) }
            } else if let batch = try? snapshot.plan() {
                RefundRosterPreview(original: file, batch: batch, date: snapshot.date)
            } else { StatementPreview(file: file) }
        }
        .navigationTitle(tr("تفاصيل الدفعة", "Batch details"))
    }
}

private struct RefundPeople: View {
    let rows: [RefundDraftRow]
    @State private var search = ""
    var body: some View {
        let key = ArabicText.matchKey(search)
        let matches = rows.filter { row in
            let person = row.candidate.person
            return key.isEmpty || ArabicText.matchKey(person.name + " " + person.iban).contains(key)
        }
        Section(tr("المنتسبون", "Employees")) {
            TextField(tr("بحث بالاسم أو الآيبان", "Search name or IBAN"), text: $search)
            if !key.isEmpty {
                Text(tr("البحث يصفّي العرض فقط. يشمل الكشف كامل الدفعة.", "Search filters this view only. The report includes the entire batch."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(matches) { row in
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(row.candidate.person.name, value: Money.format(Double(EmployeeRefund.amount(row.amount) ?? 0))).personMenu(row.candidate.person.name, month: row.candidate.month) { CopyAmount(EmployeeRefund.amount(row.amount).map { Double($0) }) }
                    Text(row.candidate.person.bank).font(.caption)
                    Text(row.candidate.person.iban).accountMenu(row.candidate.person.iban).font(.caption.monospaced()).privacySensitive()
                }
            }
        }
    }
}

private struct RefundBookPreview: View {
    let file: StatementPDF
    @State var record: RefundStorage.Archived
    let rafidain: Bool
    let storage: RefundStorage
    let onSaved: (RefundStorage.Archived) -> Void
    @State private var replacement: StatementPDF?
    @State private var editing = false
    @State private var saving = false
    @State private var draft = RefundLetterSettings()

    init(file: StatementPDF, record: RefundStorage.Archived, rafidain: Bool, storage: RefundStorage, onSaved: @escaping (RefundStorage.Archived) -> Void) {
        self.file = file
        _record = State(initialValue: record)
        self.rafidain = rafidain
        self.storage = storage
        self.onSaved = onSaved
    }
    var body: some View {
        StatementPreview(file: replacement ?? file) {
            draft = rafidain ? record.snapshot.letters.rafidain : record.snapshot.letters.otherBanks
            editing = true
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                CustomTransferTemplateEditor(template: draft.editorTemplate, monthName: record.snapshot.month ?? "", bookID: "refund", canEditAccount: false, originalPDF: { form in
                    try await EmployeeRefundExport.preview(form, snapshot: record.snapshot, rafidain: rafidain)
                }) { form in
                    try draft.applyEditor(form)
                    try await save()
                }
            }
        }
        .onDisappear { if let replacement { try? FileManager.default.removeItem(at: replacement.url.deletingLastPathComponent()) } }
    }
    private func save() async throws {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        var updated = record.snapshot
        if rafidain { updated.letters.rafidain = draft } else { updated.letters.otherBanks = draft }
        let (saved, url) = try await Task.detached { [updated, record, storage, rafidain] in
            let batch = try updated.plan()
            let files = try EmployeeRefundExport.make(batch, date: updated.date, letters: updated.letters, only: .letter(rafidain: rafidain))
            guard let url = files.first else { throw CocoaError(.fileNoSuchFile) }
            do { return (try storage.replace(record, with: updated), url) }
            catch { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); throw error }
        }.value
        let previous = replacement
        replacement = StatementPDF(url: url)
        record = saved
        onSaved(saved)
        BackupManager.shared.markChanged()
        editing = false
        if let previous { try? FileManager.default.removeItem(at: previous.url.deletingLastPathComponent()) }
    }
}

private struct RefundRosterPreview: View {
    let original: StatementPDF
    let batch: EmployeeRefund.Batch
    let date: Date
    @State private var workplace = false
    @State private var alternate: StatementPDF?
    @State private var failure: String?

    var body: some View {
        let file = workplace ? alternate ?? original : original
        StatementPreview(file: file, refundWorkplace: $workplace)
            .id(file.id)
            .disabled(workplace && alternate == nil)
            .overlay { if workplace && alternate == nil { ProgressView() } }
            .task(id: workplace) {
                guard workplace, alternate == nil else { return }
                do {
                    let url = original.url.deletingLastPathComponent().appendingPathComponent("كشف إعادة المبالغ - محل العمل.pdf")
                    let current = batch, issued = date
                    try await PDFWork.run {
                        try PDFReportWriter.write(EmployeeRefundExport.roster(current, on: issued, workplace: true), to: url)
                    }
                    try Task.checkCancellation()
                    alternate = StatementPDF(url: url, excel: {
                        try await ReportFiles.table(name: "قائمة منتسبي إعادة المبالغ", format: .excel) {
                            EmployeeRefundExport.roster(current, on: issued, workplace: true)
                        }
                    })
                } catch {
                    guard !Task.isCancelled else { return }
                    workplace = false
                    failure = error.localizedDescription
                }
            }
            .alert(tr("تعذّر عرض محل العمل", "Unable to display workplace"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button(tr("حسناً", "OK")) {}
            } message: { Text(failure ?? "") }
    }
}
