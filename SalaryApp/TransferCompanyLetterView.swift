import SwiftUI
import SwiftData

/// مراجعة البيانات ثم معاينة كتاب الشركة قبل مشاركته بصيغة PDF.
struct TransferCompanyLetterView: View {
    let figures: TransferLetterFigures
    let sourceKey: String
    let payerIBAN: String
    let references: Data
    var opensInViewer = false
    @Query private var months: [PayrollMonth]
    @AppStorage("bankStatementIBAN") private var currentPayer = ""
    @LedgerStorage(TransferReferencePack.settingsKey) private var currentReferences = Data()
    @AppStorage(TransferLetterCustomizationStore.settingsKey) private var currentCustomization = Data()
    @AppStorage(TransferHeaderFont.boldSettingsKey) private var currentBoldFont = Data()
    @AppStorage(TransferHeaderFont.regularSettingsKey) private var currentRegularFont = Data()
    @State private var working = false
    @State private var error: String?
    @State private var previewURL: URL?
    @State private var showPreview = false
    @State private var wordResult: TransferWordDraftGenerator.Result?
    @State private var showWordPreview = false
    @State private var wordPreviewError: String?
    @State private var editTemplateFromPreview = false
    @State private var rebuildPreviewAfterEdit = false
    @State private var wordCustomizationSnapshot = Data()
    @State private var wordBoldSnapshot = Data()
    @State private var generation: Task<Void, Never>?

    private var sourceIsCurrent: Bool {
        let record = months.first { $0.name == figures.month }
        return record != nil && currentPayer == payerIBAN && currentReferences == references
            && "\(String(describing: record?.persistentModelID))|\(record?.name ?? "")|\(record?.importedAt.timeIntervalSince1970 ?? 0)" == sourceKey
    }
    private func customWarnings(_ data: Data) -> [String] {
        guard let store = try? (data.isEmpty ? TransferLetterCustomizationStore() : JSONDecoder().decode(TransferLetterCustomizationStore.self, from: data)) else { return [] }
        let custom = store.effective(for: "food_company")
        var warnings: [String] = []
        if let display = custom.bodyMonth, !display.isEmpty, MonthName.sortKey(display) != MonthName.sortKey(figures.month) {
            warnings.append(tr("شهر المتن \(display)، لكن المبلغ من بيانات \(figures.month).", "The body says \(display), but the amount comes from \(figures.month)."))
        }
        if let value = custom.beneficiaryAccount, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           TransferLetterCustomValues.normalizedAccount(value) != (custom.beneficiaryOriginal ?? "") {
            warnings.append(tr("حساب المستفيد مخصص لهذا الكتاب؛ تحقق من مطابقته لقائمة IBAN.", "The beneficiary is customized for this letter; check it against the IBAN list."))
        }
        return warnings
    }
    private var wordIsCurrent: Bool { sourceIsCurrent && currentCustomization == wordCustomizationSnapshot && currentBoldFont == wordBoldSnapshot }
    @State private var openedInitialPreview = false
    private var canPreview: Bool { sourceIsCurrent && !references.isEmpty && TransferRules.validIBAN(payerIBAN) && !working }

    var body: some View {
        List {
            Section(tr("بيانات الكتاب", "Letter details")) {
                LabeledContent(tr("الجهة", "Beneficiary"), value: tr("شركة عراق الجوال", "Iraq Al-Jawwal Company"))
                LabeledContent(tr("الشهر", "Month"), value: figures.month)
                LabeledContent(tr("المبلغ", "Amount"), value: Money.format(figures.foodCompany))
                LabeledContent("IBAN", value: payerIBAN.isEmpty ? "—" : payerIBAN).privacySensitive()
            }
            Section {
                Button(tr("معاينة مسودة PDF", "Preview PDF draft"), systemImage: "doc.text.magnifyingglass") { prepareWord() }
                    .disabled(!canPreview)
                ForEach(customWarnings(currentCustomization), id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                }
                if references.isEmpty { Text(TransferReferencePack.recoveryHint).font(.footnote).foregroundStyle(.secondary) }
                if !TransferRules.validIBAN(payerIBAN) { Text(tr("أدخل IBAN الجهة الدافعة من إعداد الحساب في كشف البنك.", "Enter the payer IBAN in the bank statement account settings.")).font(.footnote).foregroundStyle(.secondary) }
                if !sourceIsCurrent { Text(tr("تغيّرت البيانات؛ ارجع إلى «تحويلات مالية» لإعادة التحميل.", "Data changed; return to Financial transfers to reload.")).font(.footnote).foregroundStyle(.orange) }
            }
        }
        .transferLetterPreview(inline: opensInViewer, presented: $showWordPreview,
            preparing: !openedInitialPreview || working, onClose: previewClosed) { letterViewer }
        .navigationTitle(tr("كتاب شركة عراق الجوال", "Company transfer letter"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard !openedInitialPreview else { return }
            openedInitialPreview = true
            guard canPreview, figures.foodCompany > 0 else { return }
            prepareWord()
        }
        .overlay { if working && !opensInViewer { ProgressView(tr("إعداد الكتاب", "Preparing letter")).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
        .alert(tr("تعذّر إعداد الكتاب", "Couldn't prepare letter"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(error ?? "") }
        .sheet(isPresented: $showPreview, onDismiss: {
            if let previewURL { try? FileManager.default.removeItem(at: previewURL.deletingLastPathComponent()) }
            previewURL = nil
        }) {
            NavigationStack {
                if let previewURL {
                    PDFPreview(url: previewURL)
                        .navigationTitle(tr("معاينة الكتاب", "Letter preview"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button(tr("تم", "Done")) { showPreview = false } }
                        }
                }
            }
        }
        .onDisappear {
            generation?.cancel()
            if opensInViewer && !editTemplateFromPreview { clearWordPreview() }
        }
    }
    private func previewClosed() {
        clearWordPreview()
        if rebuildPreviewAfterEdit {
            rebuildPreviewAfterEdit = false
            if sourceIsCurrent { prepareWord() }
            else { error = tr("تغيّرت البيانات؛ أعد فتح «تحويلات مالية» قبل تحديث المعاينة.", "Data changed; reopen Financial transfers before refreshing the preview.") }
        }
    }
    private func clearWordPreview() {
        if let wordResult { try? FileManager.default.removeItem(at: wordResult.letter.deletingLastPathComponent()) }
        wordResult = nil
        wordPreviewError = nil
    }
    private var letterViewer: some View {
        Group {
            if let wordResult {
                VStack(spacing: 0) {
                    ForEach(customWarnings(wordCustomizationSnapshot), id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange).padding(8)
                    }
                    if !wordIsCurrent { Text(tr("تغيّرت البيانات؛ أغلق المعاينة وأعد تحميل الشهر.", "Data changed; close the preview and reload the month.")).foregroundStyle(.orange).padding(8) }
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
        }
        .sheet(isPresented: $editTemplateFromPreview, onDismiss: {
            if currentCustomization != wordCustomizationSnapshot {
                rebuildPreviewAfterEdit = true
                showWordPreview = false
            }
        }) {
            NavigationStack {
                UnifiedBuiltInLetterTemplate(bookID: "food_company", title: tr("شركة عراق الجوال", "Iraq Al-Jawwal Company"), month: figures.month, render: editorPDF)
            }
        }
    }
    private func editorPDF(_ style: TransferLetterCustomization) async throws -> URL {
        guard sourceIsCurrent else { throw TransferWordDraftGenerator.Failure.sourceChanged }
        let data = figures, refs = references, iban = payerIBAN, font = currentBoldFont
        return try await Task.detached(priority: .userInitiated) {
            try TransferWordDraftGenerator.make(bookID: "food_company", figures: data, entities: [], entity: nil,
                individualPlan: nil, cashList: nil, references: refs, accountLinks: Data(), payerName: "", payerIBAN: iban,
                customization: style, sakkalBold: font.isEmpty ? nil : font, adaptivePDF: true).letter
        }.value
    }
    private func prepareWord() {
        guard sourceIsCurrent, !working else { return }
        let snapshot = currentCustomization
        let boldSnapshot = currentBoldFont
        let customization: TransferLetterCustomization
        let referenceHashes: [String: String]?
        do {
            let store = try (snapshot.isEmpty ? TransferLetterCustomizationStore() : JSONDecoder().decode(TransferLetterCustomizationStore.self, from: snapshot))
            customization = store.effective(for: "food_company")
            referenceHashes = store.wordReferenceHashes
        } catch { self.error = tr("تعذّر قراءة تخصيص الكتاب.", "Could not read letter customization."); return }
        let snapshotFigures = figures, snapshotReferences = references, snapshotPayer = payerIBAN
        working = true; error = nil
        generation = Task {
            defer { working = false }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    if let referenceHashes { try TransferWordDefaults.verifyHashes(referenceHashes, data: snapshotReferences) }
                    return try TransferWordDraftGenerator.make(bookID: "food_company", figures: snapshotFigures, entities: [],
                        entity: nil, individualPlan: nil, cashList: nil, references: snapshotReferences,
                        accountLinks: Data(), payerName: "", payerIBAN: snapshotPayer, customization: customization,
                        sakkalBold: boldSnapshot.isEmpty ? nil : boldSnapshot, adaptivePDF: true)
                }
                let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, sourceIsCurrent, snapshot == currentCustomization, boldSnapshot == currentBoldFont else {
                    try? FileManager.default.removeItem(at: result.letter.deletingLastPathComponent()); return
                }
                wordCustomizationSnapshot = snapshot; wordBoldSnapshot = boldSnapshot
                wordResult = result; generation = nil; showWordPreview = true
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                wordCustomizationSnapshot = snapshot
                wordBoldSnapshot = boldSnapshot
                wordPreviewError = error.localizedDescription
                showWordPreview = true
            }
        }
    }
    private func prepare() {
        guard sourceIsCurrent, !working else { return }
        let snapshot = currentCustomization
        let fontSnapshot = currentBoldFont
        let regularFontSnapshot = currentRegularFont
        let customization: TransferLetterCustomization
        do {
            let store = try (snapshot.isEmpty ? TransferLetterCustomizationStore() : JSONDecoder().decode(TransferLetterCustomizationStore.self, from: snapshot))
            customization = store.effective(for: "food_company")
        } catch {
            self.error = tr("تعذّر قراءة تخصيص الكتاب؛ لم تُنشأ المعاينة.", "Could not read letter customization; no preview was created.")
            return
        }
        working = true; error = nil
        generation = Task {
            defer { working = false }
            do {
                let url = try await TransferCompanyLetter.make(figures: figures, payerIBAN: payerIBAN, references: references, customization: customization, monthFontData: fontSnapshot.isEmpty ? nil : fontSnapshot)
                guard !Task.isCancelled, sourceIsCurrent, snapshot == currentCustomization,
                      fontSnapshot == currentBoldFont, regularFontSnapshot == currentRegularFont else {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                    return
                }
                previewURL = url
                generation = nil
                showPreview = true
            } catch is CancellationError { return }
            catch { guard !Task.isCancelled else { return }; self.error = error.localizedDescription }
        }
    }
}
