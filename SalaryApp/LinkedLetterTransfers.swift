import SwiftUI
import SwiftData
import Foundation

enum LinkedLetterTransfers {
    static func sourceID(_ entry: TransferEntity) -> String {
        entry.payrollRecipient.map { "payroll|" + $0 } ?? "deduction|" + entry.group.title
    }

    static func matches(_ template: CustomTransferTemplate, _ entry: TransferEntity) -> Bool {
        guard let link = template.transferLink, link.inactive != true, link.individualOnly != true || entry.category == .anbar, let account = entry.account, account.key == ArabicText.normalize(link.entity) else { return false }
        let number = TransferLetterCustomValues.normalizedAccount(template.account)
        return !number.isEmpty && [account.iban, account.localAccount ?? ""].contains {
            TransferLetterCustomValues.normalizedAccount($0) == number
        }
    }

    static func resolve(_ template: CustomTransferTemplate, in entries: [TransferEntity]) throws -> TransferEntity {
        let matches = entries.filter { entry in
            Self.matches(template, entry) && (template.transferLink?.entryId == nil || template.transferLink?.entryId == sourceID(entry))
        }
        guard matches.count == 1, let entry = matches.first, entry.category != .unresolved, TransferRules.issues(entry).isEmpty else {
            throw CustomTransferTemplate.invalid(tr("راجع قيد المستفيد في تحويلات هذا الشهر.", "Review the beneficiary entry in the transfers for this month."))
        }
        return entry
    }

    static func anbarWithoutLetter(_ entries: [TransferEntity], covered: [String: [String]]) -> [TransferEntity] {
        entries.filter { $0.category == .anbar && $0.account != nil && covered[$0.id] == nil && TransferRules.issues($0).isEmpty }
    }

    static func coverage(_ entities: [TransferEntity], revision: TransferDraftRevision, saved: Data, library: Data) throws -> [String: [String]] {
        try choices(entities, revision: revision, saved: saved, library: library).mapValues { $0.map(\.title) }
    }

    static func choices(_ entities: [TransferEntity], revision: TransferDraftRevision, saved: Data, library: Data) throws -> [String: [TransferLetterEntityLinks.Choice]] {
        var result = try TransferBookCoverage.individualBooks(entities, revision: revision, saved: saved)
        let templates = try CustomTransferTemplate.decode(library).filter { $0.transferLink != nil }
        for entry in entities where entry.category != .unresolved {
            let titles = templates.compactMap { template -> TransferLetterEntityLinks.Choice? in
                guard LinkedLetterTransfers.matches(template, entry) else { return nil }
                let choice = TransferLetterEntityLinks.Choice(id: template.id.uuidString.lowercased(), title: template.title)
                if let source = template.transferLink?.entryId {
                    return source == LinkedLetterTransfers.sourceID(entry) ? choice : nil
                }
                return entities.filter { LinkedLetterTransfers.matches(template, $0) }.count == 1 ? choice : nil
            }
            if !titles.isEmpty { result[entry.id, default: []].append(contentsOf: titles) }
            else if result[entry.id] == nil, entry.category == .anbar, entry.payrollRecipient == nil,
                    TreasuryMatch.isTitle(ArabicText.normalize(entry.group.title)) {
                result[entry.id] = [.init(id: "treasury_guarantee", title: tr("كتاب التضمين", "Guarantee letter"))]
            }
        }
        return result
    }

    static func options(_ entry: TransferEntity, in entries: [TransferEntity], revision: TransferDraftRevision,
                        saved: Data, library: Data) throws -> [TransferLetterEntityLinks.Choice] {
        var result = try choices(entries, revision: revision, saved: saved, library: library)[entry.id] ?? []
        if entry.category == .rafidain || entry.category == .otherBanks {
            result.insert(.init(id: entry.category.rawValue, title: entry.category.title), at: 0)
        }
        return result
    }

    @MainActor static func requireEditable(_ month: String) throws {
        let defaults = UserDefaults.standard
        guard !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting,
              !ContractBatchStore.busy,
              try ContractTransferArchive.read(defaults.ledgerData(forKey: ContractTransferArchive.key) ?? Data()).activeRecord(for: month) == nil,
              try !MonthlyTransferApproval.read(defaults.ledgerData(forKey: MonthlyTransferApproval.key) ?? Data()).contains(where: { $0.month == month && $0.cancelledAt == nil })
        else { throw CustomTransferTemplate.invalid("تعذّر تغيير ربط شهر معتمد أو مفصول أو أثناء النقل.") }
    }

    static func requireUnique(_ id: String, entry: TransferEntity, in entries: [TransferEntity],
                              revision: TransferDraftRevision, saved: Data, library: Data, creating: Bool = false) throws {
        let books = try options(entry, in: entries, revision: revision, saved: saved, library: library)
        guard (creating && books.isEmpty) || (books.count == 1 && books.first?.id == id) else {
            throw CustomTransferTemplate.invalid("راجع اختيار كتاب واحد للبند «" + entry.group.title + "» من مطابقة كتب التحويل.")
        }
    }

    @MainActor static func commitChoice(_ id: String, entry: TransferEntity, entries: [TransferEntity],
                                        revision: TransferDraftRevision, saved: Data, library: Data,
                                        choices: [TransferLetterEntityLinks.Choice], batch: ImportBatch) throws {
        guard TransferRules.payerReady(revision.payerName, revision.payerIBAN) else {
            throw CustomTransferTemplate.invalid("أكمل حساب الدافع في إعدادات كشف البنك.")
        }
        let updated = try TransferLetterEntityLinks.selecting(id, for: entry, options: choices, saved: saved, library: library)
        try LinkedLetterTransfers.requireUnique(id, entry: entry, in: entries, revision: revision, saved: updated.links, library: updated.library)
        batch.updates[TransferLetterEntityLinks.settingsKey] = updated.links
        if updated.library != library { batch.updates[CustomTransferTemplate.settingsKey] = updated.library }
        try batch.commit()
    }

    @MainActor static func entries(_ month: PayrollMonth, phase: ContractTransferPhase = .current) async throws -> [TransferEntity] {
        let defaults = UserDefaults.standard
        let name = month.name, stamp = month.importedAt
        let data = defaults.ledgerData(forKey: ContractTransferArchive.key) ?? Data()
        let frozen = try await Task.detached {
            guard let record = try ContractTransferArchive.read(data).activeRecord(for: name) else { return nil as [TransferEntity]? }
            guard record.importedAt == stamp || record.reviewedImport == stamp else { throw CustomTransferTemplate.invalid(tr("تغيّر استيراد الشهر بعد اعتماد الفصل.", "The month was imported again after the split.")) }
            return try record.batch().parts.compactMap { $0.portion(phase) }
        }.value
        if let frozen { return frozen }
        guard phase == .current else { throw CustomTransferTemplate.invalid(tr("لم تعد الدفعة المؤجلة معتمدة.", "The deferred batch is no longer active.")) }
        let cache = BankStatementCache.shared, key = cache.key(for: month)
        let (groups, missing) = try await cache.groups(for: key)
        let figures = month.employeeCount > 0 ? try await cache.figures(for: key) : nil
        let categories = defaults.data(forKey: TransferRules.settingsKey) ?? Data()
        return try TransferEntityResolution.make(groups: groups, missing: missing, figures: figures, accounts: ExecutionAccountStore.load(),
            categories: categories.isEmpty ? [:] : JSONDecoder().decode([String: String].self, from: categories),
            payrollLinks: TransferAccountLinks.decode(defaults.data(forKey: "transferPayrollAccountLinks") ?? Data()), linksValid: true)
    }
}


struct ResolveLetterConflict: View {
    let entry: TransferEntity
    let entries: [TransferEntity]
    let month: String
    let revision: TransferDraftRevision
    let current: () -> Bool
    @AppStorage(TransferLetterEntityLinks.settingsKey) private var saved = Data()
    @AppStorage(CustomTransferTemplate.settingsKey) private var library = Data()
    @State private var choices: [TransferLetterEntityLinks.Choice] = []
    @State private var opening: TransferDraftRevision?
    @State private var originalLinks = Data()
    @State private var originalLibrary = Data()
    @State private var showing = false
    @State private var failure: String?

    var body: some View {
        Button(tr("اختيار كتاب البند", "Choose letter"), systemImage: "link") {
            do {
                try LinkedLetterTransfers.requireEditable(month)
                guard current() else { throw TransferWordDraftGenerator.Failure.sourceChanged }
                choices = try LinkedLetterTransfers.options(entry, in: entries, revision: revision, saved: saved, library: library)
                guard choices.count > 1 else { throw TransferWordDraftGenerator.Failure.sourceChanged }
                originalLinks = saved
                originalLibrary = library
                opening = revision
                showing = true
            } catch { failure = error.localizedDescription }
        }
        .confirmationDialog(entry.group.title + " · " + Money.format(entry.group.total), isPresented: $showing, titleVisibility: .visible) {
            ForEach(choices.filter { entry.category == .anbar || !$0.custom }) { choice in
                Button(choice.label) { choose(choice.id) }
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(choices.map(\.label).joined(separator: "، ") + "\nيُحفظ الاختيار للأشهر اللاحقة ويُفك الربط الآخر دون حذف القالب أو تغيير الاعتمادات السابقة." +
                 (entry.category == .anbar ? "" : " كتاب المجموعة يتبع تصنيف الحساب في دليل IBAN."))
        }
        .alert("تعذّر اختيار الكتاب", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("حسناً", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func choose(_ id: String) {
        do {
            try LinkedLetterTransfers.requireEditable(month)
            let batch = ImportBatch()
            guard current(), opening == revision, originalLinks == saved, originalLibrary == library,
                  (try batch.data(TransferLetterEntityLinks.settingsKey) ?? Data()) == saved,
                  (try batch.data(CustomTransferTemplate.settingsKey) ?? Data()) == library,
                  try LinkedLetterTransfers.options(entry, in: entries, revision: revision, saved: saved, library: library) == choices
            else { throw TransferWordDraftGenerator.Failure.sourceChanged }
            try LinkedLetterTransfers.commitChoice(id, entry: entry, entries: entries, revision: revision, saved: saved, library: library, choices: choices, batch: batch)
        } catch { failure = error.localizedDescription }
    }
}

struct LinkedTransferLettersSection: View {
    let month: String
    let entries: [TransferEntity]
    var phase: ContractTransferPhase = .current
    @AppStorage(CustomTransferTemplate.settingsKey) private var library = Data()
    var body: some View {
        let letters = ((try? CustomTransferTemplate.decode(library)) ?? []).filter { template in
            guard let link = template.transferLink else { return false }
            return entries.contains { LinkedLetterTransfers.matches(template, $0) && (link.entryId == nil || link.entryId == LinkedLetterTransfers.sourceID($0)) }
        }
        if !letters.isEmpty {
            Section(tr("الكتب المرتبطة", "Linked letters")) {
                ForEach(letters) { template in
                    NavigationLink {
                        CustomTransferLetterView(template: template, monthName: month, phase: phase)
                    } label: { Label(template.title, systemImage: "doc.text") }
                }
            }
        }
    }
}

struct CreateEntityLetterButton: View {
    let entry: TransferEntity
    let month: String
    let revision: TransferDraftRevision
    @Query private var months: [PayrollMonth]
    @AppStorage(CustomTransferTemplate.settingsKey) private var library = Data()
    @AppStorage(TransferLetterEntityLinks.settingsKey) private var bookLinks = Data()
    @State private var editing: CustomTransferTemplate?
    @State private var choosing = false
    @State private var formats: [CustomTransferTemplate] = []
    @State private var openingLibrary = Data()
    @State private var openingLinks = Data()
    @State private var error: String?

    var body: some View {
        Button(tr("إنشاء كتاب", "Create letter"), systemImage: "doc.badge.plus") {
            do {
                formats = try CustomTransferTemplate.decode(library)
                openingLibrary = library
                openingLinks = bookLinks
                choosing = true
            } catch { self.error = error.localizedDescription }
        }
        .buttonStyle(.borderless)
        .confirmationDialog(tr("تنسيق الكتاب", "Letter format"), isPresented: $choosing, titleVisibility: .visible) {
            Button(tr("قالب الكتاب المعتمد", "Standard letter template")) { start(nil) }
            ForEach(formats) { style in Button(style.title) { start(style) } }
        }
        .sheet(item: $editing) { book in
            NavigationStack {
                CustomTransferTemplateEditor(template: book, monthName: month) { edited in
                    guard bookLinks == openingLinks,
                          !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting,
                          try ContractTransferArchive.read(UserDefaults.standard.ledgerData(forKey: ContractTransferArchive.key) ?? Data()).activeRecord(for: month) == nil,
                          let link = edited.transferLink, link.entryId == LinkedLetterTransfers.sourceID(entry),
                          LinkedLetterTransfers.matches(edited, entry) else { throw TransferWordDraftGenerator.Failure.sourceChanged }
                    guard let period = months.first(where: { $0.name == month }) else { throw TransferWordDraftGenerator.Failure.sourceChanged }
                    let latest = try await LinkedLetterTransfers.entries(period)
                    let match = try LinkedLetterTransfers.resolve(edited, in: latest)
                    guard match.id == entry.id, match.category == .anbar, match.group.total == entry.group.total else {
                        throw TransferWordDraftGenerator.Failure.sourceChanged
                    }
                    try edited.validate()
                    let pdf = try await CustomLetterDocument.make(edited, month: period, monthName: month, phase: .current)
                    defer { try? FileManager.default.removeItem(at: pdf.deletingLastPathComponent()) }
                    guard bookLinks == openingLinks, !BackupManager.shared.isWorking,
                          !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting,
                          (UserDefaults.standard.data(forKey: "transferPayrollAccountLinks") ?? Data()) == revision.payrollLinks,
                          (UserDefaults.standard.data(forKey: ExecutionAccountStore.storageKey) ?? Data()) == revision.accounts,
                          try ContractTransferArchive.read(UserDefaults.standard.ledgerData(forKey: ContractTransferArchive.key) ?? Data()).activeRecord(for: month) == nil
                    else { throw TransferWordDraftGenerator.Failure.sourceChanged }
                    try LinkedLetterTransfers.requireEditable(month)
                    try LinkedLetterTransfers.requireUnique(edited.id.uuidString.lowercased(), entry: match, in: latest,
                        revision: revision, saved: bookLinks, library: library, creating: true)
                    try commitTransferDraft(edited, opening: openingLibrary, creating: true)
                    editing = nil
                }
            }
        }
        .alert(tr("تعذّر إنشاء الكتاب", "Could not create letter"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func start(_ selected: CustomTransferTemplate?) {
        do {
            guard entry.category == .anbar, let account = entry.account, TransferRules.issues(entry).isEmpty,
                  library == openingLibrary, bookLinks == openingLinks else { throw TransferWordDraftGenerator.Failure.sourceChanged }
            let settings = try revision.customization.isEmpty ? TransferLetterCustomizationStore() :
                JSONDecoder().decode(TransferLetterCustomizationStore.self, from: revision.customization)
            let common = settings.effective(for: "rafidain_group")
            let style = selected ?? common.letterTemplate
            var form = CustomTransferTemplate()
            form.title = entry.group.title
            form.header = style?.header ?? common.header ?? "جمهورية العراق\nوزارة الداخلية\nقيادة شرطة محافظة الأنبار\nقسم الحسابات"
            form.number = common.letterTemplate?.number ?? common.fixedNumber ?? RefundLetterSettings.fixedNumber
            form.subject = "تحويل مبلغ"
            form.recipient = account.branch
            form.account = account.iban.isEmpty ? (account.localAccount ?? "") : account.iban
            form.transferLink = .init(entity: account.entity, branch: account.branch, entryId: LinkedLetterTransfers.sourceID(entry))
            form.body = CustomTransferTemplate.linkedBody
            let profile = try CustomTransferTemplate.defaults(entity: account.entity, account: form.account, data: library)
            form.footer = profile?.copies ?? common.letterTemplate?.footer ?? common.footer ?? RefundLetterSettings.copiesTo
            form.attachments = profile?.attachments
            form.firstSigner = style?.firstSigner ?? common.committeeFirst ?? ""
            form.secondSigner = style?.secondSigner ?? common.committeeSecond ?? ""
            form.thirdSigner = style?.thirdSigner ?? common.committeeThird ?? ""
            form.fontSizes = style?.fontSizes
            form.bodyBold = style?.bodyBold
            form.bodySpacing = style?.bodySpacing
            form.bodyKashida = style?.bodyKashida
            form.bodyAlignment = style?.bodyAlignment
            form.signatureHorizontalOffset = style?.signatureHorizontalOffset
            form.signatureVerticalOffset = style?.signatureVerticalOffset
            form.openingText = style?.openingText
            form.closingText = style?.closingText
            editing = settings.customHeading(form, newLetter: selected == nil)
        } catch { self.error = error.localizedDescription }
    }
}
