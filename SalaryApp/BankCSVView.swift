import SwiftUI
import UniformTypeIdentifiers

struct BankCSVView: View {
    nonisolated private struct Summary: Identifiable, Sendable {
        let id: String
        let bank: String
        let count: Int
        let total: Decimal
    }
    @State private var payer = ""
    @State private var account = ""
    @State private var information = ""
    @State private var filename = ""
    @State private var rows: [BankCSVPayment] = []
    @State private var banks: [Summary] = []
    @State private var busy = false
    @State private var message: String?
    @State private var editing = false
    @AppStorage(BankCSVLibrary.key) private var stored: Data?
    @State private var library = BankCSVLibrary()
    @State private var loadedData: Data?
    @State private var loaded = false
    @State private var savedBatch: BankCSVBatch?
    @State private var batchName = ""
    @State private var naming = false
    @State private var deleting: BankCSVBatch?
    @State private var editingPayments = false
    @State private var paymentBank: String?
    @State private var choosingBatch = false
    @State private var dirty = false
    @State private var switching = false
    private enum SectionMode: Hashable { case new, saved }
    @State private var section = SectionMode.new
    @State private var nextSection = SectionMode.new
    @State private var nextBatch: BankCSVBatch?

    @Environment(\.dynamicTypeSize) private var typeSize

    private var hasFile: Bool { !banks.isEmpty }
    private var canExport: Bool { hasFile && !payer.isEmpty && !busy }
    private var total: Decimal { banks.reduce(0) { $0 + $1.total } }
    private let card = RoundedRectangle(cornerRadius: 20, style: .continuous)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                sectionPicker
                if section == .saved && savedBatch == nil {
                    ContentUnavailableView(tr("لا توجد دفعات محفوظة", "No saved batches"), systemImage: "archivebox")
                } else {
                    if section == .saved, let savedBatch { batchSelector(savedBatch) }
                    if hasFile { overview }
                    if !filename.isEmpty { Label(filename, systemImage: "doc.text").font(.footnote).foregroundStyle(.secondary) }
                    if savedBatch != nil && rows.isEmpty && dirty {
                        Text(tr("لحفظ الدفعة مجددًا، استبدل ملف Excel من الخيارات. ويمكنك حذف الدفعة كاملة من القائمة نفسها.", "Replace the Excel workbook to save this batch again, or delete the batch from the same menu."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    payerCard
                        .contentShape(card)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("bankCSVPayerCard")
                        .appContextMenu(tr("الجهة الدافعة", "Payer"), icon: "building.columns.fill") { payerAction; CopyAccount(account) }
                        .disabled(busy || !loaded)
                    if hasFile { bankList }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(tr("حوالات CSV", "CSV transfers"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if section == .new || savedBatch != nil {
                        importAction
                        payerAction
                        paymentsAction
                        Divider()
                        saveAction
                        exportAction
                        if let savedBatch { deleteAction(savedBatch) }
                    } else {
                        Button(tr("دفعة جديدة", "New batch"), systemImage: "plus") { choose(.new, batch: nil) }
                    }
                } label: {
                    if busy { ProgressView() }
                    else { Image(systemName: "ellipsis.circle") }
                }
                .accessibilityLabel(tr("خيارات حوالات CSV", "CSV transfer options"))
                .accessibilityIdentifier("bankCSVOptions")
                .disabled(busy || !loaded)
            }
        }
        .sheet(isPresented: $editing) {
            BankCSVPayerSheet(payer: payer, account: account, information: information) { name, iban, note in
                payer = name; account = iban; information = note; dirty = true
            }
        }
        .task(id: stored) {
            let input = stored
            if loaded && loadedData == input { return }
            loaded = false
            do {
                let value = try await Task.detached { try BankCSVLibrary.read(input) }.value
                guard !Task.isCancelled, input == stored else { return }
                library = value; loadedData = input; loaded = true
                if section == .saved && !dirty && !editing && !editingPayments {
                    open(value.batches.first { $0.id == savedBatch?.id } ?? value.batches.first)
                }
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
        .alert(tr("اسم الدفعة", "Batch name"), isPresented: $naming) {
            TextField(tr("اسم الدفعة", "Batch name"), text: $batchName)
            Button(tr("حفظ", "Save")) { persist(removing: nil) }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(tr("حذف الدفعة المحفوظة؟", "Delete saved batch?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { batch in
            Button(tr("حذف", "Delete") + " " + batch.name, role: .destructive) { persist(removing: batch) }
        }
        .confirmationDialog(tr("تجاهل تعديلات الدفعة؟", "Discard batch changes?"), isPresented: $switching) {
            Button(tr("متابعة", "Continue"), role: .destructive) { section = nextSection; open(nextBatch) }
        }
        .sheet(isPresented: $editingPayments) {
            BankCSVPaymentsEditor(rows: $rows, bankCode: paymentBank) {
                banks = Self.summarize(rows); dirty = true
            }
        }
        .alert(tr("ملفات CSV", "CSV files"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(tr("إغلاق", "Close")) { message = nil }
        } message: { Text(message ?? "") }
    }

    private var sectionPicker: some View {
        Picker(tr("قسم الحوالات", "Batch section"), selection: Binding(get: { section }, set: { mode in
            guard mode != section else { return }
            choose(mode, batch: mode == .saved ? library.batches.first : nil)
        })) {
            Text(tr("دفعة جديدة", "New batch")).tag(SectionMode.new)
            Text(tr("دفعات محفوظة", "Saved batches")).tag(SectionMode.saved)
        }.pickerStyle(.segmented).disabled(busy || !loaded)
    }

    private var importAction: some View {
        Button(section == .new ? tr("استيراد ملف Excel", "Import Excel workbook") : tr("استبدال ملف Excel", "Replace Excel workbook"),
               systemImage: "square.and.arrow.down", action: pick)
    }

    private var payerAction: some View {
        ContextAction(tr("بيانات الدافع والحوالة", "Payer and remittance"), systemImage: "building.columns") { editing = true }
    }

    private var paymentsAction: some View {
        ContextAction(tr("تعديل الحوالات", "Edit payments"), systemImage: "pencil") { showPayments(bank: nil) }
            .disabled(!hasFile)
    }

    private func showPayments(bank: String?) {
        paymentBank = bank
        editingPayments = true
    }

    private var saveAction: some View {
        ContextAction(tr("حفظ الدفعة", "Save batch"), systemImage: "square.and.arrow.down.on.square") {
            batchName = savedBatch?.name ?? ""; naming = true
        }.disabled(!canExport)
    }

    private var exportAction: some View {
        ContextAction(tr("تصدير CSV", "Export CSV"), systemImage: "square.and.arrow.up", action: export)
            .disabled(!canExport)
    }

    private func deleteAction(_ batch: BankCSVBatch) -> some View {
        ContextAction(tr("حذف الدفعة", "Delete batch"), systemImage: "trash", role: .destructive) { deleting = batch }
    }

    private func batchSelector(_ batch: BankCSVBatch) -> some View {
        Button { choosingBatch = true } label: {
            HStack {
                Label(batch.name, systemImage: "archivebox")
                Spacer(minLength: 12)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .padding().frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: card)
            .contentShape(card)
        }
        .buttonStyle(.plain)
        .accessibilityHint(tr("اضغط لاختيار دفعة، أو اضغط مطولاً لإجراءات الدفعة.", "Tap to choose a batch or touch and hold for batch actions."))
        .appContextMenu(batch.name, icon: "archivebox.fill") {
            payerAction
            paymentsAction
            saveAction
            exportAction
            Divider()
            deleteAction(batch)
        }
        .confirmationDialog(tr("اختيار دفعة", "Choose batch"), isPresented: $choosingBatch) {
            ForEach(library.batches) { item in
                Button(item.name) { if item.id != batch.id { choose(.saved, batch: item) } }
            }
        }
        .disabled(busy || !loaded)
    }

    private func choose(_ mode: SectionMode, batch: BankCSVBatch?) {
        if dirty {
            nextSection = mode; nextBatch = batch; switching = true
        } else {
            section = mode; open(batch)
        }
    }

    private func open(_ batch: BankCSVBatch?) {
        savedBatch = batch; batchName = batch?.name ?? ""
        payer = batch?.payer ?? ""; account = batch?.account ?? ""; information = batch?.information ?? ""
        filename = batch?.filename ?? ""; rows = batch?.rows ?? []; banks = Self.summarize(rows)
        dirty = false
    }

    private func persist(removing removed: BankCSVBatch?) {
        guard !busy, loaded, loadedData == stored else { return }
        let input = stored, original = removed ?? savedBatch
        let batch = BankCSVBatch(id: original?.id ?? UUID(), name: batchName.trimmingCharacters(in: .whitespacesAndNewlines),
            filename: filename, payer: payer, account: account, information: information, rows: rows)
        var updated = library
        if let original, !updated.batches.contains(original) {
            message = tr("تغيّرت الدفعة المحفوظة. افتحها من جديد.", "The saved batch changed. Reopen it."); return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                if let removed { updated.batches.removeAll { $0.id == removed.id } }
                else if let i = updated.batches.firstIndex(where: { $0.id == batch.id }) { updated.batches[i] = batch }
                else { updated.batches.append(batch) }
                let value = updated
                let data = try await Task.detached {
                    if removed == nil { try batch.validate(forTransfer: true) }
                    return try JSONEncoder().encode(value)
                }.value
                guard !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting,
                      UserDefaults.standard.data(forKey: BankCSVLibrary.key) == input else {
                    throw BankCSVLibrary.error(tr("تغيّرت البيانات أو توجد عملية جارية. أعد المحاولة.", "Data changed or another operation is running. Try again."))
                }
                stored = data; loadedData = data; library = value
                section = .saved
                open(removed == nil ? batch : value.batches.first)
                BackupManager.shared.markChanged()
            } catch { message = error.localizedDescription }
        }
    }

    nonisolated private static func summarize(_ payments: [BankCSVPayment]) -> [Summary] {
        Dictionary(grouping: payments, by: \.bankCode).map { code, items in
            Summary(id: code, bank: items[0].bank.components(separatedBy: "/")[0].trimmingCharacters(in: .whitespaces),
                    count: items.count, total: items.reduce(Decimal.zero) { $0 + Decimal($1.amount) })
        }.sorted { $0.id < $1.id }
    }

    private var overview: some View {
        VStack(spacing: 8) {
            Text(tr("إجمالي الحوالات", "Transfer total")).font(.subheadline)
            ViewThatFits(in: .horizontal) {
                Text(total.formatted(.number.locale(AppSettings.locale))).font(.system(.largeTitle, design: .rounded).weight(.bold))
                Text(total.formatted(.number.locale(AppSettings.locale))).font(.title2.bold())
            }.monospacedDigit()
            Text(tr("دينار عراقي", "Iraqi dinars")).font(.caption)
            Divider().overlay(.white.opacity(0.32)).padding(.vertical, 2)
            HStack(spacing: 16) {
                Label(tr("الحوالات", "Transfers") + "  " + Num.format(rows.count), systemImage: "arrow.left.arrow.right")
                Label(tr("المصارف", "Banks") + "  " + Num.format(banks.count), systemImage: "building.columns")
            }.font(.footnote.weight(.semibold))
        }
        .multilineTextAlignment(.center).foregroundStyle(.white)
        .frame(maxWidth: .infinity).padding(16)
        .background(LinearGradient(colors: [Color(red: 0.09, green: 0.30, blue: 0.27), Color(red: 0.08, green: 0.23, blue: 0.25)], startPoint: .topTrailing, endPoint: .bottomLeading), in: card)
        .accessibilityElement(children: .combine)
    }

    private var payerCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("بيانات الدافع والحوالة", "Payer and remittance")).font(.headline).padding(.bottom, 4)
            if payer.isEmpty {
                Text(tr("من «خيارات»، أدخل اسم الجهة وحسابها وبيانات الحوالة.", "Choose Options to enter the payer, account and remittance information."))
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(verbatim: payer).font(.body.weight(.medium))
                Text(verbatim: "\u{2066}" + account + "\u{2069}").font(.system(.subheadline, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Divider().padding(.vertical, 5)
                Label(information, systemImage: "text.alignleading").font(.subheadline)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 15)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: card)
    }

    private var bankList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("الملفات حسب المصرف", "Files by bank")).font(.headline).padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(banks) { bank in
                    if bank.id != banks.first?.id { Divider() }
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: bank.bank).font(.body.weight(.medium))
                            Text(verbatim: bank.id + " · " + tr("عدد الحوالات", "Transfers") + " " + Num.format(bank.count))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        Text(bank.total.formatted(.number.locale(AppSettings.locale)))
                            .font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 12).frame(maxWidth: .infinity)
                    .contentShape(Rectangle()).accessibilityElement(children: .combine)
                    .appContextMenu(bank.bank, icon: "building.columns.fill", detail: tr("عدد الحوالات", "Transfers") + " · " + Num.format(bank.count)) {
                        Button(tr("نسخ المبلغ", "Copy amount"), systemImage: "doc.on.doc") { copyToClipboard(NSDecimalNumber(decimal: bank.total).stringValue) }
                        ContextAction(tr("حوالات المصرف", "Bank payments"), systemImage: "list.bullet") { showPayments(bank: bank.id) }
                    }
                    .disabled(busy || !loaded)
                }
            }.padding(.horizontal, 16).background(Color(uiColor: .secondarySystemGroupedBackground), in: card)
        }
    }

    private func pick() {
        FilePicker.present(types: [UTType(filenameExtension: "xlsx") ?? .spreadsheet], multiple: false) { urls in
            guard let url = urls.first else { return }
            busy = true
            Task {
                defer { busy = false }
                do {
                    let (payments, summary) = try await Task.detached {
                        let payments = try BankCSVWorkbook.read(url)
                        return (payments, Self.summarize(payments))
                    }.value
                    filename = url.lastPathComponent; rows = payments; banks = summary; dirty = true
                } catch { message = error.localizedDescription }
            }
        }
    }

    private func export() {
        let payments = rows, name = payer, iban = account, info = information
        busy = true
        Task {
            defer { busy = false }
            do {
                let urls = try await Task.detached {
                    let files = try BankCSVWorkbook.files(payments, payer: name, account: iban, information: info)
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    do {
                        return try files.keys.sorted().map { name in
                            let url = dir.appendingPathComponent(name)
                            try files[name]!.write(to: url, options: [.atomic, .completeFileProtection])
                            return url
                        }
                    } catch { try? FileManager.default.removeItem(at: dir); throw error }
                }.value
                ActivityShare.present(urls) { _ in
                    if let first = urls.first { try? FileManager.default.removeItem(at: first.deletingLastPathComponent()) }
                }
            } catch { message = error.localizedDescription }
        }
    }
}

private struct BankCSVPayerSheet: View {
    private enum Field { case name, account, information }
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    @State private var payer: String
    @State private var account: String
    @State private var information: String
    @State private var attempted = false
    @State private var choosingAccount = false
    @AppStorage(ExecutionAccountStore.storageKey) private var accountsData = Data()
    private var accounts: [SavedExecutionAccount] {
        ((try? ExecutionAccountStore.decode(accountsData)) ?? []).filter { TransferRules.validIBAN($0.iban) }
    }
    let save: (String, String, String) -> Void

    init(payer: String, account: String, information: String, save: @escaping (String, String, String) -> Void) {
        _payer = State(initialValue: payer)
        _account = State(initialValue: account)
        _information = State(initialValue: information)
        self.save = save
    }

    private func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var iban: String { ArabicText.latinDigits(account).uppercased().filter { !$0.isWhitespace && $0 != "-" } }
    private var nameOK: Bool { TransferRules.safeField(clean(payer)) }
    private var informationOK: Bool { TransferRules.safeField(clean(information)) }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("اسم الجهة الدافعة", "Payer name")) {
                    TextField(tr("اسم الجهة كما يظهر في ملف التحويل", "Name as shown in the transfer file"), text: $payer)
                        .focused($focus, equals: .name).submitLabel(.next).onSubmit { focus = .account }
                    if attempted && !nameOK { issue(tr("راجع اسم الجهة الدافعة.", "Check the payer name.")) }
                }
                Section(tr("رقم حساب الدافع", "Payer account")) {
                    TextField("IBAN", text: $account).font(.system(.body, design: .monospaced))
                        .environment(\.layoutDirection, .leftToRight).keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .focused($focus, equals: .account).submitLabel(.next).onSubmit { focus = .information }
                    Button(tr("اختيار حساب محفوظ", "Choose saved account"), systemImage: "list.bullet") {
                        choosingAccount = true
                    }.disabled(accounts.isEmpty)
                    if attempted && !TransferRules.validIBAN(iban) { issue(tr("تحقّق من رقم الآيبان العراقي.", "Check the Iraqi IBAN.")) }
                }
                Section {
                    TextField(tr("وصف الحوالة", "Payment description"), text: $information, axis: .vertical)
                        .lineLimit(2...5).focused($focus, equals: .information)
                    if attempted && !informationOK { issue(tr("أدخل وصفاً صالحاً للحوالة في سطر واحد.", "Enter a valid single-line remittance description.")) }
                } header: {
                    Text(tr("بيانات الحوالة", "Remittance information"))
                } footer: {
                    Text(tr("يظهر هذا النص مع كل حوالة في ملفات المصارف.", "This text appears with each payment in the bank files."))
                }
            }.scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("الدافع والحوالة", "Payer and remittance")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("حفظ", "Save")) {
                        attempted = true
                        guard nameOK else { focus = .name; return }
                        guard TransferRules.validIBAN(iban) else { focus = .account; return }
                        guard informationOK else { focus = .information; return }
                        save(clean(payer), iban, clean(information)); dismiss()
                    }.fontWeight(.semibold)
                }
            }
        }.sheet(isPresented: $choosingAccount) {
            SavedLetterAccountPicker(accounts: accounts) { selected in
                account = selected.iban
                if clean(payer).isEmpty { payer = selected.entity }
            }
        }.presentationDragIndicator(.visible)
    }

    private func issue(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
    }
}

private struct BankCSVPaymentsEditor: View {
    @Binding var rows: [BankCSVPayment]
    let bankCode: String?
    let changed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editIndex: Int?
    @State private var deleteIndex: Int?

    var body: some View {
        NavigationStack {
            List {
                ForEach(rows.indices.filter { bankCode == nil || rows[$0].bankCode == bankCode }, id: \.self) { index in
                    let row = rows[index]
                    Button { editIndex = index } label: {
                        LabeledContent(row.beneficiary, value: row.amount.formatted()).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .appContextMenu(row.beneficiary, icon: "arrow.left.arrow.right", detail: row.bank) {
                        CopyAmount(Double(row.amount))
                        CopyAccount(row.iban)
                        ContextAction(tr("تعديل الحوالة", "Edit payment"), systemImage: "pencil") { editIndex = index }
                        ContextAction(tr("حذف الحوالة", "Delete payment"), systemImage: "trash", role: .destructive) { deleteIndex = index }
                    }
                }
            }
            .navigationTitle(tr("تعديل الحوالات", "Edit payments"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("تم", "Done")) { dismiss() } } }
            .navigationDestination(item: $editIndex) { index in
                if rows.indices.contains(index) {
                    BankCSVPaymentEditor(row: rows[index]) { row in
                        rows[index] = row; changed()
                    }
                }
            }
            .confirmationDialog(tr("حذف الحوالة من الدفعة؟", "Remove payment from batch?"), isPresented: Binding(
                get: { deleteIndex != nil }, set: { if !$0 { deleteIndex = nil } }
            ), presenting: deleteIndex) { index in
                if rows.indices.contains(index) {
                    Button(tr("حذف", "Delete") + " " + rows[index].beneficiary, role: .destructive) {
                        rows.remove(at: index); changed()
                    }
                }
            }
        }
    }
}

private struct BankCSVPaymentEditor: View {
    @State var row: BankCSVPayment
    let save: (BankCSVPayment) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var amountText: String

    init(row: BankCSVPayment, save: @escaping (BankCSVPayment) -> Void) {
        _row = State(initialValue: row)
        _amountText = State(initialValue: String(row.amount))
        self.save = save
    }
    var body: some View {
        Form {
            TextField(tr("المستفيد", "Beneficiary"), text: $row.beneficiary)
            TextField(tr("المبلغ", "Amount"), text: $amountText).keyboardType(.numberPad)
            TextField(tr("المصرف", "Bank"), text: $row.bank)
            TextField("IBAN", text: $row.iban).textInputAutocapitalization(.characters).autocorrectionDisabled()
            TextField("SWIFT", text: $row.bic).textInputAutocapitalization(.characters).autocorrectionDisabled()
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle(tr("تعديل الحوالة", "Edit payment"))
        .toolbar { ToolbarItem(placement: .confirmationAction) {
            Button(tr("تطبيق", "Apply")) {
                do {
                    guard let value = ArabicText.number(from: amountText), value > 0, value <= 999_999_999_999_999,
                          value.rounded() == value else { throw BankCSVLibrary.error(tr("راجع مبلغ الحوالة بالدينار.", "Check the amount in dinars.")) }
                    row.amount = Int64(value)
                    row.iban = ArabicText.latinDigits(row.iban).uppercased().filter { !$0.isWhitespace && $0 != "-" }
                    row.bic = row.bic.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    try row.validate(forTransfer: true); save(row); dismiss()
                } catch { self.error = error.localizedDescription }
            }
        } }
    }
}
