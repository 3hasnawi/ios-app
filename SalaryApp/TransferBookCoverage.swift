import Foundation
import CryptoKit

nonisolated struct ApprovalChecks: Sendable {
    static let reviewKey = "deductionNameReviewsV1"
    typealias Decisions = [String: Set<String>]
    static func decisions(_ data: Data?) -> Decisions {
        guard let data else { return [:] }
        return (try? JSONDecoder().decode(Decisions.self, from: data)) ?? [:]
    }
    struct SalaryLine: Sendable {
        let name, rank, workplace, number: String
        let amount: Double
    }
    struct CutLine: Sendable {
        let name, title: String
        let amount: Double
    }
    struct NameReview: Identifiable, Sendable {
        let id, name: String
        let salaries: [SalaryLine]
        let cuts: [CutLine]
        let total: Double
        let confirmed: Bool
    }
    private(set) var reviews = [NameReview]()
    private static func number(_ raw: String) -> String {
        let digits = ArabicText.latinDigits(raw).filter { !$0.isWhitespace }
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), digits.contains(where: { $0 != "0" }) else { return "" }
        return digits
    }
    // Shared with Mac. Bind a decision to the complete group, independent of row order.
    private static func token(_ period: Int, _ key: String, _ p: Person) -> String {
        func field(_ text: String) -> String { Data(text.precomposedStringWithCanonicalMapping.utf8).base64EncodedString() }
        func money(_ value: Double) -> String { NSDecimalNumber(value: value).decimalValue.description }
        var lines = p.salaries.map { "S|\($0.number)|\(money($0.amount))|\(field($0.name))|\(field($0.rank))|\(field($0.workplace))" }
        lines += p.cuts.map { "D|\(field($0.title))|\(money($0.amount))|\(field($0.name))" }
        let text = "\(period)|\(field(key))\n" + lines.sorted().joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02X", $0) }.joined()
    }
    private struct Person: Sendable {
        var salaries = [SalaryLine]()
        var cuts = [CutLine]()
        var name: String
        var salaryCount = 0, deductionCount = 0
        var bank = 0.0, agencies = 0.0
        var missing = false
        var cash = [Int64](), saved = [Int64]()
    }
    private var people = [String: Person]()
    var errors = [String]()
    var notices = [String]()

    private mutating func update(_ name: String, _ change: (inout Person) -> Void) {
        change(&people[ArabicText.matchKey(name), default: Person(name: name)])
    }
    mutating func deduction(_ name: String, _ amount: Double?, title: String = "") {
        update(name) { p in
            p.cuts.append(.init(name: name, title: title, amount: amount ?? 0))
            p.deductionCount += 1
            p.agencies += amount ?? 0
            if amount == nil { p.missing = true }
        }
    }
    mutating func salary(_ name: String, _ amount: Double?, unified: String = "", rank: String = "", workplace: String = "") {
        update(name) { p in
            p.salaries.append(.init(name: name, rank: rank, workplace: workplace, number: unified, amount: amount ?? 0))
            p.salaryCount += 1
            p.bank += amount ?? 0
            if amount == nil { p.missing = true }
        }
    }
    mutating func cash(_ name: String, _ amount: Int64) {
        update(name) { $0.cash.append(amount) }
    }
    mutating func finish(period: Int, ledger: Data, decisions: Data? = nil) {
        let confirmed = Self.decisions(decisions)[String(period)] ?? []
        var fixSource = !errors.isEmpty
        if period >= SalaryTrust.firstCashMonth {
            do {
                let saved = try SalaryTrust.decode(ledger)
                let rows = saved.cashMonths?.first { $0.period == period }?.rows ??
                    saved.entries.filter { $0.year * 100 + $0.month == period && $0.cashDetached != true }
                for row in rows { update(row.name) { $0.saved.append(row.amount) } }
            } catch { notices.append(error.localizedDescription) }
        }
        var bank = 0.0, agencies = 0.0
        for key in people.keys.sorted() {
            guard let p = people[key] else { continue }
            if period >= SalaryTrust.firstCashMonth && p.cash.sorted() != p.saved.sorted() {
                let left = p.cash.map(String.init).joined(separator: " + ")
                let right = p.saved.map(String.init).joined(separator: " + ")
                notices.append("\(p.name) · كاش \(left.isEmpty ? "غير وارد" : left) · أصل الأمانات \(right.isEmpty ? "غير وارد" : right)")
            }
            bank += p.bank
            agencies += p.agencies
            guard p.deductionCount > 0 || p.bank != 0 else { continue }
            let reason: String
            if key.isEmpty { reason = "اسم فارغ" }
            else if p.salaryCount == 0 { reason = "استقطاع بلا راتب" }
            else if p.missing { reason = "مبلغ ناقص" }
            else if p.bank != p.agencies { reason = "فرق استقطاعات" }
            else if p.salaryCount > 1 {
                let salaries = p.salaries.map { SalaryLine(name: $0.name, rank: $0.rank, workplace: $0.workplace,
                                                            number: Self.number($0.number), amount: $0.amount) }
                if salaries.contains(where: { $0.number.isEmpty }) {
                    reason = "اسم مكرر ورقم موحّد مفقود أو غير صالح"
                } else if Set(salaries.map { $0.number.drop(while: { $0 == "0" }) }).count != salaries.count {
                    reason = "اسم ورقم موحّد مكرران"
                } else {
                    var normalized = p
                    normalized.salaries = salaries
                    let token = Self.token(period, key, normalized)
                    let accepted = confirmed.contains(token)
                    reviews.append(.init(id: token, name: p.name, salaries: salaries, cuts: p.cuts, total: p.bank, confirmed: accepted))
                    if !accepted { errors.append("\(p.name) · راجع الاسم المكرر وأكّد مطابقة المجموع لهذا الشهر.") }
                    continue
                }
            } else { continue }
            fixSource = true
            errors.append("\(p.name) · \(reason) · المصارف \(p.bank.formatted()) · الجهات \(p.agencies.formatted())")
        }
        if bank != agencies { errors.insert("مجموع المصارف \(bank.formatted()) · الجهات دون التضمين \(agencies.formatted())", at: 0) }
        if fixSource || bank != agencies { errors.insert("صحّح الاسم أو المبلغ بملف المصدر وأعد استيراده لنفس الشهر ثم أعد الفحص.", at: 0) }
        people.removeAll()
    }

    func blockers(_ report: TransferBookCoverage, failures: [String] = []) -> [String] {
        var result = errors + report.warnings
        if !report.complete {
            result.append("راجع تفاصيل المطابقة وربط الحسابات والكتب. أزل الربط المكرر وأكمل الناقص وراجع ضمان العقود في كشف البنك.")
            result.append("المطلوب \(report.required.formatted()) · المغطى \(report.covered.formatted())")
            for row in report.rows where row.needsReview {
                result.append(([row.title, "الفرق \(row.difference.formatted())"] + row.notes).joined(separator: " · "))
            }
        }
        if !failures.isEmpty { result.append("راجع معاينة الكتب وحسابات الملفات التالية ثم أعد الفحص.") }
        return result + failures
    }
}


/// مقارنة البنود قبل جمعها حتى لا تخفي زيادة في كتاب نقصاً في كتاب آخر.
nonisolated struct TransferBookCoverage {
    struct Line: Identifiable, Equatable, Codable {
        let id: String
        let title: String
        var expected = 0.0
        var current = 0.0
        var deferred = 0.0
        var books: [String] = []
        var notes: [String] = []
        var category: String?
        var difference: Double { expected - current - deferred }
        var needsReview: Bool { difference != 0 || !notes.isEmpty }
    }
    struct Discrepancy: Equatable {
        let required: Double
        let covered: Double
        let rows: [Line]
    }

    var differenceNotice: String {
        required == covered ? tr("الإجمالي متوازن، لكن توجد فروقات بين البنود · عرض التفاصيل", "Balanced total with item differences · Show details") :
            tr("يوجد فرق في توزيع المبالغ · عرض التفاصيل", "Allocation differs · Show details")
    }
    var discrepancy: Discrepancy? {
        let differences = rows.filter { $0.difference != 0 }
        guard !differences.isEmpty || covered != required else { return nil }
        return Discrepancy(required: required, covered: covered, rows: differences)
    }

    var required: Double
    var rows: [Line]
    var warnings: [String]
    var groupTotals: [TransferCategory: Double] = [:]
    var covered: Double { rows.reduce(0) { $0 + $1.current + $1.deferred } }
    var missing: Double { rows.reduce(0) { $0 + max(0, $1.difference) } }
    var excess: Double { rows.reduce(0) { $0 + max(0, -$1.difference) } }
    var complete: Bool { warnings.isEmpty && rows.allSatisfy { !$0.needsReview } && required == covered }

    // Count the source once even if it was linked to two books. Never net
    // an unallocated source against an over-allocated one.
    static func distribution(_ rows: [Line]) -> [TransferCategory: Double] {
        var totals: [TransferCategory: Double] = [.anbar: 0, .rafidain: 0, .otherBanks: 0, .unresolved: 0]
        for row in rows where row.id != "bank-difference" && row.expected > 0 {
            let category = row.category.flatMap(TransferCategory.init(rawValue:)) ?? .anbar
            totals[row.needsReview ? .unresolved : category, default: 0] += row.expected
        }
        return totals
    }

    static func individualBooks(_ entities: [TransferEntity], revision: TransferDraftRevision, saved: Data) throws -> [String: [TransferLetterEntityLinks.Choice]] {
        let links = try TransferLetterEntityLinks.decode(saved)
        let settings = try revision.customization.isEmpty ? TransferLetterCustomizationStore() :
            JSONDecoder().decode(TransferLetterCustomizationStore.self, from: revision.customization)
        var result: [String: [TransferLetterEntityLinks.Choice]] = [:]
        for kind in TransferLetterDraftKind.allCases where kind.requiresEntity {
            let candidates = entities.filter { $0.payrollRecipient == nil && ($0.account != nil || (kind == .anbar && $0.isDirectAnbarBank)) &&
                $0.category == .anbar && (kind != .anbar || TransferRules.isAnbarBankSource($0.group.title)) }
            let found: TransferEntity?
            if let link = links[kind.rawValue] {
                found = TransferLetterEntityLinks.resolve(link, candidates: candidates, accountLinks: revision.payrollLinks) ??
                    TransferLetterEntityLinks.resolveUpdated(link, candidates: candidates, accountLinks: revision.payrollLinks,
                        bookID: kind.rawValue, customization: settings.effective(for: kind.rawValue))
            } else {
                found = try? TransferLetterEntityLinks.uniqueReferenceMatch(bookID: kind.rawValue, candidates: candidates,
                    references: revision.references, payerIBAN: revision.payerIBAN, accountLinks: revision.payrollLinks)
            }
            if let found { result[found.id, default: []].append(.init(id: kind.rawValue, title: kind.title)) }
        }
        return result
    }

    static func calculate(bank: BankStatementSummary, figures: TransferLetterFigures, entities: [TransferEntity],
                          batch: ContractTransferBatch?, individual: [String: [String]], stale: Bool, treasury: [String: [String: Double]] = [:]) -> Self {
        var lines: [String: Line] = [:]
        var order: [String] = []
        func update(_ key: String, _ title: String, _ change: (inout Line) -> Void) {
            if lines[key] == nil { order.append(key); lines[key] = Line(id: key, title: title) }
            change(&lines[key]!)
        }
        func key(_ entity: TransferEntity) -> String {
            entity.payrollRecipient.map { "payroll|" + $0 } ?? ("deduction|" + entity.group.title)
        }
        let deductions = entities.filter { $0.payrollRecipient == nil }
        for entity in deductions {
            update(key(entity), entity.group.title) { $0.expected += entity.group.total }
        }
        let delta = bank.bankDeductions + bank.treasury.total - deductions.reduce(0) { $0 + $1.group.total }
        if delta != 0 {
            update("bank-difference", tr("فرق استقطاعات المصارف وملف الجهات", "Bank and execution deductions difference")) {
                $0.expected = delta; $0.notes.append(tr("راجع مصادر الشهر", "Review monthly sources"))
            }
        }
        for recipient in TransferPayrollRecipient.allCases {
            update("payroll|" + recipient.rawValue, recipient.title) { $0.expected = recipient.amount(figures) }
        }
        var seen = Set<String>()
        func allocate(_ entity: TransferEntity, held: Bool) {
            let title = entity.group.title
            var books = batch == nil ? individual[entity.id] ?? [] : []
            switch entity.category {
            case .rafidain: books.append(TransferLetterDraftKind.rafidain.title)
            case .otherBanks: books.append(TransferLetterDraftKind.otherBanks.title)
            case .anbar: if batch != nil && entity.payrollRecipient == nil { books.append(title) }
            case .unresolved: break
            }
            update(key(entity), title) { line in
                line.category = entity.category.rawValue
                let issues = TransferRules.issues(entity)
                var notes = issues
                if !seen.insert((held ? "held|" : "current|") + key(entity)).inserted { notes.append("تكرر البند في الدفعة نفسها") }
                if entity.category == .unresolved { notes.append(tr("تحتاج الجهة إلى تصنيف", "Classify the beneficiary")) }
                if books.isEmpty { notes.append(tr("بلا كتاب مرتبط", "No linked letter")) }
                if books.count > 1 { notes.append(tr("مرتبط بأكثر من كتاب", "Linked to multiple letters")) }
                for note in notes where !line.notes.contains(note) { line.notes.append(note) }
                guard issues.isEmpty, entity.category != .unresolved else { return }
                for book in books {
                    if !line.books.contains(book) { line.books.append(book) }
                    if held { line.deferred += entity.group.total } else { line.current += entity.group.total }
                }
            }
        }
        if let batch {
            for part in batch.parts {
                if let item = part.portion(.current) { allocate(item, held: false) }
                if let item = part.portion(.deferred) { allocate(item, held: true) }
            }
        } else { for entity in entities { allocate(entity, held: false) } }

        func fixed(_ key: String, _ title: String, _ expected: Double, _ amount: Double?, _ book: String, held: Bool = false) {
            update(key, title) { line in
                line.expected = expected
                if let amount { line.books = [book]; if held { line.deferred = amount } else { line.current = amount } }
            }
        }
        fixed("cash", tr("رواتب الكاش", "Cash salaries"), bank.cashNet, figures.payrollCash, TransferLetterDraftKind.cash.title)
        fixed("unknown", tr("رواتب غير مصنفة", "Unclassified salaries"), bank.unclassifiedNet, nil, "")
        let food = FoodContractReport.Split(total: bank.breakdown["شركة عراق الجوال"] ?? 0)
        let company = tr("شركة عراق الجوال", "Iraq Al-Jawwal Company")
        fixed("company", company, food.company, figures.foodCompany, company)
        fixed("foodTax", TransferLetterDraftKind.foodTax.title, food.tax, figures.foodTax, TransferLetterDraftKind.foodTax.title)
        fixed("income", tr("الضريبة", "Income tax"), bank.breakdown["الضريبة"] ?? 0, figures.incomeTax, TransferLetterDraftKind.taxSocial.title)
        fixed("social", tr("الحماية الاجتماعية", "Social protection"), bank.breakdown["الحماية الاجتماعية"] ?? 0, figures.socialProtection, TransferLetterDraftKind.taxSocial.title)
        fixed("contracts", TransferLetterDraftKind.contracts.title, bank.contractContribution, batch?.guarantee ?? figures.contractTotal,
              TransferLetterDraftKind.contracts.title, held: batch != nil)
        for id in treasury.keys.sorted() where id == "treasury_schools" {
            let book = tr("رسم الطابع وبناء المدارس", "Stamp duty and school construction")
            for (source, amount) in (treasury[id] ?? [:]).sorted(by: { $0.key < $1.key }) {
                update(id + "|" + source, source) { $0.books = [book]; $0.expected = amount; $0.current = amount }
            }
        }
        let required = bank.bankTotal - bank.cardNet + (treasury["treasury_schools"]?.values.reduce(0,+) ?? 0) // BankStatementSummary excludes the three manual amounts.
        let rows = order.compactMap { lines[$0] }.filter { $0.expected != 0 || $0.current != 0 || $0.deferred != 0 || !$0.notes.isEmpty }
        var warnings: [String] = []
        if !bank.executionMatched { warnings.append(bank.treasury.error ?? tr("راجع مطابقة استقطاعات المصارف مع ملف الجهات.", "Review bank deductions against the execution file.")) }
        if bank.payrollCount == 0 || bank.missingNet > 0 || bank.unclassifiedCount > 0 { warnings.append(tr("راجع صافي الرواتب وطريقة الدفع.", "Review payroll net and payment methods.")) }
        if figures.contractOverrideStale || (bank.contractCount > 0 && figures.contractTotal == nil) { warnings.append(tr("راجع مبلغ ضمان العقود.", "Review the contract guarantee.")) }
        if stale { warnings.append(tr("تغيّر استيراد الشهر بعد اعتماد الفصل.", "Monthly data changed after the split.")) }
        if rows.reduce(0, { $0 + $1.expected }) != required { warnings.append(tr("تفصيل البنود لا يطابق كشف البنك.", "Source items do not add up to the bank statement.")) }
        return Self(required: required, rows: rows, warnings: warnings, groupTotals: distribution(rows))
    }
}
