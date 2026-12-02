import Foundation

/// مقارنة البنود قبل جمعها حتى لا تخفي زيادة في كتاب نقصاً في كتاب آخر.
nonisolated struct TransferBookCoverage {
    struct Line: Identifiable {
        let id: String
        let title: String
        var expected = 0.0
        var current = 0.0
        var deferred = 0.0
        var books: [String] = []
        var notes: [String] = []
        var difference: Double { expected - current - deferred }
        var needsReview: Bool { difference != 0 || !notes.isEmpty }
    }
    var required: Double
    var rows: [Line]
    var warnings: [String]
    var covered: Double { rows.reduce(0) { $0 + $1.current + $1.deferred } }
    var missing: Double { rows.reduce(0) { $0 + max(0, $1.difference) } }
    var excess: Double { rows.reduce(0) { $0 + max(0, -$1.difference) } }
    var complete: Bool { warnings.isEmpty && rows.allSatisfy { !$0.needsReview } && required == covered }

    static func individualBooks(_ entities: [TransferEntity], revision: TransferDraftRevision, saved: Data, library: Data = Data()) throws -> [String: [String]] {
        let links = try TransferLetterEntityLinks.decode(saved)
        let settings = try revision.customization.isEmpty ? TransferLetterCustomizationStore() :
            JSONDecoder().decode(TransferLetterCustomizationStore.self, from: revision.customization)
        var result: [String: [String]] = [:]
        for kind in TransferLetterDraftKind.allCases where kind.requiresEntity {
            let candidates = entities.filter { $0.payrollRecipient == nil && ($0.account != nil || (kind == .anbar && $0.isDirectAnbarBank)) &&
                (kind != .anbar || $0.category == .anbar) }
            let found: TransferEntity?
            if let link = links[kind.rawValue] {
                found = TransferLetterEntityLinks.resolve(link, candidates: candidates, accountLinks: revision.payrollLinks) ??
                    TransferLetterEntityLinks.resolveUpdated(link, candidates: candidates, accountLinks: revision.payrollLinks,
                        bookID: kind.rawValue, customization: settings.effective(for: kind.rawValue))
            } else {
                found = try? TransferLetterEntityLinks.uniqueReferenceMatch(bookID: kind.rawValue, candidates: candidates,
                    references: revision.references, payerIBAN: revision.payerIBAN, accountLinks: revision.payrollLinks)
            }
            if let found { result[found.id, default: []].append(kind.title) }
        }
        let templates = try CustomTransferTemplate.decode(library).filter { $0.transferLink != nil }
        for entry in entities where entry.category == .anbar && result[entry.id] == nil {
            let titles = templates.compactMap { template -> String? in
                guard LinkedLetterTransfers.matches(template, entry) else { return nil }
                if let source = template.transferLink?.entryId {
                    return source == LinkedLetterTransfers.sourceID(entry) ? template.title : nil
                }
                return entities.filter { LinkedLetterTransfers.matches(template, $0) }.count == 1 ? template.title : nil
            }
            if !titles.isEmpty { result[entry.id] = titles }
        }
        return result
    }

    static func calculate(bank: BankStatementSummary, figures: TransferLetterFigures, entities: [TransferEntity],
                          batch: ContractTransferBatch?, individual: [String: [String]], stale: Bool) -> Self {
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
        let delta = bank.bankDeductions - deductions.reduce(0) { $0 + $1.group.total }
        if delta != 0 {
            update("bank-difference", tr("فرق استقطاعات المصارف وملف الجهات", "Bank and execution deductions difference")) {
                $0.expected = delta; $0.notes.append(tr("راجع مصادر الشهر", "Review monthly sources"))
            }
        }
        for recipient in TransferPayrollRecipient.allCases {
            update("payroll|" + recipient.rawValue, recipient.title) { $0.expected = recipient.amount(figures) }
        }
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
                let issues = TransferRules.issues(entity)
                var notes = issues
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
        let required = bank.bankTotal - bank.cardNet // BankStatementSummary excludes the three manual amounts.
        let rows = order.compactMap { lines[$0] }.filter { $0.expected != 0 || $0.current != 0 || $0.deferred != 0 || !$0.notes.isEmpty }
        var warnings: [String] = []
        if !bank.executionMatched { warnings.append(tr("راجع مطابقة استقطاعات المصارف مع ملف الجهات.", "Review bank deductions against the execution file.")) }
        if bank.payrollCount == 0 || bank.missingNet > 0 || bank.unclassifiedCount > 0 { warnings.append(tr("راجع صافي الرواتب وطريقة الدفع.", "Review payroll net and payment methods.")) }
        if figures.contractOverrideStale || (bank.contractCount > 0 && figures.contractTotal == nil) { warnings.append(tr("راجع مبلغ ضمان العقود.", "Review the contract guarantee.")) }
        if stale { warnings.append(tr("تغيّر استيراد الشهر بعد اعتماد الفصل.", "Monthly data changed after the split.")) }
        if rows.reduce(0, { $0 + $1.expected }) != required { warnings.append(tr("تفصيل البنود لا يطابق كشف البنك.", "Source items do not add up to the bank statement.")) }
        return Self(required: required, rows: rows, warnings: warnings)
    }
}
