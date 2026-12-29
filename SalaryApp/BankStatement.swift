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
        // يُرفع كسر الدينار فقط بعد جمع اسمي العقود وقبل إضافة التوقيفات.
        let nominal = Decimal(string: String(contractNominal), locale: Locale(identifier: "en_US_POSIX")) ?? 0
        var share = nominal * 12 / 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &share, 0, .up)
        return NSDecimalNumber(decimal: rounded).doubleValue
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
    var treasury = TreasuryMatch()
    var bankExecution: Double { executionDeductions - treasury.total }
    var executionDifference: Double { bankDeductions - bankExecution }
    var executionMatched: Bool { treasury.error == nil && executionCount > 0 && missingExecutionAmount == 0 && abs(executionDifference) < 1 }
    var bankTotal: Double { netSalary + bankDeductions + treasury.total + breakdown.values.reduce(0, +) + contractContribution }
}

/// The monthly deduction is the source. Payroll verifies each beneficiary independently.
nonisolated struct TreasuryMatch: Sendable {
    struct Row: Sendable {
        let name: String
        let rank: String
        let title: String
        let amount: Double
    }
    var rows: [Row] = []
    var error: String?
    var total: Double { error == nil ? rows.reduce(0) { $0 + $1.amount } : 0 }
    static func isTitle(_ normalized: String) -> Bool {
        normalized == "تضمين" || normalized == "التضمين"
    }

    struct Builder {
        private var expected: [String: (amount: Double, bank: Double)] = [:]
        private var other: [String: Double] = [:]
        private var paid: [String: Double] = [:]
        private var rows: [Row] = []
        private var invalid = false
        mutating func salary(name: String, bank: Double, columns: [String: String], items: [String: Double],
                             normalize: (String) -> String) {
            var column: Double?, item: Double?
            for (key, raw) in columns where TreasuryMatch.isTitle(normalize(key)) && !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard column == nil, let n = ArabicText.number(from: raw) else { invalid = true; return }
                column = n
            }
            for (key, n) in items where TreasuryMatch.isTitle(normalize(key)) {
                guard item == nil, column == nil || column == n else { invalid = true; return }
                item = n
            }
            guard let amount = column ?? item, amount != 0 else { return }
            let key = ArabicText.matchKey(name)
            guard amount > 0, !key.isEmpty, expected[key] == nil else { invalid = true; return }
            expected[key] = (amount, bank)
        }
        mutating func deduction(name: String, rank: String, title: String, amount: Double?, isTreasury: Bool) {
            guard isTreasury || !expected.isEmpty else { return }
            let key = ArabicText.matchKey(name)
            if !isTreasury {
                if expected[key] != nil, let amount { other[key, default: 0] += amount }
                return
            }
            let value = amount ?? 0
            if key.isEmpty || value <= 0 || value.rounded() != value || !value.isFinite ||
                (!rows.isEmpty && rows.first?.title != title) { invalid = true }
            rows.append(Row(name: name, rank: rank, title: title, amount: value))
            paid[key, default: 0] += value
        }
        func finish() -> TreasuryMatch {
            guard !rows.isEmpty else { return TreasuryMatch() }
            guard !invalid, paid.count == expected.count,
                  expected.allSatisfy({ paid[$0.key] == $0.value.amount }) else {
                return TreasuryMatch(error: "راجع أسماء ومبالغ التضمين لكل منتسب في الرواتب والاستقطاعات.")
            }
            guard expected.allSatisfy({ other[$0.key, default: 0] == $0.value.bank }) else {
                return TreasuryMatch(error: "يجب أن تطابق استقطاعات المصارف بقية استقطاعات كل منتسب دون التضمين.")
            }
            return TreasuryMatch(rows: rows)
        }
    }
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
    struct Addition: Codable, Equatable, Sendable, Identifiable {
        var sourceKey: String { id == BankManualAmounts.legacyID ? "single" : "custom|" + id.uuidString.lowercased().replacingOccurrences(of: "-", with: "") }
        var label: String { [category ?? "", title].filter { !$0.isEmpty }.joined(separator: " · ") }
        let id: UUID
        let title: String
        let amount: Double
        var category: String?
    }
    var customItems: [Addition]? = nil

    static let legacyID = UUID(uuidString: "4ecf55c9-47bb-4286-a79c-81efcf8db7fa")!
    var additions: [Addition] {
        customItems ?? (singleList == 0 ? [] : [Addition(id: Self.legacyID, title: "قائمة مفردة", amount: singleList, category: "")])
    }

    init(accumulatedLeave: Double = 0, employeeRewards: Double = 0, singleList: Double = 0, customItems: [Addition]? = nil) {
        self.accumulatedLeave = accumulatedLeave
        self.employeeRewards = employeeRewards
        self.singleList = singleList
        self.customItems = customItems
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        accumulatedLeave = try box.decode(Double.self, forKey: .accumulatedLeave)
        employeeRewards = try box.decode(Double.self, forKey: .employeeRewards)
        singleList = try box.decode(Double.self, forKey: .singleList)
        customItems = try box.decodeIfPresent([Addition].self, forKey: .customItems)
        try validate()
    }

    private func validate() throws {
        let error = CocoaError(.fileReadCorruptFile)
        guard [accumulatedLeave, employeeRewards, singleList, total].allSatisfy({ (0...9007199254740991).contains($0) && $0.rounded() == $0 }) else { throw error }
        guard let items = customItems else { return }
        guard Set(items.map(\.id)).count == items.count, items.reduce(0, { $0 + $1.amount }) == singleList else { throw error }
        for item in items {
            let category = item.category ?? ""
            guard item.id.uuidString != "00000000-0000-0000-0000-000000000000",
                  !ArabicText.normalize(item.title).isEmpty, item.title.utf16.count <= 80, category.utf16.count <= 40,
                  [item.title, category].allSatisfy({ $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) && $0.rangeOfCharacter(from: .controlCharacters) == nil }),
                  item.amount > 0, item.amount.rounded() == item.amount else { throw error }
        }
    }

    func replacing(_ data: Data, month: String) throws -> Data {
        try validate()
        let input = data.isEmpty ? Data("{}".utf8) : data
        let previous = try JSONDecoder().decode([String: Self].self, from: input)
        guard !month.isEmpty, var root = try JSONSerialization.jsonObject(with: input) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        var row = root[month] as? [String: Any] ?? [:]
        let raw = row["customItems"] as? [[String: Any]] ?? []
        let originals = Dictionary(uniqueKeysWithValues: zip((previous[month]?.customItems ?? []).map(\.id), raw))
        row["accumulatedLeave"] = accumulatedLeave
        row["employeeRewards"] = employeeRewards
        row["singleList"] = singleList
        row["customItems"] = additions.isEmpty ? nil : additions.map { item in
            var result = originals[item.id] ?? [:]
            result["id"] = item.id.uuidString.lowercased()
            result["title"] = item.title
            result["category"] = item.category ?? ""
            result["amount"] = item.amount
            return result
        }
        root[month] = row
        return try JSONSerialization.data(withJSONObject: root)
    }

    // تعديل حقل واحد دون إعادة ترميز بقية الأشهر أو إسقاط حقول نسخة أحدث.
    static func updating(_ data: Data, month: String, field: WritableKeyPath<Self, Double>, value: Double) throws -> Data {
        let input = data.isEmpty ? Data("{}".utf8) : data
        let all = try JSONDecoder().decode([String: Self].self, from: input)
        guard var root = try JSONSerialization.jsonObject(with: input) as? [String: Any],
              value.isFinite, value >= 0, value <= 9007199254740991 else { throw CocoaError(.fileReadCorruptFile) }
        let current = all[month] ?? Self()
        if let items = current.customItems {
            guard field != \.singleList, Set(items.map(\.id)).count == items.count,
                  items.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.amount > 0 && $0.amount.rounded() == $0.amount }),
                  items.reduce(0, { $0 + $1.amount }) == current.singleList else { throw CocoaError(.fileReadCorruptFile) }
        }
        var row = root[month] as? [String: Any] ?? ["accumulatedLeave": 0, "employeeRewards": 0, "singleList": 0]
        let key = field == \.singleList ? "singleList" : field == \.employeeRewards ? "employeeRewards" : "accumulatedLeave"
        row[key] = value
        root[month] = row
        return try JSONSerialization.data(withJSONObject: root)
    }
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
        var treasury = TreasuryMatch.Builder()
        payroll.propertiesToFetch = [\.name, \.rank, \.netSalary, \.detailsData, \.itemsData]
        if includingContractPeople { payroll.propertiesToFetch += [\.workplace] }
        var normalizedHeaders: [String: String] = [:]
        func headerKey(_ name: String) -> String {
            if let existing = normalizedHeaders[name] { return existing }
            let key = ArabicText.normalize(name)
            normalizedHeaders[name] = key
            return key
        }
        let mobileKey = ArabicText.normalize("الجوال")
        var nominalTotal = Decimal.zero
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
                if let value = ContractGuaranteeRow.decimal(nominal) { nominalTotal += value }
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
            let bank = amount(["مجموع استقطاعات المصارف"]) ?? 0
            result.bankDeductions += bank
            treasury.salary(name: employee.name, bank: bank, columns: details, items: items, normalize: headerKey)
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
        result.contractNominal = NSDecimalNumber(decimal: nominalTotal).doubleValue
        result.manualContractOverride = try ContractOverrides.read(month: month)
        if contractsOnly { return result }
        var deductions = FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == month })
        deductions.propertiesToFetch = [\.amount, \.note, \.employeeName, \.title, \.rank]
        try modelContext.enumerate(deductions, batchSize: 256) { item in
            try Task.checkCancellation()
            if DeductionStatus.read(item.note, amount: item.amount) != nil { return }
            if let value = item.amount { result.executionDeductions += value }
            else { result.missingExecutionAmount += 1 }
            result.executionCount += 1
            treasury.deduction(name: item.employeeName, rank: item.rank, title: item.title, amount: item.amount,
                               isTreasury: TreasuryMatch.isTitle(headerKey(item.title)))
        }
        result.treasury = treasury.finish()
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
    private var storedAmounts: BankManualAmounts? {
        guard !manualAmountsData.isEmpty else { return .init() }
        guard let saved = try? JSONDecoder().decode([String: BankManualAmounts].self, from: manualAmountsData) else { return nil }
        return saved[month?.name ?? ""] ?? .init()
    }

    var body: some View {
        NavigationStack {
            List {
                if summary != nil, let loadError {
                    Section { Text(tr("تعذّر تحديث الكشف: \(loadError)", "Couldn't refresh the statement: \(loadError)"))
                        .foregroundStyle(.secondary) }
                }
                if storedAmounts == nil {
                    Text(tr("تعذّر التحقق من مبالغ الشهر. راجع النسخة المحفوظة.", "Invalid monthly amounts. Check the backup.")).foregroundStyle(.red)
                } else if let manualAmounts = storedAmounts, let key = loadKey, let summary = displayedKey == key ? summary : cache.readySummary(for: key) {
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
                        ForEach(manualAmounts.additions) { item in copyAmountRow(item.label, amount: item.amount) }
                        Text(tr("مبالغ هذا الشهر تُدخل من إعداد الحساب.", "Enter this month's amounts in Account settings."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section(tr("الاستقطاعات المحتسبة", "Included deductions")) {
                        copyAmountRow(tr("مجموع استقطاعات المصارف", "Bank deductions"), amount: summary.bankDeductions)
                        if summary.treasury.total > 0 { copyAmountRow("التضمين", amount: summary.treasury.total) }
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
                                .appContextMenu(tr("ضمان العقود", "Contract guarantee"), icon: "shield.fill") {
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
                        if summary.treasury.total > 0 {
                            copyAmountRow("جهات التنفيذ دون التضمين", amount: summary.bankExecution)
                        }
                        if let error = summary.treasury.error {
                            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        } else if summary.executionCount == 0 {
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
                        Text(tr("نطابق المصارف مع استقطاعات الجهات دون التضمين المطابق لكل منتسب. نضيف التضمين مرة واحدة إلى المطلوب.",
                                "Bank deductions exclude individually verified guarantees. The verified amount is added once."))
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
                if let manualAmounts = storedAmounts, let summary, displayedKey == loadKey, loadError == nil {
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
                    Button(tr("إعدادات الكشف", "Statement settings"), systemImage: "slider.horizontal.3") { showSettings = true }
                }
            }
            .sheet(isPresented: $showSettings) { bankSettingsSheet }
            .sheet(item: $contractAction) { request in
                ContractOverrideEditor(request: request)
            }
            .task(id: loadKey) { await loadSummary(force: false) }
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
        .appContextMenu(value, icon: "doc.on.doc") { copyAction(value) }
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
        BankSettingsEditor(month: month?.name ?? "")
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

struct BankSettingsDraft {
    typealias Letters = TransferLetterCustomizationStore
    static let keys = ["bankStatementAccountName", "bankStatementIBAN", "bankStatementBranch", "bankStatementLocalAccount"]
    static let manualKey = "bankStatementManualAmounts"
    struct Row: Identifiable {
        var id = UUID()
        var title = "", category = "", amount = ""
    }
    let month: String
    private let account: [String]
    private let rawLetters, rawAmounts: Data
    private var letters: Letters
    var fields, signatures: [String]
    var leave, rewards: String
    var rows: [Row]

    private static func accountValues(_ defaults: UserDefaults) -> [String] {
        keys.map { defaults.string(forKey: $0) ?? ($0 == "bankStatementBranch" ? "الأنبار" : "") }
    }

    init(month: String, defaults: UserDefaults = .standard) throws {
        self.month = month
        account = Self.accountValues(defaults)
        fields = account
        rawLetters = defaults.data(forKey: Letters.settingsKey) ?? Data()
        rawAmounts = defaults.data(forKey: Self.manualKey) ?? Data()
        letters = rawLetters.isEmpty ? Letters() : try JSONDecoder().decode(Letters.self, from: rawLetters)
        let names = letters.bankCommittee
        signatures = [names?.first ?? "", names?.second ?? "", names?.third ?? ""]
        let saved = rawAmounts.isEmpty ? [:] : try JSONDecoder().decode([String: BankManualAmounts].self, from: rawAmounts)
        let entry = saved[month] ?? .init()
        leave = String(Int64(entry.accumulatedLeave))
        rewards = String(Int64(entry.employeeRewards))
        rows = entry.additions.map { Row(id: $0.id, title: $0.title, category: $0.category ?? "", amount: String(Int64($0.amount))) }
    }

    func save(to defaults: UserDefaults = .standard) throws -> [String] {
        func invalid(_ ar: String, _ en: String) -> NSError {
            NSError(domain: "BankSettings", code: 1, userInfo: [NSLocalizedDescriptionKey: tr(ar, en)])
        }
        func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        func money(_ text: String) throws -> Double {
            let digits = trim(text).map { $0.wholeNumberValue.map(String.init) ?? String($0) }.joined()
            guard digits.range(of: #"^([0-9]+|[0-9]{1,3}([,٬][0-9]{3})+)$"#, options: .regularExpression) != nil,
                  let number = Int64(digits.filter(\.isNumber)), number <= 9007199254740991 else {
                throw invalid("أدخل مبلغاً صحيحاً بالدينار.", "Enter a whole amount in IQD.")
            }
            return Double(number)
        }
        var changes: [String: Any] = [:]
        var values = fields.map(trim)
        if fields[1] != account[1] {
            values[1] = SalaryAuditRules.iban(values[1])
            guard SalaryAuditRules.validIban(values[1]) else { throw invalid("راجع آيبان الدافع.", "Check the payer IBAN.") }
        }
        if fields[0] != account[0] && values[0].isEmpty { throw invalid("أدخل الجهة الدافعة.", "Enter payer name.") }
        for index in fields.indices where fields[index] != account[index] { changes[Self.keys[index]] = values[index] }
        let names = signatures.map { $0.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") }
        guard names.allSatisfy({ $0.utf16.count <= 500 && !$0.contains("\0") }) else {
            throw invalid("الحد الأعلى لكل توقيع ٥٠٠ حرف.", "Each signature allows up to 500 characters.")
        }
        var next = letters
        next.bankCommittee = .init(first: names[0], second: names[1], third: names[2])
        if next != letters {
            for id in Array(next.individual.keys) where next.individual[id]?.manualCommittee == true {
                next.individual[id]?.manualCommittee = false
            }
            changes[Letters.settingsKey] = try next.encoded(over: rawLetters)
        }
        if !month.isEmpty {
            let items = try rows.map { row in
                BankManualAmounts.Addition(id: row.id, title: trim(row.title), amount: try money(row.amount), category: trim(row.category))
            }
            let entry = try BankManualAmounts(accumulatedLeave: money(leave), employeeRewards: money(rewards),
                                               singleList: items.reduce(0) { $0 + $1.amount }, customItems: items.isEmpty ? nil : items)
            let original = rawAmounts.isEmpty ? [:] : try JSONDecoder().decode([String: BankManualAmounts].self, from: rawAmounts)
            if entry != (original[month] ?? .init()) {
                do { changes[Self.manualKey] = try entry.replacing(rawAmounts, month: month) }
                catch { throw invalid("راجع عنوان كل بند وتصنيفه ومبلغه الموجب والمجموع.", "Check item titles, categories, positive amounts and total.") }
            }
        }
        guard Self.accountValues(defaults) == account,
              (defaults.data(forKey: Letters.settingsKey) ?? Data()) == rawLetters,
              (defaults.data(forKey: Self.manualKey) ?? Data()) == rawAmounts else {
            throw invalid("تغيّرت الإعدادات. أعد فتح النافذة.", "Settings changed. Reopen the editor.")
        }
        for (key, value) in changes { defaults.set(value, forKey: key) }
        return Array(changes.keys)
    }
}

private struct BankSettingsEditor: View {
    let month: String
    @Environment(\.dismiss) private var dismiss
    @State private var draft: BankSettingsDraft?
    @State private var tab = 0
    @State private var message = ""
    var body: some View {
        NavigationStack {
            Form {
                if let binding = Binding($draft) {
                    if !month.isEmpty {
                        Picker(tr("الإعدادات", "Settings"), selection: $tab) {
                            Text(tr("الحساب والتواقيع", "Account & signatures")).tag(0)
                            Text(tr("مبالغ الشهر", "Monthly amounts")).tag(1)
                        }.pickerStyle(.segmented)
                    }
                    if tab == 0 { account(binding) } else { amounts(binding) }
                } else if !message.isEmpty { Text(message).foregroundStyle(.red) }
            }
            .navigationTitle(tr("إعدادات كشف البنك", "Bank settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("حفظ", "Save")) {
                        guard let draft else { return }
                        do {
                            for key in try draft.save() { BackupManager.shared.markSettingChanged(key) }
                            dismiss()
                        } catch { message = error.localizedDescription }
                    }.disabled(draft == nil)
                }
            }
            .alert(message, isPresented: Binding(get: { draft != nil && !message.isEmpty }, set: { if !$0 { message = "" } })) {
                Button(tr("حسناً", "OK")) { message = "" }
            }
            .onAppear {
                guard draft == nil else { return }
                do { draft = try BankSettingsDraft(month: month) }
                catch { message = tr("تعذّرت قراءة الإعدادات. لم تتغير البيانات.", "Invalid settings. Data was left unchanged.") }
            }
        }
    }

    @ViewBuilder private func account(_ draft: Binding<BankSettingsDraft>) -> some View {
        Section(tr("حساب الدافع لكل الأشهر", "Payer for all months")) {
            TextField(tr("الجهة الدافعة", "Payer"), text: draft.fields[0])
            TextField("IBAN", text: draft.fields[1]).textInputAutocapitalization(.characters)
            TextField(tr("الفرع", "Branch"), text: draft.fields[2])
            TextField(tr("رقم الحساب المحلي", "Local account"), text: draft.fields[3]).keyboardType(.numberPad)
        }
        Section(tr("تواقيع كتب التحويلات", "Transfer signatures")) {
            ForEach(0..<3, id: \.self) { i in
                TextField(tr("التوقيع ", "Signature ") + Num.format(i + 1), text: draft.signatures[i], axis: .vertical).lineLimit(2...6)
            }
        }
    }

    @ViewBuilder private func amounts(_ draft: Binding<BankSettingsDraft>) -> some View {
        Section(month) {
            LabeledContent(tr("الإجازات المتراكمة", "Accumulated leave")) { TextField("IQD", text: draft.leave).multilineTextAlignment(.trailing) }
            LabeledContent(tr("مكافآت المنتسبين", "Rewards")) { TextField("IQD", text: draft.rewards).multilineTextAlignment(.trailing) }
        }.keyboardType(.numberPad)
        ForEach(draft.rows) { row in
            Section {
                TextField(tr("عنوان البند", "Title"), text: row.title)
                TextField(tr("التصنيف (اختياري)", "Category (optional)"), text: row.category)
                TextField(tr("المبلغ بالدينار", "Amount in IQD"), text: row.amount).keyboardType(.numberPad)
                Button(role: .destructive) {
                    let id = row.wrappedValue.id
                    draft.wrappedValue.rows.removeAll { $0.id == id }
                } label: { Label(tr("حذف البند", "Delete item"), systemImage: "trash") }
            }
        }
        Button { draft.wrappedValue.rows.append(.init()) } label: { Label(tr("إضافة مبلغ", "Add amount"), systemImage: "plus.circle") }
                Section(tr("طريقة الاحتساب", "Calculation")) {
                    Text(tr("صافي الرواتب (كاش وبطاقة) + المبالغ اليدوية للشهر + الرعاية الصحية + صندوق الشهداء + النشاط الرياضي + الضريبة + الحماية الاجتماعية + شركة عراق الجوال + مجموع استقطاعات المصارف + التضمين المطابق + التقاعد والضمان الاجتماعي (12% من اسمي رتبة عقود فقط + توقيفاتهم التقاعدية). لا يُستخدم مجموع الاستقطاعات. يجب أن يطابق عمود المصارف بقية استقطاعات الجهات دون التضمين المطابق.",
                            "Cash and card net payroll + this month's manual amounts + health care + martyrs fund + sport + tax + social protection + Iraq Mobile + bank deductions + verified guarantees + pension/social security (12% of nominal pay for the عقود rank only, plus their retirement deductions). The overall deduction total is not used. Bank deductions must match execution entries excluding verified guarantees."))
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
            for item in manual.additions { add(item.category.flatMap { $0.isEmpty ? nil : $0 } ?? additions, item.title, item.amount) }
            add(deductions, "مجموع استقطاعات المصارف", bankDeductions)
            if treasury.total > 0 { add(deductions, "التضمين", treasury.total) }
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
            if treasury.total > 0 { add(execution, "جهات التنفيذ دون التضمين", bankExecution) }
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
