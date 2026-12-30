import SwiftUI
import SwiftData

/// معاينات قيد التحقق؛ لا تعرض مشاركة أو تصديراً قبل اعتماد القوالب والتدقيق.
nonisolated enum TransferLetterDraftKind: String, CaseIterable, Identifiable {
    case foodTax = "food_tax", taxSocial = "tax_social", contracts = "contracts", cash = "cash_salary"
    case ramadi = "ramadi", housing = "housing", water = "water", anbar = "rafidain_anbar"
    case rafidain = "rafidain_group", otherBanks = "other_banks_group"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .foodTax: tr("ضريبة عقد الإطعام", "Food contract tax")
        case .taxSocial: tr("الضريبة والحماية الاجتماعية", "Tax and social protection")
        case .contracts: tr("ضمان العقود", "Contract social security")
        case .cash: tr("أمانات رواتب", "Cash salaries")
        case .ramadi: tr("تنفيذ الرمادي", "Ramadi execution")
        case .housing: tr("صندوق الإسكان", "Housing fund")
        case .water: tr("الموارد المائية", "Water resources")
        case .anbar: tr("الرافدين فرع الأنبار", "Rafidain Anbar")
        case .rafidain: tr("مجموعة الرافدين", "Rafidain group")
        case .otherBanks: tr("مجموعة رشيد ومصارف أخرى", "Rasheed and other banks group")
        }
    }
    var requiresEntity: Bool { self == .ramadi || self == .housing || self == .water || self == .anbar }
}

struct TransferLetterDraftView: View {
    let kind: TransferLetterDraftKind
    let month: String
    let figures: TransferLetterFigures
    let entities: [TransferEntity]
    let sourceKey: String
    let sourceAccounts: Data
    let sourceCategories: Data
    let sourceLinks: Data
    let sourceCustomization: Data
    let references: Data
    let payerName: String
    let payerIBAN: String
    let boldFont: Data
    let regularFont: Data
    var opensInViewer = false
    @State private var coverage = TransferDraftCoverage.shared
    @Query private var months: [PayrollMonth]
    @AppStorage(ExecutionAccountStore.storageKey) private var currentAccounts = Data()
    @AppStorage(TransferRules.settingsKey) private var currentCategories = Data()
    @AppStorage("transferPayrollAccountLinks") private var currentLinks = Data()
    @AppStorage(TransferLetterCustomizationStore.settingsKey) private var currentCustomization = Data()
    @LedgerStorage(TransferReferencePack.settingsKey) private var currentReferences = Data()
    @AppStorage(CustomTransferTemplate.settingsKey) private var library = Data()
    @AppStorage(TransferLetterEntityLinks.settingsKey) private var savedEntityLinks = Data()
    @AppStorage("bankStatementAccountName") private var currentPayerName = ""
    @AppStorage("bankStatementIBAN") private var currentPayerIBAN = ""
    @AppStorage(TransferHeaderFont.boldSettingsKey) private var currentBoldFont = Data()
    @AppStorage(TransferHeaderFont.regularSettingsKey) private var currentRegularFont = Data()
    @State private var selectedID = ""
    @State private var reviewedContractAmount = false
    @State private var draftUsedNominalReview = false
    @State private var selectingEntity = false
    @State private var selectionNotice: String?
    private struct Replacement {
        let entry: TransferEntity
        let previous: TransferLetterEntityLinks.Choice
        let revision: TransferDraftRevision
        let links: Data
        let library: Data
    }
    @State private var replacement: Replacement?
    @State private var working = false
    @State private var error: String?
    @State private var previewURL: URL?
    @State private var countNotice: String?
    @State private var groupAuditPassed = false
    @State private var csvPreview: String?
    @State private var showCSV = false
    @State private var anbarAuditPassed = false
    @State private var cashAuditPassed = false
    @State private var showPreview = false
    @State private var wordCustomizationSnapshot = Data()
    @State private var wordResult: TransferWordDraftGenerator.Result?
    @State private var showWordPreview = false
    @State private var wordPreviewError: String?
    @State private var editTemplateFromPreview = false
    @State private var rebuildPreviewAfterEdit = false
    @State private var wordCSVText: String?
    @State private var wordCSVError: String?
    @State private var showWordCSV = false
    @State private var generation: Task<Void, Never>?

    private var candidates: [TransferEntity] {
        entities.filter { $0.payrollRecipient == nil && ($0.account != nil || (kind == .anbar && $0.isDirectAnbarBank)) &&
            $0.category == .anbar && (kind != .anbar || TransferRules.isAnbarBankSource($0.group.title)) }
    }
    private var current: Bool {
        let record = months.first { $0.name == month }
        if kind == .contracts {
            do { if try ContractOverrides.read(month: month) != figures.contractOverrideSnapshot { return false } }
            catch { return false }
        }
        return record != nil && figures.month == month && currentAccounts == sourceAccounts && currentCategories == sourceCategories &&
            currentLinks == sourceLinks && currentReferences == references &&
            currentPayerName == payerName && currentPayerIBAN == payerIBAN && currentBoldFont == boldFont && currentRegularFont == regularFont &&
            "\(String(describing: record?.persistentModelID))|\(record?.name ?? "")|\(record?.importedAt.timeIntervalSince1970 ?? 0)" == sourceKey
    }
    private var entityAccountForSettings: String? {
        guard let account = selectedEntity?.account else { return nil }
        if kind == .ramadi { return account.iban }
        if kind == .housing || kind == .water { return TransferRules.individualLocalAccount(account) }
        return nil
    }
    private func customValues(_ data: Data) -> TransferLetterCustomization? {
        guard let store = try? (data.isEmpty ? TransferLetterCustomizationStore() : JSONDecoder().decode(TransferLetterCustomizationStore.self, from: data)) else { return nil }
        return store.effective(for: kind.rawValue)
    }
    private func customWarnings(_ data: Data) -> [String] {
        guard let custom = customValues(data) else { return [] }
        var warnings: [String] = []
        if let display = custom.bodyMonth, !display.isEmpty, MonthName.sortKey(display) != MonthName.sortKey(month) {
            warnings.append(tr("شهر المتن \(display)، لكن المبالغ والقوائم وCSV تخص \(month).", "The body says \(display), but amounts, lists and CSV use \(month)."))
        }
        if let value = custom.beneficiaryAccount, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let comparison = entityAccountForSettings ?? custom.beneficiaryOriginal ?? ""
            if TransferLetterCustomValues.normalizedAccount(value) != TransferLetterCustomValues.normalizedAccount(comparison) {
                warnings.append(tr("حساب المستفيد في الكتاب مخصص ويختلف عن الحساب الأصلي؛ راجع التطابق مع قائمة IBAN وملف CSV إن وُجد.", "The letter's custom beneficiary differs from the original account; check it against the IBAN list and CSV, if applicable."))
            }
        }
        return warnings
    }
    private var wordIsCurrent: Bool { current && currentCustomization == wordCustomizationSnapshot }
    private var selectedEntity: TransferEntity? { candidates.first { $0.id == selectedID } }
    private var preparedFigures: TransferLetterFigures {
        var result = figures
        result.contractNominalReviewed = figures.contractNominalReviewed || (kind == .contracts && reviewedContractAmount && figures.missingContractNominal > 0)
        return result
    }

    private var revision: TransferDraftRevision {
        TransferDraftRevision(sourceKey: sourceKey, accounts: sourceAccounts, categories: sourceCategories,
            payrollLinks: sourceLinks, customization: currentCustomization, references: references,
            payerName: payerName, payerIBAN: payerIBAN, boldFont: boldFont, regularFont: regularFont)
    }
    @State private var checkedInitialInputs = false
    @State private var openedInitialPreview = false
    private var canPreview: Bool {
        current && !references.isEmpty && TransferRules.validIBAN(payerIBAN) && !working &&
            (!kind.requiresEntity || selectedEntity != nil) && (kind != .contracts || preparedFigures.contractTotal != nil)
    }

    var body: some View {
        List {
            Section(tr("بيانات المعاينة", "Preview details")) {
                LabeledContent(tr("الكتاب", "Letter"), value: kind.title)
                LabeledContent(tr("الشهر", "Month"), value: month)
                if kind.requiresEntity {
                    Picker(tr("جهة الاستقطاع", "Deduction entity"), selection: Binding(get: { selectedID }, set: { selectEntity($0) })) {
                        Text(tr("اختر الجهة", "Choose entity")).tag("")
                        ForEach(candidates) { entity in Text(entity.group.title).tag(entity.id) }
                    }
                    .disabled(selectingEntity || working || BackupManager.shared.isWorking || ImportCenter.shared.isBusy || StaffImportState.shared.isImporting)
                    if selectingEntity { ProgressView(tr("التحقق من الجهة", "Checking beneficiary")) }
                    if let selectionNotice { Text(selectionNotice).font(.footnote).foregroundStyle(.orange) }
                    if let entity = selectedEntity { LabeledContent(tr("المبلغ", "Amount"), value: Money.format(entity.group.total)) }
                    if let entity = selectedEntity {
                        ForEach(TransferRules.issues(entity), id: \.self) { issue in Text(issue).font(.footnote).foregroundStyle(.orange) }
                        if (kind == .housing || kind == .water), let account = entity.account,
                           TransferRules.individualLocalAccount(account) == nil {
                            Text(tr("الحساب المحلي مفقود أو لا يطابق IBAN المحفوظ؛ راجع ملف الحسابات.", "The local account is missing or conflicts with the saved IBAN; review the account file.")).font(.footnote).foregroundStyle(.orange)
                        }
                    }
                }
            }
            Section {
                ForEach(customWarnings(currentCustomization), id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                }
                if kind == .contracts && figures.contractOverrideStale {
                    Label(tr("تغيّر أساس العقود بعد التعديل اليدوي؛ راجع المبلغ من كشف البنك قبل إصدار الكتاب.", "The contract basis changed after the manual adjustment; review it in the bank statement before issuing the letter."), systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                }
                if kind == .contracts && figures.needsContractNominalReview {
                    Text(tr("يوجد \(Num.format(figures.missingContractNominal)) عقد بلا اسمي مقروء. مبلغ ١٢٪ أدناه محسوب من الاسمي المتوفر فقط؛ الاسمي المفقود غير محتسب.", "\(Num.format(figures.missingContractNominal)) contracts lack nominal pay. The 12% below uses available nominal pay only; missing amounts are excluded."))
                        .font(.footnote).foregroundStyle(.orange)
                    if let nominal = figures.availableContractNominalShare {
                        LabeledContent(tr("١٢٪ من الاسمي المتوفر", "12% of available nominal pay"), value: Money.format(nominal))
                        LabeledContent(tr("التوقيفات التقاعدية", "Pension deductions"), value: Money.format(figures.contractRetirement))
                        LabeledContent(tr("المجموع المتاح", "Available total"), value: Money.format(nominal + figures.contractRetirement))
                        Toggle(tr("راجعت المبلغ وأتجاوز التنبيه لهذا الكتاب", "I reviewed the amount and accept this warning for this letter"), isOn: $reviewedContractAmount)
                            .disabled(!current || working || figures.contractOverrideStale)
                    }
                } else if kind == .contracts, let approved = figures.contractOverrideTotal, !figures.contractOverrideStale {
                    LabeledContent(tr("المبلغ المعتمد في كشف البنك", "Bank-approved amount"), value: Money.format(approved))
                }
                if kind == .housing || kind == .water {
                    Text(tr("يُطابق رقم حساب المستفيد في الكتاب مع حساب الجهة المحفوظ قبل المعاينة.", "The beneficiary account in the letter is checked against the saved entity account before preview."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !current { Text(tr("تغيّرت البيانات؛ ارجع إلى «تحويلات مالية» لإعادة التحميل.", "Data changed; return to Financial transfers to reload.")).foregroundStyle(.orange) }
                if references.isEmpty { Text(TransferReferencePack.recoveryHint).font(.footnote).foregroundStyle(.secondary) }
                if opensInViewer && !TransferRules.validIBAN(payerIBAN) {
                    Text(tr("راجع آيبان الجهة الدافعة في كشف البنك.", "Check the payer IBAN in the bank statement.")).font(.footnote).foregroundStyle(.orange)
                }
                Button(tr("معاينة مسودة PDF", "Preview PDF draft"), systemImage: "doc.text.magnifyingglass") { prepareWord() }
                    .disabled(!canPreview)
            } footer: { Text(tr("راجع البيانات والتواقيع وعدد الصفحات في المعاينة قبل تصدير الكتاب.", "Review the details, signatures and pages in the preview before exporting the letter.")) }
        }
        .transferLetterPreview(inline: opensInViewer, presented: $showWordPreview,
            preparing: !checkedInitialInputs || working, onClose: previewClosed) { letterViewer }
        .navigationTitle(kind.title).navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("اختيار كتاب البند", isPresented: Binding(get: { replacement != nil }, set: { if !$0 { replacement = nil } }), titleVisibility: .visible, presenting: replacement) { proposed in
            Button("اعتماد " + kind.title + " وفك السابق") { replaceBook(proposed) }
            Button("إبقاء " + proposed.previous.label, role: .cancel) {}
        } message: { proposed in
            Text(proposed.entry.group.title + " · " + Money.format(proposed.entry.group.total) + "\nالكتاب الحالي " + proposed.previous.label + ". يسري الاختيار على الأشهر اللاحقة مع حفظ القالب والاعتمادات السابقة.")
        }
        .task(id: sourceKey) {
            await restoreEntity()
            guard !Task.isCancelled else { return }
            checkedInitialInputs = true
            guard !openedInitialPreview, canPreview else { return }
            prepareWord()
        }
        .onChange(of: canPreview) { _, ready in
            if opensInViewer && checkedInitialInputs && !openedInitialPreview && ready {
                prepareWord()
            }
        }
        .overlay { if working && !opensInViewer { ProgressView(tr("إعداد المعاينة", "Preparing preview")).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
        .alert(tr("تعذّر إعداد المعاينة", "Couldn't prepare preview"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(error ?? "") }
        .sheet(isPresented: $showPreview, onDismiss: {
            if let previewURL { try? FileManager.default.removeItem(at: previewURL.deletingLastPathComponent()) }
            previewURL = nil
            countNotice = nil
            groupAuditPassed = false
            csvPreview = nil
            showCSV = false
            anbarAuditPassed = false
            cashAuditPassed = false
        }) {
            NavigationStack {
                if let previewURL {
                    VStack(spacing: 0) {
                        if !current {
                            Label(tr("تغيّرت البيانات بعد إعداد هذه المعاينة؛ أغلقها وأعد تحميل الشهر.", "Data changed after this preview was prepared; close it and reload the month."), systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.orange).padding(10).frame(maxWidth: .infinity)
                                .background(.thinMaterial)
                        }
                        if groupAuditPassed && current {
                            Label(tr("فُحصت أسماء الجدول وحساباته ومبالغه وملف CSV؛ التنسيق ما زال قيد المراجعة.", "Table names, accounts, amounts and CSV were checked; the layout remains under review."), systemImage: "checkmark.shield")
                                .font(.footnote).foregroundStyle(.green).padding(10).frame(maxWidth: .infinity)
                                .background(.thinMaterial)
                        }
                        if anbarAuditPassed && current {
                            Label(tr("فُحصت أسماء جدول الأنبار ورتبهم ومبالغهم؛ التنسيق ما زال قيد المراجعة.", "Anbar table names, ranks and amounts were checked; the layout remains under review."), systemImage: "checkmark.shield")
                                .font(.footnote).foregroundStyle(.green).padding(10).frame(maxWidth: .infinity)
                                .background(.thinMaterial)
                        }
                        if cashAuditPassed && current {
                            Label(tr("فُحصت أسماء ورتب ومحال عمل ورواتب قائمة الكاش ومجموعها مع المصدر.", "Cash list names, ranks, workplaces, salaries and total were checked against the source."), systemImage: "checkmark.shield")
                                .font(.footnote).foregroundStyle(.green).padding(10).frame(maxWidth: .infinity)
                                .background(.thinMaterial)
                        }
                        if let countNotice {
                            Label(countNotice, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote).foregroundStyle(.orange).padding(10).frame(maxWidth: .infinity)
                                .background(.thinMaterial)
                        }
                        PDFPreview(url: previewURL)
                    }.navigationTitle(tr("معاينة تجريبية", "Draft preview"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button(tr("تم", "Done")) { showPreview = false } }
                            if csvPreview != nil {
                                ToolbarItem(placement: .primaryAction) {
                                    Button(tr("معاينة CSV", "Preview CSV")) { showCSV = true }.disabled(!current)
                                }
                            }
                        }
                        .sheet(isPresented: $showCSV) {
                            NavigationStack {
                                Group {
                                    if current, let csvPreview {
                                        ScrollView([.horizontal, .vertical]) {
                                            Text(csvPreview).font(.system(.caption, design: .monospaced))
                                                .fixedSize(horizontal: true, vertical: false).padding().privacySensitive()
                                        }.environment(\.layoutDirection, .leftToRight)
                                    } else {
                                        ContentUnavailableView(tr("تغيّرت البيانات", "Data changed"), systemImage: "exclamationmark.triangle", description: Text(tr("أغلق المعاينة وأعد تحميل الشهر.", "Close the preview and reload the month.")))
                                    }
                                }
                                .navigationTitle(tr("معاينة CSV", "CSV preview"))
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("تم", "Done")) { showCSV = false } } }
                            }
                        }
                }
            }
        }
        .onChange(of: current) { if !current { reviewedContractAmount = false } }
        .onDisappear {
            generation?.cancel()
            if opensInViewer && !editTemplateFromPreview && !showWordCSV { clearWordPreview() }
        }
    }
    private func previewClosed() {
        clearWordPreview()
        if rebuildPreviewAfterEdit {
            rebuildPreviewAfterEdit = false
            if current { prepareWord() }
            else { error = tr("تغيّرت البيانات؛ أعد فتح «تحويلات مالية» قبل تحديث المعاينة.", "Data changed; reopen Financial transfers before refreshing the preview.") }
        }
    }
    private func clearWordPreview() {
        if let wordResult { try? FileManager.default.removeItem(at: wordResult.letter.deletingLastPathComponent()) }
        wordResult = nil
        wordPreviewError = nil
        draftUsedNominalReview = false
        wordCSVText = nil; wordCSVError = nil; showWordCSV = false
        countNotice = nil
    }
    private var letterViewer: some View {
        Group {
            if let wordResult {
                VStack(spacing: 0) {
                    ForEach(customWarnings(wordCustomizationSnapshot), id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange).padding(8)
                    }
                    if draftUsedNominalReview {
                        Text(tr("أُعدّ الكتاب بالمبلغ المتوفر بعد تأكيدك؛ الاسمي المفقود غير محتسب.", "This letter uses the available amount you confirmed; missing nominal pay is excluded."))
                            .font(.footnote).foregroundStyle(.orange).padding(8)
                    }
                    if let countNotice { Text(countNotice).font(.footnote).foregroundStyle(.orange).padding(8) }
                    if !wordIsCurrent { Text(tr("تغيّرت البيانات؛ أغلق المعاينة وأعد تحميل الشهر.", "Data changed; close the preview and reload the month.")).foregroundStyle(.orange).padding(8) }
                    if let wordCSVError { Text(wordCSVError).font(.footnote).foregroundStyle(.orange).padding(8) }
                    PDFPreview(url: wordResult.letter)
                }
            } else if let wordPreviewError {
                ContentUnavailableView(tr("تعذّر إعداد الكتاب", "Couldn't prepare letter"), systemImage: "doc", description: Text(wordPreviewError))
            }
        }
        .navigationTitle(tr("معاينة الكتاب", "Letter preview"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !opensInViewer {
                ToolbarItem(placement: .cancellationAction) { Button(tr("تم", "Done")) { showWordPreview = false } }
            } else if kind.requiresEntity || kind == .contracts {
                ToolbarItem(placement: .secondaryAction) {
                    Button(tr("بيانات الكتاب", "Letter details"), systemImage: "list.bullet") { showWordPreview = false }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(tr("تعديل القالب", "Edit template"), systemImage: "pencil") { editTemplateFromPreview = true }
                    .labelStyle(.iconOnly).disabled(!wordIsCurrent)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(tr("تصدير PDF", "Export PDF"), systemImage: "square.and.arrow.up") {
                    guard let wordResult, wordIsCurrent, FileManager.default.fileExists(atPath: wordResult.letter.path) else { return }
                    ActivityShare.present([wordResult.letter])
                }
                .labelStyle(.iconOnly)
                .disabled(!wordIsCurrent || wordResult == nil)
                .accessibilityIdentifier("exportTransferLetterPDF")
            }
            if wordResult?.csv != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button(tr("معاينة CSV", "Preview CSV"), systemImage: "tablecells") { prepareWordCSV() }.labelStyle(.iconOnly).disabled(!wordIsCurrent)
                }
            }
        }
        .sheet(isPresented: $editTemplateFromPreview, onDismiss: {
            if currentCustomization != wordCustomizationSnapshot {
                rebuildPreviewAfterEdit = true
                showWordPreview = false
            }
        }) {
            NavigationStack {
                UnifiedBuiltInLetterTemplate(bookID: kind.rawValue, title: kind.title, month: month,
                    entityTitle: selectedEntity?.group.title, entityAccount: entityAccountForSettings,
                    entityAccountKey: selectedEntity?.account?.key, render: editorPDF)
            }
        }
        .sheet(isPresented: $showWordCSV) {
            NavigationStack {
                Group {
                    if wordIsCurrent, let wordCSVText {
                        ScrollView([.horizontal, .vertical]) {
                            Text(wordCSVText).font(.system(.caption, design: .monospaced)).fixedSize(horizontal: true, vertical: false).padding().privacySensitive()
                        }.environment(\.layoutDirection, .leftToRight)
                    } else {
                        ContentUnavailableView(tr("تغيّرت البيانات", "Data changed"), systemImage: "exclamationmark.triangle", description: Text(tr("أغلق المعاينة وأعد تحميل الشهر.", "Close the preview and reload the month.")))
                    }
                }
                .navigationTitle(tr("معاينة CSV", "CSV preview"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("تم", "Done")) { showWordCSV = false } } }
            }
        }
    }
    private func prepareWordCSV() {
        guard wordIsCurrent, let url = wordResult?.csv else { return }
        wordCSVError = nil
        Task {
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size > 0, size <= 1_000_000 else { throw TransferWordDraftGenerator.Failure.changed }
                    let data = try Data(contentsOf: url)
                    guard data.count <= 1_000_000, let text = String(data: data, encoding: .utf8) else { throw TransferWordDraftGenerator.Failure.changed }
                    return text
                }.value
                guard wordIsCurrent, wordResult?.csv == url else { return }
                wordCSVText = value; showWordCSV = true
            } catch { wordCSVError = error.localizedDescription }
        }
    }
    private func checkCoverage() throws {
        if let entity = selectedEntity, kind.requiresEntity {
            try LinkedLetterTransfers.requireUnique(kind.rawValue, entry: entity, in: entities, revision: revision, saved: savedEntityLinks, library: library)
        } else if kind == .rafidain || kind == .otherBanks {
            let category: TransferCategory = kind == .rafidain ? .rafidain : .otherBanks
            let active = try LinkedLetterTransfers.choices(entities, revision: revision, saved: savedEntityLinks, library: library)
            if entities.contains(where: { $0.category == category && active[$0.id] != nil }) {
                throw CustomTransferTemplate.invalid("راجع البنود المكررة في مطابقة كتب التحويل.")
            }
        }
    }

    private func replaceBook(_ proposed: Replacement) {
        do {
            try LinkedLetterTransfers.requireEditable(month)
            let batch = ImportBatch()
            guard current, revision == proposed.revision, savedEntityLinks == proposed.links, library == proposed.library,
                  (try batch.data(TransferLetterEntityLinks.settingsKey) ?? Data()) == proposed.links,
                  (try batch.data(CustomTransferTemplate.settingsKey) ?? Data()) == proposed.library,
                  try LinkedLetterTransfers.options(proposed.entry, in: entities, revision: revision, saved: savedEntityLinks, library: library) == [proposed.previous]
            else { throw TransferWordDraftGenerator.Failure.sourceChanged }
            try LinkedLetterTransfers.commitChoice(kind.rawValue, entry: proposed.entry, entries: entities, revision: revision,
                saved: savedEntityLinks, library: library, choices: [proposed.previous, .init(id: kind.rawValue, title: kind.title)], batch: batch)
            selectedID = proposed.entry.id
            selectionNotice = nil
        } catch { self.error = error.localizedDescription }
    }

    private func selectEntity(_ id: String) {
        guard current, !selectingEntity, !working, !BackupManager.shared.isWorking,
              !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else { return }
        do {
            try LinkedLetterTransfers.requireEditable(month)
            var links = try TransferLetterEntityLinks.decode(savedEntityLinks)
            if id.isEmpty {
                guard let entity = selectedEntity else { return }
                var disabled = TransferLetterEntityLinks.Link(entity)
                disabled.inactive = true
                links[kind.rawValue] = disabled
            }
            else {
                guard let entity = candidates.first(where: { $0.id == id }) else { return }
                let active = try LinkedLetterTransfers.choices(entities, revision: revision, saved: savedEntityLinks, library: library)
                guard !active.contains(where: { $0.key != entity.id && $0.value.contains(where: { $0.id == kind.rawValue }) })
                else { throw CustomTransferTemplate.invalid("الكتاب مرتبط ببند آخر. فك ارتباطه من اختيار الجهة أولاً.") }
                if let books = active[id], let previous = books.first {
                    guard books.count == 1, previous.id != "treasury_guarantee" else {
                        throw CustomTransferTemplate.invalid("راجع البند في مطابقة كتب التحويل أولاً.")
                    }
                    if previous.id != kind.rawValue {
                        replacement = Replacement(entry: entity, previous: previous, revision: revision, links: savedEntityLinks, library: library)
                        return
                    }
                }
                links[kind.rawValue] = TransferLetterEntityLinks.Link(entity)
            }
            savedEntityLinks = try JSONEncoder().encode(links)
            selectedID = id; selectionNotice = nil
            BackupManager.shared.markChanged()
        } catch {
            self.error = error.localizedDescription
        }
    }
    private func restoreEntity() async {
        guard kind.requiresEntity, current else { return }
        selectingEntity = true
        defer { selectingEntity = false }
        selectionNotice = nil
        let saved: [String: TransferLetterEntityLinks.Link]
        do { saved = try TransferLetterEntityLinks.decode(savedEntityLinks) }
        catch {
            selectionNotice = tr("تعذّر قراءة ربط الجهات المحفوظ؛ استعده من النسخة الاحتياطية.", "Could not read saved letter links; restore them from backup.")
            return
        }
        if let link = saved[kind.rawValue] {
            if link.inactive == true { selectedID = ""; return }
            let custom = customValues(currentCustomization) ?? .init()
            let original = TransferLetterEntityLinks.resolve(link, candidates: candidates, accountLinks: sourceLinks)
            let updated = TransferLetterEntityLinks.resolveUpdated(link, candidates: candidates, accountLinks: sourceLinks, bookID: kind.rawValue, customization: custom)
            if let found = original ?? updated {
                selectedID = found.id
            } else {
                selectedID = ""
                selectionNotice = tr("الجهة المرتبطة غير موجودة في هذا الشهر أو تغيّر حسابها؛ اختر الجهة وتحقق من الحساب.", "The linked entity is absent this month or its account changed; choose it and review the account.")
            }
            return
        }
        let candidatesSnapshot = candidates, bookID = kind.rawValue, referenceSnapshot = references
        let payerSnapshot = payerIBAN, accountLinkSnapshot = sourceLinks, savedSnapshot = savedEntityLinks
        let task = Task.detached(priority: .userInitiated) {
            try TransferLetterEntityLinks.uniqueReferenceMatch(bookID: bookID, candidates: candidatesSnapshot,
                references: referenceSnapshot, payerIBAN: payerSnapshot, accountLinks: accountLinkSnapshot)
        }
        do {
            let found = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled, current, savedEntityLinks == savedSnapshot, selectedID.isEmpty else { return }
            if let found { selectedID = found.id }
            else { selectionNotice = tr("لم يُعثر على جهة واحدة مؤكدة؛ اختر الجهة بعد مراجعة حسابها.", "No unique beneficiary was confirmed; choose the entity after reviewing its account.") }
        } catch is CancellationError { return }
        catch {
            guard !Task.isCancelled, current else { return }
            selectionNotice = tr("تعذّر تحديد الجهة من مرجع الكتاب؛ اختر الجهة وراجع الحساب.", "The letter reference could not identify the beneficiary; choose it and review the account.")
        }
    }
    private func editorPDF(_ style: TransferLetterCustomization) async throws -> URL {
        guard current else { throw TransferWordDraftGenerator.Failure.sourceChanged }
        try checkCoverage()
        let data = preparedFigures, entries = entities, entity = selectedEntity, refs = references
        let links = sourceLinks, payer = payerName, iban = payerIBAN, font = boldFont, choice = kind, period = month
        let container = SharedModel.container
        return try await Task.detached(priority: .userInitiated) {
            var plan: TransferIndividualPlan?
            var cash: TransferCashList?
            if choice.requiresEntity {
                guard let entity else { throw TransferWordDraftGenerator.Failure.incomplete }
                let rows = try await ReportEngine(modelContainer: container).rows(for: entity.group)
                let type: TransferIndividualPlan.Kind = switch choice {
                case .ramadi: .ramadi
                case .housing: .housing
                case .water: .water
                default: .rafidainAnbar
                }
                plan = try TransferIndividualPlan(kind: type, group: entity.group, rows: rows, missingAmounts: entity.missingAmounts)
            } else if choice == .cash {
                cash = try await TransferCashListEngine(modelContainer: container).list(month: period)
            }
            try Task.checkCancellation()
            return try TransferWordDraftGenerator.make(bookID: choice.rawValue, figures: data, entities: entries, entity: entity,
                individualPlan: plan, cashList: cash, references: refs, accountLinks: links, payerName: payer, payerIBAN: iban,
                customization: style, sakkalBold: font.isEmpty ? nil : font, adaptivePDF: true).letter
        }.value
    }
    private func prepareWord() {
        guard current, !working else { return }
        openedInitialPreview = true
        let customization: TransferLetterCustomization
        let referenceHashes: [String: String]?
        let customizationSnapshot = currentCustomization
        do {
            let store = try (customizationSnapshot.isEmpty ? TransferLetterCustomizationStore() : JSONDecoder().decode(TransferLetterCustomizationStore.self, from: customizationSnapshot))
            customization = store.effective(for: kind.rawValue)
            referenceHashes = store.wordReferenceHashes
        } catch { self.error = tr("تعذّر قراءة التخصيصات المحفوظة.", "Could not read saved customizations."); return }
        let entity = selectedEntity
        working = true; error = nil; countNotice = nil
        generation = Task {
            defer { working = false }
            do {
                try checkCoverage()
                var individual: TransferIndividualPlan?
                var cash: TransferCashList?
                var previousNameSnapshot: String?
                var previousRevisionSnapshot: Date?
                if kind.requiresEntity {
                    guard let entity else { throw TransferWordDraftGenerator.Failure.incomplete }
                    let container = SharedModel.container
                    let key = MonthName.sortKey(month), year = key / 100, number = key % 100
                    let previousKey = number == 1 ? (year - 1) * 100 + 12 : year * 100 + number - 1
                    let prior = months.first { $0.sortKey == previousKey && $0.deductionCount > 0 }
                    let priorName = prior?.name, priorRevision = prior?.importedAt
                    previousNameSnapshot = priorName; previousRevisionSnapshot = priorRevision
                    let worker = Task.detached(priority: .userInitiated) {
                        let engine = ReportEngine(modelContainer: container)
                        let rows = try await engine.rows(for: entity.group)
                        guard let priorName else { return (rows, Optional<Int>.none) }
                        let previous = try await engine.deductionGroups(month: priorName, byEntity: false)
                        return (rows, Optional(previous.first { $0.title == entity.group.title }?.count ?? 0))
                    }
                    let (rows, previousCount) = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                    if let priorName, let priorRevision, months.first(where: { $0.name == priorName })?.importedAt != priorRevision {
                        throw TransferWordDraftGenerator.Failure.sourceChanged
                    }
                    let planKind: TransferIndividualPlan.Kind = switch kind {
                    case .ramadi: .ramadi
                    case .housing: .housing
                    case .water: .water
                    default: .rafidainAnbar
                    }
                    individual = try TransferIndividualPlan(kind: planKind, group: entity.group, rows: rows, missingAmounts: entity.missingAmounts)
                    if let previousCount, previousCount != entity.group.count {
                        countNotice = tr("تغيّر عدد المنتسبين: \(Num.format(previousCount)) في الشهر السابق و\(Num.format(entity.group.count)) في الشهر المختار.", "Employee count changed: \(Num.format(previousCount)) in the previous month and \(Num.format(entity.group.count)) in the selected month.")
                    }
                } else if kind == .cash {
                    let container = SharedModel.container
                    let requestedMonth = month
                    let worker = Task.detached(priority: .userInitiated) { try await TransferCashListEngine(modelContainer: container).list(month: requestedMonth) }
                    cash = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                }
                let plan = individual, list = cash, bookID = kind.rawValue
                let snapshotFigures = preparedFigures, snapshotEntities = entities, snapshotReferences = references
                let snapshotLinks = sourceLinks, snapshotPayer = payerName, snapshotPayerIBAN = payerIBAN
                let snapshotBoldFont = boldFont
                let worker = Task.detached(priority: .userInitiated) {
                    if let referenceHashes { try TransferWordDefaults.verifyHashes(referenceHashes, data: snapshotReferences) }
                    return try TransferWordDraftGenerator.make(bookID: bookID, figures: snapshotFigures, entities: snapshotEntities,
                        entity: entity, individualPlan: plan, cashList: list, references: snapshotReferences,
                        accountLinks: snapshotLinks, payerName: snapshotPayer, payerIBAN: snapshotPayerIBAN,
                        customization: customization, sakkalBold: snapshotBoldFont.isEmpty ? nil : snapshotBoldFont, adaptivePDF: true)
                }
                let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, current, currentCustomization == customizationSnapshot else { try? FileManager.default.removeItem(at: result.letter.deletingLastPathComponent()); return }
                if let previousNameSnapshot, let previousRevisionSnapshot,
                   months.first(where: { $0.name == previousNameSnapshot })?.importedAt != previousRevisionSnapshot {
                    try? FileManager.default.removeItem(at: result.letter.deletingLastPathComponent())
                    throw TransferWordDraftGenerator.Failure.sourceChanged
                }
                switch kind {
                case .rafidain, .otherBanks:
                    let category: TransferCategory = kind == .rafidain ? .rafidain : .otherBanks
                    coverage.record(revision: revision, entityIDs: entities.filter { $0.category == category }.map(\.id), bookID: kind.rawValue)
                case .ramadi, .anbar, .housing, .water:
                    if let entity { coverage.record(revision: revision, entityIDs: [entity.id], bookID: kind.rawValue) }
                default: break
                }
                wordCustomizationSnapshot = customizationSnapshot
                draftUsedNominalReview = kind == .contracts && snapshotFigures.needsContractNominalReview && snapshotFigures.contractNominalReviewed
                wordResult = result; generation = nil; showWordPreview = true
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                wordCustomizationSnapshot = customizationSnapshot
                wordPreviewError = error.localizedDescription
                showWordPreview = true
            }
        }
    }
    private func prepare() {
        guard current, !working else { return }
        let customization: TransferLetterCustomization
        let customizationSnapshot = currentCustomization
        do {
            let store = try (customizationSnapshot.isEmpty ? TransferLetterCustomizationStore() : JSONDecoder().decode(TransferLetterCustomizationStore.self, from: customizationSnapshot))
            customization = store.effective(for: kind.rawValue)
        } catch { self.error = tr("تعذّر قراءة التخصيصات المحفوظة.", "Could not read saved customizations."); return }
        let entity = selectedEntity
        working = true; error = nil; countNotice = nil; groupAuditPassed = false; anbarAuditPassed = false; cashAuditPassed = false; csvPreview = nil
        generation = Task {
            defer { working = false }
            do {
                try checkCoverage()
                let url: URL
                switch kind {
                case .foodTax:
                    url = try await TransferFoodTaxLetter.make(figures: figures, payerIBAN: payerIBAN, references: references, customization: customization, monthFontData: boldFont.isEmpty ? nil : boldFont)
                case .taxSocial:
                    url = try await TransferTaxSocialLetter.make(figures: figures, payerIBAN: payerIBAN, references: references, customization: customization, monthFontData: boldFont.isEmpty ? nil : boldFont)
                case .contracts:
                    url = try await TransferContractsLetter.make(figures: preparedFigures, payerIBAN: payerIBAN, references: references, customization: customization, monthFontData: boldFont.isEmpty ? nil : boldFont)
                case .cash:
                    let container = SharedModel.container
                    let task = Task.detached(priority: .userInitiated) { try await TransferCashListEngine(modelContainer: container).list(month: month) }
                    let list = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                    url = try await TransferCashLetter.makeWithList(figures: figures, list: list, payerIBAN: payerIBAN, references: references, customization: customization, monthFontData: boldFont.isEmpty ? nil : boldFont)
                    cashAuditPassed = true
                case .rafidain, .otherBanks:
                    let category: TransferCategory = kind == .rafidain ? .rafidain : .otherBanks
                    let result = try await TransferGroupLetter.make(allEntities: entities, category: category, month: month, payer: payerName, payerIBAN: payerIBAN, references: references, customization: customization)
                    do {
                        let csvWork = Task.detached(priority: .userInitiated) {
                            let size = try result.csv.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                            guard size > 0, size <= 1_000_000 else { throw TransferGroupCSVCheck.Failure.mismatch }
                            let data = try Data(contentsOf: result.csv)
                            guard data.count <= 1_000_000, let text = String(data: data, encoding: .utf8) else { throw TransferGroupCSVCheck.Failure.mismatch }
                            return text
                        }
                        csvPreview = try await withTaskCancellationHandler { try await csvWork.value } onCancel: { csvWork.cancel() }
                    } catch {
                        try? FileManager.default.removeItem(at: result.letter.deletingLastPathComponent())
                        throw error
                    }
                    url = result.letter
                    groupAuditPassed = true
                case .ramadi, .anbar, .housing, .water:
                    guard let entity, entity.account != nil || (kind == .anbar && entity.isDirectAnbarBank) else { throw TransferIndividualPlan.Failure.invalidSource }
                    let container = SharedModel.container
                    let key = MonthName.sortKey(month)
                    let year = key / 100, number = key % 100
                    let previousKey = number == 1 ? (year - 1) * 100 + 12 : year * 100 + number - 1
                    let prior = months.first { $0.sortKey == previousKey && $0.deductionCount > 0 }
                    let priorName = prior?.name
                    let priorRevision = prior?.importedAt
                    let task = Task.detached(priority: .userInitiated) {
                        let engine = ReportEngine(modelContainer: container)
                        let rows = try await engine.rows(for: entity.group)
                        guard let priorName else { return (rows, Optional<Int>.none) }
                        let previous = try await engine.deductionGroups(month: priorName, byEntity: false)
                        try Task.checkCancellation()
                        return (rows, Optional(previous.first { $0.title == entity.group.title }?.count ?? 0))
                    }
                    let (rows, previousCount) = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                    if let priorName, let priorRevision,
                       months.first(where: { $0.name == priorName })?.importedAt != priorRevision {
                        throw NSError(domain: "TransferLetterDraft", code: 1, userInfo: [NSLocalizedDescriptionKey: tr("تغيّرت بيانات الشهر السابق؛ أعد فتح المعاينة.", "The previous month's data changed; reopen the preview.")])
                    }
                    let planKind: TransferIndividualPlan.Kind = switch kind {
                    case .ramadi: .ramadi
                    case .housing: .housing
                    case .water: .water
                    default: .rafidainAnbar
                    }
                    let plan = try TransferIndividualPlan(kind: planKind, group: entity.group, rows: rows, missingAmounts: entity.missingAmounts)
                    if let previousCount, previousCount != entity.group.count {
                        countNotice = tr("تغيّر عدد المنتسبين: \(Num.format(previousCount)) في الشهر السابق و\(Num.format(entity.group.count)) في الشهر المختار.", "Employee count changed: \(Num.format(previousCount)) in the previous month and \(Num.format(entity.group.count)) in the selected month.")
                    }
                    if kind == .ramadi {
                        guard let account = entity.account else { throw TransferIndividualPlan.Failure.invalidSource }
                        url = try await TransferRamadiLetter.make(plan: plan, account: account, payerIBAN: payerIBAN, references: references, customization: customization, monthFontData: boldFont.isEmpty ? nil : boldFont, accountLinks: sourceLinks)
                    } else if kind == .anbar {
                        url = try await TransferAnbarLetter.make(plan: plan, account: entity.account, payerIBAN: payerIBAN, references: references, customization: customization, monthFontData: boldFont.isEmpty ? nil : boldFont, accountLinks: sourceLinks)
                        anbarAuditPassed = true
                    } else {
                        guard let account = entity.account else { throw TransferIndividualPlan.Failure.invalidSource }
                        guard let local = TransferRules.individualLocalAccount(account) else { throw TransferIndividualPlan.Failure.invalidSource }
                        if kind == .housing {
                            url = try await TransferHousingLetter.make(plan: plan, account: account, beneficiaryAccountNumber: local, payerIBAN: payerIBAN, references: references, customization: customization, monthFontData: boldFont.isEmpty ? nil : boldFont, accountLinks: sourceLinks)
                        } else {
                            url = try await TransferWaterLetter.make(plan: plan, account: account, beneficiaryAccountNumber: local, payerIBAN: payerIBAN, references: references, customization: customization, monthFontData: boldFont.isEmpty ? nil : boldFont, accountLinks: sourceLinks)
                        }
                    }
                }
                guard !Task.isCancelled, current, currentCustomization == customizationSnapshot else { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); return }
                switch kind {
                case .rafidain, .otherBanks:
                    let category: TransferCategory = kind == .rafidain ? .rafidain : .otherBanks
                    coverage.record(revision: revision, entityIDs: entities.filter { $0.category == category }.map(\.id), bookID: kind.rawValue)
                case .ramadi, .anbar, .housing, .water:
                    if let entity { coverage.record(revision: revision, entityIDs: [entity.id], bookID: kind.rawValue) }
                default: break
                }
                previewURL = url; generation = nil; showPreview = true
            } catch is CancellationError { return }
            catch { guard !Task.isCancelled else { return }; self.error = error.localizedDescription }
        }
    }
}
