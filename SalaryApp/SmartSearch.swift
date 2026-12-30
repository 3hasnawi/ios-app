import Foundation
import SwiftData

/// نتائج البحث العام: الأشخاص والجهات والحسابات والأشهر، من دون تحميل جداول البيانات في الواجهة.
struct SmartSearchResults {
    var people: [UnifiedPerson] = []
    var groups: [ReportGroup] = []
    var accounts: [SavedExecutionAccount] = []
    var months: [String] = []
    var books: [OfficialBook] = []
    var leave: [LeavePayment] = []
    var leaveError: String? = nil
    var trustError: String? = nil

    var isEmpty: Bool { people.isEmpty && groups.isEmpty && accounts.isEmpty && months.isEmpty && books.isEmpty && leave.isEmpty && leaveError == nil && trustError == nil }
}

/// يُحسب فهرس الجهات مرة لكل نسخة بيانات، بدلاً من جمع كل الاستقطاعات عند كل حرف.
@MainActor final class SmartGroupCatalog {
    static let shared = SmartGroupCatalog()
    private let catalog = MonthlyCalculationCache<String, [ReportGroup]>()

    func invalidate() { catalog.invalidate() }

    func groups(months: [String], signature: String, container: ModelContainer) async throws -> [ReportGroup] {
        try await catalog.value(for: signature) {
            let engine = ReportEngine(modelContainer: container)
            var result: [ReportGroup] = []
            for month in months {
                try Task.checkCancellation()
                result += try await engine.deductionGroups(month: month, byEntity: false)
            }
            return result
        }
    }
}

nonisolated struct SmartFieldHits: Sendable {
    var people: [UnifiedHit] = []
    var noteGroups: Set<String> = []
}

@ModelActor
actor SmartFieldSearch {
    func find(_ query: String, months: [String]) throws -> SmartFieldHits {
        let tokens = ArabicText.normalize(ArabicText.cleanQuery(query)).split(separator: " ").map(String.init)
        guard let first = tokens.first, !first.isEmpty else { return SmartFieldHits() }
        var result = SmartFieldHits()
        let numeric = ArabicText.latinDigits(query).contains(where: \.isNumber)
        // حقول العمل والرتبة والحالة: حد صغير يحافظ على سرعة الواجهة.
        if !numeric {
            var staffQuery = FetchDescriptor<StaffMember>(predicate: #Predicate {
                $0.workplace.contains(first) || $0.rank.contains(first) || $0.status.contains(first)
            })
            staffQuery.fetchLimit = 60
            staffQuery.propertiesToFetch = [\.name, \.nameKey, \.rank, \.workplace, \.status]
            for member in try modelContext.fetch(staffQuery) {
                try Task.checkCancellation()
                let haystack = ArabicText.normalize([member.workplace, member.rank, member.status].joined(separator: " "))
                guard tokens.allSatisfy({ haystack.contains($0) }) else { continue }
                result.people.append(UnifiedHit(key: ArabicText.matchKey(member.name), name: member.name,
                    subtitle: [member.rank, member.workplace].filter { !$0.isEmpty }.joined(separator: " · "),
                    employeeID: nil, staffID: member.persistentModelID, month: nil, netSalary: nil, staffStatus: member.status))
            }
            var payrollQuery = FetchDescriptor<Employee>(predicate: #Predicate {
                $0.workplace.contains(first) || $0.rank.contains(first)
            })
            payrollQuery.fetchLimit = 80
            payrollQuery.propertiesToFetch = [\.name, \.matchKey, \.month, \.rank, \.workplace, \.netSalary]
            let order = Dictionary(months.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            for employee in try modelContext.fetch(payrollQuery).sorted(by: { (order[$0.month] ?? .max) < (order[$1.month] ?? .max) }) {
                try Task.checkCancellation()
                let haystack = ArabicText.normalize([employee.workplace, employee.rank].joined(separator: " "))
                guard tokens.allSatisfy({ haystack.contains($0) }) else { continue }
                result.people.append(UnifiedHit(key: employee.matchKey, name: employee.name,
                    subtitle: [employee.rank, employee.workplace].filter { !$0.isEmpty }.joined(separator: " · "),
                    employeeID: employee.persistentModelID, staffID: nil, month: employee.month,
                    netSalary: employee.netSalary, staffStatus: nil))
            }
        }
        // الإضبارة والملاحظة والمبلغ تعيد الجهة، حتى مع اختلاف شكل الأرقام أو تأخر المطابقة في الدفعات.
        let digitQuery = ArabicText.latinDigits(first)
        let easternQuery = String(digitQuery.map { character -> Character in
            if let value = character.wholeNumberValue, (0...9).contains(value) { return Character(String(UnicodeScalar(0x0660 + value)!)) }
            return character
        })
        let wantedAmount = ArabicText.number(from: query) ?? -Double.greatestFiniteMagnitude
        let matcher = AutomaticSearchQuery(query)
        if matcher.digits == nil {
            // ابحث في مفتاح الاسم المفهرس حتى لو لم يبقَ لهذا المنتسب راتب في الشهرين المحفوظين.
            let firstKey = ArabicText.matchKey(first)
            var names = FetchDescriptor<Deduction>(predicate: #Predicate { $0.matchKey.contains(firstKey) })
            names.propertiesToFetch = [\.matchKey, \.employeeName, \.rank]
            names.fetchLimit = 128
            var seen = Set<String>()
            while seen.count < 150 {
                try Task.checkCancellation()
                let count = try autoreleasepool {
                    let batch = try modelContext.fetch(names)
                    for row in batch where !seen.contains(row.matchKey) && matcher.matches(row.employeeName) {
                        seen.insert(row.matchKey)
                        var hit = UnifiedHit(key: row.matchKey, name: row.employeeName, subtitle: row.rank,
                            employeeID: nil, staffID: nil, month: nil, netSalary: nil, staffStatus: nil)
                        hit.hasDeduction = true
                        result.people.append(hit)
                        if seen.count == 150 { break }
                    }
                    return batch.count
                }
                if count < 128 { break }
                names.fetchOffset = (names.fetchOffset ?? 0) + count
            }
        }
        let notePredicate = #Predicate<Deduction> {
            $0.note.contains(first) || $0.note.contains(digitQuery) || $0.note.contains(easternQuery)
        }
        let identityPredicate = #Predicate<Deduction> {
            $0.title.contains(first) || $0.amount == wantedAmount
        }
        for predicate in [notePredicate, identityPredicate] {
            var notes = FetchDescriptor<Deduction>(predicate: predicate)
            notes.fetchLimit = 128
            notes.propertiesToFetch = [\.month, \.title, \.note, \.employeeName, \.rank, \.amount]
            while result.noteGroups.count < 50 {
                try Task.checkCancellation()
                let count = try autoreleasepool {
                    let page = try modelContext.fetch(notes)
                    for item in page {
                        try Task.checkCancellation()
                        let fields = [AutomaticSearchQuery.Field(label: "entity", value: item.title),
                            .init(label: "name", value: item.employeeName), .init(label: "note", value: item.note),
                            .init(label: "rank", value: item.rank), .init(label: "amount", value: item.amount.map(String.init(describing:)) ?? "")]
                        if matcher.match(fields) != nil { result.noteGroups.insert("\(item.month)|\(item.title)") }
                        if result.noteGroups.count >= 50 { break }
                    }
                    return page.count
                }
                if count < 128 { break }
                notes.fetchOffset = (notes.fetchOffset ?? 0) + count
            }
        }
        return result
    }
}

/// يكمل البحث في كل الحقول حتى مع وجود نتائج سريعة؛ الدفعات قصيرة وتُلغى عند استمرار الكتابة.
@ModelActor actor SmartDetailSearch {
    func find(_ input: String, months: [String]) throws -> [UnifiedHit] {
        let query = AutomaticSearchQuery(input)
        guard !query.isEmpty else { return [] }
        // تتكرر الرتب ومواقع العمل وقيم الأعمدة في آلاف الصفوف من البحث نفسه.
        var normalizedValues: [String: String] = [:]
        func normalized(_ value: String) -> String {
            if let cached = normalizedValues[value] { return cached }
            let normalized = AutomaticSearchQuery.normalize(value)
            if normalizedValues.count < 4096 && value.utf8.count <= 128 { normalizedValues[value] = normalized }
            return normalized
        }
        var hits: [UnifiedHit] = []
        var staffQuery = FetchDescriptor<StaffMember>(sortBy: [SortDescriptor(\.name)])
        staffQuery.includePendingChanges = false
        staffQuery.propertiesToFetch = [\.name, \.motherKey, \.statNumber, \.unifiedNumber, \.rank, \.workplace, \.status, \.detailsData]
        for member in try modelContext.fetch(staffQuery, batchSize: 128) {
            try Task.checkCancellation()
            autoreleasepool {
                let fields = [AutomaticSearchQuery.Field(label: tr("الاسم", "Name"), value: member.name),
                    .init(label: tr("اسم الأم", "Mother's name"), value: member.motherKey),
                    .init(label: tr("الرقم الإحصائي", "Statistical number"), value: member.statNumber),
                    .init(label: tr("الرقم الموحد", "Unified number"), value: member.unifiedNumber),
                    .init(label: tr("محل العمل", "Workplace"), value: member.workplace),
                    .init(label: tr("الرتبة", "Rank"), value: member.rank),
                    .init(label: tr("الحالة", "Status"), value: member.status)]
                let label = query.match(fields, additional: {
                    return member.sections.flatMap(\.fields).map { .init(label: $0.label, value: $0.value) }
                }, normalize: normalized)
                guard let label else { return }
                var hit = UnifiedHit(key: ArabicText.matchKey(member.name), name: member.name,
                    subtitle: [member.rank, member.workplace].filter { !$0.isEmpty }.joined(separator: " · "),
                    employeeID: nil, staffID: member.persistentModelID, month: nil, netSalary: nil, staffStatus: member.status)
                hit.matchLabel = label == tr("اسم الأم", "Mother's name")
                    ? tr("تطابق اسم الأم · \(member.motherKey)", "Mother’s name match · \(member.motherKey)")
                    : tr("مطابقة في \(label)", "Match in \(label)")
                hits.append(hit)
            }
            if hits.count >= 60 { break }
        }
        let staffCount = hits.count
        var payrollQuery = FetchDescriptor<Employee>(predicate: #Predicate { months.contains($0.month) }, sortBy: [SortDescriptor(\.name)])
        payrollQuery.includePendingChanges = false
        payrollQuery.propertiesToFetch = [\.name, \.matchKey, \.rank, \.workplace, \.month,
                                          \.netSalary, \.detailsData, \.itemsData, \.rawColumnsData]
        for employee in try modelContext.fetch(payrollQuery, batchSize: 64) {
            try Task.checkCancellation()
            autoreleasepool {
                let fields = [AutomaticSearchQuery.Field(label: tr("الاسم", "Name"), value: employee.name),
                    .init(label: tr("الرتبة", "Rank"), value: employee.rank),
                    .init(label: tr("محل العمل", "Workplace"), value: employee.workplace),
                    .init(label: tr("الشهر", "Month"), value: employee.month),
                    .init(label: tr("صافي الراتب", "Net salary"), value: employee.netSalary.map(String.init(describing:)) ?? "")]
                let label = query.match(fields, additional: {
                    var fields: [AutomaticSearchQuery.Field] = employee.details.sorted { $0.key < $1.key }.map { .init(label: $0.key, value: $0.value) }
                    fields += employee.items.filter { $0.value != 0 }.sorted { $0.key < $1.key }.map { .init(label: $0.key, value: "\($0.key) \($0.value)") }
                    if let raw = employee.rawColumns {
                        fields += zip(raw.headers, raw.values).map { .init(label: $0.0, value: $0.1) }
                    }
                    return fields
                }, normalize: normalized)
                guard let label else { return }
                var hit = UnifiedHit(key: employee.matchKey, name: employee.name,
                    subtitle: [employee.rank, employee.workplace].filter { !$0.isEmpty }.joined(separator: " · "),
                    employeeID: employee.persistentModelID, staffID: nil, month: employee.month,
                    netSalary: employee.netSalary, staffStatus: nil)
                hit.matchLabel = tr("مطابقة في \(label)", "Match in \(label)")
                hits.append(hit)
            }
            if hits.count - staffCount >= 60 { break }
        }
        return hits
    }
}

enum SmartSearch {
    @MainActor
    static func find(_ query: String, months: [PayrollMonth], accountData: Data, trustData: Data? = nil,
                     publish: ((SmartSearchResults) -> Void)? = nil) async throws -> SmartSearchResults {
        let text = AutomaticSearchQuery(query)
        guard !text.isEmpty else { return SmartSearchResults() }
        let normalized = AutomaticSearchQuery.normalize(query)
        let monthNames = months.map(\.name)
        let container = SharedModel.container
        let trustSnapshot = trustData ?? UserDefaults.standard.data(forKey: SalaryTrust.settingsKey) ?? Data()
        var trustError: String?
        var hits: [UnifiedHit] = []
        // Let the typing pause overlap the indexed queries instead of delaying every deep search.
        let detailStart = ContinuousClock.now.advanced(by: .milliseconds(140))
        let searchSource = try await SearchIndex.shared.snapshot(container: container)
        let numeric = text.digits != nil
        let modes: [StaffSearchMode] = numeric ? [.statNumber, .unifiedNumber, .name, .mother] : [.name, .mother]
        var byMode: [StaffSearchMode: [UnifiedHit]] = [:]
        var published = false
        for mode in modes {
            try Task.checkCancellation()
            // Resolve staff first using indexed payroll keys. A name scan across older
            // months can then add payroll-only people without delaying the first cards.
            let split = mode == .name && !published && publish != nil && monthNames.count > 1
            var found = try await SearchIndex.shared.hits(query, mode: mode, scope: split ? .staff : .all, months: monthNames, container: container, source: searchSource)
            if mode != .name {
                for index in found.indices where found[index].matchLabel == nil { found[index].matchLabel = tr("مطابقة في \(mode.title)", "Match in \(mode.title)") }
            }
            try Task.checkCancellation()
            if !published, !found.isEmpty {
                publish?(SmartSearchResults(people: found.prefix(100).map(UnifiedPerson.init)))
                published = true
            }
            if split {
                let payroll = try await SearchIndex.shared.hits(query, mode: .name, scope: .payroll, months: monthNames, container: container, source: searchSource)
                try Task.checkCancellation()
                found = UnifiedHitMerge.merge(found + payroll, months: monthNames).sorted(by: UnifiedFinder.preferredHit)
                if !payroll.isEmpty {
                    publish?(SmartSearchResults(people: found.prefix(100).map(UnifiedPerson.init)))
                    published = true
                }
            }
            byMode[mode] = found
        }
        // Final match precedence must stay independent of which preview was fastest.
        for mode in [StaffSearchMode.name, .mother, .statNumber, .unifiedNumber] {
            hits += byMode[mode] ?? []
        }
        do {
            let trustHits = try await SalaryTrustSearch.shared.find(query, data: trustSnapshot)
            hits += trustHits.map { match in
                var hit = UnifiedHit(key: match.summary.key, name: match.summary.name, subtitle: tr("أمانات رواتب", "Salary trust"),
                    employeeID: nil, staffID: nil, month: nil, netSalary: nil, staffStatus: nil)
                hit.trust = match.summary
                if match.field != tr("الاسم", "Name") { hit.matchLabel = tr("مطابقة في الأمانات: \(match.field)", "Trust match: \(match.field)") }
                return hit
            }
        } catch is CancellationError { throw CancellationError() }
        catch { trustError = tr("تعذّرت قراءة دفتر الأمانات؛ بقية نتائج البحث متاحة.", "The trust ledger could not be read; other search results remain available.") }

        func resolve(_ input: [UnifiedHit]) async throws -> [UnifiedPerson] {
            let merged = Array(UnifiedHitMerge.merge(input, months: monthNames).prefix(150))
            let work = Task.detached(priority: .userInitiated) {
                try await SmartPersonResolver(modelContainer: container).enrich(merged, months: monthNames)
            }
            var resolved = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            if trustError == nil {
                do {
                    let summaries = try await SalaryTrustSearch.shared.summaries(keys: resolved.map(\.key), data: trustSnapshot)
                    for index in resolved.indices { resolved[index].trust = summaries[resolved[index].key] }
                } catch is CancellationError { throw CancellationError() }
                catch { trustError = tr("تعذّرت قراءة دفتر الأمانات؛ بقية نتائج البحث متاحة.", "The trust ledger could not be read; other search results remain available.") }
            }
            return Array(resolved.prefix(100)).map(UnifiedPerson.init)
        }

        var leave: [LeavePayment] = []
        var leaveError: String?
        do { leave = try await LeavePaymentSearch.shared.find(query, data: UserDefaults.standard.ledgerData(forKey: LeaveRegister.key) ?? Data()) }
        catch { leaveError = tr("تعذّرت قراءة كشف الإجازات المتراكمة.", "The accumulated leave register could not be read.") }
        var people = try await resolve(hits)
        let accounts = Array(try ExecutionAccountStore.decode(accountData).filter { account in
            text.matches([account.entity, account.branch, account.swift, account.iban, account.localAccount ?? ""].joined(separator: " "))
        }.prefix(30))
        let matchedMonths = Array(monthNames.filter(text.matches).prefix(12))
        let books = Array(OfficialBookStore.shared.books.filter { book in
            text.matches(anyOf: book.searchFields)
        }.prefix(30))
        var groups: [ReportGroup] = []
        func result() -> SmartSearchResults {
            SmartSearchResults(people: people, groups: groups, accounts: accounts, months: matchedMonths, books: books, leave: leave, leaveError: leaveError, trustError: trustError)
        }
        try Task.checkCancellation()
        publish?(result())
        if normalized.count >= 2 {
            let task = Task.detached(priority: .userInitiated) {
                try await SmartFieldSearch(modelContainer: container).find(query, months: monthNames)
            }
            let extras = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            if !extras.people.isEmpty {
                hits += extras.people
                people = try await resolve(hits)
                try Task.checkCancellation()
                publish?(result())
            }
            let signature = months.map { "\($0.name)@\($0.importedAt.timeIntervalSince1970):\($0.deductionCount)" }.joined(separator: "|")
            let catalog = try await SmartGroupCatalog.shared.groups(months: monthNames, signature: signature, container: container)
            groups = catalog.filter { group in text.matches(group.title) || extras.noteGroups.contains("\(group.month)|\(group.title)") }
            for month in months {
                for (title, summary) in PayrollItems.decodeSummary(month.itemSummaryData) ?? [:] where text.matches(title) {
                    groups.append(ReportGroup(kind: .payroll, month: month.name, title: title, count: summary.count, total: summary.total, byEntity: false))
                }
            }
            groups = Array(groups.prefix(50))
            try Task.checkCancellation()
            publish?(result())
        }
        if normalized.count >= 3 {
            // لا نحجب النتائج السريعة أثناء فحص الحقول الإضافية؛ تتوقف الدفعات مع تغير الاستعلام.
            if publish != nil { try await Task.sleep(until: detailStart, clock: .continuous) }
            try Task.checkCancellation()
            let work = Task.detached(priority: .utility) {
                try await SmartDetailSearch(modelContainer: container).find(query, months: monthNames)
            }
            let details = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            if !details.isEmpty {
                hits += details
                people = try await resolve(hits)
            }
        }
        try Task.checkCancellation()
        return result()
    }
}
