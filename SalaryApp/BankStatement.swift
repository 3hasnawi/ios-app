import SwiftUI
import SwiftData

/// كشف البنك من بنود الرواتب المحددة، بلا استخدام «مجموع الاستقطاعات».
nonisolated struct BankStatementSummary: Sendable {
    let month: String
    var payrollCount = 0
    var cashNet = 0.0
    var cardNet = 0.0
    var unclassifiedNet = 0.0
    var unclassifiedCount = 0
    var bankDeductions = 0.0
    var contractNominal = 0.0
    var contractRetirement = 0.0
    var contractPeople: [ContractGuaranteeRow] = []
    var contractCount = 0
    var missingContractNominal = 0
    var executionDeductions = 0.0
    var executionCount = 0
    var missingExecutionAmount = 0
    var missingNet = 0
    var breakdown: [String: Double] = [:]
    var manualContractOverride: ContractOverride?

    var netSalary: Double { cashNet + cardNet + unclassifiedNet }
    var contractNominalShare: Double {
        // تُقرّب حصة 12% من مجموع الاسمي إلى أقرب عشرة قبل إضافة التوقيفات؛ النصف للأعلى.
        let nominal = Decimal(string: String(contractNominal), locale: Locale(identifier: "en_US_POSIX")) ?? 0
        var tens = nominal * 12 / 1000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &tens, 0, .plain)
        return NSDecimalNumber(decimal: rounded * 10).doubleValue
    }
    var calculatedContractContribution: Double { contractNominalShare + contractRetirement }
    var contractOverrideStale: Bool { manualContractOverride.map { !$0.matches(self) } ?? false }
    var approvedContractTotal: Double? {
        guard let manualContractOverride, manualContractOverride.matches(self) else { return nil }
        return manualContractOverride.total
    }
    var unreviewedContractNominal: Int { approvedContractTotal == nil ? missingContractNominal : 0 }
    var contractContribution: Double { approvedContractTotal ?? calculatedContractContribution }
    func reconciliationContractAmount(figures: TransferLetterFigures?, acceptedMissing: Int?, acceptedAmount: Int64?) -> Double? {
        guard !contractOverrideStale else { return nil }
        if let approvedContractTotal { return approvedContractTotal }
        guard let figures, figures.month == month, !figures.contractOverrideStale else { return nil }
        if let total = figures.contractTotal { return total }
        // الفترات القديمة قد تحتوي اعتماداً محلياً للمبلغ المتوفر قبل إضافة الاعتماد الشهري.
        guard missingContractNominal > 0, figures.missingContractNominal == missingContractNominal,
              acceptedMissing == missingContractNominal, let acceptedAmount, let share = figures.availableContractNominalShare,
              Int64(exactly: share + figures.contractRetirement) == acceptedAmount else { return nil }
        return Double(acceptedAmount)
    }
    var executionDifference: Double { bankDeductions - executionDeductions }
    var executionMatched: Bool { executionCount > 0 && missingExecutionAmount == 0 && abs(executionDifference) < 1 }
    var bankTotal: Double { netSalary + bankDeductions + breakdown.values.reduce(0, +) + contractContribution }
}

nonisolated struct ContractGuaranteeRow: Sendable, Hashable {
    let name: String
    let rank: String
    let nominal: Double?
    let withheld: Double?
    let workplace: String
    static func decimal(_ value: Double?) -> Decimal? {
        guard let value, value.isFinite else { return nil }
        return Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX"))
    }

    var importedNominal: Decimal? = nil
    var importedWithheld: Decimal? = nil
    var nominalSalary: Decimal? { importedNominal ?? Self.decimal(nominal) }
    var share: Decimal? { nominalSalary.map { $0 * 12 / 100 } }
    var retirement: Decimal? { importedWithheld ?? Self.decimal(withheld) }
    var invalidAmount = false
    var hasAmount: Bool { invalidAmount || (nominalSalary ?? 0) != 0 || (retirement ?? 0) != 0 }
    var rawOriginal: Decimal? {
        guard hasAmount, !invalidAmount, (nominalSalary ?? 0)>=0, (retirement ?? 0)>=0 else { return nil }
        return (share ?? 0) + (retirement ?? 0)
    }
    var withholdingFloor: Decimal {
        var value=retirement ?? 0, rounded=Decimal()
        NSDecimalRound(&rounded,&value,3,.up)
        return rounded
    }
    var original: Decimal? {
        guard var value=rawOriginal else { return nil }
        var rounded=Decimal()
        NSDecimalRound(&rounded,&value,3,.plain)
        return max(rounded,withholdingFloor)
    }
}

/// مبالغ تُدخل يدوياً لكل شهر ولا تتأثر بإعادة استيراد ملف الرواتب.
nonisolated struct BankManualAmounts: Codable, Equatable, Sendable {
    var accumulatedLeave = 0.0
    var employeeRewards = 0.0
    var singleList = 0.0

    var total: Double { accumulatedLeave + employeeRewards + singleList }
}

/// القراءة نفسها للكشف وقائمة السجلات التي تحتاج مراجعة.
nonisolated enum ContractNominalValue {
    static func read(details: [String: String], items: [String: Double]) -> Double? {
        if let value = details["الاسمي"].flatMap(ArabicText.number(from:)) ?? items["الاسمي"] { return value }
        let key = ArabicText.normalize("الاسمي")
        if let raw = details.first(where: { ArabicText.normalize($0.key) == key })?.value,
           let value = ArabicText.number(from: raw) { return value }
        return items.first(where: { ArabicText.normalize($0.key) == key })?.value
    }
}

/// ملخصات مؤقتة داخل الذاكرة فقط؛ لا تُكتب مع بيانات الرواتب أو النسخة الاحتياطية.
@MainActor @Observable
final class BankStatementCache {
    static let shared = BankStatementCache()
    private var globalRevision = 0
    private var monthRevisions: [String: Int] = [:]
    @ObservationIgnored private var nextRevision = 0

    func revision(for month: String) -> Int { monthRevisions[month] ?? globalRevision }
    struct Key: Hashable, Sendable {
        let id: PersistentIdentifier
        let name: String
        let importedAt: Date
        let employees: Int
        let deductions: Int
        let revision: Int
    }
    typealias Groups = ([ReportGroup], [String: Int])
    private let summaries = MonthlyCalculationCache<Key, BankStatementSummary>()
    private let transferFigures = MonthlyCalculationCache<Key, TransferLetterFigures>()
    private let transferGroups = MonthlyCalculationCache<Key, Groups>()

    func key(for month: PayrollMonth) -> Key {
        Key(id: month.persistentModelID, name: month.name, importedAt: month.importedAt,
            employees: month.employeeCount, deductions: month.deductionCount, revision: revision(for: month.name))
    }
    func readySummary(for key: Key) -> BankStatementSummary? { summaries.readyValue(for: key) }

    func summary(for key: Key) async throws -> BankStatementSummary {
        guard revision(for: key.name) == key.revision else { throw CancellationError() }
        let container = SharedModel.container
        return try await summaries.value(for: key) {
            try await BankStatementEngine(modelContainer: container).summary(month: key.name, includingContractPeople:true)
        }
    }
    func figures(for key: Key) async throws -> TransferLetterFigures {
        let summary = try await summary(for: key)
        guard revision(for: key.name) == key.revision else { throw CancellationError() }
        let container = SharedModel.container
        return try await transferFigures.value(for: key) {
            try await TransferLetterFigureEngine(modelContainer: container).figures(summary: summary)
        }
    }
    func groups(for key: Key) async throws -> Groups {
        guard revision(for: key.name) == key.revision else { throw CancellationError() }
        let container = SharedModel.container
        return try await transferGroups.value(for: key) {
            try await TransferDataEngine(modelContainer: container).read(month: key.name)
        }
    }
    func refresh(_ key: Key) {
        guard revision(for: key.name) == key.revision else { return }
        summaries.invalidate(key)
        transferFigures.invalidate(key)
        transferGroups.invalidate(key)
        nextRevision += 1
        monthRevisions[key.name] = nextRevision
    }

    func invalidate() {
        summaries.invalidate()
        transferFigures.invalidate()
        transferGroups.invalidate()
        nextRevision += 1
        globalRevision = nextRevision
        monthRevisions.removeAll()
    }
}

@ModelActor
actor BankStatementEngine {
    func summary(month: String, includingContractPeople: Bool = false, contractsOnly: Bool = false) throws -> BankStatementSummary {
        var result = BankStatementSummary(month: month)
        var payroll = FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month })
        payroll.propertiesToFetch = [\.rank, \.netSalary, \.detailsData, \.itemsData]
        if includingContractPeople { payroll.propertiesToFetch += [\.name, \.workplace] }
        var normalizedHeaders: [String: String] = [:]
        func headerKey(_ name: String) -> String {
            if let existing = normalizedHeaders[name] { return existing }
            let key = ArabicText.normalize(name)
            normalizedHeaders[name] = key
            return key
        }
        let mobileKey = ArabicText.normalize("الجوال")
        let contractRank = ArabicText.normalize("عقود")
        try modelContext.enumerate(payroll, batchSize: 256) { employee in
            try Task.checkCancellation()
            result.payrollCount += 1
            let isContract = headerKey(employee.rank) == contractRank
            if contractsOnly && !isContract { return }
            let details = employee.details
            let items = employee.items
            func amount(_ keys: [String]) -> Double? {
                for key in keys {
                    if let value = details[key].flatMap(ArabicText.number(from:)) ?? items[key] { return value }
                    let normalized = headerKey(key)
                    if let raw = details.first(where: { headerKey($0.key) == normalized })?.value,
                       let value = ArabicText.number(from: raw) { return value }
                    if let value = items.first(where: { headerKey($0.key) == normalized })?.value { return value }
                }
                return nil
            }
            // «عقد» غير مشمول؛ المعادلة تخص الرتبة المكتوبة «عقود» فقط.
            if isContract {
                result.contractCount += 1
                let nominal = ContractNominalValue.read(details: details, items: items)
                if let nominal { result.contractNominal += nominal }
                else { result.missingContractNominal += 1 }
                let withheld = amount(["توقيفات تقاعدية", "التوقيفات التقاعدية"])
                result.contractRetirement += withheld ?? 0
                if includingContractPeople {
                    let invalid = (nominal == nil || withheld == nil) && details.contains { label, value in
                        guard !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return false }
                        let key=headerKey(label)
                        return (nominal==nil && key==headerKey("الاسمي")) ||
                            (withheld==nil && (key==headerKey("توقيفات تقاعدية") || key==headerKey("التوقيفات التقاعدية")))
                    }
                    let row=ContractGuaranteeRow(name:employee.name,rank:employee.rank,nominal:nominal,withheld:withheld,workplace:employee.workplace,invalidAmount:invalid)
                    if row.hasAmount { result.contractPeople.append(row) }
                }
            }
            if contractsOnly { return }
            if let net = employee.netSalary {
                let payment = ArabicText.normalize(details["طريقة الدفع"] ?? "")
                if payment.contains("بطاق") || payment.contains("كارت") || payment.contains("ماستر") { result.cardNet += net }
                else if payment.contains("كاش") || payment.contains("نقد") { result.cashNet += net }
                else { result.unclassifiedNet += net; result.unclassifiedCount += 1 }
            } else { result.missingNet += 1 }
            result.bankDeductions += amount(["مجموع استقطاعات المصارف"]) ?? 0
            for (sources, label) in [(["صندوق الشهداء", "صندوق شهداء الشرطة"], "صندوق شهداء الشرطة"),
                                     (["الرعاية الصحية", "رعاية صحية"], "الرعاية الصحية"),
                                     (["نشاط رياضي", "النشاط الرياضي"], "النشاط الرياضي"),
                                     (["الضريبة", "ضريبة"], "الضريبة"),
                                     (["حماية الاجتماعية", "الحماية الاجتماعية"], "الحماية الاجتماعية")] {
                result.breakdown[label, default: 0] += amount(sources) ?? 0
            }
            for (title, value) in items where headerKey(title).contains(mobileKey) {
                result.breakdown["شركة عراق الجوال", default: 0] += value
            }
        }
        result.manualContractOverride = try ContractOverrides.read(month: month)
        if contractsOnly { return result }
        var deductions = FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == month })
        deductions.propertiesToFetch = [\.amount, \.note]
        try modelContext.enumerate(deductions, batchSize: 256) { item in
            try Task.checkCancellation()
            if DeductionStatus.read(item.note, amount: item.amount) != nil { return }
            if let value = item.amount { result.executionDeductions += value }
            else { result.missingExecutionAmount += 1 }
            result.executionCount += 1
        }
        return result
    }
}

struct BankStatementView: View {
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse), SortDescriptor(\PayrollMonth.importedAt, order: .reverse)])
    private var months: [PayrollMonth]
    @AppStorage("bankStatementMonth") private var selectedMonth = ""
    @AppStorage("bankStatementAccountName") private var accountName = ""
    @AppStorage("bankStatementIBAN") private var iban = ""
    @AppStorage("bankStatementManualAmounts") private var manualAmountsData = Data()
    @State private var displayedKey: BankStatementCache.Key?
    @State private var summary: BankStatementSummary?
    @State private var loadError: String?
    @State private var showSettings = false
    @State private var contractAction: ContractOverrideEditor.Request?
    @State private var cache = BankStatementCache.shared

    private var month: PayrollMonth? { months.first { $0.name == selectedMonth } ?? months.first }
    private var loadKey: BankStatementCache.Key? { month.map { cache.key(for: $0) } }
    private var manualAmounts: BankManualAmounts { amounts(for: month?.name ?? "") }

    private func amounts(for name: String) -> BankManualAmounts {
        guard !name.isEmpty else { return BankManualAmounts() }
        let saved = (try? JSONDecoder().decode([String: BankManualAmounts].self, from: manualAmountsData)) ?? [:]
        return saved[name] ?? BankManualAmounts()
    }

    private func amountBinding(_ field: WritableKeyPath<BankManualAmounts, Double>, month name: String) -> Binding<Double> {
        Binding(
            get: { amounts(for: name)[keyPath: field] },
            set: { value in
                guard !name.isEmpty, value.isFinite else { return }
                var saved = (try? JSONDecoder().decode([String: BankManualAmounts].self, from: manualAmountsData)) ?? [:]
                var entry = saved[name] ?? BankManualAmounts()
                entry[keyPath: field] = max(0, value)
                saved[name] = entry
                if let encoded = try? JSONEncoder().encode(saved) { manualAmountsData = encoded }
            }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                if summary != nil, let loadError {
                    Section { Text(tr("تعذّر تحديث الكشف: \(loadError)", "Couldn't refresh the statement: \(loadError)"))
                        .foregroundStyle(.secondary) }
                }
                if let key = loadKey, let summary = displayedKey == key ? summary : cache.readySummary(for: key) {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(accountName.isEmpty ? tr("حساب البنك", "Bank account") : accountName)
                                .font(.headline).foregroundStyle(.white)
                            Text(summary.executionMatched && !summary.contractOverrideStale
                                 ? tr("المبلغ المطلوب · \(summary.month)", "Monthly amount · \(summary.month)")
                                 : tr("مبلغ أولي · \(summary.month) · يحتاج مطابقة التنفيذ", "Provisional amount · \(summary.month) · reconcile execution deductions"))
                                .font(.caption).foregroundStyle(.white.opacity(0.8))
                            copyValue(Money.format(summary.bankTotal + manualAmounts.total))
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                                .monospacedDigit().foregroundStyle(.white)
                            if !iban.isEmpty { copyValue(iban).font(.footnote.monospaced()).foregroundStyle(.white.opacity(0.8)).privacySensitive() }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .background(Color(red: 0.07, green: 0.25, blue: 0.26), in: RoundedRectangle(cornerRadius: 22))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                    Section {
                        NavigationLink {
                            BankReconciliationPicker(currentMonth: month?.name ?? "", months: months)
                        } label: {
                            Label(tr("مطابقة حساب المصرف", "Bank account reconciliation"), systemImage: "checklist")
                        }
                    } footer: { Text(tr("مطابقة تمويل الشهر السابق وحركاته مع كشف المصرف الورقي.", "Reconcile the previous month's funding and movements against the paper statement.")) }
                    Section(tr("صافي الرواتب", "Net payroll")) {
                        copyAmountRow(tr("كاش", "Cash"), amount: summary.cashNet)
                        copyAmountRow(tr("بطاقة", "Card"), amount: summary.cardNet)
                        if summary.unclassifiedCount > 0 {
                            copyAmountRow(tr("غير مصنف", "Unclassified"), amount: summary.unclassifiedNet)
                        }
                        copyAmountRow(tr("مجموع الصافي", "Total net pay"), amount: summary.netSalary)
                    }
                    Section(tr("مبالغ تُضاف للرواتب", "Amounts added to payroll")) {
                        copyAmountRow(tr("الإجازات المتراكمة", "Accumulated leave"), amount: manualAmounts.accumulatedLeave)
                        copyAmountRow(tr("مكافآت منتسبين", "Employee rewards"), amount: manualAmounts.employeeRewards)
                        copyAmountRow(tr("قائمة مفردة", "Single list"), amount: manualAmounts.singleList)
                        Text(tr("مبالغ هذا الشهر تُدخل من إعداد الحساب.", "Enter this month's amounts in Account settings."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section(tr("الاستقطاعات المحتسبة", "Included deductions")) {
                        copyAmountRow(tr("مجموع استقطاعات المصارف", "Bank deductions"), amount: summary.bankDeductions)
                        ForEach(["الرعاية الصحية", "صندوق شهداء الشرطة", "النشاط الرياضي", "الضريبة", "الحماية الاجتماعية", "شركة عراق الجوال"], id: \.self) { key in
                            copyAmountRow(key, amount: summary.breakdown[key] ?? 0)
                        }
                    }
                    Section(tr("التقاعد والضمان الاجتماعي", "Pension and social security")) {
                        copyAmountRow(tr("مجموع الاسمي للعقود", "Contract nominal total"), amount: summary.contractNominal)
                        copyAmountRow(tr("12% من اسمي العقود", "12% of contract nominal pay"), amount: summary.contractNominalShare)
                        copyAmountRow(tr("توقيفات عقود التقاعدية", "Contract retirement deductions"), amount: summary.contractRetirement)
                        copyAmountRow(tr("المبلغ المحسوب تلقائياً", "Automatically calculated amount"), amount: summary.calculatedContractContribution)
                        if summary.contractOverrideStale {
                            Label(tr("تغيّر أساس حساب العقود؛ راجع مبلغ الشهر وأعد اعتماده.", "The contract basis changed. Review and approve this month's amount again."), systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.orange)
                        } else if let approved = summary.approvedContractTotal, approved != summary.calculatedContractContribution {
                            copyAmountRow(tr("فرق التعديل اليدوي", "Manual adjustment"), amount: approved - summary.calculatedContractContribution)
                        }
                        if summary.approvedContractTotal != nil {
                            LabeledContent(tr("المبلغ النهائي المستخدم", "Final included amount")) {
                                Menu {
                                    copyAction(Money.format(summary.contractContribution))
                                    Button(tr("تعديل المبلغ", "Edit amount"), systemImage: "pencil") {
                                        contractAction = .init(summary: summary, editing: true)
                                    }
                                } label: { Text(Money.format(summary.contractContribution)).foregroundStyle(.secondary) }
                            }
                        } else {
                            copyAmountRow(tr("المبلغ النهائي المستخدم", "Final included amount"), amount: summary.contractContribution)
                            if summary.contractCount > 0 || summary.manualContractOverride != nil {
                                Button(tr("اعتماد مبلغ العقود", "Approve contract amount"), systemImage: "checkmark.circle") {
                                    contractAction = .init(summary: summary, editing: false)
                                }
                                .floatingContextMenu {
                                    ContextAction(tr("تعديل المبلغ", "Edit amount"), systemImage: "pencil") {
                                        contractAction = .init(summary: summary, editing: true)
                                    }
                                }
                            }
                        }
                        Menu {
                            copyAction(Num.format(summary.contractCount), title: tr("نسخ العدد", "Copy count"))
                        } label: {
                            Text(tr("مجموع الاسمي أساس للحساب فقط · رتبة عقود حصراً · عددهم \(Num.format(summary.contractCount))",
                                "Nominal total is a calculation base only · عقود rank only · \(summary.contractCount) employees"))
                            .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Section(tr("مطابقة الاستقطاعات التنفيذية", "Execution deduction reconciliation")) {
                        copyAmountRow(tr("ملف جهات التنفيذ", "Execution file"), amount: summary.executionDeductions)
                        if summary.executionCount == 0 {
                            Label(tr("لا توجد قيود تنفيذية للمطابقة في هذا الشهر.", "No execution entries are available for this month."), systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        } else if summary.missingExecutionAmount > 0 {
                            Label(tr("المطابقة غير مكتملة", "Reconciliation is incomplete"), systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.red)
                            Menu { copyAction(Num.format(summary.missingExecutionAmount), title: tr("نسخ العدد", "Copy count")) } label: {
                                Text(tr("توجد \(Num.format(summary.missingExecutionAmount)) قيود تنفيذية بلا مبلغ.",
                                    "\(summary.missingExecutionAmount) execution entries have no amount."))
                                .font(.footnote).foregroundStyle(.red)
                            }
                        } else if abs(summary.executionDifference) >= 1 {
                            Menu { copyAction(Money.format(summary.executionDifference)) } label: {
                                Label(tr("لا تتطابق المبالغ · الفرق \(Money.format(summary.executionDifference))", "Amounts differ · difference \(Money.format(summary.executionDifference))"), systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.red)
                            }
                        } else {
                            Label(tr("المبلغان متطابقان", "Amounts match"), systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        Text(tr("يُحتسب مبلغ عمود المصارف مرة واحدة فقط؛ ملف جهات التنفيذ للمطابقة.",
                                "The payroll bank-deduction amount is counted once; the execution file is used for reconciliation."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if summary.missingNet > 0 || summary.unreviewedContractNominal > 0 || summary.unclassifiedCount > 0 {
                        Section {
                            if summary.missingNet > 0 {
                                copyableWarning(tr("رواتب بلا صافي", "Payroll rows without net pay"), count: summary.missingNet)
                            }
                            if summary.unreviewedContractNominal > 0 {
                                copyableWarning(tr("عقود بلا راتب اسمي", "Contracts without nominal pay"), count: summary.unreviewedContractNominal)
                            }
                            if summary.unclassifiedCount > 0 {
                                copyableWarning(tr("رواتب بلا طريقة دفع محفوظة. أعد استيراد الشهر لتصنيف الكاش والبطاقة.", "Payroll rows without a payment method. Reimport the month to classify cash and card."), count: summary.unclassifiedCount)
                            }
                        }
                    }
                } else if let loadError {
                    ContentUnavailableView(tr("تعذّر حساب الكشف", "Couldn't calculate statement"), systemImage: "exclamationmark.triangle",
                                           description: Text(loadError))
                } else if months.isEmpty {
                    ContentUnavailableView(tr("لا توجد بيانات رواتب", "No payroll data"), systemImage: "building.columns",
                                           description: Text(tr("استورد الرواتب أولاً من الإعدادات.", "Import payroll from Settings first.")))
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .listStyle(.insetGrouped)
            .refreshable { await loadSummary(force: true) }
            .navigationTitle(tr("كشف حساب البنك", "Bank account statement"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let summary, displayedKey == loadKey, loadError == nil {
                    ToolbarItem(placement: .primaryAction) {
                        let manual = manualAmounts, name = accountName, account = iban
                        ReportFileShareMenu(pdf: { try await summary.shareFile(.pdf, manual: manual, name: name, iban: account) },
                                            excel: { try await summary.shareFile(.excel, manual: manual, name: name, iban: account) })
                            .id(displayedKey)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(months) { candidate in
                            Button {
                                selectedMonth = candidate.name
                            } label: {
                                if candidate.name == month?.name { Label(candidate.name, systemImage: "checkmark") }
                                else { Text(candidate.name) }
                            }
                        }
                    } label: {
                        Image(systemName: "calendar")
                            .accessibilityLabel(tr("اختيار الشهر: \(month?.name ?? "")", "Choose month: \(month?.name ?? "")"))
                    }
                    .disabled(months.isEmpty)
                    .glassButtonStyle()
                    .buttonBorderShape(.circle)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button(tr("إعداد الحساب", "Account settings"), systemImage: "slider.horizontal.3") { showSettings = true }
                }
            }
            .sheet(isPresented: $showSettings) { bankSettingsSheet }
            .sheet(item: $contractAction) { request in
                ContractOverrideEditor(request: request)
            }
            .task(id: loadKey) { await loadSummary(force: false) }
            .onChange(of: manualAmountsData) { BackupManager.shared.markSettingChanged("bankStatementManualAmounts") }
            .task {
                if UserDefaults.standard.bool(forKey: "openBankSettings") { showSettings = true }
            }
        }
    }

    @MainActor
    private func loadSummary(force: Bool) async {
        if force, let key = loadKey { cache.refresh(key) }
        guard let key = loadKey else { summary = nil; loadError = nil; return }
        if displayedKey != key { summary = nil }
        loadError = nil
        do {
            let value = try await cache.summary(for: key)
            guard !Task.isCancelled, loadKey == key else { return }
            displayedKey = key
            summary = value
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, loadKey == key else { return }
            loadError = error.localizedDescription
        }
    }

    private func copyAction(_ value: String, title: String? = nil) -> some View {
        Button(title ?? tr("نسخ", "Copy"), systemImage: "doc.on.doc") { copyToClipboard(value) }
    }

    private func copyValue(_ value: String) -> some View {
        Menu { copyAction(value) } label: { Text(value) }
        .accessibilityHint(tr("اضغط لإظهار خيار النسخ", "Tap to show copy option"))
    }

    private func copyableWarning(_ title: String, count: Int) -> some View {
        Menu { copyAction(Num.format(count), title: tr("نسخ العدد", "Copy count")) } label: {
            Text(Num.format(count) + " · " + title).foregroundStyle(.orange)
        }
    }

    private func copyAmountRow(_ title: String, amount: Double) -> some View {
        LabeledContent(title) {
            copyValue(Money.format(amount)).foregroundStyle(.secondary)
        }
    }

    private var bankSettingsSheet: some View {
        NavigationStack {
            Form {
                BankStatementAccountFields()
                if let month {
                    BankManualAmountFields(
                        month: month.name,
                        accumulatedLeave: amountBinding(\.accumulatedLeave, month: month.name),
                        employeeRewards: amountBinding(\.employeeRewards, month: month.name),
                        singleList: amountBinding(\.singleList, month: month.name)
                    )
                }
                Section(tr("طريقة الاحتساب", "Calculation")) {
                    Text(tr("صافي الرواتب (كاش وبطاقة) + المبالغ اليدوية للشهر + الرعاية الصحية + صندوق الشهداء + النشاط الرياضي + الضريبة + الحماية الاجتماعية + شركة عراق الجوال + مجموع استقطاعات المصارف + التقاعد والضمان الاجتماعي (12% من اسمي رتبة عقود فقط + توقيفاتهم التقاعدية). لا يُستخدم مجموع الاستقطاعات. يجب أن يطابق عمود المصارف ملف الاستقطاعات التنفيذية.",
                            "Cash and card net payroll + this month's manual amounts + health care + martyrs fund + sport + tax + social protection + Iraq Mobile + bank deductions + pension/social security (12% of nominal pay for the عقود rank only, plus their retirement deductions). The overall deduction total is not used. Bank deductions must match the execution file."))
                }
            }
            .navigationTitle(tr("مصادر كشف البنك", "Bank statement sources"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("تم", "Done")) { showSettings = false } } }
        }
    }
}

struct BankStatementAccountFields: View {
    @AppStorage("bankStatementAccountName") private var accountName = ""
    @AppStorage("bankStatementIBAN") private var iban = ""
    @AppStorage("bankStatementBranch") private var bankBranch = "الأنبار"
    @AppStorage("bankStatementLocalAccount") private var localAccount = ""

    var body: some View {
        Section(tr("الحساب", "Account")) {
            TextField(tr("اسم الحساب", "Account name"), text: $accountName)
            TextField(tr("الفرع", "Branch"), text: $bankBranch)
            TextField(tr("رقم الحساب المحلي", "Local account number"), text: $localAccount).keyboardType(.numberPad)
            TextField("IBAN", text: $iban).textInputAutocapitalization(.characters)
            LabeledContent(tr("العملة", "Currency"), value: "IQD")
        }
        .onChange(of: accountName) { BackupManager.shared.markSettingChanged("bankStatementAccountName") }
        .onChange(of: iban) { BackupManager.shared.markSettingChanged("bankStatementIBAN") }
        .onChange(of: bankBranch) { BackupManager.shared.markSettingChanged("bankStatementBranch") }
        .onChange(of: localAccount) { BackupManager.shared.markSettingChanged("bankStatementLocalAccount") }
    }
}

private struct BankManualAmountFields: View {
    let month: String
    @Binding var accumulatedLeave: Double
    @Binding var employeeRewards: Double
    @Binding var singleList: Double

    var body: some View {
        Section {
            BankManualAmountRow(title: tr("الإجازات المتراكمة", "Accumulated leave"), amount: $accumulatedLeave)
            BankManualAmountRow(title: tr("مكافآت منتسبين", "Employee rewards"), amount: $employeeRewards)
            BankManualAmountRow(title: tr("قائمة مفردة", "Single list"), amount: $singleList)
        } header: {
            Text(tr("مبالغ يدوية · \(month)", "Manual amounts · \(month)"))
        } footer: {
            Text(tr("تُحفظ هذه المبالغ لهذا الشهر فقط وتُضاف إلى إجمالي كشف البنك والنسخة الاحتياطية.",
                    "These amounts belong to this month only and are included in the bank total and backup."))
        }
    }
}

private struct BankManualAmountRow: View {
    let title: String
    @Binding var amount: Double
    @State private var input: String

    init(title: String, amount: Binding<Double>) {
        self.title = title
        _amount = amount
        // حالة التحرير منفصلة عن القيمة المحفوظة كي لا يعيد التنسيق ضبط المؤشر مع كل رقم.
        _input = State(initialValue: amount.wrappedValue == 0 ? "" :
            amount.wrappedValue.formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX"))))
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
            TextField(tr("المبلغ", "Amount"), text: $input)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 100)
                .accessibilityLabel(title)
                .onChange(of: input) {
                    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty { amount = 0 }
                    else if let value = ArabicText.number(from: trimmed), value.isFinite, value >= 0 {
                        amount = value
                    }
                }
            if !input.isEmpty {
                Button {
                    input = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("مسح \(title)", "Clear \(title)"))
            }
        }
    }
}

extension BankStatementSummary {
    nonisolated func shareFile(_ format: ExportFormat, manual: BankManualAmounts, name: String, iban: String) async throws -> URL {
        try await ReportFiles.table(name: "كشف حساب البنك - " + month, format: format) {
            var rows: [[String]] = []
            var amounts: [Double] = []
            func add(_ section: String, _ label: String, _ value: Double) {
                rows.append([section, label, ""])
                amounts.append(value)
            }
            let pay = "صافي الرواتب", additions = "مبالغ تضاف للرواتب", deductions = "الاستقطاعات المحتسبة"
            let contracts = "الضمان الاجتماعي للعقود", execution = "مطابقة الاستقطاعات التنفيذية"
            add(pay, "كاش", cashNet)
            add(pay, "بطاقة", cardNet)
            if unclassifiedCount > 0 { add(pay, "غير مصنف", unclassifiedNet) }
            add(pay, "مجموع الصافي", netSalary)
            add(additions, "الإجازات المتراكمة", manual.accumulatedLeave)
            add(additions, "مكافآت منتسبين", manual.employeeRewards)
            add(additions, "قائمة مفردة", manual.singleList)
            add(deductions, "مجموع استقطاعات المصارف", bankDeductions)
            for key in ["الرعاية الصحية", "صندوق شهداء الشرطة", "النشاط الرياضي", "الضريبة", "الحماية الاجتماعية", "شركة عراق الجوال"] {
                add(deductions, key, breakdown[key] ?? 0)
            }
            add(contracts, "مجموع الاسمي للعقود", contractNominal)
            add(contracts, "12% من اسمي العقود", contractNominalShare)
            add(contracts, "توقيفات العقود", contractRetirement)
            add(contracts, "المبلغ المحسوب تلقائياً", calculatedContractContribution)
            if !contractOverrideStale, let approvedContractTotal, approvedContractTotal != calculatedContractContribution {
                add(contracts, "فرق التعديل اليدوي", approvedContractTotal - calculatedContractContribution)
            }
            add(contracts, "مبلغ العقود النهائي المستخدم", contractContribution)
            add(execution, "ملف جهات التنفيذ", executionDeductions)
            add(execution, "فرق مطابقة التنفيذ", executionDifference)
            add("الإجمالي", executionMatched && !contractOverrideStale ? "المبلغ المطلوب" : "مبلغ أولي", bankTotal + manual.total)
            var notes: [String] = []
            if !executionMatched { notes.append("يحتاج مطابقة التنفيذ") }
            if contractOverrideStale { notes.append("مبلغ العقود يحتاج مراجعة") }
            if missingNet > 0 { notes.append("رواتب بلا صافي: " + String(missingNet)) }
            if unreviewedContractNominal > 0 { notes.append("عقود بلا اسمي: " + String(missingContractNominal)) }
            let title = (["كشف حساب البنك", month] + notes).joined(separator: " · ")
            let account = [name, iban].filter { !$0.isEmpty }.joined(separator: " · ")
            return ReportSheet(header: account.isEmpty ? ReportSheet.defaultHeader + " / قسم الحسابات" : account, title: title,
                               columns: [.init(title: "القسم", width: 28, kind: .text), .init(title: "البيان", width: 38, kind: .text),
                                         .init(title: "المبلغ (دينار)", width: 22, kind: .amount)],
                               rows: rows, amounts: amounts, showTotal: false, auditLayout: true, deductionList: true, highlightLastRow: true)
        }
    }
}
