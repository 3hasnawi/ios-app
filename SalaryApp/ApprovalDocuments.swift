import Foundation
import SwiftData

extension MonthlyTransferApproval {
    /// Capture output from the same renderers used by preview, before committing the approval.
    @MainActor static func capture(month: PayrollMonth, figures: TransferLetterFigures, report: TransferBookCoverage,
                                  revision: TransferDraftRevision, entities: [TransferEntity], batch: ContractTransferBatch?,
                                  links: Data, library: Data, date: Date) async throws -> ([File], [String]) {
        let container = SharedModel.container
        let styles = try revision.customization.isEmpty ? TransferLetterCustomizationStore() :
            JSONDecoder().decode(TransferLetterCustomizationStore.self, from: revision.customization)
        let names = Set(report.rows.filter { $0.current > 0 }.flatMap(\.books))
        var files: [File] = []
        var failures: [String] = []
        func collect(_ title: String, _ make: () async throws -> [URL]) async throws {
            do {
                let urls = try await make()
                defer { for dir in Set(urls.map { $0.deletingLastPathComponent() }) { try? FileManager.default.removeItem(at: dir) } }
                let group = try urls.enumerated().map { index, url in
                    File(title: index > 0 && url.pathExtension == "pdf" ? title + " - " + url.deletingPathExtension().lastPathComponent : title,
                         ext: url.pathExtension.lowercased(), data: try Data(contentsOf: url))
                }
                files += group
            } catch is CancellationError { throw CancellationError() }
            catch { failures.append(title + " · " + error.localizedDescription) }
            try Task.checkCancellation()
        }
        if let batch {
            for destination in ContractTransferDestination.all(batch, .current) {
                let title: String = switch destination {
                case .group(.rafidain): TransferLetterDraftKind.rafidain.title
                case .group(.otherBanks): TransferLetterDraftKind.otherBanks.title
                default: destination.title(batch, .current)
                }
                try await collect(title) {
                    try await Task.detached {
                        try ContractTransferExport.files(batch: batch, phase: .current, destination: destination,
                            references: revision.references, customization: revision.customization, font: revision.boldFont, date: date)
                    }.value
                }
            }
        }
        let individual = try batch == nil ? TransferBookCoverage.individualBooks(entities, revision: revision, saved: links) : [:]
        var targets = TransferLetterDraftKind.allCases.map { ($0.rawValue, $0.title, Optional($0)) }
        targets.append(("food_company", tr("شركة عراق الجوال", "Iraq Al-Jawwal Company"), nil))
        for (id, title, kind) in targets where names.contains(title) {
            if batch != nil && (kind?.requiresEntity == true || [.rafidain, .otherBanks, .contracts].contains(kind)) { continue }
            let entity = entities.first { individual[$0.id]?.contains(where: { $0.id == id }) == true }
            if kind?.requiresEntity == true && entity == nil { continue }
            try await collect(title) {
                try await Task.detached {
                    var plan: TransferIndividualPlan?
                    var cash: TransferCashList?
                    if let kind, kind.requiresEntity {
                        guard let entity else { throw TransferWordDraftGenerator.Failure.incomplete }
                        let rows = try await ReportEngine(modelContainer: container).rows(for: entity.group)
                        let type: TransferIndividualPlan.Kind = switch kind {
                        case .ramadi: .ramadi
                        case .housing: .housing
                        case .water: .water
                        default: .rafidainAnbar
                        }
                        plan = try TransferIndividualPlan(kind: type, group: entity.group, rows: rows, missingAmounts: entity.missingAmounts)
                    } else if kind == .cash { cash = try await TransferCashListEngine(modelContainer: container).list(month: figures.month) }
                    let selected: [TransferEntity]
                    switch kind {
                    case .rafidain: selected = entities.filter { $0.category == .rafidain }
                    case .otherBanks: selected = entities.filter { $0.category == .otherBanks }
                    default: selected = entities
                    }
                    let result = try TransferWordDraftGenerator.make(bookID: id, figures: figures, entities: selected, entity: entity,
                        individualPlan: plan, cashList: cash, references: revision.references, accountLinks: revision.payrollLinks,
                        payerName: revision.payerName, payerIBAN: revision.payerIBAN, customization: styles.effective(for: id),
                        sakkalBold: revision.boldFont.isEmpty ? nil : revision.boldFont, adaptivePDF: true, valueDate: date)
                    return [result.letter] + (result.csv.map { [$0] } ?? [])
                }.value
            }
        }
        let active = try batch == nil ? LinkedLetterTransfers.choices(entities, revision: revision, saved: links, library: library) : [:]
        let selectedTemplates = Set(active.values.flatMap { $0.filter(\.custom).map(\.id) })
        for template in try CustomTransferTemplate.decode(library) where selectedTemplates.contains(template.id.uuidString.lowercased()) && names.contains(template.title) {
            try await collect(template.title) {
                [try await CustomLetterDocument.make(styles.customHeading(template), month: month, monthName: figures.month, phase: .current)]
            }
        }
        for id in ["treasury_guarantee", "treasury_schools"] {
            let rows = report.rows.filter { line in
                guard line.current > 0 else { return false }
                if id == "treasury_guarantee" {
                    return batch == nil && line.id.hasPrefix("deduction|") &&
                        TreasuryMatch.isTitle(ArabicText.normalize(line.title)) &&
                        line.books == [tr("كتاب التضمين", "Guarantee letter")]
                }
                return line.id.hasPrefix(id + "|")
            }
            guard let title = rows.first?.books.first, let copy = ReviewedTreasuryLetter.recent[id],
                  copy.key == BankStatementCache.shared.key(for: month), copy.payer == revision.payerIBAN,
                  (id != "treasury_guarantee" || (copy.accounts == revision.accounts && copy.categories == revision.categories && copy.payrollLinks == revision.payrollLinks)),
                  copy.settings == revision.customization, copy.references == revision.references,
                  copy.items == Set(rows.map(\.title)) else { continue }
            files.append(.init(title: title, ext: "pdf", data: copy.pdf))
        }
        for category in [TransferCategory.rafidain, .otherBanks] {
            let title = category == .rafidain ? TransferLetterDraftKind.rafidain.title : TransferLetterDraftKind.otherBanks.title
            let selected = batch?.parts(.current, category: category) ?? entities.filter { $0.category == category }
            guard !selected.isEmpty else { continue }
            do {
                let scope = batch == nil ? "" : ContractTransferPhase.current.referenceScope(month: figures.month)
                let payer = batch?.payer ?? revision.payerName, iban = batch?.iban ?? revision.payerIBAN
                let existing = files.first { $0.title == title && $0.ext == "csv" }
                let csv = try existing?.data ?? TransferRules.csv(selected, category: category, month: figures.month, payer: payer, payerIBAN: iban, date: date, referenceScope: scope)
                _ = try TransferGroupCSVCheck.validate(csv, entities: selected, category: category, month: figures.month,
                    payer: payer, payerIBAN: iban, referenceScope: scope)
                if existing == nil { files.append(.init(title: title, ext: "csv", data: csv)) }
            } catch { failures.append(title + " · CSV · " + error.localizedDescription) }
        }
        var seen = Set<[String]>()
        for file in files where !seen.insert([file.title, file.ext]).inserted {
            failures.append(file.title + " · تكرر الملف. صحّح عنوان الكتاب أو ربطه.")
        }
        let captured = Set(files.filter { $0.ext == "pdf" && !$0.data.isEmpty }.map(\.title))
        for title in names.subtracting(captured).sorted() where !failures.contains(where: { $0.hasPrefix(title + " · ") }) {
            failures.append(title + " · افتح معاينة الكتاب لحفظ ملفه مع الاعتماد.")
        }
        return (files, failures)
    }
}

extension ReportEngine {
    func approvalChecks(month: String, ledger: Data, decisions: Data) throws -> ApprovalChecks {
        var audit = ApprovalChecks()
        let period = MonthName.sortKey(month)
        let cuts = try modelContext.fetch(FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == month }))
        for cut in cuts where DeductionStatus.read(cut.note, amount: cut.amount) == nil &&
            !TreasuryMatch.isTitle(ArabicText.normalize(cut.title)) {
            audit.deduction(cut.employeeName, cut.amount, title: cut.title)
        }
        let field = "مجموع استقطاعات المصارف"
        let normalized = ArabicText.normalize(field)
        let employees = try modelContext.fetch(FetchDescriptor<Employee>(predicate: #Predicate { $0.month == month }))
        for employee in employees {
            try Task.checkCancellation()
            let data = employee.details
            let raw = data[field] ?? data.first { ArabicText.normalize($0.key) == normalized }?.value
            let amount = raw.flatMap(ArabicText.number(from:)) ?? employee.items[field]
                ?? employee.items.first { ArabicText.normalize($0.key) == normalized }?.value
            audit.salary(employee.name, amount, unified: data["الرقم الموحد"] ?? "",
                         rank: employee.rank, workplace: employee.workplace)
            guard period >= SalaryTrust.firstCashMonth else { continue }
            do {
                if let row = try SalaryTrustCash.entry(period: period, payment: data["طريقة الدفع"] ?? "", name: employee.name,
                    rank: "", workplace: "", net: employee.netSalary, columns: nil) {
                    audit.cash(employee.name, row.amount)
                }
            } catch { audit.errors.append(employee.name + " · " + error.localizedDescription) }
        }
        audit.finish(period: period, ledger: ledger, decisions: decisions)
        return audit
    }
}
