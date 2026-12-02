import SwiftUI
import SwiftData
import PDFKit

struct CustomTransferTemplatesView: View {
    let monthName: String
    @AppStorage(CustomTransferTemplate.settingsKey) private var savedData = Data()
    @State private var editing: CustomTransferTemplate?
    @State private var editSnapshot = Data()

    private var templates: [CustomTransferTemplate]? { try? CustomTransferTemplate.decode(savedData) }
    var body: some View {
        List {
            Section {
                Button { editSnapshot = savedData; editing = CustomTransferTemplate() } label: {
                    Label(tr("إضافة قالب كتاب", "Add letter template"), systemImage: "doc.badge.plus")
                }.disabled(templates == nil)
                if let templates {
                    ForEach(templates) { item in
                        NavigationLink {
                            CustomTransferLetterView(template: item, monthName: monthName)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.title).font(.headline)
                                if !item.sourceName.isEmpty { Text(item.sourceName).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .contextMenu {
                            Button(tr("تعديل القالب", "Edit template"), systemImage: "pencil") {
                                editSnapshot = savedData; editing = item
                            }
                        }
                    }
                } else {
                    Text(tr("تعذّرت قراءة القوالب المحفوظة؛ لم تُغيّر بياناتك. استعد نسخة احتياطية سليمة.", "Saved templates could not be read. Your data was not changed; restore a valid backup."))
                        .foregroundStyle(.red)
                }
            } footer: { Text(tr("اضغط مطولاً على القالب لتعديله. تُحفظ القوالب ضمن النسخة الاحتياطية.", "Touch and hold a template to edit it. Templates are included in backups.")) }
        }
        .navigationTitle(tr("الكتب المخصصة", "Custom letters"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { item in
            NavigationStack {
                CustomTransferTemplateEditor(template: item, monthName: monthName) { updated in
                    guard savedData == editSnapshot, !BackupManager.shared.isWorking,
                          !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else {
                        throw CustomTransferTemplate.invalid(tr("تغيّرت البيانات أو توجد عملية جارية؛ افتح القالب مجدداً بعد انتهائها.", "Data changed or an operation is in progress. Reopen the template afterwards."))
                    }
                    savedData = try CustomTransferTemplate.saving(updated, in: savedData)
                    BackupManager.shared.markSettingChanged(CustomTransferTemplate.settingsKey)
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
    @State private var groups: [ReportGroup] = []
    @State private var sourceError: String?
    @State private var saveError: String?
    @AppStorage(CustomTransferTemplate.settingsKey) private var libraryData = Data()
    @State private var choosingLink = false
    @State private var linkEntries: [TransferEntity] = []
    @State private var linkError: String?
    @State private var choosingAccount = false
    @State private var templatePreviewURL: URL?
    @State private var templatePreviewError: String?
    @State private var templatePreviewWorking = false
    @State private var fontPart: CustomTransferTemplate.FontPart = .body
    let monthName: String
    let bookID: String?
    let canEditAccount: Bool
    let phase: ContractTransferPhase
    let save: (CustomTransferTemplate) async throws -> Void

    init(template: CustomTransferTemplate, monthName: String, bookID: String? = nil, canEditAccount: Bool = true, phase: ContractTransferPhase = .current, save: @escaping (CustomTransferTemplate) async throws -> Void) {
        _template = State(initialValue: template); self.monthName = monthName; self.bookID = bookID; self.canEditAccount = canEditAccount; self.phase = phase; self.save = save
    }
    private var payrollNames: [String] {
        Array((PayrollItems.decodeSummary(months.first { $0.name == monthName }?.itemSummaryData) ?? [:]).keys).sorted()
    }
    private var accounts: [SavedExecutionAccount] { (try? ExecutionAccountStore.decode(accountData)) ?? [] }
    @State private var saving = false
    private var isRefund: Bool { bookID == "refund" }
    @State private var part = LetterEditorPart.info

    var body: some View {
        Form {
            switch part {
            case .info: infoFields
            case .phrases: LetterPhraseFields(template: $template)
            case .body: bodyFields
            case .committee: signatureFields
            case .copies: copyFields
            case .linking: linkFields
            }
            Section(tr("الكتاب", "Letter")) {
                LetterEditorPaper(template: template, select: { part = $0 })
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(tr("قالب الكتاب", "Letter template"))
        .sheet(isPresented: $choosingAccount) {
            SavedLetterAccountPicker(accounts: accounts) { account in
                template.account = account.iban.isEmpty ? (account.localAccount ?? "") : account.iban
                if choosingLink { linkAccount(account) } else if bookID == nil { template.transferLink = nil }
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) { LetterPartMenu(part: $part) }
            ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() }.disabled(templatePreviewWorking) }
            ToolbarItemGroup(placement: .confirmationAction) {
                Button { prepareTemplatePreview() } label: { Image(systemName: "doc.text.magnifyingglass") }
                    .accessibilityLabel(tr("معاينة تنسيق القالب", "Preview template formatting"))
                    .disabled(templatePreviewWorking)
                Button(tr("حفظ", "Save")) {
                    guard !saving else { return }
                    saving = true
                    Task {
                        defer { saving = false }
                        do { try await save(template); if bookID != nil { dismiss() } }
                        catch { saveError = error.localizedDescription }
                    }
                }
                    .disabled(templatePreviewWorking)
            }
        }
        .alert(tr("تعذّر حفظ القالب", "Couldn't save template"), isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) { saveError = nil }
        } message: { Text(saveError ?? "") }
        .disabled(saving)
        .interactiveDismissDisabled(templatePreviewWorking || saving)
        .overlay { if templatePreviewWorking { ProgressView(tr("إعداد المعاينة…", "Preparing preview…")).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
        .sheet(isPresented: Binding(get: { templatePreviewURL != nil }, set: { if !$0 { closeTemplatePreview() } })) {
            NavigationStack {
                if let url = templatePreviewURL {
                    VStack(spacing: 0) {
                        Text(tr("معاينة للتنسيق فقط؛ الحقول بين « » توضيحية، ولا تشمل الجداول أو المبالغ الفعلية.", "Formatting preview only; fields between « » are placeholders and actual tables and amounts are not included."))
                            .font(.footnote).foregroundStyle(.secondary).padding(10)
                        PDFPreview(url: url)
                    }
                    .navigationTitle(tr("معاينة القالب", "Template preview"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("تعديل", "Edit")) { closeTemplatePreview() } } }
                }
            }
        }
        .alert(tr("تعذّرت معاينة القالب", "Could not preview template"), isPresented: Binding(get: { templatePreviewError != nil }, set: { if !$0 { templatePreviewError = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) { templatePreviewError = nil }
        } message: { Text(templatePreviewError ?? "") }
        .onChange(of: template.source) { _, _ in template.sourceName = "" }
        .task(id: part == .linking && template.transferLink == nil && template.source == .execution ? monthName : nil) {
            groups = []
            sourceError = nil
            guard part == .linking, bookID == nil, template.transferLink == nil, template.source == .execution, !monthName.isEmpty else { return }
            do {
                let result = try await ReportEngine(modelContainer: SharedModel.container).deductionGroups(month: monthName, byEntity: false)
                try Task.checkCancellation()
                groups = result
            } catch {
                if !Task.isCancelled { sourceError = error.localizedDescription }
            }
        }
    }
    @ViewBuilder private var infoFields: some View {
        Section(tr("بيانات القالب", "Template details")) {
            TextField(tr("اسم القالب", "Template name"), text: $template.title).disabled(isRefund)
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
        if bookID == "food_company" || bookID == "food_tax" {
            Section(tr("عقد الإطعام", "Food contract")) {
                TextField(tr("رقم العقد وتاريخه", "Contract number and date"), text: Binding(get: { template.foodContractReference ?? "" }, set: { template.foodContractReference = $0 }))
                Text(tr("يُستخدم هذا المرجع لكتابي الشركة وضريبة عقد الإطعام.", "This reference is shared by the company and food contract tax letters.")).font(.footnote).foregroundStyle(.secondary)
            }
        }

    }


    private func linkAccount(_ account: SavedExecutionAccount) {
        let changedBeneficiary = template.transferLink.map { $0.entity != account.entity } ?? false
        let profile = try? CustomTransferTemplate.defaults(entity: account.entity, account: template.account, data: libraryData)
        if template.transferLink?.entity != account.entity {
            template.transferLink = .init(entity: account.entity, branch: account.branch, entryId: nil)
        } else { template.transferLink?.branch = account.branch }
        template.recipient = account.branch
        if template.title.isEmpty { template.title = account.entity }
        if template.body.isEmpty { template.body = CustomTransferTemplate.linkedBody }
        if template.subject.isEmpty { template.subject = "تحويل مبلغ" }
        if let profile { template.attachments = profile.attachments; template.footer = profile.copies }
        else if changedBeneficiary { template.attachments = nil; template.footer = "" }
        let defaults = UserDefaults.standard.data(forKey: TransferLetterCustomizationStore.settingsKey)
            .flatMap { try? JSONDecoder().decode(TransferLetterCustomizationStore.self, from: $0) }?.common
        if profile == nil && template.footer.isEmpty { template.footer = defaults?.footer ?? RefundLetterSettings.copiesTo }
        if template.header.isEmpty { template.header = defaults?.header ?? RefundLetterSettings().header }
        if template.number.isEmpty { template.number = defaults?.fixedNumber ?? RefundLetterSettings.fixedNumber }
        if [template.firstSigner,template.secondSigner,template.thirdSigner].allSatisfy(\.isEmpty) {
            template.firstSigner = defaults?.committeeFirst ?? ""; template.secondSigner = defaults?.committeeSecond ?? ""; template.thirdSigner = defaults?.committeeThird ?? ""
        }
    }

    @ViewBuilder private var linkFields: some View {
        if bookID == nil {
            Section(tr("ربط الكتاب بالتحويلات", "Link letter to transfers")) {
                Button(tr("اختيار حساب المستفيد", "Choose beneficiary account"), systemImage: "link") { choosingLink = true; choosingAccount = true }
                if let link = template.transferLink {
                    LabeledContent(tr("المستفيد", "Beneficiary"), value: link.entity)
                    LabeledContent(tr("المصرف والفرع", "Bank and branch"), value: link.branch)
                    LabeledContent(tr("رقم الحساب", "Account number"), value: template.account)
                    let entries = linkEntries.filter { LinkedLetterTransfers.matches(template, $0) }
                    let chosen = try? LinkedLetterTransfers.resolve(template, in: entries)
                    if !entries.isEmpty {
                        Picker(tr("قيد التحويل", "Transfer entry"), selection: Binding(get: { link.entryId ?? "" }, set: { template.transferLink?.entryId = $0.isEmpty ? nil : $0 })) {
                            Text(tr("تلقائي عند وجود قيد واحد", "Automatic for one entry")).tag("")
                            ForEach(entries) { entry in Text(entry.group.title).tag(LinkedLetterTransfers.sourceID(entry)) }
                        }
                    }
                    if let entry = chosen {
                        LabeledContent(monthName, value: Money.format(entry.group.total))
                    } else { Text(linkError ?? tr("راجع قيد المستفيد في تحويلات هذا الشهر.", "Review the beneficiary entry in this month’s transfers.")).foregroundStyle(.secondary) }
                    TextField(tr("وصف المرفقات", "Attachment description"), text: Binding(get: { template.attachments ?? "" }, set: { template.attachments = $0 }), axis: .vertical)
                    TextField(tr("نسخة منه إلى", "Copies to"), text: $template.footer, axis: .vertical)
                    Button(tr("إلغاء الربط بالتحويلات", "Unlink transfers")) { template.transferLink = nil }
                }
            }.task(id: monthName + (template.transferLink?.entity ?? "")) {
                linkEntries = []; linkError = nil
                guard template.transferLink != nil, let period = months.first(where: { $0.name == monthName }) else { return }
                do { let result = try await LinkedLetterTransfers.entries(period, phase: phase); try Task.checkCancellation(); linkEntries = result }
                catch { if !Task.isCancelled { linkError = error.localizedDescription } }
            }
        }
        if template.transferLink == nil { legacyLinkFields }
    }

    @ViewBuilder private var legacyLinkFields: some View {
        if bookID == nil { Section(tr("مصدر المبلغ", "Amount source")) {
            Picker(tr("المصدر", "Source"), selection: $template.source) {
                Text(tr("بدون ربط", "None")).tag(CustomTransferTemplate.Source.none)
                Text(tr("مبلغ يدوي", "Manual amount")).tag(CustomTransferTemplate.Source.manual)
                Text(tr("بند رواتب", "Payroll item")).tag(CustomTransferTemplate.Source.payroll)
                Text(tr("جهة تنفيذ", "Execution entity")).tag(CustomTransferTemplate.Source.execution)
            }
            if template.source == .payroll || template.source == .execution {
                let names = template.source == .payroll ? payrollNames : groups.map(\.title).sorted()
                Picker(tr("البند", "Item"), selection: $template.sourceName) {
                    Text(tr("اختر البند", "Choose item")).tag("")
                    if !template.sourceName.isEmpty && !names.contains(template.sourceName) { Text(template.sourceName + " ⚠").tag(template.sourceName) }
                    ForEach(names, id: \.self) { Text($0).tag($0) }
                }
                if template.source == .payroll {
                    Text(tr("يُستخدم مجموع البند المستورد كاملاً، دون حساب نسبة خاصة تلقائياً.", "The full imported item total is used; special percentages are not applied automatically.")).font(.footnote).foregroundStyle(.secondary)
                }
                if let sourceError { Text(sourceError).foregroundStyle(.red) }
            }
        } } else { Section(tr("مصدر المبلغ", "Amount source")) { Text(tr("يُحسب المبلغ من بيانات الكتاب والشهر المختار تلقائياً.", "The amount is calculated from the letter data and selected month.")).foregroundStyle(.secondary) } }
        if bookID == nil || canEditAccount { Section(tr("الحساب المرتبط اختيارياً", "Optional linked account")) {
            TextField(tr("رقم الحساب أو IBAN", "Account number or IBAN"), text: $template.account).disabled(template.transferLink != nil).textInputAutocapitalization(.characters).autocorrectionDisabled()
            if !accounts.isEmpty {
                Button(tr("اختيار من الحسابات المحفوظة", "Choose a saved account")) { choosingLink = false; choosingAccount = true }
            }
            Text(tr("تأكد من رقم الحساب عند كل إصدار للكتاب.", "Verify the account number for each letter.")).font(.footnote).foregroundStyle(.secondary)
        } } else if !isRefund { Section(tr("الحساب المرتبط", "Linked account")) {
            Text(tr("يُحدّد الحساب من بيانات الكتاب أو الجهة؛ لتعديله افتح القالب من الكتاب بعد اختيار الجهة وتوفّر المراجع.", "The account comes from the letter or beneficiary. To change it, open the template from the letter after selecting the beneficiary and loading references.")).font(.footnote).foregroundStyle(.secondary)
        } }
    }

    @ViewBuilder private var bodyFields: some View {
        Section(tr("المتن", "Body")) {
            TextField(tr("المتن", "Body"), text: $template.body, axis: .vertical).lineLimit(4...12).disabled(isRefund)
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
                    .background((template.bodyKashida ?? .none) == mode ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityAddTraits((template.bodyKashida ?? .none) == mode ? .isSelected : [])
                }
            }.accessibilityLabel(tr("الكشيدة", "Kashida"))
            if template.bodyKashida == nil && template.bodyAlignment != nil && template.bodyAlignment != .justified {
                Text(tr("المحاذاة السابقة محفوظة. اختر درجة الكشيدة لتطبيق ضبط الطرفين.", "The previous alignment is preserved. Choose a kashida level to justify the body."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Picker(tr("تباعد أسطر المتن", "Body line spacing"), selection: Binding(get: { template.bodySpacing ?? .medium }, set: { template.bodySpacing = $0 })) {
                Text(tr("صغير", "Compact")).tag(CustomTransferTemplate.BodySpacing.compact)
                Text(tr("متوسط", "Medium")).tag(CustomTransferTemplate.BodySpacing.medium)
                Text(tr("كبير", "Large")).tag(CustomTransferTemplate.BodySpacing.wide)
            }
            Toggle(tr("متن عريض", "Bold body"), isOn: Binding(get: { template.bodyBold ?? false }, set: { template.bodyBold = $0 }))
            Text(tr("يُطبّق التنسيق على المتن كاملاً في معاينة الكتاب.", "Formatting applies to the entire body in the letter preview.")).font(.footnote).foregroundStyle(.secondary)
            if bookID != nil && !isRefund { Text(tr("احتفظ بالحقول المحاسبية بين {{ }} كما هي؛ يملؤها التطبيق تلقائياً من بيانات الكتاب.", "Keep the accounting fields in {{ }} intact; the app fills them from the letter data.")).font(.footnote).foregroundStyle(.secondary) }
            if !isRefund { Menu(tr("إضافة حقل إلى المتن", "Insert field into body")) {
                ForEach(bookID.map { TransferLetterBody.fieldNames(for: $0) } ?? (["المبلغ", "المبلغ كتابة", "الشهر", "السنة", "الحساب"] + (template.transferLink == nil ? [] : ["المستفيد", "المصرف والفرع"])), id: \.self) { key in
                    Button(key) { template.body += "{{\(key)}}" }
                }
            } }
        }
        Section(tr("حجم الخط", "Font size")) {
            Picker(tr("جزء الكتاب", "Letter part"), selection: $fontPart) {
                ForEach(CustomTransferTemplate.FontPart.allCases) { part in Text(part.title).tag(part) }
            }
            Picker(tr("الحجم", "Size"), selection: Binding(get: { template.fontSizes?[fontPart.rawValue] ?? 0 }, set: { value in
                var sizes = template.fontSizes ?? [:]
                if value == 0 { sizes.removeValue(forKey: fontPart.rawValue) } else { sizes[fontPart.rawValue] = value }
                template.fontSizes = sizes.isEmpty ? nil : sizes
            })) {
                Text(tr("الافتراضي", "Default")).tag(0)
                ForEach(8...24, id: \.self) { size in Text("\(size)").tag(size) }
            }
            Text(tr("اختر الجزء ثم حجم خطه. تُراجع النتيجة في المعاينة؛ قد يحتاج النص الطويل إلى حجم أصغر.", "Choose a part and its font size. Review the preview; long text may need a smaller size."))
                .font(.footnote).foregroundStyle(.secondary)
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
            Text(tr("العضو الأول", "First member")).font(.headline)
            TextField(tr("العنوان الوظيفي\nالاسم\nالمنصب", "Job title\nName\nPosition"), text: $template.firstSigner, axis: .vertical).lineLimit(3...5)
            Text(tr("العضو الثاني", "Second member")).font(.headline)
            TextField(tr("العنوان الوظيفي\nالاسم\nالمنصب", "Job title\nName\nPosition"), text: $template.secondSigner, axis: .vertical).lineLimit(3...5)
            Text(tr("العضو الثالث", "Third member")).font(.headline)
            TextField(tr("العنوان الوظيفي\nالاسم\nالمنصب", "Job title\nName\nPosition"), text: $template.thirdSigner, axis: .vertical).lineLimit(3...5)
            Text(tr("أدخل توقيعاً واحداً على الأقل واترك البقية فارغة عند عدم الحاجة. يظهر التوقيع المنفرد يسار الكتاب. اكتب العنوان الوظيفي ثم الاسم ثم المنصب، كل واحد في سطر. الأسماء المحفوظة سابقاً تبقى بصفاتها المعتمدة.", "Enter at least one signature; leave the others blank if not needed. A single signature appears on the left. Enter the job title, name and position on separate lines. Previously saved names retain their existing titles.")).font(.footnote).foregroundStyle(.secondary)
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

    private func prepareTemplatePreview() {
        guard !templatePreviewWorking else { return }
        templatePreviewWorking = true
        let snapshot = template, selectedMonth = monthName, includeAccount = bookID == nil
        Task {
            defer { templatePreviewWorking = false }
            do {
                var amount: Double?
                if snapshot.transferLink != nil {
                    guard let month = months.first(where: { $0.name == selectedMonth }) else { throw CustomTransferTemplate.invalid(tr("اختر شهر الكتاب.", "Choose the letter month.")) }
                    let entries = try await LinkedLetterTransfers.entries(month, phase: phase)
                    amount = try LinkedLetterTransfers.resolve(snapshot, in: entries).group.total
                }
                let linkedAmount = amount
                let url = try await Task.detached(priority: .userInitiated) {
                    try LetterTemplateQuickPreview.make(template: snapshot, month: selectedMonth, includeAccount: includeAccount, linkedAmount: linkedAmount)
                }.value
                templatePreviewURL = url
            } catch { templatePreviewError = error.localizedDescription }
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
    @AppStorage(CustomTransferTemplate.settingsKey) private var savedTemplateData = Data()
    @State private var editTemplateFromPreview = false
    @State private var editDataSnapshot = Data()
    @AppStorage(ContractTransferArchive.key) private var splitData = Data()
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
        Request(linkInputs: template.transferLink == nil ? [] : [splitData, transferAccounts, directoryData, categoryData], phase: phase, template: template, sourceKey: sourceKey,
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
                Button(tr("تعديل القالب", "Edit template"), systemImage: "pencil") {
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
                CustomTransferTemplateEditor(template: template, monthName: monthName, phase: phase) { updated in
                    let all = try CustomTransferTemplate.decode(savedTemplateData)
                    guard savedTemplateData == editDataSnapshot, !request.unavailable,
                          all.contains(template) else {
                        throw CustomTransferTemplate.invalid(tr("تغيّرت البيانات؛ أعد فتح القالب.", "Data changed; reopen the template."))
                    }
                    savedTemplateData = try CustomTransferTemplate.saving(updated, in: savedTemplateData)
                    BackupManager.shared.markSettingChanged(CustomTransferTemplate.settingsKey)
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
        var selected = input.template
        do {
            if selected.transferLink == nil && (selected.source == .manual || selected.source == .none) {
                let monthLabel = monthName
                let url = try await Task.detached(priority: .userInitiated) {
                    try LetterTemplateQuickPreview.make(template: selected, month: monthLabel, includeAccount: true)
                }.value
                guard !Task.isCancelled && request == input else {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); return
                }
                displayed = input; previewURL = url; return
            }
            guard let month else { throw CustomTransferTemplate.invalid(tr("اختر شهر الكتاب.", "Choose the letter month.")) }
            let summaryData = month.itemSummaryData
            let bodyMonth = try TransferLetterCustomValues.bodyMonth(selected.bodyMonth, source: monthName)
            let period = try TransferLetterPeriod(bodyMonth)
            let amount: Double
            var values: [String: String] = [:]
            if let link = selected.transferLink {
                let entries = try await LinkedLetterTransfers.entries(month, phase: phase)
                let entry = try LinkedLetterTransfers.resolve(selected, in: entries)
                guard let account = entry.account else { throw CustomTransferTemplate.invalid() }
                if selected.recipient == link.branch { selected.recipient = account.branch }
                amount = entry.group.total
                values["المستفيد"] = account.entity; values["المصرف والفرع"] = account.branch
            } else {
                switch selected.source {
                case .none, .manual: return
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
                blocks.append(.paragraph(.init(text: attachments, halfPoints: selected.halfPoints(.attachments, default: 22))))
            }
            blocks.append(.table(.init(headers: [], rows: [signatures], font: "Times New Roman", halfPoints: selected.halfPoints(.signatures, default: 32), columnWeights: [1, 1, 1], showBorders: false)))
            blocks.append(.paragraph(.init(text: TransferWordGroupDraft.footerWritingSpace(CustomTransferTemplate.formatBodyNumbers(selected.footer), adaptivePDF: true), halfPoints: selected.halfPoints(.footer, default: 24), bold: true)))
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("custom-letter-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("كتاب مخصص.pdf")
            do {
                try TransferAdaptivePDF.write(blocks: blocks, destination: url, sakkalBold: nil, group: false,
                    signatureOffset: selected.signatureVerticalOffset ?? 0, signatureHorizontalOffset: selected.signatureHorizontalOffset ?? 0, template: selected)
                var checks: [String] = []
                if selected.body.contains("{{المبلغ}}"), let value = values["المبلغ"] { checks.append(value) }
                if !account.isEmpty { checks.append(account) }
                try TransferAdaptivePDF.verify(url, required: checks)
                try Task.checkCancellation()
                guard request == input else { throw CancellationError() }
                displayed = input; previewURL = url
            } catch { try? FileManager.default.removeItem(at: dir); throw error }
        } catch {
            if !Task.isCancelled && request == input { self.error = error.localizedDescription }
        }
    }
}
