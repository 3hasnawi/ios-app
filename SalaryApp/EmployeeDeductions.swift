import SwiftUI
import SwiftData
import UIKit

/// الكشف يستخدم الاسم الموحّد كما في ملفات الاستقطاعات؛ لا يغيّر البيانات المحفوظة.
nonisolated struct DeductionPerson: Identifiable, Hashable, Sendable {
    let key: String
    let name: String
    let detail: String
    var id: String { key }
}

nonisolated struct DeductionPeriodRow: Identifiable, Sendable {
    enum State: Sendable { case amount(Double), status(Double?, [String]), none, unavailable }
    let year: Int
    let month: Int
    let state: State
    var id: Int { year * 100 + month }
}

nonisolated struct DeductionAvailableMonths: Sendable {
    let keys: [Int]
    let unrecognizedCount: Int
}

nonisolated struct DeductionCaseReference: Identifiable, Hashable, Sendable {
    let title: String
    let id: String

    init?(note: String, amount: Double?) {
        var text = note[...]
        if DeductionStatus.read(note, amount: amount) != nil, let end = text.firstIndex(of: "⟧") {
            text = text[text.index(after: end)...]
        }
        title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        // نحفظ الرقم وتاريخه كاملين؛ نساوي فقط اختلاف الأرقام والمسافات حول الفاصل.
        let normalized = ArabicText.latinDigits(title).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        id = normalized.replacingOccurrences(of: " /", with: "/").replacingOccurrences(of: "/ ", with: "/")
    }
}

nonisolated struct DeductionPeriodOptions: Sendable {
    let all: DeductionAvailableMonths
    let references: [DeductionCaseReference]
    let byReference: [String: DeductionAvailableMonths]
    // nil is the whole agency, including rows without a case number.
    let byAmount: [String?: [Double: DeductionAvailableMonths]]
}

nonisolated struct EmployeeDeductionStatement: Sendable {
    let person: DeductionPerson
    let rank: String
    let workplace: String
    let entity: String
    let rows: [DeductionPeriodRow]
    struct ContractInfo: Sendable {
        let period, first, last: String
        let amounts: [Int:Decimal]
        // nil selects the compact layout. A missing key means an old approval lacks the breakdown.
        let five: [Int:Decimal]?
        enum Part: String, Sendable { case employee = "٥٪", employer = "١٢٪", combined = "١٧٪" }
        var parts: [Part] { five == nil ? [.combined] : [.employee,.employer] }
        func heading(_ year:Int, _ part:Part) -> String {
            five == nil ? String(year) : part.rawValue
        }
        func value(_ key:Int, _ part:Part) -> Decimal? {
            guard let paid = amounts[key] else { return nil }
            if part == .combined { return paid }
            guard let withheld = five?[key] else { return nil }
            return part == .employee ? withheld : paid - withheld
        }
        func subtotal(_ year:Int, _ part:Part) -> Decimal? {
            var sum = Decimal.zero
            for key in amounts.keys where key / 100 == year {
                guard let amount = value(key,part) else { return nil }
                sum += amount
            }
            return sum
        }
        func total(year: Int? = nil) -> Double {
            let sum = amounts.filter { year == nil || $0.key / 100 == year }.values.reduce(Decimal.zero,+)
            return NSDecimalNumber(decimal:sum).doubleValue
        }
    }
    var contractInfo: ContractInfo? = nil
    var hasUnrecognizedMonths = false
    var references: [String] = []
    var selectedAmount: Double? = nil
    static func amountText(_ amount: Double) -> String {
        amount.formatted(.number.precision(.fractionLength(0...15)).locale(Locale(identifier: "en_US")))
    }
    var amountLabel: String? { selectedAmount.map { "مبلغ الاستقطاع " + Self.amountText($0) } }
    var total: Double { contractInfo?.total() ?? rows.reduce(0) { result, row in
        if case .amount(let value) = row.state { return result + value }
        if case .status(let amount, _) = row.state { return result + (amount ?? 0) }
        return result
    } }
    var incomplete: Bool { hasUnrecognizedMonths || rows.contains { if case .unavailable = $0.state { return true }; return false } }
}

nonisolated enum EmployeeDeductionError: LocalizedError {
    case identityConflict(String)
    case invalidRange, tooManyMonths, ambiguousMonth, invalidAmount, textTooLong
    var errorDescription: String? {
        switch self {
        case .identityConflict(let message): message
        case .invalidRange: tr("يجب أن يكون شهر البداية قبل شهر النهاية أو مساوياً له.", "The start month must not be after the end month.")
        case .tooManyMonths: tr("الفترة طويلة جداً؛ اختر مدة لا تتجاوز ١٠٠ سنة.", "Choose a period of at most 100 years.")
        case .ambiguousMonth: tr("يوجد أكثر من ملف محفوظ للشهر نفسه بأسماء مختلفة. راجع الأشهر المستوردة قبل إصدار الكشف.", "More than one saved month has the same date. Check the imported months first.")
        case .invalidAmount: tr("يوجد مبلغ استقطاع فارغ أو سالب أو غير صالح لهذه الجهة. راجع ملف الاستقطاعات قبل إصدار الكشف.", "A deduction amount is empty, negative, or invalid. Check the deduction file before generating the statement.")
        case .textTooLong: tr("بعض البيانات أطول من مساحة الكشف؛ تعذّر إنشاء PDF دون اقتطاعها.", "Some details do not fit in the report without truncation.")
        }
    }
}

nonisolated enum DeductionCalendar {
    static let months = ["كانون الثاني", "شباط", "آذار", "نيسان", "أيار", "حزيران", "تموز", "آب", "أيلول", "تشرين الأول", "تشرين الثاني", "كانون الأول"]
    static func label(_ year: Int, _ month: Int) -> String { "\(months[month - 1]) \(Num.digits(String(year)))" }
    static func span(from: Int, to: Int) throws -> [(Int, Int)] {
        guard (1...12).contains(from % 100), (1...12).contains(to % 100), from <= to else { throw EmployeeDeductionError.invalidRange }
        let start = (from / 100) * 12 + from % 100 - 1
        let end = (to / 100) * 12 + to % 100 - 1
        guard end - start < 1200 else { throw EmployeeDeductionError.tooManyMonths }
        return (start...end).map { ($0 / 12, $0 % 12 + 1) }
    }
}

/// إلغاء المهمة عند تغيير الاختيار يمنع استمرار الاستعلام القديم في الخلفية.
private nonisolated func awaitDeductionWork<T: Sendable>(_ work: Task<T, Error>) async throws -> T {
    try await withTaskCancellationHandler {
        try await work.value
    } onCancel: {
        work.cancel()
    }
}

@ModelActor
actor EmployeeDeductionEngine {
    func search(_ query: String) throws -> [DeductionPerson] {
        try Task.checkCancellation()
        let tokens = ArabicText.normalize(ArabicText.cleanQuery(query)).split(separator: " ").map(String.init)
        guard let first = tokens.first, tokens.joined().count >= 2 else { return [] }
        let second = tokens.count > 1 ? tokens[1] : first
        let third = tokens.count > 2 ? tokens[2] : first
        var employees = FetchDescriptor<Employee>(predicate: #Predicate { $0.matchKey.contains(first) && $0.matchKey.contains(second) && $0.matchKey.contains(third) })
        employees.fetchLimit = 300
        employees.propertiesToFetch = [\.name, \.matchKey, \.rank, \.workplace, \.month]
        var records = FetchDescriptor<Deduction>(predicate: #Predicate { $0.matchKey.contains(first) && $0.matchKey.contains(second) && $0.matchKey.contains(third) })
        records.fetchLimit = 300
        records.propertiesToFetch = [\.employeeName, \.matchKey, \.rank]
        var found: [String: DeductionPerson] = [:]
        for employee in try modelContext.fetch(employees).filter({ e in tokens.allSatisfy { e.matchKey.contains($0) } }).sorted(by: { MonthName.sortKey($0.month) > MonthName.sortKey($1.month) }) {
            try Task.checkCancellation()
            if found[employee.matchKey] == nil {
                found[employee.matchKey] = DeductionPerson(key: employee.matchKey, name: employee.name, detail: [employee.rank, employee.workplace].filter { !$0.isEmpty }.joined(separator: " · "))
            }
        }
        for row in try modelContext.fetch(records) where tokens.allSatisfy({ row.matchKey.contains($0) }) && found[row.matchKey] == nil {
            try Task.checkCancellation()
            found[row.matchKey] = DeductionPerson(key: row.matchKey, name: row.employeeName, detail: row.rank)
        }
        return found.values.sorted { $0.name < $1.name }.prefix(100).map { $0 }
    }

    func entities(person: DeductionPerson) throws -> [String] {
        try Task.checkCancellation()
        let key = person.key
        var d = FetchDescriptor<Deduction>(predicate: #Predicate { $0.matchKey == key })
        d.propertiesToFetch = [\.title]
        let records = try modelContext.fetch(d)
        try Task.checkCancellation()
        return Set(records.map(\.title).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).sorted()
    }

    /// نطاق الاختيار من قيود الشخص والجهة فقط، بما فيها الحالات النصية.
    func availableMonths(person: DeductionPerson, entity: String) throws -> DeductionPeriodOptions {
        try Task.checkCancellation()
        let key = person.key, title = entity
        var d = FetchDescriptor<Deduction>(predicate: #Predicate { $0.matchKey == key && $0.title == title })
        d.propertiesToFetch = [\.month, \.note, \.amount]
        var names = Set<String>()
        var amountMonths: [String?: [Double: Set<String>]] = [:]
        var monthsByReference: [String: Set<String>] = [:]
        var references: [String: DeductionCaseReference] = [:]
        for record in try modelContext.fetch(d) {
            try Task.checkCancellation()
            names.insert(record.month)
            let ref = DeductionCaseReference(note: record.note, amount: record.amount)
            if let value = record.amount, value.isFinite, value >= 0,
               DeductionStatus.read(record.note, amount: value) == nil {
                amountMonths[nil, default: [:]][value, default: []].insert(record.month)
                if let ref { amountMonths[ref.id, default: [:]][value, default: []].insert(record.month) }
            }
            if let ref {
                monthsByReference[ref.id, default: []].insert(record.month)
                if references[ref.id].map({ ref.title < $0.title }) ?? true { references[ref.id] = ref }
            }
        }
        func periods(_ names: Set<String>) -> DeductionAvailableMonths {
            let keys = names.map(MonthName.sortKey)
            let valid = keys.filter { (190001...220012).contains($0) && (1...12).contains($0 % 100) }
            return DeductionAvailableMonths(keys: Set(valid).sorted(), unrecognizedCount: keys.count - valid.count)
        }
        return DeductionPeriodOptions(all: periods(names), references: references.values.sorted {
            ArabicText.alphabeticalOrder($0.title, $1.title) == .orderedAscending
        }, byReference: monthsByReference.mapValues(periods),
           byAmount: amountMonths.mapValues { $0.mapValues(periods) })
    }

    func statement(person: DeductionPerson, entity: String, from: Int, to: Int,
                   reference: DeductionCaseReference? = nil, amount selectedAmount: Double? = nil) throws -> EmployeeDeductionStatement {
        try Task.checkCancellation()
        let span = try DeductionCalendar.span(from: from, to: to)
        let key = person.key
        var ed = FetchDescriptor<Employee>(predicate: #Predicate { $0.matchKey == key })
        ed.propertiesToFetch = [\.month, \.rank, \.workplace, \.detailsData]
        let employees = try modelContext.fetch(ed)
        let ranged = employees.filter { let k = MonthName.sortKey($0.month); return k >= from && k <= to }
            .sorted { MonthName.sortKey($0.month) > MonthName.sortKey($1.month) }
        let check = ProfileIdentity(pay: ranged.map { ($0.month, $0.details["الرقم الموحد"] ?? "") })
        if !check.duplicates.isEmpty {
            throw EmployeeDeductionError.identityConflict(check.notes.joined(separator: "\n") + tr("\nاختر فترة بلا تعارض.", "\nChoose a non-conflicting period."))
        }
        let latest = ranged.first
        let allMonths = try modelContext.fetch(FetchDescriptor<PayrollMonth>())
        var monthMap: [Int: PayrollMonth] = [:]
        for m in allMonths where m.sortKey >= from && m.sortKey <= to {
            if monthMap[m.sortKey] != nil { throw EmployeeDeductionError.ambiguousMonth }
            monthMap[m.sortKey] = m
        }
        let title = entity
        var dd = FetchDescriptor<Deduction>(predicate: #Predicate { $0.matchKey == key && $0.title == title })
        dd.propertiesToFetch = [\.month, \.amount, \.note, \.rank]
        var totals: [String: Double] = [:]
        var statuses: [String: Set<String>] = [:]
        var hasUnrecognizedMonths = false
        var references = Set<String>()
        var deductionRank = ""
        var latestRankDate = 0
        for d in try modelContext.fetch(dd) {
            try Task.checkCancellation()
            let rowReference = DeductionCaseReference(note: d.note, amount: d.amount)
            if let reference, rowReference?.id != reference.id { continue }
            if let selectedAmount, d.amount != selectedAmount { continue }
            let date = MonthName.sortKey(d.month)
            if date == 0 { hasUnrecognizedMonths = true; continue }
            guard date >= from && date <= to else { continue }
            if date >= latestRankDate && !d.rank.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                deductionRank = d.rank; latestRankDate = date
            }
            if let rowReference { references.insert(reference?.title ?? rowReference.title) }
            if let status = DeductionStatus.read(d.note, amount: d.amount) {
                statuses[d.month, default: []].insert(status)
                continue
            }
            guard let amount = d.amount, amount.isFinite, amount >= 0 else { throw EmployeeDeductionError.invalidAmount }
            totals[d.month, default: 0] += amount
            guard totals[d.month]!.isFinite else { throw EmployeeDeductionError.invalidAmount }
        }
        var rows: [DeductionPeriodRow] = []
        for (year, month) in span {
            try Task.checkCancellation()
            let key = year * 100 + month
            guard let source = monthMap[key], source.deductionCount > 0 else {
                rows.append(DeductionPeriodRow(year: year, month: month, state: .unavailable))
                continue
            }
            let name = source.name
            let count = try modelContext.fetchCount(FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == name }))
            if count != source.deductionCount { rows.append(DeductionPeriodRow(year: year, month: month, state: .unavailable)) }
            else if let names = statuses[name], !names.isEmpty {
                rows.append(DeductionPeriodRow(year: year, month: month, state: .status(totals[name], names.sorted())))
            }
            else if let total = totals[name] { rows.append(DeductionPeriodRow(year: year, month: month, state: .amount(total))) }
            else { rows.append(DeductionPeriodRow(year: year, month: month, state: .none)) }
        }
        let statement = EmployeeDeductionStatement(person: person, rank: (latest?.rank.isEmpty == false ? latest!.rank : deductionRank), workplace: latest?.workplace ?? "", entity: entity, rows: rows, hasUnrecognizedMonths: hasUnrecognizedMonths, references: references.sorted(), selectedAmount: selectedAmount)
        guard statement.total.isFinite else { throw EmployeeDeductionError.invalidAmount }
        return statement
    }
}

struct EmployeeDeductionsView: View {
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse)]) private var months: [PayrollMonth]
    @State private var person: DeductionPerson?
    @State private var entities: [String] = []
    @State private var entity = ""
    @State private var options: DeductionPeriodOptions?
    @State private var selectedReference: DeductionCaseReference?
    @State private var selectedAmount: Double?
    private var amountPeriods: [Double: DeductionAvailableMonths] {
        options?.byAmount[selectedReference?.id] ?? [:]
    }
    private var periods: DeductionAvailableMonths? {
        if let selectedAmount { return amountPeriods[selectedAmount] }
        if let selectedReference { return options?.byReference[selectedReference.id] }
        return options?.all
    }
    private var availableMonths: [Int] { periods?.keys ?? [] }
    private var unrecognizedMonths: Int { periods?.unrecognizedCount ?? 0 }
    @State private var fromMonth = 0
    @State private var toMonth = 0
    @State private var loadedPeriodKey = ""
    @State private var periodError: String?
    @State private var entityError: String?
    @State private var loadingPeriods = false
    @State private var showingSearch = false
    @State private var report: EmployeeDeductionStatement?
    @State private var reportKey = ""
    @State private var error: String?
    @State private var loading = false
    @State private var pdf: StatementPDF?
    @State private var generating = false

    // One in-memory selection, never persisted or reused across employees or source revisions.
    private struct LastPeriod {
        let scope: String
        let reference: String?
        let amount: Double?
        let start, end: Int
    }
    @MainActor private static var lastPeriod: LastPeriod?
    @State private var pendingReference: DeductionCaseReference?

    init(initialPerson: DeductionPerson? = nil, initialEntity: String = "", initialReference: DeductionCaseReference? = nil) {
        _pendingReference = State(initialValue: initialReference)
        _entity = State(initialValue: initialEntity)
        _person = State(initialValue: initialPerson)
    }
    private var dataVersion: String { months.map { "\($0.name):\($0.importedAt.timeIntervalSince1970)" }.joined(separator: ",") }
    private var periodKey: String { "\(person?.key ?? "")|\(entity)|\(dataVersion)" }
    private var selectionKey: String { "\(periodKey)|\(loadedPeriodKey)|\(selectedReference?.id ?? "")|\(selectedAmount.map { String($0) } ?? "all")|\(fromMonth)|\(toMonth)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("بيانات الكشف", "Statement details")).font(.headline).foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    Button { showingSearch = true } label: {
                        selectionRow(tr("الموظف", "Employee"), person?.name ?? tr("اختر موظفاً", "Choose an employee"))
                    }
                    .accessibilityIdentifier("deductionSelectedPerson").personMenu(person?.name ?? "")
                    Divider()
                    CompactFilter(title: tr("جهة الاستقطاع", "Deduction entity"), values: entities, selection: $entity,
                                  reset: "", text: { $0 }) {
                        selectionRow(tr("جهة الاستقطاع", "Deduction entity"), entity.isEmpty ? tr("اختر الجهة", "Choose an entity") : entity)
                    }
                    .disabled(entities.isEmpty)
                    if loadedPeriodKey == periodKey, let options, !options.references.isEmpty {
                        Divider()
                        CompactFilter(title: tr("رقم الإضبارة", "Case reference"),
                                      values: [nil] + options.references.map { Optional($0) },
                                      selection: Binding(get: { selectedReference }, set: selectReference),
                                      reset: nil, text: { $0?.title ?? tr("كل الإضبارات", "All cases") }) {
                            selectionRow(tr("رقم الإضبارة", "Case reference"), selectedReference?.title ?? tr("كل الإضبارات", "All cases"))
                        }
                    }
                    if loadedPeriodKey == periodKey, options != nil {
                        Divider()
                        amountMenu
                    }
                }.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                if let entityError { Label(entityError, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                else if person != nil && entities.isEmpty {
                    Text(tr("لا توجد جهات استقطاع لهذا الموظف أو ما زال البحث جارياً.", "No deduction entities found for this employee, or search is still in progress.")).font(.caption).foregroundStyle(.secondary)
                }
                Text(tr("الفترة المطلوبة", "Date range")).font(.headline).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    periodPicker(tr("من شهر", "From"), isStart: true)
                    periodPicker(tr("إلى شهر", "To"), isStart: false)
                }
                if loadingPeriods { ProgressView(tr("جارٍ تحديد الأشهر المتوفرة…", "Finding available months…")).font(.caption) }
                else if let periodError { Label(periodError, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                else if !entity.isEmpty && loadedPeriodKey == periodKey && availableMonths.isEmpty {
                    Text(tr("لا توجد أشهر مفهومة لهذه الجهة.", "No recognizable months for this entity.")).font(.caption).foregroundStyle(.secondary)
                }
                if unrecognizedMonths > 0 && loadedPeriodKey == periodKey {
                    Label(tr("توجد أشهر بأسماء غير مفهومة لا تظهر في الاختيار؛ راجع أسماء الأشهر المستوردة.", "Some month names could not be recognized and are not selectable; check the imported months."), systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                if loading { ProgressView(tr("جارٍ إعداد الكشف…", "Preparing statement…")).frame(maxWidth: .infinity).padding() }
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.subheadline) }
                if let report, reportKey == selectionKey {
                    Text(tr("تُربط الاستقطاعات بالاسم؛ راجع الأسماء المتشابهة قبل اعتماد الكشف.", "Deductions are matched by name; check similar names before relying on the statement."))
                        .font(.caption).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(report.incomplete ? tr("مجموع القيود المتوفرة", "Total available entries") : tr("مجموع الاستقطاعات", "Total deductions")).font(.subheadline)
                        Text(Money.format(report.total)).amountMenu(report.total).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                        Text([report.entity, report.amountLabel].compactMap { $0 }.joined(separator: " · ")).font(.caption).opacity(0.8)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18).foregroundStyle(.white)
                        .background(Theme.salaryGradient, in: RoundedRectangle(cornerRadius: 18))
                    if report.incomplete {
                        Label(tr("بعض الأشهر غير مستوردة أو غير متحققة أو أسماؤها غير مفهومة؛ المجموع للقيود المتوفرة فقط.", "Some months are missing, unverified, or have unrecognized names; the total covers available entries only."), systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(tr("تفاصيل الأشهر", "Monthly details")).font(.headline).padding()
                        ForEach(report.rows) { row in
                            HStack {
                                Text(DeductionCalendar.label(row.year, row.month))
                                Spacer()
                                switch row.state {
                                case .amount(let amount): Text(value(row.state)).amountMenu(amount)
                                case .status(let amount, _): Text(value(row.state)).amountMenu(amount)
                                default: Text(value(row.state)).foregroundStyle(isUnavailable(row.state) ? Color.orange : Color.primary)
                                }
                            }.font(.subheadline).padding(.horizontal).padding(.vertical, 9)
                            Divider().padding(.horizontal)
                        }
                    }.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                    Button { Task { await preparePDF(report) } } label: {
                        HStack { if generating { ProgressView().tint(.white) }; Text(tr("معاينة الكشف ومشاركته", "Preview and share")) }
                            .font(.headline).frame(maxWidth: .infinity).padding(15)
                    }.buttonStyle(.borderedProminent).disabled(generating)
                }
            }.padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(tr("كشف الاستقطاعات", "Deduction statement"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingSearch) { DeductionPersonPicker { person = $0; entity = "" } }
        .fullScreenCover(item: $pdf) { StatementPreview(file: $0) }
        .task(id: "\(person?.key ?? "")|\(dataVersion)") {
            let previous = entity
            entities = []; entityError = nil
            guard let person else { return }
            do {
                let container = SharedModel.container
                let work = Task.detached(priority: .userInitiated) { try await EmployeeDeductionEngine(modelContainer: container).entities(person: person) }
                let names = try await awaitDeductionWork(work)
                guard !Task.isCancelled else { return }
                entities = names
                if names.contains(previous) { entity = previous }
                else { entity = names.count == 1 ? names[0] : "" }
            } catch { if !Task.isCancelled { entityError = error.localizedDescription } }
        }
        .task(id: periodKey) {
            options = nil; selectedReference = nil; selectedAmount = nil; fromMonth = 0; toMonth = 0
            loadedPeriodKey = ""; periodError = nil; loadingPeriods = false
            guard let person, !entity.isEmpty else { return }
            loadingPeriods = true
            let requested = periodKey, title = entity, container = SharedModel.container
            do {
                let work = Task.detached(priority: .userInitiated) {
                    try await EmployeeDeductionEngine(modelContainer: container).availableMonths(person: person, entity: title)
                }
                let result = try await awaitDeductionWork(work)
                guard !Task.isCancelled, requested == periodKey else { return }
                options = result
                let previous = Self.lastPeriod
                if pendingReference == nil, let previous, previous.scope == requested,
                   previous.reference == nil || result.references.contains(where: { $0.id == previous.reference }) {
                    selectReference(result.references.first { $0.id == previous.reference })
                    if let amount = previous.amount, amountPeriods[amount] != nil { selectAmount(amount) }
                    if ReportFilterMemory.validPeriod(previous.start, previous.end, in: availableMonths) {
                        fromMonth = previous.start
                        toMonth = previous.end
                    }
                } else { selectReference(result.references.first { $0.id == pendingReference?.id }) }
                pendingReference = nil
                loadedPeriodKey = requested
            } catch {
                guard !Task.isCancelled, requested == periodKey else { return }
                periodError = error.localizedDescription
            }
            loadingPeriods = false
        }
        .onChange(of: selectionKey) { _, _ in
            if loadedPeriodKey == periodKey, fromMonth > 0, toMonth >= fromMonth {
                Self.lastPeriod = LastPeriod(scope: periodKey, reference: selectedReference?.id, amount: selectedAmount,
                                             start: fromMonth, end: toMonth)
            }
        }
        .task(id: selectionKey) {
            report = nil; error = nil; loading = false
            guard let person, !entity.isEmpty, loadedPeriodKey == periodKey,
                  availableMonths.contains(fromMonth), availableMonths.contains(toMonth) else { return }
            loading = true
            let title = entity, from = fromMonth, to = toMonth, reference = selectedReference, amount = selectedAmount, requested = selectionKey
            do {
                let container = SharedModel.container
                let work = Task.detached(priority: .userInitiated) { try await EmployeeDeductionEngine(modelContainer: container).statement(person: person, entity: title, from: from, to: to, reference: reference, amount: amount) }
                let result = try await awaitDeductionWork(work)
                guard !Task.isCancelled, requested == selectionKey else { return }
                reportKey = requested
                report = result
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    private func selectReference(_ reference: DeductionCaseReference?) {
        selectedReference = reference
        selectAmount(nil)
    }

    private var amountMenu: some View {
        let all = tr("كل المبالغ", "All amounts")
        return CompactFilter(title: tr("مبلغ الاستقطاع", "Deduction amount"),
                             values: [nil] + amountPeriods.keys.sorted().map { Optional($0) },
                             selection: Binding(get: { selectedAmount }, set: selectAmount), reset: nil,
                             text: { $0.map(EmployeeDeductionStatement.amountText) ?? all }) {
            selectionRow(tr("مبلغ الاستقطاع", "Deduction amount"), selectedAmount.map(EmployeeDeductionStatement.amountText) ?? all)
        }.disabled(amountPeriods.isEmpty)
    }

    private func selectAmount(_ amount: Double?) {
        selectedAmount = amount
        fromMonth = availableMonths.first ?? 0
        toMonth = availableMonths.last ?? 0
    }

    private func selectionRow(_ label: String, _ value: String) -> some View {
        HStack { VStack(alignment: .leading, spacing: 4) { Text(label).font(.caption).foregroundStyle(.secondary); Text(value).foregroundStyle(.primary) }; Spacer(); Image(systemName: "chevron.forward").foregroundStyle(.tertiary) }.padding(16).contentShape(Rectangle())
    }
    private func periodPicker(_ title: String, isStart: Bool) -> some View {
        let selected = isStart ? fromMonth : toMonth
        let period = Binding<Int>(get: { selected }, set: { key in
            if isStart { fromMonth = key; if toMonth < key { toMonth = key } }
            else { toMonth = key; if fromMonth > key { fromMonth = key } }
        })
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            CompactFilter(title: title, values: availableMonths, selection: period,
                          reset: (isStart ? availableMonths.first : availableMonths.last) ?? 0,
                          text: { DeductionCalendar.label($0 / 100, $0 % 100) }) {
                HStack {
                    Text(selected == 0 ? tr("اختر الجهة أولاً", "Choose an entity first") : DeductionCalendar.label(selected / 100, selected % 100)).lineLimit(1).minimumScaleFactor(0.65)
                    Image(systemName: "chevron.down")
                }.foregroundStyle(.primary)
            }.disabled(availableMonths.isEmpty || loadedPeriodKey != periodKey)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
    private func isUnavailable(_ state: DeductionPeriodRow.State) -> Bool { if case .unavailable = state { return true }; return false }
    private func value(_ state: DeductionPeriodRow.State) -> String {
        switch state {
        case .amount(let amount): return Money.format(amount)
        case .status(let amount, let names): return ([amount.map { Money.format($0) }].compactMap { $0 } + names).joined(separator: " · ")
        case .none: return tr("لا يوجد", "None")
        case .unavailable: return tr("غير متحقق", "Unverified")
        }
    }
    private func preparePDF(_ report: EmployeeDeductionStatement) async {
        generating = true; defer { generating = false }
        let requested = selectionKey
        do {
            let logo = UIImage(named: "HomeLogo")?.pngData()
            let url = try await EmployeeDeductionPDF.make(report, logo: logo)
            guard requested == selectionKey else { return }
            pdf = StatementPDF(url: url, excel: {
                try await ReportFiles.table(name: "كشف استقطاعات - " + report.person.name, format: .excel, employeeStatement: true) { report.workbookSheet() }
            })
        } catch { self.error = error.localizedDescription }
    }
}

struct DeductionPersonPicker: View {
    let select: (DeductionPerson) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var people: [DeductionPerson] = []
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List {
                Text(tr("اكتب اسم الموظف بوضوح لتضييق النتائج.", "Enter more of the employee's name to narrow the results.")).font(.caption).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
                ForEach(people) { person in
                    Button { select(person); dismiss() } label: {
                        VStack(alignment: .leading) { Text(person.name).foregroundStyle(.primary); if !person.detail.isEmpty { Text(person.detail).font(.caption).foregroundStyle(.secondary) } }
                    }.personMenu(person.name)
                }
                if query.count >= 2 && people.isEmpty && error == nil { Text(tr("لا توجد نتائج", "No results")).foregroundStyle(.secondary) }
            }
            .searchable(text: $query, prompt: tr("اسم الموظف", "Employee name"))
            .navigationTitle(tr("اختيار الموظف", "Choose employee"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() } } }
            .task(id: query) {
                people = []; error = nil
                guard query.count >= 2 else { return }
                do {
                    try await Task.sleep(for: .milliseconds(250))
                    let text = query, container = SharedModel.container
                    let work = Task.detached(priority: .userInitiated) { try await EmployeeDeductionEngine(modelContainer: container).search(text) }
                    let result = try await awaitDeductionWork(work)
                    guard !Task.isCancelled else { return }; people = result
                } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            }
        }.environment(\.layoutDirection, AppSettings.isEnglish ? .leftToRight : .rightToLeft)
    }
}

struct StatementPDF: Identifiable {
    let id = UUID()
    let url: URL
    var excel: (() async throws -> URL)? = nil
}
struct StatementPreview: View {
    let file: StatementPDF
    var contractShares: Binding<Bool>? = nil
    var refundWorkplace: Binding<Bool>? = nil
    var editTemplate: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            PDFPreview(url: file.url)
                .safeAreaInset(edge:.top,spacing:0) {
                    if let refundWorkplace {
                        Toggle(tr("محل العمل بدل المصرف", "Workplace instead of bank"), isOn: refundWorkplace)
                            .padding(.horizontal).padding(.vertical,6).background(.regularMaterial)
                    }
                    if let contractShares {
                        Toggle("تفصيل ٥٪ و١٢٪",isOn:contractShares)
                            .padding(.horizontal).padding(.vertical,6).background(.regularMaterial)
                    }
                }
                .navigationTitle(tr("معاينة الكشف", "Statement preview")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("إغلاق", "Close")) { dismiss() } }
                    if let editTemplate {
                        ToolbarItem(placement: .primaryAction) {
                            Button(tr("تعديل القالب", "Edit template"), systemImage: "pencil", action: editTemplate)
                        }
                    }
                    if UIDevice.current.userInterfaceIdiom == .phone {
                        ToolbarItem(placement: .primaryAction) { PrintPreviewButton(url: file.url) }
                    }
                    if UIDevice.current.userInterfaceIdiom == .pad {
                        ToolbarItemGroup(placement: .primaryAction) {
                            Button(tr("طباعة", "Print"), systemImage: "printer") {
                                guard let view = FilePicker.topController()?.view else { return }
                                let printer = UIPrintInteractionController.shared
                                printer.printingItem = file.url
                                printer.present(from: CGRect(x: view.bounds.midX, y: view.safeAreaInsets.top, width: 1, height: 1),
                                                in: view, animated: true)
                            }
                            Button(tr("حفظ PDF", "Save PDF"), systemImage: "square.and.arrow.down") {
                                Task { _ = await FilePicker.exportFile(file.url) }
                            }
                        }
                    }
                    ToolbarItem(placement: .primaryAction) { ReportFileShareMenu(pdf: { file.url }, excel: file.excel) }
                }
        }.environment(\.layoutDirection, AppSettings.isEnglish ? .leftToRight : .rightToLeft)
    }
}

extension EmployeeDeductionStatement {
    nonisolated func workbookSheet() -> ReportSheet {
        if let info = contractInfo {
            let years = Set(rows.map(\.year)).sorted()
            let fields = years.flatMap { year in info.parts.map { (year,$0) } }
            let columns = ["الشهر"] + fields.map { info.heading($0.0,$0.1) }
            let included = Set(rows.map(\.id))
            var lines = (DeductionCalendar.months + ["مجموع السنة","الأشهر المعتمدة","إجمالي المسدّد ١٧٪"]).map {
                [$0] + Array(repeating:"",count:fields.count)
            }
            var numbers = [Int:[Double?]]()
            for (i,field) in fields.enumerated() {
                let (year,part) = field
                var values = [Double?](repeating:nil,count:lines.count)
                for month in 1...12 {
                    let key = year * 100 + month
                    guard included.contains(key) else { continue }
                    if let amount = info.value(key,part) {
                        values[month-1] = NSDecimalNumber(decimal:amount).doubleValue
                    } else {
                        lines[month-1][i+1] = info.amounts[key] == nil ? "—" : "غير متوفر"
                    }
                }
                if let sum = info.subtotal(year,part) { values[12] = NSDecimalNumber(decimal:sum).doubleValue }
                else { lines[12][i+1] = "غير متوفر" }
                if i == 0 {
                    values[13] = Double(info.amounts.count)
                    values[14] = info.total()
                }
                numbers[i+1] = values
            }
            let details = [person.name,rank,workplace,info.period,"أول راتب " + info.first,"آخر راتب " + info.last]
            var report = ReportSheet(header:details.joined(separator:" · "),title:"كشف تسديدات ضمان العقود ١٧٪",
                columns:columns.map { .init(title:$0,width:24,kind:.text) },rows:lines,
                amounts:Array(repeating:0,count:lines.count),showTotal:false)
            if info.five != nil {
                report.comparisonYears = years
                report.auditLayout = true
                report.workbookMergedRanges = ["B18:C18","B19:C19"]
            }
            report.workbookNumbers = numbers
            return report
        }
        let columns: [ReportSheet.Column] = [
            .init(title: "السنة", width: 12, kind: .text), .init(title: "الشهر", width: 20, kind: .text),
            .init(title: "المبلغ", width: 18, kind: .text), .init(title: "الحالة", width: 34, kind: .text)
        ]
        var lines: [[String]] = [], values: [Double?] = []
        for row in rows {
            let amount: Double?, status: String
            switch row.state {
            case .amount(let value): amount = value; status = ""
            case .status(let value, let names): amount = value; status = names.joined(separator: " / ")
            case .none: amount = nil; status = "لا يوجد"
            case .unavailable: amount = nil; status = "غير متحقق"
            }
            lines.append([String(row.year), DeductionCalendar.months[row.month - 1], "", status])
            values.append(amount)
        }
        lines.append(["", "المجموع", "", incomplete ? "البيانات غير مكتملة" : ""])
        values.append(total)
        let info = [rank, person.name, workplace, entity] + references + [amountLabel].compactMap { $0 }
        var report = ReportSheet(header: info.filter { !$0.isEmpty }.joined(separator: " · "), title: "كشف استقطاعات",
                                 columns: columns, rows: lines, amounts: Array(repeating: 0, count: lines.count), showTotal: false, deductionList: true)
        report.workbookNumbers = [2: values]
        return report
    }
}

/// كشف أفقي حتى أربع سنوات في الصفحة مع بيان المراجع والمجاميع.
nonisolated enum EmployeeDeductionPDF {
    static func make(_ statement: EmployeeDeductionStatement, logo: Data?) async throws -> URL {
        try await PDFWork.run {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("deduction-statement-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(statement.contractInfo == nil ? "كشف استقطاعات موظف.pdf" : "كشف تسديدات ضمان العقود.pdf")
            do {
                try write(statement, logo: logo, url: url)
                try PDFDecor.apply(to: url, footer: statement.contractInfo == nil ? "كشف الاستقطاعات" : "ضمان العقود")
                return url
            } catch {
                try? FileManager.default.removeItem(at: dir)
                throw error
            }
        }
    }

    private static func write(_ statement: EmployeeDeductionStatement, logo: Data?, url: URL) throws {
        let page = CGRect(x: 0, y: 0, width: 842, height: 595)
        let margin: CGFloat = 22, width: CGFloat = 798
        let light = UIColor(red: 0.906, green: 0.933, blue: 0.925, alpha: 1)
        let totalFill = UIColor(red: 0.886, green: 0.925, blue: 0.906, alpha: 1)
        let border = UIColor(red: 0.322, green: 0.404, blue: 0.392, alpha: 1)
        let warning = UIColor(red: 0.47, green: 0.27, blue: 0.05, alpha: 1)
        let grouped = Dictionary(grouping: statement.rows, by: \.year)
        let years = grouped.keys.sorted()
        let detailed = statement.contractInfo?.five != nil
        guard !years.isEmpty else { throw EmployeeDeductionError.invalidRange }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal; formatter.locale = Locale(identifier: "en_US"); formatter.maximumFractionDigits = statement.contractInfo == nil ? 2 : 8
        func number(_ value: Double) -> String { formatter.string(from: NSNumber(value: value)) ?? String(value) }
        func fits(_ value: String, width: CGFloat, size: CGFloat) -> Bool {
            (value as NSString).size(withAttributes: [.font: ReportFont.bold(size)]).width <= width - 8
        }
        func fitSize(_ value: String, width: CGFloat, sizes: [CGFloat] = [11, 10, 9, 8, 7]) throws -> CGFloat {
            guard let size = sizes.first(where: { fits(value, width: width, size: $0) }) else { throw EmployeeDeductionError.textTooLong }
            return size
        }
        let details = statement.references + [statement.amountLabel].compactMap { $0 }
        let reference = details.isEmpty ? "—" : details.joined(separator: " | ")
        // لا نختصر رقم الإضبارة أو نرسمه فوق الجدول عند كثرة المراجع.
        let referenceFont = ReportFont.bold(9)
        let referenceBox = (reference as NSString).boundingRect(with: CGSize(width: width * 0.51 - 8, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: referenceFont], context: nil)
        let referenceHeight = max(29, ceil(referenceBox.height + 8))
        guard referenceHeight <= 65 else { throw EmployeeDeductionError.textTooLong }
        _ = try fitSize(statement.person.name, width: width * 0.74, sizes: [12, 11, 10, 9, 8])
        _ = try fitSize(statement.rank.isEmpty ? "—" : statement.rank, width: width * 0.25)
        _ = try fitSize("جهة الاستقطاع: " + statement.entity, width: width * 0.5)
        let monthWidth = width * 0.17
        var perPage = 4
        if let info = statement.contractInfo, detailed {
            var longest = CGFloat.zero
            for year in years {
                for part in info.parts {
                    var amounts = (1...12).compactMap { info.value(year * 100 + $0,part) }
                    if let total = info.subtotal(year,part) { amounts.append(total) }
                    for value in amounts {
                        let string = number(NSDecimalNumber(decimal:value).doubleValue) as NSString
                        longest = max(longest,string.size(withAttributes:[.font:ReportFont.bold(12)]).width)
                    }
                }
            }
            perPage = max(1,min(4,Int((width - monthWidth) / (2 * (longest + 8)))))
        }
        let pages = stride(from:0,to:years.count,by:perPage).map { Array(years[$0..<min($0 + perPage,years.count)]) }
        let valueWidth = (width - monthWidth) / CGFloat(min(perPage, years.count))
        func statusText(_ value: Double?, _ names: [String]) -> String {
            ([value.map(number)].compactMap { $0 } + names).joined(separator: " / ")
        }
        for month in DeductionCalendar.months { _ = try fitSize(month, width: monthWidth, sizes: [12]) }
        for row in statement.rows {
            if case .amount(let amount) = row.state { _ = try fitSize(number(amount), width: valueWidth, sizes: [12]) }
        }
        func total(_ rows: [DeductionPeriodRow]) -> Double {
            if let info = statement.contractInfo, let year = rows.first?.year { return info.total(year:year) }
            return rows.reduce(0) { result, row in
                if case .amount(let value) = row.state { return result + value }
                if case .status(let value, _) = row.state { return result + (value ?? 0) }
                return result
            }
        }
        for year in years { _ = try fitSize(number(total(grouped[year, default: []])), width: valueWidth, sizes: [12]) }
        _ = try fitSize(number(statement.total), width: width / 2, sizes: [13, 12, 11, 10, 9])
        let count = statement.rows.filter { row in
            if case .amount = row.state { return true }
            if case .status(let value, _) = row.state { return value != nil }
            return false
        }.count
        let headingHeight: CGFloat = detailed ? 42 : 21, sumHeight: CGFloat = 21
        let top: CGFloat = statement.contractInfo == nil ? 99 + referenceHeight + 12 : 147
        let statusFont = ReportFont.bold(12)
        let monthHeights = try pages.map { pageYears in
            let available = (width - monthWidth) / CGFloat(pageYears.count) - 8
            var heights = Array(repeating: CGFloat(19), count: 12)
            for year in pageYears {
                for row in grouped[year, default: []] {
                    guard case .status(let amount, let names) = row.state else { continue }
                    let content = NSAttributedString(string: statusText(amount, names), attributes: [
                        .font: statusFont, NSAttributedString.Key(kCTParagraphStyleAttributeName as String): PDFText.rtl
                    ])
                    let setter = CTTypesetterCreateWithAttributedString(content)
                    var start = 0, lines = 0
                    while start < content.length {
                        start += max(1, CTTypesetterSuggestLineBreak(setter, start, Double(available)))
                        lines += 1
                    }
                    heights[row.month - 1] = max(heights[row.month - 1], ceil(CGFloat(lines) * statusFont.lineHeight) + 2)
                }
            }
            let tail: CGFloat = pageYears.last == years.last ? 76 : 0
            guard top + headingHeight + heights.reduce(0, +) + sumHeight + tail <= page.height - 30 else {
                throw EmployeeDeductionError.textTooLong
            }
            return heights
        }
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        try renderer.writePDF(to: url) { context in
            for (pageIndex, pageYears) in pages.enumerated() { autoreleasepool {
                context.beginPage()
                let cg = context.cgContext
                func text(_ value: String, _ rect: CGRect, size: CGFloat = 10, bold: Bool = true, color: UIColor = .black, wrap: Bool = false) {
                    PDFText.draw(value, in: rect.insetBy(dx: 4, dy: 0), font: bold ? ReportFont.bold(size) : ReportFont.regular(size), color: color, align: .center, wrap: wrap)
                }
                func cell(_ rect: CGRect, fill: UIColor? = nil) {
                    if let fill { cg.setFillColor(fill.cgColor); cg.fill(rect) }
                    cg.setStrokeColor(border.cgColor); cg.setLineWidth(0.65); cg.stroke(rect)
                }
                let header = CGRect(x: margin, y: 18, width: width, height: 31)
                cg.setStrokeColor(border.cgColor); cg.setLineWidth(1.3)
                cg.move(to: CGPoint(x: header.minX, y: header.maxY)); cg.addLine(to: CGPoint(x: header.maxX, y: header.maxY)); cg.strokePath()
                text("قيادة شرطة محافظة الأنبار / قسم الحسابات", CGRect(x: header.midX, y: header.minY, width: width / 2, height: header.height), size: 10)
                text(statement.contractInfo == nil ? "كشف استقطاعات" : "كشف تسديدات ضمان العقود ١٧٪", CGRect(x: margin, y: header.minY, width: width / 2, height: header.height), size: 14)
                let labelWidth = width * 0.25
                func info(_ label: String, _ value: String, y: CGFloat, x: CGFloat, w: CGFloat, valueSize: CGFloat = 10) {
                    let labelRect = CGRect(x: x + w - labelWidth / 2, y: y, width: labelWidth / 2, height: 25)
                    let valueRect = CGRect(x: x, y: y, width: w - labelWidth / 2, height: 25)
                    cell(labelRect, fill: light); cell(valueRect)
                    text(label, labelRect, size: 9); text(value, valueRect, size: valueSize)
                }
                if let details = statement.contractInfo {
                    let pairs = [("الاسم الكامل",statement.person.name),("الرتبة",statement.rank),
                                 ("محل العمل",statement.workplace),("فترة الكشف",details.period),
                                 ("أول راتب",details.first),("آخر راتب",details.last)]
                    for (i,pair) in pairs.enumerated() {
                        let size = (try? fitSize(pair.1,width:width * 0.375)) ?? 7
                        info(pair.0,pair.1,y:49 + CGFloat(i/2)*25,x:margin + (i%2 == 0 ? width/2 : 0),w:width/2,valueSize:size)
                    }
                    text("التسديدات الشهرية المعتمدة · المبالغ بالدينار العراقي",CGRect(x:margin,y:124,width:width,height:23),size:10)
                } else {
                    info("الاسم الكامل", statement.person.name, y: 49, x: margin, w: width, valueSize: (try? fitSize(statement.person.name, width: width * 0.74, sizes: [12, 11, 10, 9, 8])) ?? 8)
                    info("الرتبة", statement.rank.isEmpty ? "—" : statement.rank, y: 74, x: margin + width * 0.5, w: width * 0.5, valueSize: (try? fitSize(statement.rank.isEmpty ? "—" : statement.rank, width: width * 0.25)) ?? 7)
                    let entityRect = CGRect(x: margin, y: 74, width: width * 0.5, height: 25)
                    cell(entityRect, fill: .white); text("جهة الاستقطاع: " + statement.entity, entityRect, size: (try? fitSize("جهة الاستقطاع: " + statement.entity, width: entityRect.width)) ?? 7)
                    let refY: CGFloat = 99
                    let refRect = CGRect(x: margin, y: refY, width: width * 0.51, height: referenceHeight)
                    let refLabel = CGRect(x: refRect.maxX, y: refY, width: width * 0.16, height: referenceHeight)
                    let countRect = CGRect(x: refLabel.maxX, y: refY, width: width * 0.19, height: referenceHeight)
                    let countLabel = CGRect(x: countRect.maxX, y: refY, width: width * 0.14, height: referenceHeight)
                    cell(refRect, fill: .white); cell(refLabel, fill: light); cell(countRect, fill: .white); cell(countLabel, fill: light)
                    text(reference, refRect, size: 9, wrap: true); text(statement.references.isEmpty && statement.selectedAmount != nil ? "التصفية" : "رقم وتاريخ الإضبارة", refLabel, size: 8)
                    text(String(count), countRect, size: 13); text("عدد الأشهر", countLabel, size: 8)
                }
                let heights = monthHeights[pageIndex]
                var monthTops = [top + headingHeight]
                for height in heights { monthTops.append(monthTops[monthTops.count - 1] + height) }
                let monthX = page.width - margin - monthWidth
                let parts = statement.contractInfo?.parts ?? [.combined]
                let fields = pageYears.flatMap { year in parts.map { (year,$0) } }
                let columnWidth = (width - monthWidth) / CGFloat(fields.count)
                func monthCell(_ label: String, y: CGFloat, height: CGFloat, fill: UIColor) {
                    let rect = CGRect(x: monthX, y: y, width: monthWidth, height: height)
                    cell(rect, fill: fill)
                    text(label, rect, size: 12)
                }
                monthCell("الشهر", y: top, height: headingHeight, fill: light)
                for month in 1...12 {
                    monthCell(DeductionCalendar.months[month - 1], y: monthTops[month - 1], height: heights[month - 1], fill: light)
                }
                let sumY = monthTops[12]
                monthCell("مجموع السنة", y: sumY, height: sumHeight, fill: totalFill)
                for (column, field) in fields.enumerated() {
                    let (year,part) = field
                    let x = monthX - columnWidth * CGFloat(column + 1)
                    if detailed && part == .employee {
                        let band = CGRect(x:x-columnWidth,y:top,width:columnWidth*2,height:21)
                        cell(band,fill:light)
                        text(String(year),band,size:12)
                    }
                    let amountHeader = CGRect(x:x,y:top+headingHeight-21,width:columnWidth,height:21)
                    cell(amountHeader, fill: light)
                    text(statement.contractInfo?.heading(year,part) ?? String(year), amountHeader, size: 12)
                    let rows = grouped[year, default: []]
                    for month in 1...12 {
                        let y = monthTops[month - 1]
                        let vr = CGRect(x: x, y: y, width: columnWidth, height: heights[month - 1])
                        cell(vr, fill: .white)
                        guard let row = rows.first(where: { $0.month == month }) else { continue }
                        if let info = statement.contractInfo, case .amount = row.state {
                            let amount = info.value(row.id,part).map { number(NSDecimalNumber(decimal:$0).doubleValue) }
                            text(amount ?? "غير متوفر",vr,size:12)
                            continue
                        }
                        switch row.state {
                        case .amount(let value): text(number(value), vr, size: 12)
                        case .none: text("—", vr, size: 12)
                        case .unavailable: text("غير متحقق", vr, size: 12, color: warning)
                        case .status(let value, let names):
                            text(statusText(value, names), vr, size: 12, wrap: true)
                        }
                    }
                    let amountCell = CGRect(x: x, y: sumY, width: columnWidth, height: sumHeight)
                    cell(amountCell, fill: totalFill)
                    if let info = statement.contractInfo {
                        let sum = info.subtotal(year,part).map { number(NSDecimalNumber(decimal:$0).doubleValue) }
                        text(sum ?? "غير متوفر",amountCell,size:12)
                    } else { text(number(total(rows)), amountCell, size: 12) }
                }
                if pageIndex == pages.count - 1 {
                    let y = monthTops[12] + sumHeight + 7
                    let totalRect = CGRect(x: margin, y: y, width: width, height: 28)
                    cell(totalRect, fill: totalFill)
                    cg.move(to: CGPoint(x: totalRect.midX, y: y)); cg.addLine(to: CGPoint(x: totalRect.midX, y: totalRect.maxY)); cg.strokePath()
                    let summary = statement.contractInfo == nil ? (statement.incomplete ? "مجموع القيود المتوفرة" : "المجموع الكلي للاستقطاعات") : "إجمالي المسدّد ١٧٪ · الأشهر المعتمدة " + String(count)
                    if statement.contractInfo != nil {
                        text("علامة (—) تعني عدم وجود تسديد معتمد، والخانة الفارغة خارج فترة الكشف.", CGRect(x:margin,y:y+29,width:width,height:18),size:9)
                    }
                    text(summary, CGRect(x: totalRect.midX, y: y, width: width / 2, height: 28), size: 11)
                    text(number(statement.total), CGRect(x: margin, y: y, width: width / 2, height: 28), size: (try? fitSize(number(statement.total), width: width / 2, sizes: [13, 12, 11, 10, 9])) ?? 9)
                    if statement.incomplete { text("توجد أشهر غير متحققة أو غير مفهومة؛ المجموع للقيود المتوفرة فقط.", CGRect(x: margin, y: y + 29, width: width, height: 18), size: 8, color: warning) }
                    text("التدقيق", CGRect(x: page.width - margin - 170, y: y + 51, width: 170, height: 18), size: 10)
                }
            } }
        }
    }
}
