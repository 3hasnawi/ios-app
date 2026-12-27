import SwiftUI
import SwiftData

/// أنواع جهات التنفيذ في ملف الاستقطاعات، للتصدير المجمّع.
nonisolated enum EntityCategory: String, CaseIterable, Identifiable, Sendable {
    case directorates, banks, others, all
    var id: String { rawValue }

    var title: String {
        switch self {
        case .directorates: tr("كل مديريات التنفيذ", "All execution directorates")
        case .banks: tr("كل المصارف", "All banks")
        case .others: tr("الجهات الأخرى", "Other entities")
        case .all: tr("كل الجهات", "All entities")
        }
    }

    /// للعنوان واسم الملف.
    var listName: String {
        switch self {
        case .directorates: "مديريات التنفيذ"
        case .banks: "المصارف"
        case .others: "الجهات الأخرى"
        case .all: "كل الجهات"
        }
    }

    var systemImage: String {
        switch self {
        case .directorates: "building.columns.fill"
        case .banks: "banknote.fill"
        case .others: "ellipsis"
        case .all: "square.grid.2x2.fill"
        }
    }

    var color: Color {
        switch self {
        case .directorates: .indigo
        case .banks: .green
        case .others: .gray
        case .all: .orange
        }
    }

    /// "مديرية تنفيذ الرمادي" ← مديريات، "مصرف الرشيد / فرع ..." و"م المشرق ..." ← مصارف، والباقي جهات أخرى.
    static func of(_ title: String) -> EntityCategory {
        let key = ArabicText.normalize(title)
        if key.hasPrefix(ArabicText.normalize("مديرية تنفيذ")) || key.hasPrefix(ArabicText.normalize("مديرية التنفيذ")) { return .directorates }
        if key.contains(ArabicText.normalize("مصرف")) || key.hasPrefix("م ") { return .banks }
        return .others
    }

    func contains(_ title: String) -> Bool { self == .all || Self.of(title) == self }
}

nonisolated enum DirectorateExportError: LocalizedError {
    case invalid(String), incomplete
    var errorDescription: String? {
        switch self {
        case .invalid(let title): tr("راجع مبالغ الاستقطاعات في ", "Review deductions in ") + title
        case .incomplete: tr("بيانات الشهر غير مكتملة أو تغيّرت. أعد فتح الكشف.", "Month data is incomplete or changed. Reopen the report.")
        }
    }
}

extension ReportEngine {
    func directorates(month: String, expected: Int) throws -> (groups: [ReportGroup], invalid: Set<String>) {
        var descriptor = FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == month })
        descriptor.propertiesToFetch = [\.title, \.note, \.amount]
        let items = try modelContext.fetch(descriptor)
        guard items.count == expected else { throw DirectorateExportError.incomplete }
        var totals: [String: (count: Int, amount: Double)] = [:]
        var invalid = Set<String>()
        var included = [String: Bool]()
        for (index, item) in items.enumerated() {
            if index.isMultiple(of: 512) { try Task.checkCancellation() }
            if included[item.title] == nil { included[item.title] = EntityCategory.of(item.title) == .directorates }
            guard included[item.title] == true, DeductionStatus.read(item.note, amount: item.amount) == nil else { continue }
            totals[item.title, default: (0, 0)].count += 1
            if let value = item.amount, value.isFinite, value >= 0 {
                totals[item.title, default: (0, 0)].amount += value
            } else { invalid.insert(item.title) }
        }
        let groups = totals.map { ReportGroup(kind: .deductions, month: month, title: $0.key, count: $0.value.count,
                                               total: $0.value.amount, byEntity: false) }
            .sorted { ArabicText.alphabeticalOrder($0.title, $1.title) == .orderedAscending }
        return (groups, invalid)
    }

    func directorateSheets(month: String, expected: Int, selected: [ReportGroup]) throws -> [BulkExport.Entity] {
        let names = Set(selected.map(\.title))
        guard !names.isEmpty, names.count == selected.count else { throw DirectorateExportError.incomplete }
        let descriptor = FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == month })
        guard try modelContext.fetchCount(descriptor) == expected else { throw DirectorateExportError.incomplete }
        let rows = try deductionRows(month: month, byEntity: false, selected: names)
        return try selected.map { group in
            guard group.kind == .deductions, !group.byEntity, group.month == month,
                  EntityCategory.of(group.title) == .directorates,
                  let list = rows[group.title], !list.isEmpty, list.count == group.count,
                  list.reduce(0, { $0 + $1.amount }) == group.total else { throw DirectorateExportError.incomplete }
            return BulkExport.Entity(group: group, rows: list)
        }
    }

    /// صفوف كل الجهات دفعة واحدة (للتصدير المجمّع): الجهة ← صفوفها مرتبة بالاسم.
    func deductionRows(month: String, byEntity: Bool, selected: Set<String>? = nil) throws -> [String: [ReportRow]] {
        var e = FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month })
        e.propertiesToFetch = [\.matchKey, \.rank, \.workplace]
        var info: [String: (String, String)] = [:]
        for emp in try modelContext.fetch(e) where info[emp.matchKey] == nil { info[emp.matchKey] = (emp.rank, emp.workplace) }
        var d = FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == month })
        d.propertiesToFetch = [\.title, \.amount, \.matchKey, \.employeeName, \.note, \.rank]
        var result: [String: [ReportRow]] = [:]
        for (i, item) in try modelContext.fetch(d).enumerated() {
            if DeductionStatus.read(item.note, amount: item.amount) != nil { continue }
            let key = byEntity ? Self.entity(of: item.title) : item.title
            if let selected, !selected.contains(key) { continue }
            guard let amount = item.amount, amount.isFinite, amount >= 0 else {
                // Transfer books already track missing amounts and block the affected group.
                if selected == nil { continue }
                throw DirectorateExportError.invalid(key)
            }
            let (payrollRank, workplace) = info[item.matchKey] ?? ("", "")
            let rank = item.rank.isEmpty ? payrollRank : item.rank
            result[key, default: []].append(ReportRow(id: i, name: item.employeeName, rank: rank, workplace: workplace,
                                                      amount: amount, note: item.note, entity: item.title))
        }
        for key in result.keys { result[key]?.sort(by: ReportRow.nameOrder) }
        return result
    }
}

/// تصدير عدة جهات: Excel بورقة لكل جهة (وورقة خلاصة اختيارية)، أو PDF مجمّع.
nonisolated enum BulkExport {
    struct Entity: Sendable {
        let group: ReportGroup
        let rows: [ReportRow]
    }

    /// ترتيب الجهات أبجدياً.
    static func sorted(_ entities: [Entity]) -> [Entity] {
        entities.sorted { $0.group.title.localizedStandardCompare($1.group.title) == .orderedAscending }
    }

    static func fileName(_ category: EntityCategory, month: String) -> String {
        "قائمة \(category.listName) - \(month)"
    }

    /// Excel يقبل اسم ورقة حتى 31 حرفاً، ولا يقبل / \ ? * [ ] :
    /// "مصرف الرشيد / فرع المعارض الحديثة" ← "مصرف الرشيد - المعارض الحديثة".
    static func sheetNames(_ titles: [String]) -> [String] {
        var used = Set<String>()
        return titles.map { title in
            var name = title
            for bad in ["\\", "?", "*", "[", "]", ":"] { name = name.replacingOccurrences(of: bad, with: " ") }
            name = name.replacingOccurrences(of: "/", with: " - ")
            name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            name = name.replacingOccurrences(of: "- -", with: "-")
            if name.count > 31 { name = name.replacingOccurrences(of: "فرع ", with: "") }
            if name.count > 31 { name = name.replacingOccurrences(of: " - ", with: "-") }
            if name.count > 31 { name = String(name.prefix(31)) }
            name = name.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "'-")))
            if name.isEmpty { name = "جهة" }
            var unique = name
            var n = 2
            while used.contains(unique.lowercased()) {
                let suffix = " (\(n))"
                unique = String(name.prefix(31 - suffix.count)) + suffix
                n += 1
            }
            used.insert(unique.lowercased())
            return unique
        }
    }

    /// ورقة الخلاصة: كل جهة بعدد استقطاعاتها ومجموعها.
    static func summarySheet(_ entities: [Entity], category: EntityCategory, month: String) -> ReportSheet {
        let header = UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader
        var sheet = ReportSheet(
            header: header,
            title: "خلاصة استقطاعات \(category.listName) لـ شهر \(ReportSheet.easternDigits(month))",
            columns: [
                .init(title: "ت", width: 5, kind: .serial),
                .init(title: "جهة التنفيذ", width: 40, kind: .text),
                .init(title: "عدد الاستقطاعات", width: 16, kind: .text),
                .init(title: "المجموع", width: 16, kind: .amount),
            ],
            rows: entities.enumerated().map { i, e in [String(i + 1), e.group.title, String(e.rows.count), ""] },
            amounts: entities.map { e in e.rows.reduce(0) { $0 + $1.amount } }
        ).fitted()
        sheet.executionSummary = true
        sheet.executionHeading = ("خلاصة استقطاعات " + category.listName, ReportSheet.easternDigits(month), entities.reduce(0) { $0 + $1.rows.count })
        sheet.entityDeduction = true
        sheet.deductionList = true
        return sheet
    }

    static func excel(_ entities: [Entity], category: EntityCategory, month: String, summary: Bool) async throws -> URL {
        let ordered = sorted(entities)
        var sheets: [(name: String, sheet: ReportSheet)] = []
        let names = sheetNames((summary ? ["الخلاصة"] : []) + ordered.map(\.group.title))
        if summary { sheets.append((names[0], summarySheet(ordered, category: category, month: month))) }
        for (i, entity) in ordered.enumerated() {
            sheets.append((names[i + (summary ? 1 : 0)], ReportSheet.make(group: entity.group, rows: entity.rows)))
        }
        let name = fileName(category, month: month)
        return try await PDFWork.run {
            let url = try folder().appendingPathComponent(name + ".xlsx")
            try XLSXWriter.writeWorkbook(sheets, to: url)
            return url
        }
    }

    static func pdf(_ entities: [Entity], category: EntityCategory, month: String, summary: Bool) async throws -> URL {
        let ordered = sorted(entities)
        var sheets = summary ? [summarySheet(ordered, category: category, month: month)] : []
        sheets += ordered.map { ReportSheet.make(group: $0.group, rows: $0.rows) }
        let name = fileName(category, month: month)
        return try await PDFWork.run {
            let url = try folder().appendingPathComponent(name + ".pdf")
            try PDFReportWriter.write(sheets, to: url)
            try PDFDecor.apply(to: url)
            return url
        }
    }

    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("report-export", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
