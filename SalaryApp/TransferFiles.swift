import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// تصنيفات حسابات جهات التنفيذ؛ فرع الأنبار لا يدخل في ملف التحويل.
nonisolated enum TransferCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case rafidain, otherBanks, anbar, unresolved
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rafidain: tr("الرافدين · عدا فرع الأنبار", "Rafidain · excluding Anbar branch")
        case .otherBanks: tr("مجموعة رشيد ومصارف أخرى", "Rasheed and other banks group")
        case .anbar: tr("فرع الانبار", "Anbar branch")
        case .unresolved: tr("جهات تحتاج مراجعة", "Entities needing review")
        }
    }
    var icon: String { self == .anbar ? "doc.text" : self == .unresolved ? "exclamationmark.triangle" : "building.columns" }
    var prefix: String { self == .rafidain ? "30000" : "20000" }
}

nonisolated struct TransferEntity: Codable, Identifiable, Sendable {
    let group: ReportGroup
    let account: SavedExecutionAccount?
    let category: TransferCategory
    let missingAmounts: Int
    var beneficiaryName: String? = nil
    var payrollRecipient: String? = nil
    var duplicateSource = false
    var accountConflict: String?
    var accountOwner: String {
        TransferRules.owner(group.title)
    }
    var letterTitle: String {
        TransferRules.fundTitle(group.title) ?? beneficiaryName ?? group.title
    }
    var id: String { "\(group.id)|\(payrollRecipient ?? "execution")" }
    var isDirectAnbarBank: Bool { payrollRecipient == nil && account == nil && category == .anbar && TransferRules.isAnbarBankSource(group.title) }
}

/// بنود الرواتب المستقلة عن ملف جهات التنفيذ وتحتاج ربط حساب كل مستفيد.
nonisolated enum TransferPayrollRecipient: String, CaseIterable, Identifiable {
    case health, fundFood, fundDonations, sports
    var id: String { rawValue }
    var arabicTitle: String {
        switch self {
        case .health: "مديرية شؤون الرعاية الصحية"
        case .fundFood: "صندوق شهداء الشرطة (عقد إطعام)"
        case .fundDonations: "صندوق شهداء الشرطة (تبرعات)"
        case .sports: "مديرية التدريب البدني وألعاب الشرطة"
        }
    }
    var title: String {
        switch self {
        case .health: tr(arabicTitle, "Health affairs directorate")
        case .fundFood: tr(arabicTitle, "Police martyrs fund (food contract)")
        case .fundDonations: tr(arabicTitle, "Police martyrs fund (donations)")
        case .sports: tr(arabicTitle, "Police physical training and sports")
        }
    }
    func amount(_ figures: TransferLetterFigures) -> Double {
        switch self {
        case .health: figures.healthcare
        case .fundFood: figures.foodFund
        case .fundDonations: figures.policeFundDonations
        case .sports: figures.sports
        }
    }
}

nonisolated enum TransferRules {
    static let settingsKey = "transferEntityCategories"
    /// اسم بند الفرع نفسه معتمد لكتابه فقط، لا يُنشئ حساب مستفيد أو ملف تحويل.
    static func isAnbarBankSource(_ title: String) -> Bool {
        let text = ArabicText.normalize(title).replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: "-", with: " ")
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ") == ArabicText.normalize("مصرف الرافدين فرع الانبار")
    }
    static func classify(_ account: SavedExecutionAccount?) -> TransferCategory {
        guard let account else { return .unresolved }
        let branch = ArabicText.normalize(account.branch)
        if branch.contains(ArabicText.normalize("الرافدين")) {
            let clean = branch.replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: "-", with: " ")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if clean.hasSuffix("فرع الانبار") { return .anbar }
            if clean.contains("الانبار") { return .unresolved }
            return branch.contains(ArabicText.normalize("فرع")) ? .rafidain : .unresolved
        }
        let known = ["الرشيد", "العقاري", "الزراعي", "الاسلامي", "التجاري", "الاهلي"]
        if known.contains(where: { branch.contains(ArabicText.normalize($0)) }) { return .otherBanks }
        // اسم مصرف صريح مع SWIFT صالح يسمح بإضافة المصارف الأخرى دون قائمة أسماء مغلقة.
        let explicitBank = branch.contains(ArabicText.normalize("مصرف")) || branch.contains(ArabicText.normalize("بنك"))
        return explicitBank && validBIC(account.swift) ? .otherBanks : .unresolved
    }
    static func validIBAN(_ input: String) -> Bool {
        let s = ArabicText.latinDigits(input).uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard s.count == 23, s.hasPrefix("IQ"), s.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }) else { return false }
        let rotated = String(s.dropFirst(4)) + String(s.prefix(4))
        var remainder = 0
        for c in rotated.utf8 {
            let value = c >= 65 ? String(Int(c) - 55) : String(Int(c) - 48)
            for d in value.utf8 { remainder = (remainder * 10 + Int(d - 48)) % 97 }
        }
        return remainder == 1
    }
    static func validBIC(_ value: String) -> Bool {
        let s = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let c = Array(s.utf8)
        return (c.count == 8 || c.count == 11) && c.prefix(6).allSatisfy { (65...90).contains($0) }
            && c.dropFirst(6).allSatisfy { (65...90).contains($0) || (48...57).contains($0) }
    }
    static func swiftMatchesIBAN(_ bic: String, _ iban: String) -> Bool {
        let account = ArabicText.latinDigits(iban).uppercased().filter { !$0.isWhitespace && $0 != "-" }
        let code = bic.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard validIBAN(account), validBIC(code),
              account.dropFirst(2).prefix(2).allSatisfy(\.isNumber),
              account.dropFirst(8).prefix(3).allSatisfy(\.isNumber) else { return false }
        return code.hasPrefix(String(account.dropFirst(4).prefix(4)) + "IQ")
    }

    static func validateSavedCSV(_ data: Data) throws {
        guard var text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
        while text.first == "\u{feff}" { text.removeFirst() }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        while text.last == "\n" || text.last == "\r" { text.removeLast() }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > 1, lines.first == Substring(csvHeader) else { throw CocoaError(.fileReadCorruptFile) }
        for (index, line) in lines.dropFirst().enumerated() {
            func invalid(_ field: String) -> NSError {
                NSError(domain: "Transfer", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    tr("ملف التحويل المحفوظ، الصف \(index + 2) · راجع \(field).", "Saved transfer, row \(index + 2) · check \(field).")])
            }
            let fields = line.components(separatedBy: "|")
            guard fields.count == 11, !line.contains("\r") else { throw invalid(tr("عدد الحقول وفواصلها", "fields and separators")) }
            guard validIBAN(fields[3]) else { throw invalid(tr("آيبان الجهة الدافعة", "payer IBAN")) }
            guard fields[4].utf8.allSatisfy({ (48...57).contains($0) }), let amount = Int64(fields[4]),
                  amount > 0, amount <= 9_007_199_254_740_991 else { throw invalid(tr("المبلغ", "amount")) }
            guard fields[5] == "IQD" else { throw invalid(tr("عملة التحويل IQD", "currency IQD")) }
            guard validIBAN(fields[8]) else { throw invalid(tr("آيبان المستفيد", "beneficiary IBAN")) }
            guard swiftMatchesIBAN(fields[6], fields[8]) else { throw invalid(tr("مطابقة رمز SWIFT لمصرف المستفيد", "beneficiary SWIFT")) }
            guard fields[10] == "SLEV" else { throw invalid(tr("تعليمات الرسوم SLEV", "charge instructions SLEV")) }
        }
    }

    /// الجزء المحلي المكوّن من 15 رقماً في IBAN العراقي، بعد التحقق من كامل الرقم.
    static func localAccountDigits(_ value: String) -> String? {
        guard validIBAN(value) else { return nil }
        let normalized = ArabicText.latinDigits(value).uppercased().filter { !$0.isWhitespace && $0 != "-" }
        let account = String(normalized.suffix(15))
        guard account.utf8.count == 15, account.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return account
    }
    /// يقبل الحساب المحلي للكتب فقط، ويرفض التعارض مع IBAN محفوظ.
    static func individualLocalAccount(_ account: SavedExecutionAccount) -> String? {
        let local = account.localAccount.map { ArabicText.latinDigits($0).filter { !$0.isWhitespace && $0 != "-" } }
        if let local, (local.utf8.count != 15 || !local.utf8.allSatisfy({ (48...57).contains($0) })) { return nil }
        if !account.iban.isEmpty {
            guard let fromIBAN = localAccountDigits(account.iban) else { return nil }
            if let local, local != fromIBAN { return nil }
            return fromIBAN
        }
        return local
    }
    static func safeField(_ value: String) -> Bool {
        !value.isEmpty && !value.contains("|") && !value.contains("\n") && !value.contains("\r") && !value.contains("\"")
    }
    // Only explicit fund items share an owner. Do not infer ownership from a common IBAN.
    static func fundTitle(_ title: String) -> String? {
        func key(_ text: String) -> String {
            ArabicText.normalize(text).filter { !$0.isWhitespace && !"()/-".contains($0) }
        }
        let value = key(title)
        for item in ["عقد الاطعام", "تبرعات", "تسليف"] {
            let label = "صندوق شهداء الشرطة ( " + item + " )"
            if value == key(label) || (item == "عقد الاطعام" && value == key("صندوق شهداء الشرطة (عقد إطعام)")) { return label }
        }
        return nil
    }
    static func owner(_ title: String) -> String { fundTitle(title) == nil ? title : "صندوق شهداء الشرطة" }
    static func sameAccount(_ a: SavedExecutionAccount, _ b: SavedExecutionAccount) -> Bool {
        func normalized(_ value: String) -> String {
            ArabicText.latinDigits(value).uppercased().filter { !$0.isWhitespace && $0 != "-" }
        }
        let x = normalized(a.iban), y = normalized(b.iban)
        if !x.isEmpty && !y.isEmpty { return x == y }
        guard let local = individualLocalAccount(a) else { return false }
        return local == individualLocalAccount(b)
    }
    static func conflict(_ name: String, _ other: String) -> String {
        "الحساب نفسه مستخدم لجهتين مختلفتين «\(name)» و«\(other)». راجع ربط الحساب قبل التحويل."
    }
    static func accountIssue(_ entity: TransferEntity, account: SavedExecutionAccount, in entries: [TransferEntity]) -> String? {
        for other in entries where other.id != entity.id {
            if let candidate = other.account, sameAccount(account, candidate),
               ArabicText.normalize(entity.accountOwner) != ArabicText.normalize(other.accountOwner) {
                return conflict(entity.accountOwner, other.accountOwner)
            }
        }
        return nil
    }
    // Never drop a faulty member of the selected group. Other groups are checked
    // only for conflicts involving a selected account or source.
    static func payerReady(_ name: String, _ iban: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && safeField(name) && validIBAN(iban)
    }

    static func exportGroup(_ all: [TransferEntity], category: TransferCategory, month: String) -> [TransferEntity]? {
        guard category == .rafidain || category == .otherBanks else { return nil }
        let rows = all.filter { $0.category == category }
        let counts = Dictionary(grouping: all, by: \.id)
        guard !rows.isEmpty, rows.allSatisfy({ row in
            guard let account = row.account else { return false }
            return counts[row.id]?.count == 1 && row.group.month == month &&
                issues(row).isEmpty && accountIssue(row, account: account, in: all) == nil
        }) else { return nil }
        return rows
    }

    static func validateAccounts(_ entities: [TransferEntity]) throws {
        for e in entities {
            if let account = e.account, let message = e.accountConflict ?? accountIssue(e, account: account, in: entities) {
                throw NSError(domain: "TransferFiles", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
            }
        }
    }
    static func issues(_ entity: TransferEntity) -> [String] {
        var result: [String] = []
        if entity.account == nil && !entity.isDirectAnbarBank { return [tr("الحساب غير محفوظ", "Account is missing")] }
        if let conflict = entity.accountConflict { result.append(conflict) }
        if entity.duplicateSource { result.append(tr("البند موجود أيضاً في ملف الجهات؛ راجع مصدره لتجنب التكرار", "This item also exists in execution deductions; review for duplication")) }
        if let account = entity.account {
            if !account.iban.isEmpty && !account.swift.isEmpty && !swiftMatchesIBAN(account.swift, account.iban) {
                result.append(tr("رمز SWIFT لا يطابق مصرف الآيبان.", "SWIFT does not match the IBAN bank."))
            }
            let detected = classify(account)
            if detected != .unresolved && entity.category != .unresolved && detected != entity.category {
                result.append(tr("المجموعة لا تطابق مصرف الحساب؛ راجع الحساب والتصنيف.", "The group does not match the account bank; review the account and category."))
            }
        }
        if let account = entity.account, entity.category == .anbar {
            if individualLocalAccount(account) == nil { result.append(tr("حساب الجهة غير صالح أو غير مطابق", "Invalid or inconsistent beneficiary account")) }
        } else if let account = entity.account {
            if !validIBAN(account.iban) { result.append(tr("IBAN غير صالح", "Invalid IBAN")) }
            if !validBIC(account.swift) { result.append(tr("SWIFT غير صالح أو غير موجود", "Invalid or missing SWIFT")) }
            if account.localAccount != nil && individualLocalAccount(account) == nil {
                result.append(tr("الحساب المحلي لا يطابق IBAN؛ راجع الحساب قبل التحويل", "Local account conflicts with the IBAN; review before transfer"))
            }
        }
        if entity.missingAmounts > 0 { result.append(tr("توجد قيود بمبلغ ناقص أو غير صالح", "Some entries have missing or invalid amounts")) }
        if !entity.group.total.isFinite || entity.group.total <= 0 || entity.group.total.rounded() != entity.group.total {
            result.append(tr("المبلغ غير صالح للتحويل", "Invalid transfer amount"))
        }
        if !safeField(entity.beneficiaryName ?? entity.group.title) { result.append(tr("اسم الجهة يحتوي رمزاً غير مقبول", "Unsupported character in entity name")) }
        return result
    }
    static let csvHeader = "Reference|Value Date|Payer Name|Payer Account|Amount|Currency|Receiver BIC|Beneficiary Name|Beneficiary Account|Remittance Information|Details of Charges"
    static func bankValueDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        formatter.timeZone = TimeZone(identifier: "Asia/Baghdad")!
        return formatter.string(from: date)
    }
    static func bankRow(reference: String, day: String, payer: String, payerAccount: String, amount: String,
                        bic: String, beneficiary: String, iban: String, information: String) throws -> String {
        func normalize(_ account: String) -> String {
            ArabicText.latinDigits(account).uppercased().filter { !$0.isWhitespace && $0 != "-" }
        }
        guard swiftMatchesIBAN(bic, iban) else { throw CocoaError(.fileWriteUnknown) }
        let fields = [reference, day, payer, normalize(payerAccount), amount, "IQD",
                      bic.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), beneficiary, normalize(iban), information, "SLEV"]
        guard fields.allSatisfy(safeField) else { throw CocoaError(.fileWriteUnknown) }
        return fields.joined(separator: "|")
    }
    static func csv(_ entities: [TransferEntity], category: TransferCategory, month: String, payer: String, payerIBAN: String, date: Date = .now, referenceScope: String = "") throws -> Data {
        guard category == .rafidain || category == .otherBanks, !entities.isEmpty,
              safeField(payer), validIBAN(payerIBAN), safeField(month),
              Set(entities.map(\.id)).count == entities.count,
              entities.allSatisfy({ $0.category == category && $0.group.month == month }) else {
            throw NSError(domain: "TransferFiles", code: 1, userInfo: [NSLocalizedDescriptionKey: tr("تحقق من الحسابات والمبالغ وبيانات الجهة الدافعة.", "Check accounts, amounts and payer details.")])
        }
        try validateAccounts(entities)
        let day = bankValueDay(date)
        var rows = [csvHeader]
        for (index, entity) in entities.enumerated() {
            if let issue = issues(entity).first {
                throw NSError(domain: "TransferFiles", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    tr("السجل \(index + 1) · ", "Record \(index + 1) · ") + entity.group.title + " · " + issue])
            }
            guard let account = entity.account else { throw CocoaError(.fileWriteUnknown) }
            let amount = String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), entity.group.total)
            rows.append(try bankRow(reference: day + category.prefix + referenceScope + String(index + 1), day: day,
                                    payer: payer, payerAccount: payerIBAN, amount: amount, bic: account.swift,
                                    beneficiary: entity.beneficiaryName ?? entity.group.title, iban: account.iban,
                                    information: "استقطاعات \(month)"))
        }
        return Data(rows.joined(separator: "\r\n").utf8)
    }
}

@ModelActor
actor TransferDataEngine {
    func read(month: String) async throws -> ([ReportGroup], [String: Int]) {
        let groups = try await ReportEngine(modelContainer: modelContainer).deductionGroups(month: month, byEntity: false)
        var descriptor = FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == month })
        descriptor.propertiesToFetch = [\.title, \.amount, \.note]
        var missing: [String: Int] = [:]
        for (i, item) in try modelContext.fetch(descriptor).enumerated() {
            if i.isMultiple(of: 512) { try Task.checkCancellation() }
            if DeductionStatus.read(item.note, amount: item.amount) != nil { continue }
            guard let amount = item.amount else { missing[item.title, default: 0] += 1; continue }
            if !amount.isFinite || amount < 0 || amount.rounded() != amount { missing[item.title, default: 0] += 1 }
        }
        return (groups, missing)
    }
}

struct TransferFilesView: View {
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse)]) private var months: [PayrollMonth]
    @AppStorage("reportMonth") private var selectedMonth = ""
    @AppStorage(ExecutionAccountStore.storageKey) private var accountData = Data()
    @AppStorage(TransferRules.settingsKey) private var categoriesData = Data()
    @AppStorage("transferPayrollAccountLinks") private var payrollLinksData = Data()
    @LedgerStorage(TransferReferencePack.settingsKey) private var referenceData = Data()
    @AppStorage(TransferLetterCustomizationStore.settingsKey) private var customizationData = Data()
    @AppStorage(TransferHeaderFont.boldSettingsKey) private var boldFontData = Data()
    @AppStorage(TransferHeaderFont.regularSettingsKey) private var regularFontData = Data()
    @AppStorage("bankStatementAccountName") private var payerName = ""
    @AppStorage("bankStatementIBAN") private var payerIBAN = ""
    @State private var groups: [ReportGroup] = []
    @State private var missing: [String: Int] = [:]
    @State private var figures: TransferLetterFigures?
    @State private var figuresError: String?
    @State private var loadedKey = ""
    @State private var error: String?
    @LedgerStorage(MonthlyTransferApproval.key) private var approvalData = Data()
    @State private var approvals: [MonthlyTransferApproval] = []
    @State private var approvalReadError: String?
    private var approved: MonthlyTransferApproval? {
        approvals.last { $0.cancelledAt == nil && $0.month == month?.name }
    }
    private enum Destination: Hashable { case contracts, refunds, custom, audit, approvals }
    @State private var destination: Destination?
    @State private var showPayer = false
    @State private var reviewCount = 0
    @State private var groupTotals: [TransferCategory: Double] = [:]
    @State private var reviewingDifferences = false
    @State private var confirmedDifferences: [String: TransferBookCoverage.Discrepancy] = [:]
    @State private var draftCoverage = TransferDraftCoverage.shared
    @State private var bankCache = BankStatementCache.shared
    @State private var loadedRevision = -1
    @LedgerStorage(ContractTransferArchive.key) private var heldData = Data()
    @AppStorage(TransferIssuance.settingsKey) private var issuedData = Data()
    @State private var heldArchive = ContractTransferArchive()
    @State private var loadedArchive: Data?
    @State private var archiveError: String?
    @State private var pendingSplit: ContractTransferBatch?
    @State private var preparingSplit = false
    @State private var reviewMissingNominal = false
    @State private var splitSource: TransferDraftRevision?
    @State private var splitRevision = -1

    private var splitRecord: ContractTransferArchive.Record? { month.flatMap { heldArchive.activeRecord(for: $0.name) } }

    private func checkSplitEligibility() throws {
        guard approved == nil, loadedArchive == heldData, archiveError == nil, splitRecord == nil, loadedKey == loadKey,
              loadedRevision == (calculationKey?.revision ?? -1), categoriesValid, linksValid, !ContractBatchStore.busy,
              month?.employeeCount ?? 0 > 0 else { throw TransferWordDraftGenerator.Failure.sourceChanged }
        let ledger = try TransferIssuance.decode(issuedData)
        guard !ledger.records.contains(where: { $0.month == month?.name && ($0.groupCategory != nil || ["contracts", "rafidain_group", "other_banks_group", "ramadi", "housing", "water", "rafidain_anbar"].contains($0.book)) }) else {
            throw ContractTransferIssue(tr("يوجد إصدار مؤكد لهذا الشهر. راجع سجل التحويل قبل تقسيم مبلغ قد صدر سابقاً.", "This month has confirmed letters. Review existing issuance before splitting."))
        }
    }
    private func prepareSplit(reviewed: Bool) {
        guard !preparingSplit, let month, var figures else { return }
        do { try checkSplitEligibility() } catch { self.error = error.localizedDescription; return }
        if figures.missingContractNominal > 0 && !figures.contractNominalReviewed && !reviewed { reviewMissingNominal = true; return }
        figures.contractNominalReviewed = figures.contractNominalReviewed || reviewed
        let checkedFigures = figures
        let all = entities, source = draftRevision, revision = bankCache.revision(for: month.name), name = month.name, stamp = month.importedAt
        let payer = payerName, iban = payerIBAN, links = payrollLinksData, container = SharedModel.container
        preparingSplit = true; error = nil
        Task {
            defer { preparingSplit = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try await ContractTransferEngine(modelContainer: container).prepare(month: name, importedAt: stamp,
                        figures: checkedFigures, entities: all, payer: payer, iban: iban, links: links)
                }.value
                try checkSplitEligibility()
                guard source == draftRevision, revision == (calculationKey?.revision ?? -1) else { throw TransferWordDraftGenerator.Failure.sourceChanged }
                splitSource = source; splitRevision = revision; pendingSplit = result
            } catch { self.error = error.localizedDescription }
        }
    }


    private var month: PayrollMonth? { months.first { $0.name == selectedMonth } ?? months.first }
    private var calculationKey: BankStatementCache.Key? { month.map { bankCache.key(for: $0) } }
    private var loadKey: String { "\(String(describing: month?.persistentModelID))|\(month?.name ?? "")|\(month?.importedAt.timeIntervalSince1970 ?? 0)" }
    private var categories: [String: String] { (try? JSONDecoder().decode([String: String].self, from: categoriesData)) ?? [:] }
    private var categoriesValid: Bool { categoriesData.isEmpty || (try? JSONDecoder().decode([String: String].self, from: categoriesData)) != nil }
    private var payrollLinks: [String: String] { (try? TransferAccountLinks.decode(payrollLinksData)) ?? [:] }
    private var linksValid: Bool { (try? TransferAccountLinks.decode(payrollLinksData)) != nil }
    private var accounts: [SavedExecutionAccount] { (try? ExecutionAccountStore.decode(accountData)) ?? [] }
    private var draftRevision: TransferDraftRevision {
        TransferDraftRevision(sourceKey: loadKey, accounts: accountData, categories: categoriesData,
            payrollLinks: payrollLinksData, customization: customizationData, references: referenceData,
            payerName: payerName, payerIBAN: payerIBAN, boldFont: boldFontData, regularFont: regularFontData)
    }
    private var entities: [TransferEntity] {
        TransferEntityResolution.make(groups: groups, missing: missing, figures: figures, accounts: accounts,
            categories: categories, payrollLinks: payrollLinks, linksValid: linksValid)
    }
    private func categoryKey(_ name: String, _ account: SavedExecutionAccount?) -> String {
        TransferEntityResolution.categoryKey(name, account)
    }
    private func setCategory(_ category: TransferCategory, for entity: TransferEntity) -> Bool {
        guard categoriesValid, !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy,
              !StaffImportState.shared.isImporting else { return false }
        if let account = entity.account {
            guard let current = accounts.first(where: { $0.key == account.key }),
                  current.iban == account.iban, current.branch == account.branch,
                  current.swift == account.swift, current.localAccount == account.localAccount else { return false }
            let detected = TransferRules.classify(account)
            guard category == .unresolved || detected == .unresolved || detected == category else { return false }
        }
        var saved = categories
        let key = categoryKey(entity.group.title, entity.account)
        if category == .unresolved { saved.removeValue(forKey: key) }
        else { saved[key] = category.rawValue }
        guard let data = try? JSONEncoder().encode(saved) else { return false }
        categoriesData = data
        BackupManager.shared.markChanged()
        return true
    }
    private func setTransferAccount(_ entity: TransferEntity, key: String?) -> Bool {
        guard key == nil || TransferRules.payerReady(payerName, payerIBAN),
              var saved = try? TransferAccountLinks.decode(payrollLinksData),
              !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else { return false }
        let source: String
        if let recipient = entity.payrollRecipient {
            guard TransferPayrollRecipient(rawValue: recipient) != nil else { return false }
            source = recipient
        } else { source = TransferAccountLinks.sourceKey(entity.group.title) }
        guard source != TransferAccountLinks.prefix else { return false }
        if let key {
            guard accounts.contains(where: { $0.key == key }) else { return false }
            saved[source] = key
        } else { saved.removeValue(forKey: source) }
        guard let data = try? JSONEncoder().encode(saved) else { return false }
        payrollLinksData = data
        BackupManager.shared.markChanged()
        return true
    }
    @ViewBuilder private func categoryRow(_ category: TransferCategory) -> some View {
        NavigationLink {
            TransferCategoryView(category: category,
                allEntities: Binding(get: { entities }, set: { _ in }),
                accounts: Binding(get: { accounts }, set: { _ in }),
                month: month?.name ?? "", sourceKey: loadKey, sourceRevision: loadedRevision,
                initialFigures: figures, figuresError: figuresError, initialGroupTotal: groupTotals[category],
                changeCategory: setCategory, setTransferAccount: setTransferAccount, splitActive: splitRecord != nil)
        } label: {
            categoryLabel(category)
        }
        .amountMenu(linksValid && categoriesValid ? groupTotals[category] : nil)
        .accessibilityIdentifier("transferGroup-\(category.rawValue)")
    }
    private func categoryLabel(_ category: TransferCategory) -> some View {
        let title = splitRecord != nil && category == .anbar ? tr("الكتب الأخرى للشهر", "Other monthly letters") : category.title
        let amount = linksValid && categoriesValid ? groupTotals[category].map { Money.format($0) } ?? "—" : "—"
        return Label {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(title).fixedSize()
                    Spacer(minLength: 12)
                    Text(amount).monospacedDigit().foregroundStyle(category == .unresolved ? Color.orange : Color.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    Text(amount).monospacedDigit().foregroundStyle(category == .unresolved ? Color.orange : Color.secondary)
                }
            }
        } icon: { Image(systemName: category.icon) }
        .padding(.vertical, 4)
    }
    private func coverageDetail(_ key: BankStatementCache.Key, _ figures: TransferLetterFigures) -> some View {
        TransferBookCoverageView(month: key, revision: draftRevision, figures: figures, entities: entities,
            record: splitRecord, itemSummary: month?.itemSummaryData, confirmations: $confirmedDifferences) {
            categoryRow(.anbar)
            categoryRow(.unresolved)
        }
    }

    var body: some View {
        List {
            if !approvals.isEmpty && approvalReadError == nil {
                Button { destination = .approvals } label: {
                    HStack {
                        Label(tr("سجل الدفعات", "Batch history"), systemImage: "clock.arrow.circlepath")
                        Spacer()
                        Text(Num.format(approvals.count)).monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: "chevron.forward").font(.caption)
                    }
                }
            }
            if let approvalReadError { Text(approvalReadError).foregroundStyle(.red) }
            else if let approved { MonthlyApprovalView(record: approved) }
            else { openBatch }
        }
        .sheet(isPresented: $showPayer) {
            NavigationStack {
                Form { BankStatementAccountFields() }
                    .navigationTitle(tr("حساب كشف البنك", "Bank statement account"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("تم", "Done")) { showPayer = false } } }
            }.presentationDetents([.medium, .large])
        }
        .refreshable {
            guard let key = calculationKey else { return }
            bankCache.refresh(key)
            await loadTransfers()
        }
        .navigationDestination(isPresented: $reviewingDifferences) {
            if let key = calculationKey, let figures { coverageDetail(key, figures) }
        }
        .navigationTitle(WorkReport.transferFiles.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(months) { candidate in
                        Button { selectedMonth = candidate.name } label: {
                            if candidate.name == month?.name {
                                Label(candidate.name, systemImage: "checkmark")
                            } else { Text(candidate.name) }
                        }
                    }
                } label: {
                    Label(month?.name ?? tr("الشهر", "Month"), systemImage: "calendar").labelStyle(.titleAndIcon)
                }
                .disabled(months.isEmpty)
                .accessibilityLabel(tr("اختيار الشهر", "Choose month"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if !approvals.isEmpty { Button("سجل اعتماد الدفعات", systemImage: "checkmark.seal") { destination = .approvals } }
                    Button(tr("الدفعات المؤجلة", "Deferred batches"), systemImage: "clock") { destination = .contracts }
                    Button(tr("إعادة المبالغ", "Employee refunds"), systemImage: "arrow.uturn.backward.circle") { destination = .refunds }
                        .accessibilityIdentifier("transferRefundBatch")
                    Button(tr("مسودات", "Drafts"), systemImage: "doc.text") { destination = .custom }
                    Button(tr("تدقيق الكتب الصادرة", "Issued letter review"), systemImage: "checklist") { destination = .audit }
                        .disabled(figures == nil || error != nil || loadedArchive != heldData || archiveError != nil || splitRecord != nil)
                } label: { Label(tr("المزيد", "More"), systemImage: "ellipsis") }
                .accessibilityIdentifier("transferMore")
            }
        }
        .navigationDestination(item: $destination) { route in
            switch route {
            case .approvals:
                List {
                    ForEach(approvals.reversed()) { record in
                        NavigationLink { List { MonthlyApprovalView(record: record) } } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(record.month).font(.headline)
                                    Spacer()
                                    Text(record.cancelledAt == nil ? tr("معتمدة", "Approved") : tr("ملغاة", "Cancelled"))
                                        .font(.caption.bold()).foregroundStyle(record.cancelledAt == nil ? Color.teal : .secondary)
                                }
                                LabeledContent(tr("مبلغ الدفعة", "Batch amount"), value: Money.format(record.required)).amountMenu(record.required)
                                    .font(.subheadline.monospacedDigit())
                            }.padding(.vertical, 4).amountMenu(record.required)
                        }
                    }
                }.navigationTitle("سجل اعتماد الدفعات")
            case .contracts:
                List {
                    if let error { Text(error).foregroundStyle(.red) }
                    deferredActions
                }.navigationTitle(tr("الدفعات المؤجلة", "Deferred batches"))
            case .refunds:
                let payroll = (month?.employeeCount ?? 0) > 0 ? month : months.first(where: { $0.employeeCount > 0 })
                RefundHomeView(month: payroll?.name ?? "")
            case .custom:
                CustomTransferTemplatesView(monthName: month?.name ?? "")
            case .audit:
                if let approved { List { MonthlyApprovalView(record: approved) } }
                else if let figures, loadedKey == loadKey, splitRecord == nil {
                    TransferIssuanceView(month: month?.name ?? "", figures: figures, entities: entities, sourceKey: loadKey,
                        accounts: accountData, categories: categoriesData, links: payrollLinksData)
                }
            }
        }
        .onChange(of: heldData, initial: true) { _, data in
            do { heldArchive = try ContractTransferArchive.read(data); loadedArchive = data; archiveError = nil }
            catch { heldArchive = .init(); loadedArchive = nil; archiveError = tr("تعذّرت قراءة دفعات العقود؛ استعد نسخة سليمة قبل إصدار تحويل.", "Restore valid contract batches before issuing transfers.") }
        }
        .alert(tr("يوجد اسمي ناقص لبعض العقود. اعتماد الضمان من الاسمي المتوفر والتوقيفات بعد المراجعة؟", "Some nominal pay is missing. Continue with the reviewed available guarantee?"), isPresented: $reviewMissingNominal) {
            Button(tr("راجعت المبلغ", "Amount reviewed")) { prepareSplit(reviewed: true) }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        } message: { Text(Money.format(figures?.contractOverrideTotal ?? figures.map { ($0.availableContractNominalShare ?? 0) + $0.contractRetirement })) }
        .sheet(item: $pendingSplit) { batch in
            ContractBatchActivation(batch: batch) {
                try checkSplitEligibility()
                guard splitSource == draftRevision, splitRevision == (calculationKey?.revision ?? -1) else { throw TransferWordDraftGenerator.Failure.sourceChanged }
                try ContractBatchStore.update { try $0.insert(batch) }
            }
        }
        .onChange(of: approvalData, initial: true) { _, data in
            do { approvals = try MonthlyTransferApproval.read(data); approvalReadError = nil }
            catch { approvals = []; approvalReadError = error.localizedDescription }
        }
        .onAppear { draftCoverage.discardIfDifferent(draftRevision) }
        .onChange(of: draftRevision) { draftCoverage.discardIfDifferent(draftRevision) }
        .task(id: calculationKey) { await loadTransfers() }
    }

    @ViewBuilder private var openBatch: some View {
            if let error { Section { Text(error).foregroundStyle(.red) } }
            if let key = calculationKey, let figures, loadedKey == loadKey, loadedRevision == key.revision,
               loadedArchive == heldData, archiveError == nil, categoriesValid, linksValid {
                TransferBookCoverageView(month: key, revision: draftRevision, figures: figures, entities: entities,
                    record: splitRecord, itemSummary: month?.itemSummaryData, confirmations: $confirmedDifferences, approvalMonth: month, reviewAction: { reviewingDifferences = true },
                    updateGroupTotals: { totals, count in groupTotals = totals; reviewCount = count }) { EmptyView() }
            } else if month != nil {
                PendingMonthlyApprovalSection()
            }
            if let archiveError { Text(archiveError).foregroundStyle(.red) }
            if let figuresError { Text(figuresError).foregroundStyle(.orange) }
            if !TransferRules.payerReady(payerName, payerIBAN) {
                Button { showPayer = true } label: {
                    Label(tr("إكمال الحساب في كشف البنك", "Complete the bank statement account"), systemImage: "building.columns")
                }
            }
            if let conflict = entities.compactMap(\.accountConflict).first {
                Section { Label(conflict, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            if !linksValid { Section { Text(tr("تعذّرت قراءة روابط الحسابات؛ لا يمكن اعتماد التصنيف أو التصدير حتى استعادة الروابط.", "Account links could not be read; classification and export are unavailable until they are restored.")).foregroundStyle(.red) } }
            if !categoriesValid { Section { Text(tr("تعذّرت قراءة تصنيفات الجهات المحفوظة؛ لم تُستبدل البيانات، واستعدها قبل التصدير.", "Saved entity classifications could not be read; the data was not replaced. Restore it before export.")).foregroundStyle(.red) } }
            if loadedKey != loadKey && month != nil {
                ProgressView().frame(maxWidth: .infinity)
            } else if month == nil {
                ContentUnavailableView(tr("لا توجد أشهر محفوظة", "No saved months"), systemImage: "calendar")
            } else if loadedArchive == heldData && archiveError == nil {
                Section {
                    if let splitRecord {
                        NavigationLink { ContractTransferRecordView(id: splitRecord.id) } label: {
                            Label(tr("الدفعة الحالية والمؤجلة", "Current and deferred transfers"), systemImage: "clock.arrow.circlepath")
                        }
                    } else {
                        categoryRow(.rafidain)
                        categoryRow(.otherBanks)
                    }
                    categoryRow(.anbar)
                } header: { Text(tr("مجموعات التحويل", "Transfer groups")) }
                if splitRecord == nil && (reviewCount > 0 || entities.contains(where: { $0.category == .unresolved })) {
                    Section { categoryRow(.unresolved) }
                }
            }
    }

    @ViewBuilder private var deferredActions: some View {
        if let month {
            Section {
                LabeledContent(tr("الشهر المختار", "Selected month"), value: month.name)
                if loadedArchive == heldData && archiveError == nil {
                    if let splitRecord {
                        NavigationLink { ContractTransferRecordView(id: splitRecord.id) } label: {
                            Label(tr("مبالغ الشهر ودفعة العقود المؤجلة", "Current and deferred contract transfers"), systemImage: "clock.arrow.circlepath")
                        }
                    } else {
                        Button { prepareSplit(reviewed: false) } label: {
                            Label(tr("تأجيل تحويل استقطاعات العقود", "Defer contract deductions"), systemImage: "calendar.badge.clock")
                        }.disabled(preparingSplit || figures == nil || month.employeeCount == 0)
                    }
                }
                if let previous = heldArchive.records.first(where: { $0.month == month.name && $0.cancelledAt != nil && !$0.confirmed.isEmpty }) {
                    NavigationLink { ContractTransferRecordView(id: previous.id) } label: {
                        Label(tr("تحويلات مؤكدة قبل إلغاء التأجيل. راجعها قبل إرسال المبلغ الشامل.", "Transfers were confirmed before cancellation. Review them before sending the full amount."), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                if preparingSplit { ProgressView() }
                if let figuresError { Text(figuresError).font(.footnote).foregroundStyle(.orange) }
            }
        }
        if let archiveError { Text(archiveError).foregroundStyle(.red) }
        if !heldArchive.records.isEmpty {
            NavigationLink {
                ContractHistoryView()
            } label: { Label(tr("دفعات العقود المؤجلة", "Deferred contract batches"), systemImage: "tray.full") }
        }
    }

    @MainActor
    private func loadTransfers() async {
        let key = loadKey
        let revision = calculationKey?.revision ?? -1
        loadedKey = ""; groupTotals = [:]; reviewCount = 0; error = nil; groups = []; missing = [:]; figures = nil; figuresError = nil
        guard let source = calculationKey else { loadedKey = key; loadedRevision = revision; return }
        do {
            async let preparedFigures = bankCache.figures(for: source)
            let value = try await bankCache.groups(for: source)
            guard !Task.isCancelled, calculationKey == source else { return }
            groups = value.0; missing = value.1
            do {
                let result = try await preparedFigures
                guard !Task.isCancelled, calculationKey == source else { return }
                figures = result
            } catch is CancellationError { return }
            catch { guard !Task.isCancelled, calculationKey == source else { return }; figuresError = error.localizedDescription }
            loadedKey = key; loadedRevision = revision
        } catch is CancellationError { return }
        catch { guard !Task.isCancelled, calculationKey == source else { return }; self.error = error.localizedDescription; loadedKey = key; loadedRevision = revision }
    }
}

struct TransferReferenceRecoverySection: View {
    @LedgerStorage(TransferReferencePack.settingsKey) private var referenceData = Data()
    @State private var importingReferences = false
    @State private var referenceError: String?
    var body: some View {
        Section(tr("مراجع كتب التحويل", "Transfer letter references")) {
            Button { importReferences() } label: {
                Label(tr("استعادة حزمة المراجع", "Restore reference package"), systemImage: "doc.badge.arrow.up")
            }.disabled(importingReferences)
            if importingReferences { ProgressView() }
            if let referenceError { Text(referenceError).font(.footnote).foregroundStyle(.red) }
        }
    }
    private func importReferences() {
        guard !importingReferences, !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else {
            referenceError = tr("انتظر انتهاء العملية الحالية ثم حاول مجدداً.", "Wait for the current operation, then try again.")
            return
        }
        let previous = referenceData
        FilePicker.present(types: [.zip], multiple: false) { urls in
            guard let url = urls.first else { return }
            importingReferences = true
            referenceError = nil
            Task {
                defer { importingReferences = false }
                do {
                    let data = try await Task.detached(priority: .userInitiated) {
                        let data = try BoundedFile.read(url, limit: 10_000_000)
                        _ = try TransferReferencePack.validateData(data)
                        return data
                    }.value
                    guard !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting else {
                        referenceError = tr("انتظر انتهاء العملية الحالية ثم أعد اختيار الحزمة.", "Wait for the current operation, then select the package again.")
                        return
                    }
                    guard previous == referenceData else {
                        referenceError = tr("تغيّر المرجع أثناء الاستعادة. أعد اختيار الحزمة.", "The reference changed during recovery. Select the package again.")
                        return
                    }
                    try LedgerFiles.save(data, key: TransferReferencePack.settingsKey)
                    BackupManager.shared.markChanged()
                } catch { referenceError = error.localizedDescription }
            }
        }
    }
}

struct TransferAnbarContext {
    let figures: TransferLetterFigures
    let entities: [TransferEntity]
    let sourceKey: String
    let accounts: Data
    let categories: Data
    let links: Data
    let customization: Data
    let references: Data
    let payerName: String
    let payerIBAN: String
    let boldFont: Data
    let regularFont: Data
}

private struct TransferCategoryView: View {
    let category: TransferCategory
    private var revision: TransferDraftRevision {
        TransferDraftRevision(sourceKey: sourceKey, accounts: currentAccounts, categories: currentCategories,
            payrollLinks: currentPayrollLinks, customization: currentCustomization, references: currentReferences,
            payerName: payerName, payerIBAN: payerIBAN, boldFont: currentBoldFont, regularFont: currentRegularFont)
    }
    @AppStorage(CustomTransferTemplate.settingsKey) private var library = Data()
    @AppStorage(TransferLetterEntityLinks.settingsKey) private var bookLinks = Data()
    @State private var reviewEntries: [TransferEntity] = []
    @State private var duplicateLinks: [TransferEntity] = []
    @State private var reviewLoaded: ReviewInputs?
    @State private var pendingUnlink: TransferEntity?
    private struct ReviewInputs: Equatable {
        let revision: TransferDraftRevision
        let links: Data
        let library: Data
        let entries: [String]
        let split: Bool
    }
    private var reviewInputs: ReviewInputs {
        ReviewInputs(revision: revision, links: bookLinks, library: library, entries: allEntities.map(\.id), split: splitActive)
    }
    @Binding var allEntities: [TransferEntity]
    @Binding var accounts: [SavedExecutionAccount]
    let month: String
    let sourceKey: String
    let sourceRevision: Int
    let initialFigures: TransferLetterFigures?
    let figuresError: String?
    let initialGroupTotal: Double?
    let changeCategory: (TransferCategory, TransferEntity) -> Bool
    let setTransferAccount: (TransferEntity, String?) -> Bool
    var splitActive = false
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse)]) private var months: [PayrollMonth]
    @AppStorage(ExecutionAccountStore.storageKey) private var currentAccounts = Data()
    @AppStorage(TransferRules.settingsKey) private var currentCategories = Data()
    @AppStorage("transferPayrollAccountLinks") private var currentPayrollLinks = Data()
    @AppStorage(TransferLetterCustomizationStore.settingsKey) private var currentCustomization = Data()
    @LedgerStorage(TransferReferencePack.settingsKey) private var currentReferences = Data()
    @AppStorage(TransferHeaderFont.boldSettingsKey) private var currentBoldFont = Data()
    @AppStorage(TransferHeaderFont.regularSettingsKey) private var currentRegularFont = Data()
    @AppStorage("bankStatementAccountName") private var payerName = ""
    @AppStorage("bankStatementIBAN") private var payerIBAN = ""
    @AppStorage("reportMonth") private var selectedMonth = ""
    @State private var bankCache = BankStatementCache.shared
    @State private var importCenter = ImportCenter.shared
    @State private var error: String?
    @State private var contractRequest: ContractOverrideEditor.Request?
    @State private var checkingContract = false
    private struct ContractSave {
        let entry: ContractOverride?
        let revision: Int
    }
    private struct BranchSnapshot {
        let revision: Int
        let figures: TransferLetterFigures
        let total: Double?
    }
    @State private var savedContract: ContractSave?
    @State private var refreshedBranch: BranchSnapshot?
    private var figures: TransferLetterFigures? { refreshedBranch?.figures ?? initialFigures }
    private var groupTotal: Double? { refreshedBranch?.total ?? initialGroupTotal }
    private var branchRevision: Int { refreshedBranch?.revision ?? sourceRevision }
    @State private var previewContract = false
    @State private var editPayer = false
    @State private var linkEntity: TransferEntity?
    @State private var linkAccountsSnapshot = Data()
    @State private var linkCategoriesSnapshot = Data()
    @State private var linkMappingsSnapshot = Data()
    private var entities: [TransferEntity] { allEntities.filter { $0.category == category } }
    private var unresolved: [TransferEntity] { allEntities.filter { $0.category == .unresolved } }

    private var payrollComplete: Bool { figures?.month == month && figuresError == nil }
    private var allIssues: Int { entities.filter { !TransferRules.issues($0).isEmpty }.count }
    private var anbarContext: TransferAnbarContext? {
        guard let figures, figures.month == month else { return nil }
        return TransferAnbarContext(figures: figures, entities: allEntities, sourceKey: sourceKey,
            accounts: currentAccounts, categories: currentCategories, links: currentPayrollLinks,
            customization: currentCustomization, references: currentReferences, payerName: payerName,
            payerIBAN: payerIBAN, boldFont: currentBoldFont, regularFont: currentRegularFont)
    }
    private var sourceIsCurrent: Bool {
        samePayroll && branchRevision == bankCache.revision(for: month)
    }
    private var samePayroll: Bool {
        let record = months.first { $0.name == month }
        let active = months.first { $0.name == selectedMonth } ?? months.first
        return record != nil && active?.name == month &&
            "\(String(describing: record?.persistentModelID))|\(record?.name ?? "")|\(record?.importedAt.timeIntervalSince1970 ?? 0)" == sourceKey
    }
    private var groupLinksReady: Bool {
        splitActive || (reviewLoaded == reviewInputs && !duplicateLinks.contains { $0.category == category })
    }
    private var canExport: Bool {
        payrollComplete && sourceIsCurrent && linksValidHere && categoriesValidHere && groupLinksReady &&
            !BackupManager.shared.isWorking && !ImportCenter.shared.isBusy && !StaffImportState.shared.isImporting &&
            TransferRules.exportGroup(allEntities, category: category, month: month) != nil && TransferRules.payerReady(payerName, payerIBAN)
    }
    var body: some View {
        List {
            if !splitActive && !TransferRules.payerReady(payerName, payerIBAN) {
                Button("أكمل حساب الدافع في إعدادات كشف البنك قبل الربط والتصدير") { editPayer = true }
            }
            if category == .rafidain || category == .otherBanks {
                Section {
                    LabeledContent(tr("الشهر", "Month"), value: month)
                    NavigationLink {
                        bankGroupDetails
                    } label: {
                        LabeledContent(tr("مجموع مبالغ المجموعة", "Group total")) {
                            Text(sourceIsCurrent && linksValidHere && categoriesValidHere ? groupTotal.map { Money.format($0) } ?? "—" : "—")
                                .monospacedDigit()
                        }
                    }
                    .accessibilityIdentifier("bankGroupTotal")
                }
                bankGroupActions
            } else {
                otherCategorySections
            }
        }
        .navigationTitle(category.title).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editPayer) {
            NavigationStack {
                Form { BankStatementAccountFields() }
                    .navigationTitle("حساب الدافع في كشف البنك")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { editPayer = false } } }
            }
        }
        .task(id: reviewInputs) {
            guard !splitActive else { return }
            let inputs = reviewInputs, entries = allEntities
            do {
                let (missing, duplicates) = try await Task.detached(priority: .userInitiated) {
                    let covered = try LinkedLetterTransfers.coverage(entries, revision: inputs.revision, saved: inputs.links, library: inputs.library)
                    let duplicates = entries.filter { entry in
                        let count = covered[entry.id]?.count ?? 0
                        return count > (entry.category == .anbar ? 1 : 0) && entry.category != .unresolved
                    }
                    return (LinkedLetterTransfers.anbarWithoutLetter(entries, covered: covered), duplicates)
                }.value
                guard !Task.isCancelled, reviewInputs == inputs else { return }
                reviewEntries = missing
                duplicateLinks = duplicates
                reviewLoaded = inputs
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        .sheet(item: $contractRequest, onDismiss: reopenApprovedContract) { request in
            ContractOverrideEditor(request: request) { entry, previousRevision in
                guard previousRevision == branchRevision else {
                    error = TreasuryLetterRules.Failure.sourceChanged.localizedDescription
                    return
                }
                savedContract = ContractSave(entry: entry, revision: bankCache.revision(for: month))
            }
        }
        .navigationDestination(isPresented: $previewContract) {
            if let fresh = refreshedBranch?.figures {
                TransferLetterDraftView(kind: .contracts, month: fresh.month, figures: fresh,
                    entities: allEntities, sourceKey: sourceKey, sourceAccounts: currentAccounts,
                    sourceCategories: currentCategories, sourceLinks: currentPayrollLinks,
                    sourceCustomization: currentCustomization, references: currentReferences, payerName: payerName,
                    payerIBAN: payerIBAN, boldFont: currentBoldFont, regularFont: currentRegularFont, opensInViewer: true)
            }
        }
        .sheet(item: $linkEntity) { entity in
            NavigationStack {
                TransferAccountLinkPicker(entity: entity, accounts: accounts, entries: allEntities,
                    selectedKey: (try? TransferAccountLinks.decode(currentPayrollLinks)).map { links in
                        entity.payrollRecipient.flatMap { links[$0] } ?? (entity.payrollRecipient == nil ? TransferAccountLinks.selectedKey(title: entity.group.title, links: links) : "")
                    },
                    save: { key in
                        sourceIsCurrent && currentAccounts == linkAccountsSnapshot &&
                            currentCategories == linkCategoriesSnapshot && currentPayrollLinks == linkMappingsSnapshot &&
                            setTransferAccount(entity, key)
                    })
            }
        }
        .alert(tr("تعذّرت العملية", "Operation failed"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(error ?? "") }
    }
    @ViewBuilder private var otherCategorySections: some View {
        Section {
            LabeledContent(tr("الشهر", "Month"), value: month)
            if category != .unresolved && sourceIsCurrent && linksValidHere && categoriesValidHere {
                if !splitActive { LabeledContent(tr("عدد الجهات", "Entities"), value: Num.format(entities.count)) }
                LabeledContent(tr("مجموع مبالغ المجموعة", "Group total"), value: groupTotal.map { Money.format($0) } ?? "—")
            }
            if !linksValidHere || !categoriesValidHere {
                Text(tr("تعذّر قراءة الروابط أو التصنيفات المحفوظة؛ استعدها قبل تصدير المجموعة.", "Saved account links or categories could not be read; restore them before using this group.")).foregroundStyle(.red)
            }
            if BackupManager.shared.isWorking || importCenter.isBusy || StaffImportState.shared.isImporting {
                Text(tr("انتظر انتهاء النسخ أو الاستيراد قبل التصدير.", "Wait for backup or import to finish before exporting.")).foregroundStyle(.orange)
            }
        }
        if !splitActive && sourceIsCurrent && category != .unresolved {
            LinkedTransferLettersSection(month: month, entries: entities)
        }
        if category == .anbar {
            if !sourceIsCurrent && (savedContract != nil || checkingContract) {
                Section { ProgressView(tr("تحديث مبلغ العقود…", "Updating contract amount…")) }
            } else if !sourceIsCurrent {
                Section { Text(tr("تغيّرت البيانات؛ ارجع إلى «تحويلات مالية» لإعادة التحميل.", "Data changed; return to Financial transfers to reload.")).foregroundStyle(.orange) }
            }
            if let context = anbarContext {
                anbarBooks(context)
                    .disabled(!sourceIsCurrent)
            } else {
                Section {
                    Label(figuresError ?? tr("تعذّر تحميل مبالغ الرواتب للشهر المختار.", "Could not load payroll amounts for the selected month."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    treasuryBooks
                    Label(tr("شركة عراق الجوال", "Iraq Al-Jawwal Company"), systemImage: "doc.text").foregroundStyle(.secondary)
                    ForEach(TransferLetterDraftKind.allCases.filter { $0 != .rafidain && $0 != .otherBanks && (!splitActive || (!$0.requiresEntity && $0 != .contracts)) }) { kind in
                        Label(kind.title, systemImage: "doc.text").foregroundStyle(.secondary)
                    }
                } header: { Text(tr("كتب فردية", "Individual letters")) }
            }
        }
        if category == .unresolved && reviewLoaded == reviewInputs && !duplicateLinks.isEmpty {
            Section("أكثر من كتاب لنفس البند") {
                NavigationLink("مراجعة قوالب الكتب") { CustomTransferTemplatesView(monthName: month) }
                ForEach(duplicateLinks) { entry in
                    LabeledContent(entry.group.title, value: Money.format(entry.group.total))
                    ResolveLetterConflict(entry: entry, entries: allEntities, month: month, revision: revision) {
                        sourceIsCurrent && !splitActive && reviewLoaded == reviewInputs
                    }
                }
            }
        }
        if category == .unresolved && reviewLoaded == reviewInputs && !reviewEntries.isEmpty {
            Section(tr("جهات فرع الأنبار بلا كتاب", "Anbar beneficiaries without a letter")) {
                Text("أنشئ كتاباً مرة واحدة. عند حفظه يُستخدم لنفس الجهة والحساب بمبلغ كل شهر.").font(.caption)
                ForEach(reviewEntries) { entry in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(entry.group.title)
                            Text(Money.format(entry.group.total)).amountMenu(entry.group.total).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("تغيير الحساب") { beginLink(entry) }.buttonStyle(.borderless).disabled(!sourceIsCurrent)
                        CreateEntityLetterButton(entry: entry, month: month, revision: revision)
                            .disabled(!TransferRules.payerReady(payerName, payerIBAN))
                    }
                }
            }
        }
        if category == .unresolved {
            let flagged = allEntities.filter { $0.category != .unresolved && !TransferRules.issues($0).isEmpty }
            if !flagged.isEmpty {
                Section("جهات تحتاج تصحيحاً") {
                    ForEach(flagged) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            LabeledContent(entry.group.title, value: Money.format(entry.group.total))
                            Text(TransferRules.issues(entry).joined(separator: " · ")).font(.caption).foregroundStyle(.orange)
                            if entry.missingAmounts > 0 || entry.duplicateSource || entry.group.total <= 0 {
                                Text("صحّح ملف المصدر وأعد استيراد الشهر.").font(.caption)
                            }
                            Button("ربط حساب من IBAN") { beginLink(entry) }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section {
                if unresolved.isEmpty {
                    Text(tr("لا توجد جهات مجهولة المصرف.", "All banks are identified.")).foregroundStyle(.secondary)
                }
                ForEach(unresolved) { entity in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(entity.group.title).font(.headline)
                        Text(Money.format(entity.group.total)).amountMenu(entity.group.total).font(.subheadline.weight(.semibold)).monospacedDigit()
                        if let account = entity.account {
                            Text(account.branch).font(.caption).foregroundStyle(.secondary)
                            Menu {
                                ForEach([TransferCategory.rafidain, .otherBanks, .anbar]) { option in
                                    Button(option.title) { chooseCategory(option, for: entity) }
                                }
                            } label: { Label(tr("تحديد مجموعة التحويل", "Set transfer category"), systemImage: "arrow.triangle.branch") }
                            .disabled(!sourceIsCurrent || !linksValidHere || !categoriesValidHere)
                        }
                        Text(entity.account == nil ? "الحساب غير مربوط" : "تعذّر تحديد المجموعة من بيانات المصرف").font(.caption).foregroundStyle(.orange)
                        Button("ربط حساب من IBAN", systemImage: "link") { beginLink(entity) }.buttonStyle(.borderless)
                            .disabled(!sourceIsCurrent || !linksValidHere || !categoriesValidHere)
                        unlinkAction(entity)
                        ForEach(TransferRules.issues(entity), id: \.self) { issue in Text(issue).font(.caption).foregroundStyle(.orange) }
                    }.padding(.vertical, 5)
                }
            } header: { Text(tr("جهات لم يُحدد مصرفها", "Entities without a determined bank")) } footer: { Text(tr("لا تدخل هذه الجهات في أي مجموعة أو ملف تحويل حتى ربط حسابها وتحديد تصنيفها.", "These entities are not included in a group or transfer file until their account is linked and their category is determined.")) }
        }
        if category == .unresolved || allIssues > 0 {
            Section {
                Button(tr("استيراد ملف حسابات الجهات", "Import beneficiary accounts"), systemImage: "square.and.arrow.down") { importCenter.pickAccounts() }
                    .disabled(importCenter.isBusy || BackupManager.shared.isWorking || StaffImportState.shared.isImporting)
                NavigationLink { ExecutionAccountsView() } label: {
                    Label(tr("الحسابات المحفوظة", "Saved accounts"), systemImage: "building.columns")
                }
            } footer: { Text(tr("اختر ملف الحسابات الصحيح، ثم راجع نتيجة فحصه قبل الاستيراد.", "Choose the correct accounts file and review it before import.")) }
        }
        if !splitActive && category != .unresolved {
            Section {
                NavigationLink {
                    entityList
                } label: {
                    HStack {
                        Label(tr("الجهات", "Entities"), systemImage: "building.2")
                        Spacer()
                        Text(Num.format(entities.count)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
    private var entityList: some View {
        List {
            Section {
                if entities.isEmpty {
                    Text(tr("لا توجد جهات في هذه المجموعة.", "No entities in this group.")).foregroundStyle(.secondary)
                }
                ForEach(entities) { entity in
                    DisclosureGroup {
                        entityDetails(entity)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entity.group.title).font(.subheadline.weight(.semibold))
                            HStack {
                                Text(Money.format(entity.group.total)).amountMenu(entity.group.total).font(.subheadline.weight(.semibold)).monospacedDigit()
                                Spacer(minLength: 8)
                                if let account = entity.account {
                                    Text(account.branch).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            if !TransferRules.issues(entity).isEmpty {
                                Label(tr("تحتاج مراجعة", "Needs review"), systemImage: "exclamationmark.triangle")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }.padding(.vertical, 2)
                    }
                }
            } header: {
                Text(tr("\(Num.format(entities.count)) جهة · \(month)", "\(Num.format(entities.count)) entities · \(month)"))
            } footer: {
                Text(tr("اضغط على الجهة لعرض الحساب والتصنيف والربط.", "Open an entity to view its account, category and link."))
            }
        }
        .navigationTitle(tr("الجهات", "Entities"))
        .navigationBarTitleDisplayMode(.inline)
    }
    private func explicitAccount(for entity: TransferEntity) -> String? {
        let key = entity.payrollRecipient ?? TransferAccountLinks.sourceKey(entity.group.title)
        return (try? TransferAccountLinks.decode(currentPayrollLinks))?[key]
    }
    private func unlinkMessage(_ entry: TransferEntity) -> String {
        let account = entry.account?.entity ?? explicitAccount(for: entry) ?? ""
        let source = tr("مصدر المبلغ: \(entry.group.title)", "Amount source: \(entry.group.title)")
        let target = tr("الحساب المرتبط: \(account)", "Linked account: \(account)")
        return [source, target, tr("سيُعاد تحديد الحساب من اسم المصدر.", "The account will be matched again using the source name.")].joined(separator: "\n")
    }
    @ViewBuilder private func unlinkAction(_ entity: TransferEntity) -> some View {
        if !splitActive, explicitAccount(for: entity) != nil {
            Button(tr("فك ربط الحساب", "Unlink account"), systemImage: "link.badge.minus") {
                linkMappingsSnapshot = currentPayrollLinks
                pendingUnlink = entity
            }
            .disabled(!sourceIsCurrent)
            .confirmationDialog(tr("فك ربط الحساب؟", "Unlink this account?"), isPresented: Binding(
                get: { pendingUnlink?.id == entity.id }, set: { if !$0 { pendingUnlink = nil } }
            ), titleVisibility: .visible) {
                Button(tr("فك الربط", "Unlink"), role: .destructive) {
                    guard sourceIsCurrent, linkMappingsSnapshot == currentPayrollLinks, explicitAccount(for: entity) != nil,
                          setTransferAccount(entity, nil) else { error = tr("تغيّر الربط. افتح الجهة من جديد.", "The link changed. Reopen the beneficiary."); return }
                }
            } message: {
                Text(unlinkMessage(entity))
            }
        }
    }
    @ViewBuilder private func entityDetails(_ entity: TransferEntity) -> some View {
        if let account = entity.account {
            if entity.payrollRecipient == nil && ArabicText.normalize(account.entity) != ArabicText.normalize(entity.group.title) {
                Text(tr("الحساب المرتبط: \(account.entity)", "Linked account: \(account.entity)"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(account.branch).font(.caption).foregroundStyle(.secondary)
            if !account.iban.isEmpty { Text(account.iban).accountMenu(account.iban).font(.caption.monospaced()).foregroundStyle(.secondary).privacySensitive() }
            if let local = account.localAccount { Text(tr("حساب محلي: \(local)", "Local account: \(local)")).font(.caption.monospaced()).foregroundStyle(.secondary).privacySensitive() }
            if !account.swift.isEmpty { Text("SWIFT: \(account.swift)").font(.caption).foregroundStyle(.secondary) }
            Menu {
                ForEach([TransferCategory.rafidain, .otherBanks, .anbar]) { option in
                    Button(option.title) { chooseCategory(option, for: entity) }
                }
            } label: { Label(tr("تحديد مجموعة التحويل", "Set transfer category"), systemImage: "arrow.triangle.branch") }
            .disabled(!sourceIsCurrent || !linksValidHere || !categoriesValidHere)
        } else if entity.isDirectAnbarBank {
            Text(tr("يُدرج في كتاب الرافدين فرع الأنبار؛ لا يحتاج ملف CSV.", "Included in the Rafidain Anbar letter; no CSV is needed."))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text(tr("لم يُعثر على الحساب؛ اربط جهة الاستقطاع بحساب محفوظ أو استورد حسابها.", "No account found; link this deduction entity to a saved account or import it."))
                .font(.caption).foregroundStyle(.orange)
        }
        unlinkAction(entity)
        if !entity.isDirectAnbarBank {
            Button(tr("ربط حساب الجهة", "Link beneficiary account"), systemImage: "link") { beginLink(entity) }
                .disabled(!sourceIsCurrent || !linksValidHere || !categoriesValidHere)
        }
        ForEach(TransferRules.issues(entity), id: \.self) { issue in
            Text(issue).font(.caption).foregroundStyle(.orange)
        }
    }
    private func chooseCategory(_ category: TransferCategory, for entity: TransferEntity) {
        guard sourceIsCurrent, linksValidHere, categoriesValidHere,
              allEntities.contains(where: { $0.id == entity.id && $0.category == entity.category }),
              changeCategory(category, entity) else {
            error = tr("تعذّر حفظ التصنيف؛ تحقق من مطابقة المجموعة لمصرف الحساب وسلامة البيانات، وانتظر انتهاء النسخ أو الاستيراد.", "Could not save the category; check that it matches the account bank and wait for backup or import to finish.")
            return
        }
    }
    private func beginLink(_ entity: TransferEntity) {
        guard sourceIsCurrent, linksValidHere, categoriesValidHere else { return }
        guard TransferRules.payerReady(payerName, payerIBAN) else { editPayer = true; return }
        linkAccountsSnapshot = currentAccounts
        linkCategoriesSnapshot = currentCategories
        linkMappingsSnapshot = currentPayrollLinks
        linkEntity = entity
    }
    private var linksValidHere: Bool { (try? TransferAccountLinks.decode(currentPayrollLinks)) != nil }
    private var categoriesValidHere: Bool { currentCategories.isEmpty || (try? JSONDecoder().decode([String: String].self, from: currentCategories)) != nil }
    private var bankGroupActions: some View {
        Section {
            if let context = anbarContext {
                NavigationLink {
                    TransferLetterDraftView(kind: category == .rafidain ? .rafidain : .otherBanks,
                        month: context.figures.month, figures: context.figures, entities: context.entities,
                        sourceKey: context.sourceKey, sourceAccounts: context.accounts, sourceCategories: context.categories,
                        sourceLinks: context.links, sourceCustomization: context.customization, references: context.references,
                        payerName: context.payerName, payerIBAN: context.payerIBAN,
                        boldFont: context.boldFont, regularFont: context.regularFont, opensInViewer: true)
                } label: {
                    Label(tr("معاينة الكتاب", "Preview letter"), systemImage: "doc.text.magnifyingglass")
                }
                .accessibilityIdentifier("bankGroupPreview")
                .disabled(!sourceIsCurrent || !linksValidHere || !categoriesValidHere || !groupLinksReady)
            } else {
                Label(tr("معاينة الكتاب", "Preview letter"), systemImage: "doc.text.magnifyingglass").foregroundStyle(.secondary)
                    .accessibilityIdentifier("bankGroupPreview")
            }
            Button(tr("تصدير CSV", "Export CSV"), systemImage: "square.and.arrow.up") { export() }
                .disabled(!canExport)
        } footer: {
            if !sourceIsCurrent {
                Text(tr("تغيّرت بيانات الشهر. ارجع إلى تحويلات مالية لتحديثها.", "Monthly data changed. Return to Financial transfers to refresh it."))
            } else if !linksValidHere || !categoriesValidHere {
                Text(tr("تعذّرت قراءة روابط الحسابات أو تصنيفات الجهات. استعدها قبل التصدير.", "Restore the saved account links or categories before exporting."))
            } else if !payrollComplete {
                Text(figuresError ?? tr("مبالغ الرواتب لهذا الشهر غير متاحة.", "Payroll amounts for this month are unavailable."))
            } else if BackupManager.shared.isWorking || importCenter.isBusy || StaffImportState.shared.isImporting {
                Text(tr("انتظر انتهاء النسخ أو الاستيراد قبل التصدير.", "Wait for backup or import to finish before exporting."))
            } else if !TransferRules.payerReady(payerName, payerIBAN) {
                Text(tr("أكمل حساب الجهة الدافعة في كشف البنك لتصدير CSV.", "Complete the payer account in the bank statement to export CSV."))
            } else if allIssues > 0 {
                Text(tr("راجع الجهات المعلّمة قبل التصدير.", "Review the flagged beneficiaries before exporting."))
            } else if !groupLinksReady && reviewLoaded == reviewInputs {
                Text("توجد جهة مرتبطة بكتاب إضافي. راجع القوالب وأزل الربط المكرر.").foregroundStyle(.orange)
            } else if !unresolved.isEmpty {
                Text("التصدير لهذه المجموعة فقط. أكمل مراجعة الجهات قبل اعتماد الشهر.").foregroundStyle(.orange)
            }
        }
    }

    private var bankGroupDetails: some View {
        List {
            Section {
                if sourceIsCurrent && linksValidHere && categoriesValidHere {
                    if entities.isEmpty {
                        Text(tr("لا توجد جهات في هذه المجموعة.", "No entities in this group.")).foregroundStyle(.secondary)
                    }
                    ForEach(entities) { entity in
                        DisclosureGroup {
                            if let name = entity.beneficiaryName, name != entity.group.title {
                                LabeledContent(tr("مصدر المبلغ", "Amount source"), value: entity.group.title)
                            }
                            entityDetails(entity)
                        } label: {
                            LabeledContent {
                                Text(Money.format(entity.group.total)).amountMenu(entity.group.total).monospacedDigit()
                            } label: {
                                Text(entity.letterTitle)
                                if !TransferRules.issues(entity).isEmpty {
                                    Label(tr("تحتاج مراجعة", "Needs review"), systemImage: "exclamationmark.triangle")
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text(month)
            }
        }
        .navigationTitle(tr("مبالغ الجهات", "Beneficiary amounts"))
        .navigationBarTitleDisplayMode(.inline)
    }
    @ViewBuilder private func anbarBooks(_ context: TransferAnbarContext) -> some View {
        if context.figures.needsContractNominalReview {
            Section {
                NavigationLink {
                    ContractNominalReviewView(month: context.figures.month, sourceKey: sourceKey, expected: context.figures.missingContractNominal)
                } label: {
                    Label(tr("\(Num.format(context.figures.missingContractNominal)) عقد بلا اسمي مقروء · مراجعة السجلات", "\(context.figures.missingContractNominal) contracts lack readable nominal pay · review records"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            } footer: { Text(tr("يمكن مراجعة المبلغ وتجاوز التنبيه داخل كتاب ضمان العقود.", "You can review the amount and accept the warning inside the contract letter.")) }
        }
        Section {
            treasuryBooks
            NavigationLink {
                TransferCompanyLetterView(figures: context.figures, sourceKey: context.sourceKey,
                    payerIBAN: context.payerIBAN, references: context.references, opensInViewer: true)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label(tr("شركة عراق الجوال", "Iraq Al-Jawwal Company"), systemImage: "doc.text")
                    Text(tr("من بند شركة عراق الجوال · \(Money.format(context.figures.foodCompany))", "From company payroll item · \(Money.format(context.figures.foodCompany))"))
                        .font(.caption).foregroundStyle(.secondary)
                    if context.figures.foodCompany <= 0 { Text(tr("لا مبلغ متاح؛ راجع بيانات الشهر", "Amount unavailable; review this month")).font(.caption).foregroundStyle(.orange) }
                }
            }
            ForEach(TransferLetterDraftKind.allCases.filter { $0 != .rafidain && $0 != .otherBanks && (!splitActive || (!$0.requiresEntity && $0 != .contracts)) }) { kind in
                let link = NavigationLink {
                    TransferLetterDraftView(kind: kind, month: context.figures.month, figures: context.figures,
                        entities: context.entities, sourceKey: context.sourceKey, sourceAccounts: context.accounts,
                        sourceCategories: context.categories, sourceLinks: context.links, sourceCustomization: context.customization,
                        references: context.references, payerName: context.payerName, payerIBAN: context.payerIBAN,
                        boldFont: context.boldFont, regularFont: context.regularFont, opensInViewer: true)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(kind.title, systemImage: "doc.text")
                        bookSource(kind, figures: context.figures)
                    }
                }
                if kind == .contracts && !splitActive {
                    Group {
                        if context.figures.contractOverrideStale || context.figures.needsContractNominalReview {
                            Button { reviewContractAmount() } label: {
                                Label(tr("ضمان العقود · راجع المبلغ قبل المعاينة", "Review contract amount before preview"), systemImage: "exclamationmark.circle")
                            }
                        } else { link }
                    }
                    .appContextMenu(tr("ضمان العقود", "Contract guarantee"), icon: "shield.fill") {
                        Button(context.figures.contractOverrideTotal == nil
                            ? tr("اعتماد المبلغ ومعاينة الكتاب", "Approve amount and preview")
                            : tr("تعديل المبلغ ومعاينة الكتاب", "Edit amount and preview"),
                            systemImage: "checkmark.circle") { reviewContractAmount() }
                    }
                    .disabled(checkingContract || !sourceIsCurrent)
                } else { link }
            }
        } header: { Text(tr("كتب فردية", "Individual letters")) }
    }
    private func reopenApprovedContract() {
        guard let saved = savedContract else { return }
        let expected = saved.entry
        savedContract = nil
        guard !splitActive, let record = months.first(where: { $0.name == month }) else { return }
        checkingContract = true
        Task {
            defer { checkingContract = false }
            do {
                let key = bankCache.key(for: record)
                let fresh = try await bankCache.figures(for: key)
                guard !splitActive, samePayroll, fresh.month == month, key.revision == saved.revision, key == bankCache.key(for: record),
                      fresh.contractOverrideSnapshot == expected, expected == nil || fresh.contractTotal == expected?.total,
                      try ContractOverrides.read(month: month) == expected,
                      try ContractTransferArchive.read(UserDefaults.standard.ledgerData(forKey: ContractTransferArchive.key) ?? Data()).activeRecord(for: month) == nil
                else { throw TreasuryLetterRules.Failure.sourceChanged }
                // Only the unfrozen contract line changed. Replace its contribution once,
                // keeping the same coverage for linked letters and the other books.
                let previous = figures?.contractTotal ?? 0
                let total = groupTotal.map { $0 - previous + (fresh.contractTotal ?? 0) }
                refreshedBranch = BranchSnapshot(revision: key.revision, figures: fresh, total: total)
                if expected != nil { previewContract = true }
            } catch { self.error = error.localizedDescription }
        }
    }
    private func reviewContractAmount() {
        guard !checkingContract, !splitActive, sourceIsCurrent,
              let record = months.first(where: { $0.name == month }) else { return }
        checkingContract = true
        Task {
            defer { checkingContract = false }
            do {
                let basis = try await bankCache.summary(for: bankCache.key(for: record))
                guard sourceIsCurrent, !splitActive, basis.month == month, basis.contractCount > 0,
                      basis.manualContractOverride == figures?.contractOverrideSnapshot else {
                    error = tr("راجع شهر العقود وبياناته قبل الاعتماد.", "Review the contract month and its data before approval.")
                    return
                }
                contractRequest = .init(summary: basis, editing: true)
            } catch { self.error = error.localizedDescription }
        }
    }
    @ViewBuilder private var treasuryBooks: some View {
        NavigationLink { TreasuryLetterView(kind: .guarantee, monthName: month, opensInViewer: true) } label: {
            Label(tr("كتاب التضمين", "Guarantee letter"), systemImage: "doc.text")
        }
        NavigationLink { TreasuryLetterView(kind: .schools, monthName: month, opensInViewer: true) } label: {
            Label(tr("رسم الطابع وبناء المدارس", "Stamp duty and school construction"), systemImage: "doc.text")
        }
    }
    @ViewBuilder private func bookSource(_ kind: TransferLetterDraftKind, figures: TransferLetterFigures) -> some View {
        if kind.requiresEntity {
            Text(tr("من استقطاعات الشهر", "From monthly deductions")).font(.caption).foregroundStyle(.secondary)
        } else {
            let value: Double? = switch kind {
            case .foodTax: figures.foodTax
            case .taxSocial: figures.treasuryTotal
            case .contracts: figures.contractTotal
            case .cash: figures.payrollCash
            default: nil
            }
            if kind == .contracts && figures.needsContractNominalReview {
                Text(tr("الاسمي ناقص في \(Num.format(figures.missingContractNominal)) عقد؛ راجع المبلغ داخل الكتاب", "Nominal pay is missing for \(figures.missingContractNominal) contracts; review the amount in the letter")).font(.caption).foregroundStyle(.orange)
            } else if let value, value > 0 || (kind == .contracts && figures.contractOverrideTotal != nil) {
                Text(tr("من بيانات الرواتب · \(Money.format(value))", "From payroll · \(Money.format(value))")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(tr("لا مبلغ متاح؛ راجع بيانات الشهر", "Amount unavailable; review this month")).font(.caption).foregroundStyle(.orange)
            }
        }
    }
    private func export() {
        guard canExport, let entities = TransferRules.exportGroup(allEntities, category: category, month: month) else { return }
        do {
            let data = try TransferRules.csv(entities, category: category, month: month, payer: payerName, payerIBAN: payerIBAN)
            _ = try TransferGroupCSVCheck.validate(data, entities: entities, category: category, month: month, payer: payerName, payerIBAN: payerIBAN)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("transfer-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(category == .rafidain ? "Rafidain.csv" : "OtherBanks.csv")
            do {
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                guard try Data(contentsOf: url) == data else { throw TransferGroupCSVCheck.Failure.mismatch }
                ActivityShare.present([url])
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        } catch { self.error = error.localizedDescription }
    }
}
