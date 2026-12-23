import SwiftUI
import SwiftData
import PDFKit

@MainActor enum ReviewedTreasuryLetter {
    struct Copy {
        let key: BankStatementCache.Key
        let payer: String
        let accounts, categories, payrollLinks: Data
        let settings, references: Data
        let items: Set<String>
        let pdf: Data
    }
    static var recent: [String: Copy] = [:]
}
struct TreasuryLetterView: View {
    enum Kind { case guarantee, schools }
    let kind: Kind
    let monthName: String
    var opensInViewer = false
    @Query private var months: [PayrollMonth]
    @AppStorage("bankStatementIBAN") private var payerIBAN = ""
    @AppStorage(ExecutionAccountStore.storageKey) private var accountsData = Data()
    @AppStorage(TransferLetterCustomizationStore.settingsKey) private var customizationData = Data()
    @AppStorage(TransferReferencePack.settingsKey) private var referenceData = Data()
    @State private var bankCache = BankStatementCache.shared
    @State private var firstItem = ""
    @State private var secondItem = ""
    @State private var loadedItems = ""
    @State private var firstRows: [ReportRow] = []
    @State private var secondRows: [ReportRow] = []
    @AppStorage(TransferRules.settingsKey) private var categories = Data()
    @AppStorage("transferPayrollAccountLinks") private var payrollLinks = Data()
    @AppStorage(ContractTransferArchive.key) private var splitData = Data()
    @State private var linkedIBAN = ""
    @State private var beneficiaryIBAN = ""
    @State private var automaticallySelectedAccount: String?
    @State private var header = ""
    @State private var number = ""
    @State private var firstSigner = ""
    @State private var secondSigner = ""
    @State private var thirdSigner = ""
    @State private var initialized = false
    @State private var checkedInitialRows = false
    @State private var openedInitialPreview = false
    @State private var lookupKey: UUID?
    @State private var generation: Task<Void, Never>?
    @State private var choosingAccount = false
    @State private var loading = false
    @State private var working = false
    @State private var error: String?
    @State private var previewError: String?
    @State private var preview: URL?
    @State private var editTemplateFromPreview = false
    @State private var templateSnapshotForEdit = Data()
    @State private var rebuildPreviewAfterEdit = false
    @State private var previewRevision = ""

    private var month: PayrollMonth? { months.first { $0.name == monthName } }
    private var templateID: String { kind == .guarantee ? "treasury_guarantee" : "treasury_schools" }
    private var savedTemplate: CustomTransferTemplate? {
        guard let store = try? JSONDecoder().decode(TransferLetterCustomizationStore.self, from: customizationData) else { return nil }
        return store.effective(for: templateID).letterTemplate
    }
    private var summary: [String: PayrollItems.Summary]? { PayrollItems.decodeSummary(month?.itemSummaryData) }
    private var itemNames: [String] { (summary.map { Array($0.keys) } ?? []).sorted() }
    private var accounts: [SavedExecutionAccount] { (try? ExecutionAccountStore.decode(accountsData)) ?? [] }
    private var sourceRevision: String {
        guard let month else { return "" }
        return "\(month.name)|\(String(describing: month.persistentModelID))|\(month.importedAt.timeIntervalSince1970)|\(bankCache.revision(for: month.name))"
    }
    private var loadKey: String { kind == .guarantee ? sourceRevision + "|\(accountsData.hashValue)|\(categories.hashValue)|\(payrollLinks.hashValue)|\(splitData.hashValue)" : sourceRevision + "|" + firstItem + "|" + secondItem }
    private var previewKey: String { loadKey + "|" + payerIBAN + "|" + beneficiaryIBAN + "|\(customizationData.hashValue)" }
    private var isReady: Bool {
        !sourceRevision.isEmpty && loadedItems == loadKey && !firstRows.isEmpty &&
            (kind == .guarantee || (!secondRows.isEmpty && firstItem != secondItem))
    }
    private var readyForFirstPreview: Bool {
        opensInViewer && !openedInitialPreview && isReady && TransferRules.validIBAN(payerIBAN) &&
            TransferRules.validIBAN(beneficiaryIBAN) && !BackupManager.shared.isWorking &&
            !ImportCenter.shared.isBusy && !StaffImportState.shared.isImporting
    }
    private var title: String { kind == .guarantee ? tr("كتاب التضمين", "Guarantee letter") : tr("رسم الطابع وبناء المدارس", "Stamp duty and school construction") }
    var body: some View {
        Form {
            amountSection
            namesSection
            accountsSection
            previewSection
        }
        .transferLetterPreview(inline: opensInViewer, presented: Binding(get: { preview != nil || previewError != nil }, set: { if !$0 { closePreview() } }),
            preparing: working || (!openedInitialPreview && (!checkedInitialRows || loading || lookupKey != nil || readyForFirstPreview)), onClose: previewClosed) { letterViewer }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .overlay { if working && !opensInViewer { ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }

        .onAppear { initialize() }
        .onChange(of: payerIBAN) { _, _ in refreshAutomaticallySelectedAccount() }
        .onChange(of: referenceData) { _, _ in refreshAutomaticallySelectedAccount() }
        .onChange(of: customizationData) { _, _ in
            if let template = savedTemplate {
                automaticallySelectedAccount = nil
                beneficiaryIBAN = template.account
                if beneficiaryIBAN.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { loadTreasuryAccountIfAvailable() }
            }
        }
        .task(id: loadKey) {
            await loadRows()
            if !Task.isCancelled { checkedInitialRows = true }
        }
        .onChange(of: readyForFirstPreview, initial: true) { _, ready in
            if ready { prepare() }
        }
        .onDisappear {
            generation?.cancel()
            if opensInViewer && !editTemplateFromPreview { closePreview() }
        }
        .sheet(isPresented: $choosingAccount) {
            SavedLetterAccountPicker(accounts: accounts.filter { !$0.iban.isEmpty }) { beneficiaryIBAN = $0.iban }
        }
    }
    @ViewBuilder private var amountSection: some View {
            Section(tr("الشهر ومصدر المبلغ", "Month and amount source")) {
                LabeledContent(tr("الشهر", "Month"), value: monthName.isEmpty ? "—" : monthName)
                if kind == .guarantee {
                    LabeledContent(tr("مصدر المبلغ", "Amount source"), value: tr("استقطاعات الشهر · التضمين", "Monthly deductions · Guarantee"))
                } else {
                    itemPicker(tr("بند رسم الطابع", "Stamp duty item"), selection: $firstItem)
                }
                if kind == .schools { itemPicker(tr("بند بناء المدارس", "School construction item"), selection: $secondItem) }
                if loading { ProgressView() }
                if isReady {
                    LabeledContent(kind == .guarantee ? tr("مبلغ التضمين", "Guarantee amount") : tr("رسم الطابع", "Stamp duty"), value: Money.format(firstRows.reduce(0) { $0 + $1.amount }))
                    if kind == .schools {
                        LabeledContent(tr("بناء المدارس", "School construction"), value: Money.format(secondRows.reduce(0) { $0 + $1.amount }))
                        LabeledContent(tr("مجموع الكتاب", "Letter total"), value: Money.format((firstRows + secondRows).reduce(0) { $0 + $1.amount }))
                    }
                }
                if kind == .schools {
                    Text(tr("اختر بنداً مستقلاً لكل مبلغ؛ لا تُحسب نسبة تلقائية.", "Select a separate payroll item for each amount; no percentage is applied.")).font(.footnote).foregroundStyle(.secondary)
                    if !firstItem.isEmpty && firstItem == secondItem { Text(tr("اختر بندين مختلفين لتجنب تكرار المبلغ.", "Choose two different items to avoid counting the same amount twice.")).foregroundStyle(.red) }
                }
                if kind == .schools && summary == nil { Text(tr("ملخص بنود هذا الشهر غير متاح؛ راجع استيراد الرواتب.", "The payroll item summary is unavailable for this month; review the payroll import.")).foregroundStyle(.orange) }
                if let error { Text(error).foregroundStyle(.red) }
            }
    }

    @ViewBuilder private var namesSection: some View {
            if kind == .guarantee && isReady {
                Section {
                    ForEach(firstRows) { row in
                        VStack(alignment: .leading) {
                            Text("\(row.rank) · \(row.name)")
                            LabeledContent(tr("المبلغ", "Amount"), value: Money.format(row.amount))
                        }
                    }
                } header: { Text(tr("الأسماء", "Names")) }
            }
    }

    @ViewBuilder private var accountsSection: some View {
            Section(tr("حسابات الكتاب", "Letter accounts")) {
                LabeledContent(tr("حساب الجهة الدافعة", "Payer account"), value: payerIBAN.isEmpty ? "—" : payerIBAN).privacySensitive()
                TextField(tr("IBAN خزينة الأنبار", "Treasury IBAN"), text: $beneficiaryIBAN).textInputAutocapitalization(.characters).autocorrectionDisabled().privacySensitive()
                if !accounts.isEmpty {
                    Button(tr("اختيار من الحسابات المحفوظة", "Choose saved account")) { choosingAccount = true }
                }
                Text(tr("يُملأ حساب الخزينة من مرجع كتاب الضريبة والحماية عند توفره ومطابقة حساب الدفع؛ وإلا اختره أو أدخله بعد التحقق.", "The treasury account is read from the tax and social protection letter reference when available and the payer matches. Otherwise select or enter it after verification."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
    }

    @ViewBuilder private var previewSection: some View {
            Section {
                Button(tr("معاينة مسودة PDF", "Preview PDF draft"), systemImage: "doc.text.magnifyingglass") { prepare() }
                    .disabled(!isReady || loading || working)
                Text(tr("راجع الشهر والبنود والمبالغ والحسابات والأسماء والتواقيع قبل مشاركة المسودة.", "Review the month, items, amounts, accounts, names and signatures before sharing the draft."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
    }

    @ViewBuilder private func itemPicker(_ label: String, selection: Binding<String>) -> some View {
        let options = itemNames
        Picker(label, selection: selection) {
            Text(tr("اختر البند", "Choose item")).tag("")
            if !selection.wrappedValue.isEmpty && !options.contains(selection.wrappedValue) { Text(selection.wrappedValue + " ⚠").tag(selection.wrappedValue) }
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }
    }
    private func previewClosed() {
        if rebuildPreviewAfterEdit {
            rebuildPreviewAfterEdit = false
            if isReady { prepare() }
            else { error = tr("تغيّرت البيانات؛ أعد تحميل الكتاب قبل تحديث المعاينة.", "Data changed; reload the letter before refreshing the preview.") }
        }
    }
    private var letterViewer: some View {
        Group {
            if let preview {
                PDFPreview(url: preview)
            } else if let previewError {
                ContentUnavailableView(tr("تعذّر إعداد الكتاب", "Couldn't prepare letter"), systemImage: "doc", description: Text(previewError))
            }
        }
        .navigationTitle(tr("معاينة الكتاب", "Letter preview"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !opensInViewer {
                ToolbarItem(placement: .cancellationAction) { Button(tr("تم", "Done")) { closePreview() } }
            } else {
                ToolbarItem(placement: .secondaryAction) {
                    Button(tr("بيانات الكتاب", "Letter details"), systemImage: "list.bullet") { closePreview() }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(tr("تعديل القالب", "Edit template"), systemImage: "pencil") {
                    templateSnapshotForEdit = customizationData
                    editTemplateFromPreview = true
                }.labelStyle(.iconOnly).disabled(previewRevision != previewKey)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(tr("مشاركة PDF", "Share PDF"), systemImage: "square.and.arrow.up") { if let preview { ActivityShare.present([preview]) } }
                    .labelStyle(.iconOnly)
                    .disabled(preview == nil || previewRevision != previewKey || BackupManager.shared.isWorking || ImportCenter.shared.isBusy || StaffImportState.shared.isImporting)
            }
        }
        .sheet(isPresented: $editTemplateFromPreview, onDismiss: {
            if customizationData != templateSnapshotForEdit {
                rebuildPreviewAfterEdit = true
                closePreview()
            }
        }) {
            NavigationStack { UnifiedBuiltInLetterTemplate(bookID: templateID, title: title, month: monthName, render: editorPDF) }
        }
    }
    private func initialize() {
        guard !initialized else { return }; initialized = true
        if let account = savedTemplate?.account, !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { beneficiaryIBAN = account }
        loadTreasuryAccountIfAvailable()
        if let store = try? JSONDecoder().decode(TransferLetterCustomizationStore.self, from: customizationData) {
            // نستخدم ترويسة وتواقيع كتاب الخزينة الموجود مع الإعدادات المشتركة.
            let common = store.effective(for: "food_tax")
            header = common.header ?? ""; number = common.fixedNumber ?? ""
            let current = store.effective(for: templateID)
            firstSigner = current.committeeFirst ?? common.committeeFirst ?? ""
            secondSigner = current.committeeSecond ?? common.committeeSecond ?? ""
            thirdSigner = current.committeeThird ?? common.committeeThird ?? ""
        }
        guard kind == .schools else { return }
        let names = TreasuryLetterRules.sources(book: templateID, saved: savedTemplate?.treasuryItems,
            available: Set((summary ?? [:]).filter { $0.value.total > 0 }.keys))
        firstItem = names[0] ?? ""
        secondItem = names[1] ?? ""
    }
    private func loadTreasuryAccountIfAvailable() {
        guard beneficiaryIBAN.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let references = referenceData, payer = payerIBAN
        let request = UUID()
        lookupKey = nil
        guard !references.isEmpty, TransferRules.validIBAN(payer) else { return }
        lookupKey = request
        Task {
            defer { if lookupKey == request { lookupKey = nil } }
            let account = await Task.detached(priority: .userInitiated) {
                try? TransferWordReferenceAccounts.beneficiary(bookID: "tax_social", references: references, payerIBAN: payer)
            }.value
            guard lookupKey == request, referenceData == references, payerIBAN == payer,
                  beneficiaryIBAN.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let account else { return }
            beneficiaryIBAN = account; automaticallySelectedAccount = account
        }
    }
    private func refreshAutomaticallySelectedAccount() {
        if let previous = automaticallySelectedAccount, beneficiaryIBAN == previous { beneficiaryIBAN = "" }
        automaticallySelectedAccount = nil
        loadTreasuryAccountIfAvailable()
    }
    private func loadRows() async {
        let key = loadKey, selected = kind == .schools ? [firstItem, secondItem] : [firstItem]
        firstRows = []; secondRows = []; linkedIBAN = ""; loadedItems = ""; error = nil
        if kind == .guarantee {
            guard let month else { return }
            loading = true
            defer { if key == loadKey { loading = false } }
            do {
                let match = try await bankCache.summary(for: bankCache.key(for: month)).treasury
                guard !Task.isCancelled, key == loadKey else { return }
                guard let source = match.rows.first, match.error == nil else {
                    error = match.error ?? tr("لا توجد قيود تضمين نافذة لهذا الشهر.", "No active guarantee deductions this month.")
                    return
                }
                guard try ContractTransferArchive.read(splitData).activeRecord(for: month.name) == nil else {
                    error = tr("استخدم كتب الدفعة المفصولة.", "Use the split batch letters.")
                    return
                }
                let (groups, missing) = try await bankCache.groups(for: bankCache.key(for: month))
                guard !Task.isCancelled, key == loadKey else { return }
                let entries = try TransferEntityResolution.make(groups: groups, missing: missing, figures: nil, accounts: accounts,
                    categories: categories.isEmpty ? [:] : JSONDecoder().decode([String: String].self, from: categories),
                    payrollLinks: TransferAccountLinks.decode(payrollLinks), linksValid: true)
                guard let entry = entries.first(where: { $0.payrollRecipient == nil && $0.group.title == source.title }),
                      entry.category == .anbar, entry.group.total == match.total, TransferRules.issues(entry).isEmpty,
                      match.rows.allSatisfy({ !$0.rank.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                    error = tr("راجع الرتب وربط قيد التضمين بفرع الأنبار.", "Check ranks and the guarantee account in Anbar.")
                    return
                }
                linkedIBAN = entry.account?.iban ?? ""
                if !linkedIBAN.isEmpty && (savedTemplate?.account ?? "").isEmpty { beneficiaryIBAN = linkedIBAN }
                firstItem = source.title
                firstRows = match.rows.enumerated().map { i, row in
                    ReportRow(id: i, name: row.name, rank: row.rank, workplace: "", amount: row.amount, note: "", entity: row.title)
                }.sorted(by: ReportRow.nameOrder)
                loadedItems = key
            } catch is CancellationError { return }
            catch { if !Task.isCancelled && key == loadKey { self.error = error.localizedDescription } }
            return
        }
        guard !sourceRevision.isEmpty, !selected.contains(""), Set(selected).count == selected.count,
              let summary, selected.allSatisfy({ summary[$0] != nil }) else { return }
        loading = true
        defer { loading = false }
        do {
            let container = SharedModel.container, targetMonth = monthName, requireRank = kind == .guarantee
            let worker = Task.detached(priority: .userInitiated) {
                let engine = ReportEngine(modelContainer: container)
                var all: [[ReportRow]] = []
                for name in selected {
                    try Task.checkCancellation()
                    guard let item = summary[name] else { throw TreasuryLetterRules.Failure.amounts }
                    let group = ReportGroup(kind: .payroll, month: targetMonth, title: name, count: item.count, total: item.total, byEntity: false)
                    let rows = try await engine.rows(for: group)
                    _ = try TreasuryLetterRules.validateRows(rows, summary: item, requireRank: requireRank)
                    all.append(rows.sorted(by: ReportRow.nameOrder))
                }
                return all
            }
            let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, key == loadKey else { return }
            firstRows = result[0]; secondRows = result.count > 1 ? result[1] : []; loadedItems = key
        } catch is CancellationError { return }
        catch { guard !Task.isCancelled, key == loadKey else { return }; self.error = error.localizedDescription }
    }
    private func closePreview() {
        if let preview { try? FileManager.default.removeItem(at: preview.deletingLastPathComponent()) }
        preview = nil
        previewError = nil
    }
    private func editorPDF(_ style: TransferLetterCustomization) async throws -> URL {
        guard let template = style.letterTemplate else { throw TreasuryLetterRules.Failure.incomplete }
        let account = template.account.isEmpty ? beneficiaryIBAN : template.account
        let draft = try TreasuryLetterDraft.make(kind: kind, monthName: monthName, payerIBAN: payerIBAN, beneficiaryIBAN: account,
            header: header, number: number, firstSigner: firstSigner, secondSigner: secondSigner, thirdSigner: thirdSigner,
            linkedIBAN: linkedIBAN, firstRows: firstRows, secondRows: secondRows, template: template)
        return try await writeLetter(blocks: draft.blocks, required: draft.required, template: template)
    }
    private func writeLetter(blocks: [TransferWordDocument.Block], required: [String], template: CustomTransferTemplate?) async throws -> URL {
        let worker = Task.detached(priority: .userInitiated) {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("treasury-letter-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("كتاب الخزينة.pdf")
            do {
                try TransferAdaptivePDF.write(blocks: blocks, destination: url, sakkalBold: nil, group: false,
                    signatureOffset: template?.signatureVerticalOffset ?? 0, verifyNumericTableCells: true,
                    signatureHorizontalOffset: template?.signatureHorizontalOffset ?? 0, template: template)
                guard let document = PDFDocument(url: url), document.pageCount == 1 else { throw TreasuryLetterRules.Failure.pageCount }
                try TransferAdaptivePDF.verify(url, required: required)
                return url
            } catch { try? FileManager.default.removeItem(at: dir); throw error }
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }
    private func prepare() {
        guard isReady, !working, !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else { return }
        openedInitialPreview = true
        previewRevision = previewKey
        do {
            let settings = customizationData
            let store = try (settings.isEmpty ? TransferLetterCustomizationStore() : JSONDecoder().decode(TransferLetterCustomizationStore.self, from: settings))
            let template = store.effective(for: templateID).letterTemplate
            let draft = try TreasuryLetterDraft.make(kind: kind, monthName: monthName, payerIBAN: payerIBAN, beneficiaryIBAN: beneficiaryIBAN,
                header: header, number: number, firstSigner: firstSigner, secondSigner: secondSigner, thirdSigner: thirdSigner,
                linkedIBAN: linkedIBAN, firstRows: firstRows, secondRows: secondRows, template: template)
            let blocks = draft.blocks, required = draft.required
            let key = loadKey, payerSnapshot = payerIBAN, accountSnapshot = beneficiaryIBAN
            working = true; error = nil
            generation = Task {
                defer { working = false }
                var temporary: URL?
                do {
                    let url = try await writeLetter(blocks: blocks, required: required, template: template)
                    temporary = url
                    guard !Task.isCancelled, key == loadKey, payerSnapshot == payerIBAN, accountSnapshot == beneficiaryIBAN, customizationData == settings,
                          !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else { throw TreasuryLetterRules.Failure.sourceChanged }
                    if let month {
                        ReviewedTreasuryLetter.recent[templateID] = .init(key: bankCache.key(for: month), payer: payerSnapshot,
                            accounts: accountsData, categories: categories, payrollLinks: payrollLinks, settings: settings, references: referenceData, items: Set(kind == .schools ? [firstItem, secondItem] : [firstItem]),
                            pdf: try Data(contentsOf: url))
                    }
                    previewRevision = previewKey; preview = url; temporary = nil
                } catch {
                    if let temporary { try? FileManager.default.removeItem(at: temporary.deletingLastPathComponent()) }
                    guard !Task.isCancelled else { return }
                    previewError = error.localizedDescription
                }
            }
        } catch { previewError = error.localizedDescription }
    }
}

/// يبني محتوى الكتاب نفسه للمعاينة والاختبارات دون قراءة بيانات حقيقية.
@MainActor enum TreasuryLetterDraft {
    static func make(kind: TreasuryLetterView.Kind, monthName: String, payerIBAN: String, beneficiaryIBAN: String,
                     header: String, number: String, firstSigner: String, secondSigner: String, thirdSigner: String,
                     linkedIBAN: String, firstRows: [ReportRow], secondRows: [ReportRow],
                     template: CustomTransferTemplate? = nil) throws
        -> (blocks: [TransferWordDocument.Block], required: [String]) {
        let guaranteeReason = "مبالغ الإيراد النهائي للتضمين لمنسوبي قيادتنا المدرجة أسماؤهم أدناه"
        let signers = template.map { [$0.firstSigner, $0.secondSigner, $0.thirdSigner] } ?? [firstSigner, secondSigner, thirdSigner]
        let values = [template?.header ?? header, template?.number ?? number] + (template == nil ? signers : []) + (kind == .guarantee ? [guaranteeReason] : [])
        guard values.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              TransferRules.validIBAN(payerIBAN), TransferRules.validIBAN(beneficiaryIBAN) else { throw TreasuryLetterRules.Failure.incomplete }
        let payer = ArabicText.latinDigits(payerIBAN).uppercased().filter { !$0.isWhitespace && $0 != "-" }
        let beneficiary = ArabicText.latinDigits(beneficiaryIBAN).uppercased().filter { !$0.isWhitespace && $0 != "-" }
        if kind == .guarantee {
            for value in [linkedIBAN, template?.account ?? ""] where !value.isEmpty {
                guard ArabicText.latinDigits(value).uppercased().filter({ !$0.isWhitespace && $0 != "-" }) == beneficiary else {
                    throw CustomTransferTemplate.invalid(tr("حساب الكتاب لا يطابق حساب جهة التضمين.", "The guarantee account does not match the letter."))
                }
            }
        }
        guard payer != beneficiary else { throw TreasuryLetterRules.Failure.incomplete }
        let firstAmount = try TreasuryLetterRules.total(firstRows.map(\.amount))
        let secondAmount = kind == .schools ? try TreasuryLetterRules.total(secondRows.map(\.amount)) : 0
        let total = kind == .schools ? try TreasuryLetterRules.total([firstAmount, secondAmount]) : firstAmount
        let bodyMonth = try TransferLetterCustomValues.bodyMonth(template?.bodyMonth, source: monthName)
        let formatted = try TransferWordValues.make(month: bodyMonth, amount: total, custom: .init(), requested: ["AMOUNT", "AMOUNT_WORDS", "MONTH", "YEAR"])
        guard let amount = formatted["AMOUNT"], let words = formatted["AMOUNT_WORDS"],
              let month = formatted["MONTH"], let year = formatted["YEAR"] else { throw TreasuryLetterRules.Failure.incomplete }
        func display(_ value: Double) throws -> String { ReportSheet.easternDigits(try TransferWordValues.groupedAmount(value)) }
        let reason = kind == .guarantee
            ? "عن \(guaranteeReason)"
            : "عن مبالغ الإيراد النهائي لرسم الطابع الضريبي وبناء المدارس المحسومة من منتسبي قيادتنا وحسب الجدول أدناه"
        let body: String
        if let template {
            let id = kind == .guarantee ? "treasury_guarantee" : "treasury_schools"
            body = try TransferLetterBody.render(id: id, custom: CustomTransferTemplate.formatBodyNumbers(template.body), values: ["المبلغ": ReportSheet.easternDigits(amount), "المبلغ كتابة": words,
                "حسابنا": payer, "حساب المستفيد": beneficiary, "الشهر": month, "السنة": ReportSheet.easternDigits(year), "سبب التضمين": guaranteeReason])
        } else {
            body = "نرجو تحويل مبلغ قدره (\(ReportSheet.easternDigits(amount))) (\(words)) لا غيرها من حسابنا المرقم (\(payer)) المفتوح لديكم إلى حساب (مديرية خزينة الأنبار) المرقم (\(beneficiary)) (مصرف الرافدين / فرع الأنبار) وذلك \(reason) لشهر (\(month) / \(ReportSheet.easternDigits(year))) وتزويدنا بالإشعار اللازم بذلك."
        }
        var table: TransferWordDocument.Table
        if kind == .guarantee {
            var rows: [[String]] = []
            for (i, row) in firstRows.enumerated() {
                rows.append([ReportSheet.easternDigits(String(i + 1)), row.rank, row.name, try display(row.amount), "خزينة الأنبار"])
            }
            rows.append(["", "", "المجموع", try display(total), ""])
            table = .init(headers: ["ت", "الرتبة", "الاسم الكامل", "المبلغ", "جهة التنفيذ"], rows: rows,
                          font: "Arial", halfPoints: 18, columnWeights: [34, 75, 190, 101, 169], boldLastRow: true, compactRows: true, treasuryNames: true)
        } else {
            table = .init(headers: [], rows: [["رسم طابع ضريبي", try display(firstAmount)],
                                               ["بناء مدارس", try display(secondAmount)],
                                               ["المجموع", try display(total)]],
                          font: "Times New Roman", halfPoints: 28, columnWeights: [4, 3], boldLastRow: true, widthFraction: 0.5, alignRight: true)
        }
        table.halfPoints = template?.halfPoints(.table, default: table.halfPoints) ?? table.halfPoints
        let dates = try LetterIssueDates(template: template)
        let date = dates.outgoing
        let signatures: [String]
        if template == nil { signatures = TransferWordGroupDraft.signatureCells(signers, date: dates.committee, adaptivePDF: true) }
        else { signatures = try CustomTransferTemplate.signatureCells(signers, date: dates.committee, overrideDate: template?.committeeDate) }
        let footer = "نسخة منه إلى:\nمديرية خزينة الأنبار للاطلاع وإعلامنا الاستلام ... مع التقدير.\nشعبة المصروفات / شعبة الموازنة / شعبة الرواتب / إجراء اللازم والمتابعة.\nالأرشيف إجراء اللازم."
        var blocks: [TransferWordDocument.Block] = [
            .paragraph(.init(text: template.map { CustomTransferTemplate.formatBodyNumbers($0.header) } ?? header, font: "Times New Roman", halfPoints: template?.halfPoints(.header, default: 32) ?? 32, bold: true)),
            .paragraph(.init(text: TransferWordGroupDraft.referenceText(number: ReportSheet.easternDigits(template?.number ?? number), date: date, adaptivePDF: true), font: "Times New Roman", halfPoints: template?.halfPoints(.reference, default: 30) ?? 30, bold: true)),
            .paragraph(.init(text: "إلى / " + (template.map { CustomTransferTemplate.formatBodyNumbers($0.recipient) } ?? "مصرف الرافدين / فرع الأنبار"), font: "Arial", halfPoints: template?.halfPoints(.recipient, default: 32) ?? 32, bold: true, centered: true)),
            .paragraph(.init(text: "م / " + (template.map { CustomTransferTemplate.formatBodyNumbers($0.subject) } ?? "تحويل مبلغ"), font: "Arial", halfPoints: template?.halfPoints(.subject, default: 32) ?? 32, bold: true, centered: true)),
            .paragraph(TransferWordGroupDraft.bodyParagraph(body, template: template))
        ]
        if let attachment = template?.attachmentParagraph { blocks.append(.paragraph(.init(text: attachment, halfPoints: template?.halfPoints(.attachments, default: 22) ?? 22))) }
        blocks.append(.table(table))
        blocks.append(.table(.init(headers: [], rows: [signatures], font: "Times New Roman", halfPoints: template?.halfPoints(.signatures, default: 32) ?? 32, columnWeights: [1, 1, 1], showBorders: false)))
        blocks.append(.paragraph(.init(text: template.map { CustomTransferTemplate.formatBodyNumbers($0.footer) } ?? footer, halfPoints: template?.halfPoints(.footer, default: 24) ?? 24, bold: true)))
        let required = [payer, beneficiary, amount]
        return (blocks, required)
    }
}
