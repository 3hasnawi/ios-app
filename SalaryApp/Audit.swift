import SwiftUI
import SwiftData

// MARK: - النتائج

nonisolated struct SharedPayrollNumber: Sendable, Hashable {
    let label, printed, number: String
    let names: [String]
}

nonisolated struct AuditRow: Sendable, Identifiable, Hashable {
    let id: Int
    let name: String
    let detail: String
    let amount: Double
    var comparison: SalaryFieldChange? = nil
    var shared: SharedPayrollNumber? = nil
}

nonisolated struct AuditCheck: Sendable, Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let ok: Bool
    let rows: [AuditRow]
    /// عنوان عمود المبلغ عند التصدير.
    var amountTitle = "المبلغ"
    var detailTitle = "التفاصيل"
}

// MARK: - فحوص الاستقطاعات

nonisolated struct PersonBankAudit {
    private var amounts = [String: Double]()
    private var incomplete = Set<String>()
    private var payroll = [String: (name: String, bank: Double?)]()
    private var repeated = Set<String>()

    mutating func add(key: String, amount: Double?) {
        guard let amount else { incomplete.insert(key); return }
        amounts[key, default: 0] += amount
    }

    mutating func salary(key: String, name: String, bank: Double?) {
        if payroll.updateValue((name, bank), forKey: key) != nil { repeated.insert(key) }
    }

    func result() -> AuditCheck {
        var rows = [AuditRow]()
        var skipped = 0
        for (key, person) in payroll {
            let entities = amounts[key] ?? 0
            guard !key.isEmpty, !repeated.contains(key), !incomplete.contains(key),
                  let bank = person.bank else {
                if entities != 0 || person.bank != nil || incomplete.contains(key) { skipped += 1 }
                continue
            }
            let diff = entities - bank
            guard abs(diff) >= 1 else { continue }
            let detail = tr("المصارف \(Money.format(bank)) · الجهات \(Money.format(entities)) · الفرق \(Money.format(diff))",
                            "Payroll \(Money.format(bank)) · Agencies \(Money.format(entities)) · Difference \(Money.format(diff))")
            rows.append(AuditRow(id: rows.count, name: person.name, detail: detail, amount: diff,
                comparison: .init(label: "الجهات ناقص المصارف", before: Money.format(bank), after: Money.format(entities))))
        }
        let missing = !payroll.values.contains { $0.bank != nil }
        let orphan = amounts.keys.contains { payroll[$0] == nil } || incomplete.contains { payroll[$0] == nil }
        var notes = [String]()
        if missing { notes.append(tr("لم يتوفر عمود المصارف", "Bank column unavailable")) }
        if skipped > 0 { notes.append(tr("تعذرت مقارنة \(skipped) بسبب تكرار الاسم أو نقص البيانات", "Skipped \(skipped) ambiguous or incomplete entries")) }
        if orphan { notes.append(tr("راجع استقطاعات بلا راتب", "Check deductions without payroll")) }
        let ok = rows.isEmpty && notes.isEmpty
        if !rows.isEmpty { notes.insert(tr("فروقات \(rows.count) · الجهات ناقص المصارف", "\(rows.count) differences · agencies minus payroll"), at: 0) }
        return AuditCheck(id: "personBank", title: tr("مطابقة استقطاعات المنتسبين", "Deductions by employee"),
                          subtitle: ok ? tr("تطابقت المبالغ لكل منتسب", "Amounts match per employee") : notes.joined(separator: " · "),
                          ok: ok, rows: rows.sorted { $0.name < $1.name }, amountTitle: "الفرق")
    }
}

extension ReportEngine {
    /// فحوص ملف الاستقطاعات لشهر: استقطاعات بلا راتب، مطابقة المجاميع، التكرار المحتمل.
    func deductionChecks(month: String) throws -> [AuditCheck] {
        var e = FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month })
        e.propertiesToFetch = [\.name, \.matchKey, \.itemsData, \.detailsData]
        let employees = try modelContext.fetch(e)
        var d = FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == month })
        d.propertiesToFetch = [\.employeeName, \.matchKey, \.title, \.amount, \.note]
        let deductions = try modelContext.fetch(d).filter { DeductionStatus.read($0.note, amount: $0.amount) == nil }
        try Task.checkCancellation()
        func money(_ v: Double) -> String { Money.format(v) }
        var checks: [AuditCheck] = []

        // ١. استقطاعات بلا راتب.
        if employees.isEmpty {
            checks.append(AuditCheck(id: "orphans", title: tr("استقطاعات بلا راتب", "Deductions without payroll"),
                                     subtitle: tr("لم يُستورد ملف رواتب هذا الشهر بعد", "No payroll file for this month yet"), ok: true, rows: []))
        } else {
            let payKeys = Set(employees.map(\.matchKey))
            let orphans = deductions.enumerated().filter { !payKeys.contains($0.element.matchKey) }
                .map { AuditRow(id: $0.offset, name: $0.element.employeeName, detail: $0.element.title, amount: $0.element.amount ?? 0) }
                .sorted { $0.name < $1.name }
            checks.append(AuditCheck(id: "orphans", title: tr("استقطاعات بلا راتب", "Deductions without payroll"),
                                     subtitle: orphans.isEmpty ? tr("كل الأسماء موجودة في الرواتب", "Every name is in the payroll")
                                                               : tr("أسماء في الاستقطاعات وليست في الرواتب", "Names in deductions but not in payroll"),
                                     ok: orphans.isEmpty, rows: orphans, detailTitle: "جهة التنفيذ"))
        }

        // ٢. مطابقة المجاميع: مجموع الجهات = مجموع استقطاعات المصارف في الرواتب.
        let dedTotal = deductions.reduce(0) { $0 + ($1.amount ?? 0) }
        let bankTotal = employees.reduce(0) { sum, emp in sum + (PayrollItems.decode(emp.itemsData).first { $0.key.contains("استقطاعات المصارف") }?.value ?? 0) }
        if bankTotal == 0 || deductions.isEmpty {
            checks.append(AuditCheck(id: "totals", title: tr("مطابقة المجاميع", "Totals match"),
                                     subtitle: tr("يحتاج ملف رواتب فيه \"مجموع استقطاعات المصارف\" وملف استقطاعات لنفس الشهر", "Needs both files for this month"), ok: true, rows: []))
        } else {
            let diff = dedTotal - bankTotal
            checks.append(AuditCheck(id: "totals", title: tr("مطابقة المجاميع", "Totals match"),
                                     subtitle: abs(diff) < 1
                                        ? tr("مجموع الجهات = مجموع استقطاعات المصارف (\(money(dedTotal)))", "Entities = bank deductions (\(money(dedTotal)))")
                                        : tr("الجهات \(money(dedTotal)) · الرواتب \(money(bankTotal)) · الفرق \(money(diff))", "Entities \(money(dedTotal)) · payroll \(money(bankTotal))"),
                                     ok: abs(diff) < 1, rows: abs(diff) < 1 ? [] : [
                                        AuditRow(id: 0, name: "مجموع الشهر", detail: "استقطاعات المصارف ومجموع جهات التنفيذ", amount: diff,
                                                 comparison: .init(label: "مجموع الاستقطاعات", before: money(bankTotal), after: money(dedTotal)))
                                     ], amountTitle: "الفرق"))
        }

        // Same month and active rows as the aggregate. Never allocate a shared name.
        if !employees.isEmpty && !deductions.isEmpty {
            var audit = PersonBankAudit()
            for item in deductions where !TreasuryMatch.isTitle(ArabicText.normalize(item.title)) {
                audit.add(key: item.matchKey, amount: item.amount)
            }
            let field = "مجموع استقطاعات المصارف"
            let normalized = ArabicText.normalize(field)
            for employee in employees {
                try Task.checkCancellation()
                let data = employee.details
                let items = employee.items
                let raw = data[field] ?? data.first { ArabicText.normalize($0.key) == normalized }?.value
                let bank = raw.flatMap(ArabicText.number(from:)) ?? items[field]
                    ?? items.first { ArabicText.normalize($0.key) == normalized }?.value
                audit.salary(key: employee.matchKey, name: employee.name, bank: bank)
            }
            checks.append(audit.result())
        }

        // تكرار محتمل.
        checks.append(DeductionReview.duplicates(deductions.map {
            DeductionSnapshot(name: $0.employeeName, entity: $0.title, note: $0.note, amount: $0.amount)
        }))
        return checks
    }
}

// MARK: - خلاصة بعد الاستيراد

/// تدقيق أحدث شهر ومقارنته بالشهر الذي قبله: لرسالة الاستيراد والإشعارات وبطاقة التقارير.
nonisolated struct AuditDigest: Sendable {
    let month: String
    let previous: String
    let salary: SalaryAudit?
    let deductionChecks: [AuditCheck]
    let deductions: DeductionComparison?
    var salaryIssues: Int { salary?.issues ?? 0 }
    var deductionIssues: Int { deductionChecks.filter { !$0.ok }.count }
    var issues: Int { salaryIssues + deductionIssues }

    /// الشهر والشهر الذي قبله (بترتيب الأشهر المحفوظة).
    static func months(container: ModelContainer, latest: String? = nil) -> (month: String, previous: String)? {
        let context = ModelContext(container)
        let d = FetchDescriptor<PayrollMonth>(sortBy: [SortDescriptor(\.sortKey, order: .reverse), SortDescriptor(\.importedAt, order: .reverse)])
        let names = ((try? context.fetch(d)) ?? []).map(\.name)
        guard let month = latest ?? names.first else { return nil }
        let i = names.firstIndex(of: month) ?? 0
        return (month, names.indices.contains(i + 1) ? names[i + 1] : "")
    }

    private static func comparison(previous: String, month: String, container: ModelContainer) async -> DeductionComparison? {
        if previous.isEmpty { return nil }
        return try? await AuditResults.shared.deductions(from: previous, to: month, container: container)
    }

    static func run(month: String, previous: String, container: ModelContainer) async -> AuditDigest {
        let results = AuditResults.shared
        async let salary = try? results.salary(from: previous, to: month, container: container)
        async let checks = (try? results.deductionChecks(month: month, container: container)) ?? []
        async let deductions = comparison(previous: previous, month: month, container: container)
        return await AuditDigest(month: month, previous: previous, salary: salary, deductionChecks: checks, deductions: deductions)
    }
}

// MARK: - التصدير

nonisolated enum AuditExport {
    static var header: String { UserDefaults.standard.string(forKey: ReportSheet.headerKey) ?? ReportSheet.defaultHeader }

    static func sheet(title: String, rows: [AuditRow], detailTitle: String = "التفاصيل", amountTitle: String = "المبلغ",
                      checkID: String = "") -> ReportSheet {
        if checkID == "ids" {
            var cells: [[String]] = []
            for row in rows {
                guard let group = row.shared else { continue }
                for start in stride(from: 0, to: group.names.count, by: 6) {
                    let names = group.names.dropFirst(start).prefix(6).joined(separator: "\n")
                    cells.append([String(cells.count+1), group.label, group.printed, String(group.names.count), names])
                }
            }
            return ReportSheet(header: header, title: title, columns: [
                .init(title: "ت", width: 6, kind: .serial), .init(title: "نوع الرقم", width: 17, kind: .text),
                .init(title: "الرقم المكرّر", width: 21, kind: .text), .init(title: "عدد الأسماء", width: 12, kind: .text),
                .init(title: "الأسماء المشتركة", width: 40, kind: .text)
            ], rows: cells, amounts: Array(repeating: 0, count: cells.count), showTotal: false, auditLayout: true, deductionList: true)
        }
        let headings: (String, String) = switch checkID {
        case "calc": ("المتوقع", "المسجّل")
        case "staffRank": ("الملاك", "الرواتب")
        case "totals", "personBank": ("استقطاعات المصارف", "مجموع الجهات")
        default: ("السابق", "الجديد")
        }
        let hasComparison = rows.contains { $0.comparison != nil }
        let includesAmount = !amountTitle.trimmingCharacters(in: .whitespaces).isEmpty
        var columns: [ReportSheet.Column] = [
            .init(title: "ت", width: 6, kind: .serial), .init(title: "الاسم", width: 29, kind: .text),
            .init(title: detailTitle, width: 35, kind: .text), .init(title: headings.0, width: 18, kind: .text)
        ]
        columns.append(.init(title: hasComparison || !includesAmount ? headings.1 : "الجديد · " + amountTitle,
                             width: 18, kind: hasComparison || !includesAmount ? .text : .amount))
        if hasComparison && includesAmount { columns.append(.init(title: amountTitle, width: 15, kind: .amount)) }
        let numericSources: [Int: [Double?]] = ["calc", "totals", "personBank"].contains(checkID) ? [
            3: rows.map { $0.comparison.flatMap { ArabicText.number(from: $0.before) } },
            4: rows.map { $0.comparison.flatMap { ArabicText.number(from: $0.after) } }
        ] : [:]
        return ReportSheet(header: header, title: title, columns: columns, rows: rows.enumerated().map { i, r in
            var cells = [String(i + 1), r.name, r.comparison?.label ?? r.detail, r.comparison?.before ?? "—", r.comparison?.after ?? "—"]
            if hasComparison && includesAmount { cells.append("") }
            return cells
        }, amounts: rows.map(\.amount), showTotal: includesAmount, auditLayout: true, deductionList: true, workbookNumbers: numericSources).fitted()
    }

    /// جدول خلاصة (الحالة، العدد، المبلغ) بلا سطر مجموع.
    static func summary(title: String, rows: [(String, String, Double)]) -> ReportSheet {
        var sheet = ReportSheet(
            header: header, title: title,
            columns: [
                .init(title: "الحالة", width: 34, kind: .text),
                .init(title: "العدد", width: 10, kind: .text),
                .init(title: "المبلغ", width: 18, kind: .amount),
            ],
            rows: rows.map { [$0.0, $0.1, ""] },
            amounts: rows.map { $0.2 }, auditLayout: true, deductionList: true
        ).fitted()
        sheet.showTotal = false
        return sheet
    }

    static func files(name: String, sheets: [(name: String, sheet: ReportSheet)]) async throws -> (excel: URL, pdf: URL) {
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let names = BulkExport.sheetNames(sheets.map(\.name))
        let named = zip(names, sheets).map { ($0, $1.sheet) }
        return try await PDFWork.run {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let excel = folder.appendingPathComponent(safe + ".xlsx")
            let pdf = folder.appendingPathComponent(safe + ".pdf")
            try XLSXWriter.writeWorkbook(named, to: excel)
            try PDFReportWriter.write(named.map(\.1), to: pdf)
            try PDFDecor.apply(to: pdf)
            return (excel, pdf)
        }
    }

    static func checkSheet(_ check: AuditCheck, month: String, rows: [AuditRow]? = nil) -> ReportSheet {
        let title = check.title + " · " + ReportSheet.easternDigits(month)
        if check.rows.isEmpty {
            return ReportSheet(header: header, title: title, columns: [.init(title: "الفحص", width: 27, kind: .text), .init(title: "نتيجة التدقيق", width: 49, kind: .text)],
                               rows: [[check.title, check.subtitle]], amounts: [0], showTotal: false, auditLayout: true, deductionList: true)
        }
        return sheet(title: title, rows: rows ?? check.rows, detailTitle: check.detailTitle, amountTitle: check.amountTitle, checkID: check.id)
    }

    static func check(_ c: AuditCheck, month: String) async throws -> (excel: URL, pdf: URL) {
        try await files(name: "\(c.title) - \(month)",
                        sheets: [(c.title, checkSheet(c, month: month))])
    }

    /// كل فحوص قائمة في ملف واحد: خلاصة ثم ورقة لكل فحص فيه ملاحظات.
    static func checks(_ list: [AuditCheck], title: String, month: String) async throws -> (excel: URL, pdf: URL) {
        let m = ReportSheet.easternDigits(month)
        var sheets: [(String, ReportSheet)] = [("الخلاصة", summary(title: "\(title) - شهر \(m)",
                                                                   rows: list.map { ($0.title + ($0.ok ? " ✓" : ""), Num.format($0.rows.count), Double(0)) }))]
        for c in list where !c.ok || !c.rows.isEmpty {
            sheets.append((c.title, checkSheet(c, month: month)))
        }
        return try await files(name: "\(title) - \(month)", sheets: sheets)
    }

    // MARK: الرواتب

    static func salarySheet(_ kind: SalaryChangeKind, _ rows: [SalaryChange], from: String, to: String) -> ReportSheet {
        if SalaryChangeKind.profileKinds.contains(kind) || kind == .rank || kind == .workplace {
            let lines = rows.flatMap { row in row.fieldChanges.map { (row.name, $0) } }
            func numeric(_ field: SalaryFieldChange, _ value: String) -> Double? {
                let allowance = field.label == tr("مخصصات الزوجية", "Marriage allowance") || field.label == tr("مخصصات الشهادة", "Qualification allowance")
                return kind == .children || allowance ? ArabicText.number(from: value) : nil
            }
            return ReportSheet(header: header, title: kind.reportTitle, columns: [
                .init(title: "ت", width: 5, kind: .serial), .init(title: "الاسم الكامل", width: 30, kind: .text),
                .init(title: "البيان", width: 20, kind: .text), .init(title: "السابق · " + from, width: 20, kind: .text),
                .init(title: "الجديد · " + to, width: 20, kind: .text)
            ], rows: lines.enumerated().map { i, line in
                [String(i + 1), line.0, line.1.label, line.1.before, line.1.after]
            }, amounts: Array(repeating: 0, count: lines.count), showTotal: false, auditLayout: true, deductionList: true,
               workbookNumbers: [3: lines.map { numeric($0.1, $0.1.before) }, 4: lines.map { numeric($0.1, $0.1.after) }]).fitted()
        }
        if kind == .bank {
            return ReportSheet(
                header: header,
                title: "\(kind.reportTitle) · السابق \(ReportSheet.easternDigits(from)) · الجديد \(ReportSheet.easternDigits(to))",
                columns: [
                    .init(title: "ت", width: 5, kind: .serial),
                    .init(title: "الاسم الكامل", width: 24, kind: .text),
                    .init(title: "السابق", width: 33, kind: .text),
                    .init(title: "الجديد", width: 33, kind: .text)
                ],
                rows: rows.enumerated().map { i, row in
                    func cell(_ account: SalaryAuditAccount?) -> String {
                        guard let account else { return "—" }
                        return account.bankText + "\n" + account.ibanText
                    }
                    return [String(i + 1), row.name, cell(row.bankChange?.before), cell(row.bankChange?.after)]
                },
                amounts: Array(repeating: 0, count: rows.count), showTotal: false, auditLayout: true, deductionList: true,
                bankComparison: true
            )
        }
        let span = "\(ReportSheet.easternDigits(from)) ← \(ReportSheet.easternDigits(to))"
        return ReportSheet(
            header: header, title: "\(kind.reportTitle) · \(span)",
            columns: [
                .init(title: "ت", width: 5, kind: .serial),
                .init(title: "الاسم الكامل", width: 30, kind: .text),
                .init(title: "الرتبة", width: 11, kind: .text),
                .init(title: "محل العمل", width: 26, kind: .text),
                .init(title: "السابق · صافي \(from)", width: 14, kind: .text),
                .init(title: "الجديد · صافي \(to)", width: 14, kind: .text),
                .init(title: "التفاصيل", width: 34, kind: .text),
                .init(title: "الفرق", width: 14, kind: .amount),
            ],
            rows: rows.enumerated().map { i, r in
                [String(i + 1), r.name, r.rank, r.workplace,
                 r.before.map { Money.format($0) } ?? "—", r.after.map { Money.format($0) } ?? "—",
                 r.reasons.joined(separator: " · "), ""]
            },
            amounts: rows.map(\.difference), auditLayout: true, deductionList: true,
            workbookNumbers: [4: rows.map(\.before), 5: rows.map(\.after)]
        ).fitted()
    }

    /// الكشف الشامل: الخلاصة ثم حالات تغيّر الرواتب.
    static func salary(_ a: SalaryAudit, kinds: [SalaryChangeKind]? = nil) async throws -> (excel: URL, pdf: URL) {
        let span = "\(ReportSheet.easternDigits(a.from)) ← \(ReportSheet.easternDigits(a.to))"
        var sheets: [(String, ReportSheet)] = []
        if let kinds, kinds.count == 1, let kind = kinds.first {
            sheets.append((kind.title, salarySheet(kind, a.rows(kind), from: a.from, to: a.to)))
            return try await files(name: "\(kind.reportTitle) - \(a.from) - \(a.to)", sheets: sheets)
        }
        var summary: [(String, String, Double)] = [
            ("مجموع صافي \(a.from)", "—", a.netFrom),
            ("مجموع صافي \(a.to)", "—", a.netTo),
        ]
        for kind in SalaryChangeKind.allCases {
            let rows = a.rows(kind)
            summary.append((kind.reportTitle, Num.format(rows.count), rows.reduce(0) { $0 + $1.difference }))
        }
        summary.append(("الفرق بين الشهرين", "—", a.netTo - a.netFrom))
        sheets.append(("الخلاصة", self.summary(title: "متغيرات الرواتب · \(span)", rows: summary)))
        for kind in kinds ?? SalaryChangeKind.allCases where !a.rows(kind).isEmpty {
            sheets.append((kind.title, salarySheet(kind, a.rows(kind), from: a.from, to: a.to)))
        }
        return try await files(name: "متغيرات الرواتب - \(a.from) - \(a.to)", sheets: sheets)
    }

    // MARK: الاستقطاعات

    static func deductionSheet(_ kind: DeductionGroupKind, _ rows: [DeductionChange], from: String, to: String) -> ReportSheet {
        ReportSheet(
            header: header, title: "\(kind.reportTitle) · \(ReportSheet.easternDigits(from)) ← \(ReportSheet.easternDigits(to))",
            columns: [
                .init(title: "ت", width: 5, kind: .serial),
                .init(title: "الاسم الكامل", width: 30, kind: .text),
                .init(title: "الجهة", width: 28, kind: .text),
                .init(title: "الإضبارة", width: 18, kind: .text),
                .init(title: "السابق · " + from, width: 14, kind: .text),
                .init(title: "الجديد · " + to, width: 14, kind: .text),
                .init(title: "الفرق", width: 14, kind: .amount),
            ],
            rows: rows.enumerated().map { i, r in
                [String(i + 1), r.name, r.entity, r.note, Money.format(r.before), Money.format(r.after), ""]
            },
            amounts: rows.map(\.difference), auditLayout: true, deductionList: true,
            workbookNumbers: [4: rows.map { $0.before }, 5: rows.map { $0.after }]
        ).fitted()
    }

    /// kinds = nil: كشف شامل بكل المتغيرات (خلاصة + توقف + جديد + تغيّر المبلغ).
    static func deductions(_ result: DeductionComparison, kinds: [DeductionGroupKind]? = nil) async throws -> (excel: URL, pdf: URL) {
        let span = "\(ReportSheet.easternDigits(result.from)) ← \(ReportSheet.easternDigits(result.to))"
        if let kinds, kinds.count == 1, let kind = kinds.first {
            return try await files(name: "\(kind.reportTitle) - \(result.from) - \(result.to)",
                                   sheets: [(kind.title, deductionSheet(kind, result.rows(kind), from: result.from, to: result.to))])
        }
        var summary: [(String, String, Double)] = [
            ("مجموع \(result.from)", "—", result.before),
            ("مجموع \(result.to)", "—", result.after),
        ]
        for kind in DeductionGroupKind.allCases {
            let rows = result.rows(kind)
            summary.append((kind.reportTitle, Num.format(rows.count), rows.reduce(0) { $0 + $1.difference }))
        }
        summary.append(("الفرق بين الشهرين", "—", result.after - result.before))
        var sheets: [(String, ReportSheet)] = [("الخلاصة", self.summary(title: "متغيرات الاستقطاعات · \(span)", rows: summary))]
        for kind in kinds ?? DeductionGroupKind.allCases where !result.rows(kind).isEmpty {
            sheets.append((kind.title, deductionSheet(kind, result.rows(kind), from: result.from, to: result.to)))
        }
        if !result.emptyMonths.isEmpty {
            sheets.append((tr("تنبيه", "Notice"), sheet(title: span, rows: [
                AuditRow(id: 0, name: tr("شهر بلا قيود", "Month without entries"),
                         detail: tr("اعتُبرت الأشهر التالية خالية بتأكيد المستخدم: ", "Treated as empty with user confirmation: ") + result.emptyMonths.joined(separator: "، "), amount: 0)
            ])))
        }
        return try await files(name: "متغيرات الاستقطاعات - \(result.from) - \(result.to)", sheets: sheets)
    }
}

// MARK: - الواجهة المشتركة

struct AuditCheckRow: View {
    let check: AuditCheck
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: check.ok ? "checkmark" : "exclamationmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background((check.ok ? Color.green : Color.orange).gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title).font(.subheadline.weight(.semibold))
                Text(check.subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !check.rows.isEmpty {
                Text(Num.format(check.rows.count)).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(check.ok ? Color.secondary : Color.red)
            }
        }
        .padding(.vertical, 2)
    }
}

/// أسماء ملاحظة واحدة مع السبب، والتصدير.
struct AuditCheckView: View {
    let check: AuditCheck
    let month: String
    @State private var search = ""

    private var filtered: [AuditRow] {
        let tokens = ArabicText.normalize(ArabicText.cleanQuery(search)).split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return check.rows }
        return check.rows.filter { r in
            let text = ArabicText.normalize(ArabicText.latinDigits(r.name + " " + r.detail + " " + (r.shared?.number ?? "")))
            return tokens.allSatisfy { text.contains(ArabicText.latinDigits($0)) }
        }
    }

    var body: some View {
        List {
            Section(tr("\(Num.format(filtered.count)) · \(check.subtitle)", "\(filtered.count) · \(check.subtitle)")) {
                ForEach(filtered) { row in
                    if let group = row.shared {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(row.name).font(.headline.monospacedDigit()).textSelection(.enabled)
                                Spacer()
                                Label(Num.format(group.names.count), systemImage: "person.2").foregroundStyle(.secondary)
                            }
                            ForEach(group.names, id: \.self) { name in
                                Text(name).font(.subheadline).personActions(name: name, month: month)
                            }
                        }
                    } else {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.name).font(.subheadline.weight(.semibold))
                                if !row.detail.isEmpty { Text(Num.digits(row.detail)).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 8)
                            Text(Money.format(row.amount)).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(check.ok ? Color.primary : Color.red)
                        }
                        .personActions(name: row.name, month: month)
                    }
                }
            }
        }
        .adaptiveSearchable(text: $search, prompt: check.id == "ids" ? tr("الاسم أو الرقم", "Name or number") : tr("ابحث بالاسم", "Search name"))
        .navigationTitle(check.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ReportFileShareMenu(pdf: { try await file(.pdf) }, excel: { try await file(.excel) })
            }
        }
    }

    private func file(_ format: ExportFormat) async throws -> URL {
        let rows = filtered, title = check.title + " - " + month
        return try await ReportFiles.table(name: title, format: format) {
            AuditExport.checkSheet(check, month: month, rows: rows)
        }
    }
}
