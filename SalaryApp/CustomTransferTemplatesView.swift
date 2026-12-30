import SwiftUI
import SwiftData
import PDFKit

private func customLetterStyle(_ data: Data, _ draft: CustomTransferTemplate, newLetter: Bool = false) -> CustomTransferTemplate {
    let styles = (try? JSONDecoder().decode(TransferLetterCustomizationStore.self, from: data)) ?? TransferLetterCustomizationStore()
    return styles.customHeading(draft, newLetter: newLetter)
}

@MainActor
func commitTransferDraft(_ edited: CustomTransferTemplate, opening: Data, creating: Bool) throws {
    let key = CustomTransferTemplate.settingsKey
    let defaults = UserDefaults.standard
    let latest = defaults.data(forKey: key) ?? Data()
    let merged = try CustomTransferTemplate.mergingDraft(edited, opening: opening, latest: latest, creating: creating)
    guard !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting,
          (defaults.data(forKey: key) ?? Data()) == latest else {
        throw CustomTransferTemplate.invalid(tr("البيانات قيد التحديث. انتظر ثم أعد الحفظ.", "Data is updating. Try saving again shortly."))
    }
    defaults.set(merged, forKey: key)
    BackupManager.shared.markSettingChanged(key)
}

struct CustomTransferTemplatesView: View {
    @AppStorage(TransferLetterCustomizationStore.settingsKey) private var letterStyles = Data()
    let monthName: String
    @AppStorage(CustomTransferTemplate.settingsKey) private var savedData = Data()
    @State private var editing: CustomTransferTemplate?
    @State private var editSnapshot = Data()

    private var templates: [CustomTransferTemplate]? { try? CustomTransferTemplate.decode(savedData) }
    var body: some View {
        List {
            Section {
                Button { editSnapshot = savedData; editing = customLetterStyle(letterStyles, CustomTransferTemplate(), newLetter: true) } label: {
                    Label(tr("مسودة جديدة", "New draft"), systemImage: "doc.badge.plus")
                }.disabled(templates == nil)
                if let templates {
                    if templates.isEmpty {
                        Text(tr("لا توجد مسودات بعد.", "No drafts yet.")).foregroundStyle(.secondary)
                    }
                    ForEach(templates) { item in
                        NavigationLink {
                            CustomTransferLetterView(template: item, monthName: monthName)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.title).font(.headline)
                                if item.transferLink?.inactive == true { Text("قالب محفوظ · الربط مفصول").font(.caption).foregroundStyle(.secondary) }
                                if let detail = [item.sourceName, item.recipient, item.subject, String(item.body.prefix(100))]
                                    .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0 != item.title }) {
                                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                } else {
                    Text(tr("تعذّرت قراءة المسودات المحفوظة؛ لم تُغيّر بياناتك. استعد نسخة احتياطية سليمة.", "Saved drafts could not be read. Your data was not changed; restore a valid backup."))
                        .foregroundStyle(.red)
                }
            } footer: { Text(tr("تُحفظ المسودات ضمن النسخة الاحتياطية.", "Drafts are included in backups.")) }
        }
        .navigationTitle(tr("مسودات", "Drafts"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { item in
            NavigationStack {
                CustomTransferTemplateEditor(template: item, monthName: monthName) { updated in
                    try commitTransferDraft(updated, opening: editSnapshot, creating: true)
                    editing = nil
                }
            }
        }
    }
}

struct CustomTransferTemplateEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var months: [PayrollMonth]
    @AppStorage(ExecutionAccountStore.storageKey) private var accountData = Data()
    @State private var template: CustomTransferTemplate
    @State private var saveError: String?
    @State private var choosingAccount = false
    @State private var showingPreview = false
    @State private var templatePreviewURL: URL?
    @State private var templatePreviewError: String?
    @State private var fontPart: CustomTransferTemplate.FontPart = .body
    let monthName: String
    let bookID: String?
    let originalPDF: ((CustomTransferTemplate) async throws -> URL)?
    let canEditAccount: Bool
    let phase: ContractTransferPhase
    let save: (CustomTransferTemplate) async throws -> Void

    init(template: CustomTransferTemplate, monthName: String, bookID: String? = nil, canEditAccount: Bool = true, phase: ContractTransferPhase = .current, originalPDF: ((CustomTransferTemplate) async throws -> URL)? = nil, save: @escaping (CustomTransferTemplate) async throws -> Void) {
        _template = State(initialValue: template); self.monthName = monthName; self.bookID = bookID; self.canEditAccount = canEditAccount; self.phase = phase; self.originalPDF = originalPDF; self.save = save
    }
    private var accounts: [SavedExecutionAccount] { (try? ExecutionAccountStore.decode(accountData)) ?? [] }
    @State private var saving = false
    private var isRefund: Bool { bookID == "refund" }
    @State private var part = LetterEditorPart.body
    @State private var bodyHandle = LetterBodyHandle()
    @State private var previousFormat: CustomTransferTemplate?
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    @Environment(\.layoutDirection) private var direction
    private var tools: some View {
        Form {
            switch part {
            case .info: infoFields
            case .phrases: LetterPhraseFields(template: $template)
            case .body: bodyFields
            case .committee: signatureFields
            case .copies: copyFields
            }
        }
    }
    @ViewBuilder private var document: some View {
        if let templatePreviewURL { PDFPreview(url: templatePreviewURL).id(templatePreviewURL) }
        else if let templatePreviewError { Text(templatePreviewError).font(.footnote).foregroundStyle(.secondary).padding() }
        else { ProgressView() }
    }
    var body: some View {
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                phoneEditor
            } else {
                GeometryReader { area in
                    if area.size.width >= 650 {
                        HStack(spacing: 0) {
                            liveDocument.frame(maxWidth: .infinity, maxHeight: .infinity)
                            Divider()
                            tools.environment(\.layoutDirection, direction).frame(width: min(410, area.size.width * 0.42))
                        }.environment(\.layoutDirection, .leftToRight)
                    } else {
                        VStack(spacing: 0) {
                            liveDocument.frame(maxWidth: .infinity).frame(height: area.size.height * 0.38)
                            Divider()
                            tools
                        }
                    }
                }
            }
        }
        .navigationDestination(isPresented: $showingPreview) {
            document
                .navigationTitle(tr("معاينة الكتاب", "Letter preview"))
                .navigationBarTitleDisplayMode(.inline)
                .task { await refreshDocument(template) }
                .onDisappear { closeTemplatePreview() }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(bookID == nil ? tr("مسودة", "Draft") : tr("قالب الكتاب", "Letter template"))
        .sheet(isPresented: $choosingAccount) {
            SavedLetterAccountPicker(accounts: accounts) { account in
                template.account = account.iban.isEmpty ? (account.localAccount ?? "") : account.iban
            }
        }
        .toolbar {
            if !isPhone {
                ToolbarItem(placement: .principal) { LetterPartMenu(part: $part) }
            }
            ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() }.disabled(saving) }
            ToolbarItemGroup(placement: .confirmationAction) {
                Button(tr("حفظ", "Save")) {
                    guard !saving else { return }
                    saving = true
                    Task {
                        defer { saving = false }
                        do { try await save(template); if bookID != nil { dismiss() } }
                        catch { saveError = error.localizedDescription }
                    }
                }
                    .disabled(saving)
            }
        }
        .alert(bookID == nil ? tr("تعذّر حفظ المسودة", "Couldn't save draft") : tr("تعذّر حفظ القالب", "Couldn't save template"), isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) { saveError = nil }
        } message: { Text(saveError ?? "") }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
    }

    private func expandPreview() {
        bodyHandle.input?.resignFirstResponder()
        showingPreview = true
    }

    private var phoneEditor: some View {
        GeometryReader { area in
            VStack(spacing: 0) {
                if area.size.height > 310 {
                    Group {
                        if isRefund { liveDocument }
                        else { PhoneLetterPreview(template: template, month: monthName, builtIn: bookID != nil) }
                    }
                        .frame(height: min(320, area.size.height * 0.37))
                        .overlay(alignment: .topLeading) {
                            Button(action: expandPreview) {
                                Label(tr("معاينة", "Preview"), systemImage: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption.bold())
                            }.buttonStyle(.glass).padding(8)
                        }
                }
                Picker(bookID == nil ? tr("أقسام المسودة", "Draft sections") : tr("أقسام القالب", "Template sections"), selection: $part) {
                    ForEach(LetterEditorPart.allCases, id: \.self) { Text($0.shortTitle).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 10).padding(.top, 8)
                tools.id(part).scrollDismissesKeyboard(.interactively)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if part == .body { editingBar }
                else if area.size.height <= 310 {
                    Button(tr("معاينة", "Preview"), systemImage: "doc.text.magnifyingglass", action: expandPreview)
                        .buttonStyle(.glass)
                }
            }
        }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.body.weight(.medium))
                Text(title).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
            }.frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var editingBar: some View {
        HStack(spacing: 2) {
            tool(tr("تمديد", "Stretch"), "arrow.left.and.right") {
                bodyHandle.input?.lineBreak(stretch: true)
            }.foregroundStyle(Color.accentColor)
            tool(tr("سطر عادي", "New line"), "return") { bodyHandle.input?.lineBreak(stretch: false) }
            tool(tr("تنسيق ذكي", "Smart fit"), "sparkles") {
                previousFormat = template
                template.bodyAlignment = .justified
                template.bodyKashida = nil
                fontPart = .body
            }
            tool(tr("تراجع", "Undo"), "arrow.uturn.backward") {
                if let previousFormat {
                    template.bodyAlignment = previousFormat.bodyAlignment
                    template.bodyKashida = previousFormat.bodyKashida
                    self.previousFormat = nil
                } else { bodyHandle.input?.undoManager?.undo() }
            }
            tool(tr("معاينة", "Preview"), "doc.text.magnifyingglass", action: expandPreview)
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 10).padding(.vertical, 4)
        .onChange(of: template.body) { previousFormat = nil }
    }

    private var liveDocument: some View {
        document
            .task(id: template) {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                await refreshDocument(template)
            }
            .onDisappear { closeTemplatePreview() }
    }
    @ViewBuilder private var infoFields: some View {
        Section(bookID == nil ? tr("بيانات المسودة", "Draft details") : tr("بيانات القالب", "Template details")) {
            TextField(bookID == nil ? tr("اسم المسودة", "Draft name") : tr("اسم القالب", "Template name"), text: $template.title).disabled(isRefund)
            TextField(tr("الترويسة", "Header"), text: $template.header, axis: .vertical)
            TextField(tr("العدد", "Reference number"), text: $template.number).disabled(isRefund)
            TextField(tr("إلى", "To"), text: $template.recipient)
            TextField(tr("الموضوع", "Subject"), text: $template.subject).disabled(isRefund)
        }
        Section(tr("تاريخ الصادر", "Issue date")) {
            Text(tr("تاريخ الصادر", "Issue date")).font(.subheadline.weight(.semibold))
            TextField(tr("تاريخ الصادر", "Issue date"), text: Binding(get: { template.outgoingDate ?? template.outgoingMonth ?? "" }, set: {
                let value = $0.trimmingCharacters(in: .whitespaces)
                let monthOnly = (1...2).contains(value.count) && value.allSatisfy(\.isNumber)
                template.outgoingMonth = monthOnly ? value : nil
                template.outgoingDate = monthOnly || value.isEmpty ? nil : value
            }), prompt: Text(tr("تلقائي حسب شهر الإصدار", "Automatic from issue month")))
        }
        if canEditAccount {
            Section(tr("حساب المستفيد", "Beneficiary account")) {
                TextField("IBAN", text: $template.account).textInputAutocapitalization(.characters).autocorrectionDisabled()
                if !accounts.isEmpty {
                    Button(tr("اختيار حساب محفوظ", "Choose saved account")) { choosingAccount = true }
                }
            }.disabled(template.transferLink != nil)
        }
        if bookID == "food_company" || bookID == "food_tax" {
            Section(tr("عقد الإطعام", "Food contract")) {
                TextField(tr("رقم العقد وتاريخه", "Contract number and date"), text: Binding(get: { template.foodContractReference ?? "" }, set: { template.foodContractReference = $0 }))
                Text(tr("يُستخدم هذا المرجع لكتابي الشركة وضريبة عقد الإطعام.", "This reference is shared by the company and food contract tax letters.")).font(.footnote).foregroundStyle(.secondary)
            }
        }

    }


    @ViewBuilder private var bodyFields: some View {
        Section(tr("المتن", "Body")) {
            if isRefund {
                Text(tr("احتفظ بكل حقل بين الأقواس مرة واحدة. تُملأ الحقول تلقائياً من الدفعة.", "Keep each placeholder once. Values come from this batch."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if isPhone || isRefund {
                LetterBodyField(text: $template.body, handle: bodyHandle).frame(height: 146)
            } else {
                TextEditor(text: $template.body).frame(minHeight: 112)
                    .accessibilityLabel(tr("المتن", "Body"))
            }
            if isPhone && template.bodyKashida == nil && template.bodyAlignment == .justified {
                Label(tr("تمديد تلقائي حسب عرض السطر", "Automatic line stretching"), systemImage: "sparkles")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                ForEach(Array(CustomTransferTemplate.Kashida.allCases.enumerated()), id: \.element) { index, mode in
                    let names = [tr("ضبط", "Justify"), tr("صغيرة", "Small"), tr("متوسطة", "Medium"), tr("كبيرة", "Large")]
                    Button {
                        template.bodyKashida = mode
                        template.bodyAlignment = .justified
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "text.justify").imageScale(.small).scaleEffect(x: 0.7 + CGFloat(index) * 0.13, y: 1)
                            Text(names[index]).font(.caption)
                        }.frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .background(template.bodyKashida == mode ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityAddTraits(template.bodyKashida == mode ? .isSelected : [])
                }
            }.accessibilityLabel(tr("الكشيدة", "Kashida"))
            if template.bodyKashida == nil && template.bodyAlignment != nil && template.bodyAlignment != .justified {
                Text(tr("المحاذاة السابقة محفوظة. اختر درجة الكشيدة لتطبيق ضبط الطرفين.", "The previous alignment is preserved. Choose a kashida level to justify the body."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        Section(tr("تنسيق النص", "Text formatting")) {
            Picker(tr("جزء الكتاب", "Letter part"), selection: $fontPart) {
                ForEach(CustomTransferTemplate.FontPart.allCases.filter { bookID != nil || $0 != .attachments }) { part in Text(part.title).tag(part) }
            }
            HStack(spacing: 14) {
                Menu {
                    Button(tr("تلقائي", "Automatic")) { template.fontSizes?.removeValue(forKey: fontPart.rawValue) }
                    ForEach(8...24, id: \.self) { size in
                        Button("\(size)") {
                            var sizes = template.fontSizes ?? [:]
                            sizes[fontPart.rawValue] = size
                            template.fontSizes = sizes
                        }
                    }
                } label: {
                    Label(template.fontSizes?[fontPart.rawValue].map(String.init) ?? (fontPart == .body ? "14" : tr("تلقائي", "Auto")), systemImage: "textformat.size")
                }.accessibilityLabel(tr("حجم الخط بالنقاط", "Font size in points"))
                Toggle(isOn: Binding(get: { template.bodyBold ?? false }, set: { template.bodyBold = $0 })) {
                    Image(systemName: "bold").frame(minWidth: 30).accessibilityLabel(tr("خط عريض للمتن", "Bold body"))
                }.toggleStyle(.button)
                Menu {
                    Picker(tr("تباعد الأسطر", "Line spacing"), selection: Binding(get: { template.bodySpacing ?? .medium }, set: { template.bodySpacing = $0 })) {
                        Text("+0").tag(CustomTransferTemplate.BodySpacing.compact)
                        Text("+3").tag(CustomTransferTemplate.BodySpacing.medium)
                        Text("+8").tag(CustomTransferTemplate.BodySpacing.wide)
                    }
                } label: {
                    Label(template.bodySpacing == .wide ? "+8" : template.bodySpacing == .compact ? "+0" : "+3", systemImage: "arrow.up.and.down.text.horizontal")
                }.accessibilityLabel(tr("تباعد أسطر المتن بالنقاط", "Body line spacing in points"))
            }.buttonStyle(.bordered)
        }
        if !isRefund { Section(tr("شهر المتن", "Body month")) {
            Text(tr("شهر المتن وسنته", "Body month and year")).font(.subheadline.weight(.semibold))
            TextField(tr("شهر المتن وسنته", "Body month and year"), text: Binding(get: { template.bodyMonth ?? "" }, set: { template.bodyMonth = $0.isEmpty ? nil : $0 }), prompt: Text(tr("تلقائي حسب شهر البيانات", "Automatic from data month")))
        } }
    }

    @ViewBuilder private var signatureFields: some View {
        Section(tr("التواقيع", "Signatures")) {
            Text(tr("تاريخ توقيع اللجنة", "Committee signature date")).font(.subheadline.weight(.semibold))
            TextField(tr("تاريخ توقيع اللجنة", "Committee signature date"), text: Binding(get: { template.committeeDate ?? "" }, set: { template.committeeDate = $0.isEmpty ? nil : $0 }), prompt: Text(tr("تلقائي حسب شهر الإصدار", "Automatic from issue month")))
            Text(tr("اكتب يوم/شهر/سنة، أو شهر/سنة ليبقى اليوم فارغاً. اتركه فارغاً للشهر الحالي بتوقيت بغداد.", "Enter day/month/year or month/year with a blank day. Leave empty for the current month in Baghdad.")).font(.footnote).foregroundStyle(.secondary)
            if bookID == nil {
                Text(tr("العضو الأول", "First member")).font(.headline)
                TextField(tr("العنوان الوظيفي\nالاسم\nالمنصب", "Job title\nName\nPosition"), text: $template.firstSigner, axis: .vertical).lineLimit(3...5)
                Text(tr("العضو الثاني", "Second member")).font(.headline)
                TextField(tr("العنوان الوظيفي\nالاسم\nالمنصب", "Job title\nName\nPosition"), text: $template.secondSigner, axis: .vertical).lineLimit(3...5)
                Text(tr("العضو الثالث", "Third member")).font(.headline)
                TextField(tr("العنوان الوظيفي\nالاسم\nالمنصب", "Job title\nName\nPosition"), text: $template.thirdSigner, axis: .vertical).lineLimit(3...5)
                Text(tr("أدخل توقيعاً واحداً على الأقل واترك البقية فارغة عند عدم الحاجة. يظهر التوقيع المنفرد يسار الكتاب. اكتب العنوان الوظيفي ثم الاسم ثم المنصب، كل واحد في سطر. الأسماء المحفوظة سابقاً تبقى بصفاتها المعتمدة.", "Enter at least one signature; leave the others blank if not needed. A single signature appears on the left. Enter the job title, name and position on separate lines. Previously saved names retain their existing titles.")).font(.footnote).foregroundStyle(.secondary)
            } else {
                BankSignerSummary(names: [template.firstSigner, template.secondSigner, template.thirdSigner], historical: isRefund)
            }
            SignatureArrows(x: $template.signatureHorizontalOffset, y: $template.signatureVerticalOffset)
        }
    }

    @ViewBuilder private var copyFields: some View {
        Section(tr("المرفقات", "Attachments")) {
            TextField(tr("وصف المرفقات، مثل: قائمة أسماء عدد ١", "Attachment description, for example: one list of names"),
                      text: Binding(get: { template.attachments ?? "" }, set: { template.attachments = $0.isEmpty ? nil : $0 }), axis: .vertical).lineLimit(2...6).disabled(isRefund)
            Text(tr("اختياري؛ يظهر الوصف بعد الختامية وقبل التوقيع.", "Optional; the description appears after the closing and before the signatures.")).font(.footnote).foregroundStyle(.secondary)
        }
        Section(tr("نسخة منه إلى", "Copies to")) {
            TextField(tr("النص", "Text"), text: $template.footer, axis: .vertical).lineLimit(2...8).disabled(isRefund)
        }
    }

    private func refreshDocument(_ form: CustomTransferTemplate) async {
        templatePreviewError = nil
        do {
            let url: URL
            if let originalPDF { url = try await originalPDF(form) }
            else if bookID == nil {
                url = try await CustomLetterDocument.make(form, month: months.first { $0.name == monthName }, monthName: monthName, phase: phase)
            } else if UIDevice.current.userInterfaceIdiom == .phone {
                let month = monthName
                url = try await Task.detached(priority: .userInitiated) {
                    try LetterTemplateQuickPreview.make(template: form, month: month, includeAccount: true, builtIn: true)
                }.value
            } else {
                throw CustomTransferTemplate.invalid(tr("افتح القالب من الكتاب بعد اختيار بياناته لعرض صفحاته هنا.", "Open the editor from the selected letter to see its pages here."))
            }
            guard !Task.isCancelled else { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); return }
            closeTemplatePreview()
            templatePreviewError = nil
            templatePreviewURL = url
        } catch {
            guard !Task.isCancelled else { return }
            closeTemplatePreview()
            templatePreviewError = error.localizedDescription
        }
    }
    private func closeTemplatePreview() {
        if let url = templatePreviewURL { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        templatePreviewURL = nil
    }

}

struct CustomTransferLetterView: View {
    @State private var template: CustomTransferTemplate
    let monthName: String
    @AppStorage(TransferLetterCustomizationStore.settingsKey) private var letterStyles = Data()
    @AppStorage(CustomTransferTemplate.settingsKey) private var savedTemplateData = Data()
    @State private var editTemplateFromPreview = false
    @State private var editDataSnapshot = Data()
    @LedgerStorage(ContractTransferArchive.key) private var splitData = Data()
    @AppStorage(TransferLetterEntityLinks.settingsKey) private var letterLinks = Data()
    @AppStorage("transferPayrollAccountLinks") private var transferAccounts = Data()
    @AppStorage(ExecutionAccountStore.storageKey) private var directoryData = Data()
    @AppStorage(TransferRules.settingsKey) private var categoryData = Data()
    private struct Request: Equatable {
        let linkInputs: [Data]
        let phase: ContractTransferPhase
        let template: CustomTransferTemplate
        let sourceKey: String
        let unavailable: Bool
    }
    @State private var displayed: Request?
    let phase: ContractTransferPhase
    init(template: CustomTransferTemplate, monthName: String, phase: ContractTransferPhase = .current) {
        self.phase = phase
        _template = State(initialValue: template)
        self.monthName = monthName
    }
    @Query private var months: [PayrollMonth]
    @State private var error: String?
    @State private var previewURL: URL?
    @State private var bankCache = BankStatementCache.shared
    private var month: PayrollMonth? { months.first { $0.name == monthName } }
    private var sourceKey: String {
        guard template.transferLink != nil || template.source == .payroll || template.source == .execution, let month else { return monthName }
        return "\(month.name)|\(String(describing: month.persistentModelID))|\(month.importedAt.timeIntervalSince1970)|\(bankCache.revision(for: month.name))"
    }
    private var request: Request {
        Request(linkInputs: template.transferLink == nil ? [] : [splitData, transferAccounts, directoryData, categoryData, letterLinks, savedTemplateData], phase: phase, template: customLetterStyle(letterStyles, template), sourceKey: sourceKey,
                unavailable: BackupManager.shared.isWorking || ImportCenter.shared.isBusy || StaffImportState.shared.isImporting)
    }
    var body: some View {
        Group {
            if let url = previewURL, displayed == request {
                PDFPreview(url: url)
            } else if let error {
                ContentUnavailableView(tr("تعذّر إعداد الكتاب", "Couldn't prepare letter"), systemImage: "doc", description: Text(error))
            } else {
                ProgressView(tr("جارٍ إعداد المعاينة…", "Preparing preview…"))
            }
        }
        .navigationTitle(template.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(tr("تعديل المسودة", "Edit draft"), systemImage: "pencil") {
                    editDataSnapshot = savedTemplateData; editTemplateFromPreview = true
                }.disabled(request.unavailable)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(tr("مشاركة PDF", "Share PDF"), systemImage: "square.and.arrow.up") {
                    if let url = previewURL, displayed == request { ActivityShare.present([url]) }
                }.disabled(previewURL == nil || displayed != request || request.unavailable)
            }
        }
        .onChange(of: savedTemplateData) { _, data in
            if let updated = try? CustomTransferTemplate.decode(data).first(where: { $0.id == template.id }) {
                template = updated
            }
        }
        .task(id: request) { await prepare(request) }
        .onDisappear { closePreview() }
        .sheet(isPresented: $editTemplateFromPreview) {
            NavigationStack {
                CustomTransferTemplateEditor(template: request.template, monthName: monthName, phase: phase) { updated in
                    guard !request.unavailable else { throw CustomTransferTemplate.invalid() }
                    try commitTransferDraft(updated, opening: editDataSnapshot, creating: false)
                    template = updated; editTemplateFromPreview = false
                }
            }
        }
    }

    private func closePreview() {
        if let previewURL { try? FileManager.default.removeItem(at: previewURL.deletingLastPathComponent()) }
        previewURL = nil; displayed = nil
    }
    private func prepare(_ input: Request) async {
        guard !Task.isCancelled, request == input else { return }
        closePreview(); error = nil
        guard !input.unavailable else { return }
        do {
            let url = try await CustomLetterDocument.make(input.template, month: month, monthName: monthName, phase: phase)
            guard !Task.isCancelled && request == input else { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); return }
            displayed = input; previewURL = url
        } catch {
            if !Task.isCancelled && request == input { self.error = error.localizedDescription }
        }
    }
}

@MainActor enum CustomLetterDocument {
    static func make(_ form: CustomTransferTemplate, month: PayrollMonth?, monthName: String, phase: ContractTransferPhase) async throws -> URL {
        if form.transferLink == nil && (form.source == .manual || form.source == .none) {
            return try await Task.detached(priority: .userInitiated) {
                try LetterTemplateQuickPreview.make(template: form, month: monthName, includeAccount: true, original: true)
            }.value
        }
        var selected = form
        guard let month else { throw CustomTransferTemplate.invalid(tr("اختر شهر الكتاب.", "Choose the letter month.")) }
        let summaryData = month.itemSummaryData
        let bodyMonth = try TransferLetterCustomValues.bodyMonth(selected.bodyMonth, source: monthName)
        let period = try TransferLetterPeriod(bodyMonth)
        let amount: Double
        var values: [String: String] = [:]
        if let link = selected.transferLink {
            guard link.inactive != true else { throw CustomTransferTemplate.invalid("هذا القالب محفوظ وفُك ارتباطه بالبند.") }
            let entries = try await LinkedLetterTransfers.entries(month, phase: phase)
            let entry = try LinkedLetterTransfers.resolve(selected, in: entries)
            let defaults = UserDefaults.standard
            if try ContractTransferArchive.read(defaults.ledgerData(forKey: ContractTransferArchive.key) ?? Data()).activeRecord(for: monthName) == nil {
                let revision = TransferDraftRevision(sourceKey: monthName, accounts: defaults.data(forKey: ExecutionAccountStore.storageKey) ?? Data(),
                    categories: defaults.data(forKey: TransferRules.settingsKey) ?? Data(), payrollLinks: defaults.data(forKey: "transferPayrollAccountLinks") ?? Data(),
                    customization: defaults.data(forKey: TransferLetterCustomizationStore.settingsKey) ?? Data(),
                    references: defaults.ledgerData(forKey: TransferReferencePack.settingsKey) ?? Data(),
                    payerName: defaults.string(forKey: "bankStatementAccountName") ?? "", payerIBAN: defaults.string(forKey: "bankStatementIBAN") ?? "")
                let library = defaults.data(forKey: CustomTransferTemplate.settingsKey) ?? Data()
                let creating = try !CustomTransferTemplate.decode(library).contains(where: { $0.id == selected.id })
                try LinkedLetterTransfers.requireUnique(selected.id.uuidString.lowercased(), entry: entry, in: entries,
                    revision: revision, saved: defaults.data(forKey: TransferLetterEntityLinks.settingsKey) ?? Data(), library: library, creating: creating)
            }
            guard let account = entry.account else { throw CustomTransferTemplate.invalid() }
            if selected.recipient == link.branch { selected.recipient = account.branch }
            amount = entry.group.total
            values["المستفيد"] = account.entity; values["المصرف والفرع"] = account.branch
        } else {
            switch selected.source {
            case .none, .manual: throw CustomTransferTemplate.invalid()
            case .payroll:
                guard let summary = PayrollItems.decodeSummary(summaryData), let item = summary[selected.sourceName] else { throw CustomTransferTemplate.invalid(tr("بند الرواتب غير موجود في الشهر المختار.", "The payroll item is unavailable for this month.")) }
                amount = item.total
            case .execution:
                let container = SharedModel.container
                let (groups, missing) = try await TransferDataEngine(modelContainer: container).read(month: monthName)
                let matching = groups.filter { $0.title == selected.sourceName }
                guard matching.count == 1, (missing[selected.sourceName] ?? 0) == 0 else { throw CustomTransferTemplate.invalid(tr("الجهة غير متاحة أو لديها مبالغ ناقصة؛ راجع الاستقطاعات.", "The entity is unavailable or has incomplete amounts; review deductions.")) }
                amount = matching[0].total
            }
        }
        let names = ["كانون الثاني", "شباط", "آذار", "نيسان", "أيار", "حزيران", "تموز", "آب", "أيلول", "تشرين الأول", "تشرين الثاني", "كانون الأول"]
        values["الشهر"] = names[period.month - 1]; values["السنة"] = ReportSheet.easternDigits(String(period.year))
        let numbers = try TransferWordValues.make(month: monthName, amount: amount, custom: .init(), requested: ["AMOUNT", "AMOUNT_WORDS"])
        values["المبلغ"] = numbers["AMOUNT"].map(ReportSheet.easternDigits); values["المبلغ كتابة"] = numbers["AMOUNT_WORDS"]
        guard selected.body.contains("{{المبلغ}}") || selected.body.contains("{{المبلغ كتابة}}") else { throw CustomTransferTemplate.invalid(tr("أضف حقل المبلغ إلى متن الكتاب.", "Add the amount field to the letter body.")) }
        let account = ArabicText.latinDigits(selected.account).uppercased().filter { !$0.isWhitespace && $0 != "-" }
        if !account.isEmpty {
            guard TransferRules.validIBAN(account) || (account.count == 15 && account.allSatisfy({ $0.isASCII && $0.isNumber })) else { throw CustomTransferTemplate.invalid(tr("رقم الحساب غير صالح؛ أدخل IBAN عراقياً صحيحاً أو حساباً محلياً من ١٥ رقماً.", "Enter a valid Iraqi IBAN or a 15-digit local account.")) }
            guard selected.body.contains("{{الحساب}}") else { throw CustomTransferTemplate.invalid(tr("أضف حقل الحساب إلى متن الكتاب أو أزل الحساب المرتبط.", "Add the account field to the body or remove the linked account.")) }
            values["الحساب"] = account
        }
        var formattedTemplate = selected
        formattedTemplate.body = CustomTransferTemplate.formatBodyNumbers(selected.body)
        let body = try formattedTemplate.render(values)
        let required = [selected.header, selected.number, selected.recipient, selected.subject, body, selected.footer]
        guard required.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw CustomTransferTemplate.invalid(tr("أكمل الترويسة والعدد والجهة والموضوع والمتن والنسخة منه إلى.", "Complete the header, reference, recipient, subject, body and copies.")) }
        let dates = try LetterIssueDates(template: selected)
        let date = dates.outgoing
        let signatures = try CustomTransferTemplate.signatureCells([selected.firstSigner, selected.secondSigner, selected.thirdSigner], date: dates.committee)
        var blocks: [TransferWordDocument.Block] = [
            .paragraph(.init(text: CustomTransferTemplate.formatBodyNumbers(selected.header), font: "Times New Roman", halfPoints: selected.halfPoints(.header, default: 32), bold: true)),
            .paragraph(.init(text: TransferWordGroupDraft.referenceText(number: ReportSheet.easternDigits(selected.number), date: date, adaptivePDF: true), font: "Times New Roman", halfPoints: selected.halfPoints(.reference, default: 30), bold: true)),
            .paragraph(.init(text: "إلى / " + CustomTransferTemplate.formatBodyNumbers(selected.recipient), font: "Arial", halfPoints: selected.halfPoints(.recipient, default: 32), bold: true, centered: true)),
            .paragraph(.init(text: "م / " + CustomTransferTemplate.formatBodyNumbers(selected.subject), font: "Arial", halfPoints: selected.halfPoints(.subject, default: 32), bold: true, centered: true)),
            .paragraph(TransferWordGroupDraft.bodyParagraph(body, template: selected))
        ]
        if let attachments = selected.attachmentParagraph {
            blocks.append(contentsOf: TransferAdaptivePDF.customAttachmentBlocks(attachments))
        }
        blocks.append(.table(.init(headers: [], rows: [signatures], font: "Times New Roman", halfPoints: selected.halfPoints(.signatures, default: 32), columnWeights: [1, 1, 1], showBorders: false)))
        blocks.append(.paragraph(.init(text: TransferWordGroupDraft.footerWritingSpace(CustomTransferTemplate.formatBodyNumbers(selected.footer), adaptivePDF: true), halfPoints: selected.halfPoints(.footer, default: 24), bold: true)))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("custom-letter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("مسودة.pdf")
        do {
            try TransferAdaptivePDF.write(blocks: blocks, destination: url, sakkalBold: nil, group: false,
                signatureOffset: selected.signatureVerticalOffset ?? 0, signatureHorizontalOffset: selected.signatureHorizontalOffset ?? 0, template: selected)
            var checks: [String] = []
            if selected.body.contains("{{المبلغ}}"), let value = values["المبلغ"] { checks.append(value) }
            if !account.isEmpty { checks.append(account) }
            try TransferAdaptivePDF.verify(url, required: checks)
            try Task.checkCancellation()
            return url
        } catch { try? FileManager.default.removeItem(at: dir); throw error }
    }
}

struct BankSignerSummary: View {
    let names: [String]
    var historical = false
    var body: some View {
        ForEach(names.indices, id: \.self) { index in
            LabeledContent([tr("العضو الأول", "First member"), tr("العضو الثاني", "Second member"), tr("العضو الثالث", "Third member")][index]) {
                Text(names[index].isEmpty ? "—" : names[index]).multilineTextAlignment(.trailing)
            }
        }
        Label(historical ? tr("تحتفظ الإعادة المحفوظة بتواقيعها. تُضبط تواقيع الإعادات الجديدة من إعدادات كشف البنك.", "Saved refunds retain their signatures. Set new ones in Bank Statement settings.") : tr("لتغيير أسماء اللجنة، افتح إعدادات كشف البنك.", "Edit committee names in Bank Statement settings."), systemImage: "building.columns")
            .font(.footnote).foregroundStyle(.secondary)
    }
}
