import SwiftUI

@MainActor private final class RecentBookCoverage {
    static let shared = RecentBookCoverage()
    var latest: Result?
    struct Inputs: Equatable {
        let key: BankStatementCache.Key
        let revision: TransferDraftRevision
        let record: ContractTransferArchive.Record?
        let locale: String
        let links: Data
        let library: Data
        let itemSummary: Data?
        let manual: Data
    }
    struct Result {
        let pendingCount: Int
        let report: TransferBookCoverage
        let bank: BankStatementSummary
        let manual: BankManualAmounts
        let inputs: Inputs
    }
}

struct TransferBookCoverageView<ReviewLinks: View>: View {
    private typealias Inputs = RecentBookCoverage.Inputs
    private typealias Result = RecentBookCoverage.Result
    let month: BankStatementCache.Key
    let revision: TransferDraftRevision
    let figures: TransferLetterFigures
    let entities: [TransferEntity]
    let record: ContractTransferArchive.Record?
    let itemSummary: Data?
    @Binding var confirmations: [String: TransferBookCoverage.Discrepancy]
    var approvalMonth: PayrollMonth?
    @State private var preparing = false
    @State private var proposal: MonthlyTransferApproval?
    @State private var proposalInputs: Inputs?
    @State private var approvalError: String?
    @State private var confirmApproval = false
    var reviewAction: (() -> Void)? = nil
    var updateGroupTotals: (([TransferCategory: Double], Int) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder var reviewLinks: () -> ReviewLinks
    @AppStorage(TransferLetterEntityLinks.settingsKey) private var links = Data()
    @AppStorage("bankStatementManualAmounts") private var manualData = Data()
    @AppStorage(CustomTransferTemplate.settingsKey) private var library = Data()
    @State private var result: Result?
    @State private var failure: String?
    @State private var all = false
    @State private var pending: LinkChoice?
    @State private var linkError: String?

    private struct LinkChoice: Identifiable {
        let entity: TransferEntity
        let source: Inputs
        var id: String { entity.id }
    }

    private var inputs: Inputs { Inputs(key: month, revision: revision, record: record, locale: AppSettings.locale.identifier, links: links, library: library, itemSummary: itemSummary, manual: manualData) }

    var body: some View {
        if let reviewAction {
            Group {
                if let value = result, value.inputs == inputs {
                    let report = value.report
                    let net = report.required - report.covered
                    Section {
                        metric(tr("المطلوب حسب كشف البنك", "Required by bank statement"), report.required)
                        metric(tr("الموزّع على الكتب", "Allocated to letters"), report.covered)
                        HStack {
                            Text(tr("الفرق", "Difference"))
                            Text(net == 0 ? Money.format(0) : delta(net)).monospacedDigit()
                            Spacer()
                            if preparing { ProgressView() }
                            ApprovalBadge(approved: false) { prepare(value) }.disabled(preparing)
                        }
                        if report.discrepancy != nil {
                            Button(report.differenceNotice, action: reviewAction).font(.footnote.bold()).foregroundStyle(.red)
                        } else {
                            Button(tr("تفاصيل المطابقة", "Coverage details"), action: reviewAction).font(.footnote)
                        }
                        if let approvalError { Text(approvalError).foregroundStyle(.red) }
                    } header: { Text(tr("الدفعة الشاملة", "Monthly batch")) }
                } else if let failure {
                    PendingMonthlyApprovalSection()
                    Text(failure).foregroundStyle(.red)
                } else {
                    PendingMonthlyApprovalSection(message: tr("جارٍ مطابقة مبالغ الكتب…", "Checking letter amounts…"))
                }
            }.alert("مراجعة اعتماد الدفعة", isPresented: $confirmApproval) {
                Button("مراجعة") { proposal = nil; reviewAction() }
                Button("اعتماد مع التنبيهات") { commit() }
                Button("إلغاء", role: .cancel) { proposal = nil }
            } message: {
                if let proposal {
                    Text(([proposal.report.discrepancy == nil ? "توجد ملاحظات تحتاج مراجعة." : proposal.report.differenceNotice] + proposal.warnings).joined(separator: "\n"))
                }
            }.task(id: inputs) { await load() }
        } else { detail }
    }

    private func sourceMatches(_ source: Inputs, _ payroll: PayrollMonth) throws -> Bool {
        let defaults = UserDefaults.standard
        func data(_ key: String) -> Data { defaults.ledgerData(forKey: key) ?? Data() }
        let r = source.revision
        let held = try ContractTransferArchive.read(data(ContractTransferArchive.key)).activeRecord(for: payroll.name)
        return source == inputs && BankStatementCache.shared.key(for: payroll) == source.key && source.itemSummary == payroll.itemSummaryData &&
            source.record == held && source.links == data(TransferLetterEntityLinks.settingsKey) &&
            source.library == data(CustomTransferTemplate.settingsKey) && source.manual == data("bankStatementManualAmounts") &&
            r.accounts == data(ExecutionAccountStore.storageKey) && r.categories == data(TransferRules.settingsKey) &&
            r.payrollLinks == data("transferPayrollAccountLinks") && r.customization == data(TransferLetterCustomizationStore.settingsKey) &&
            r.references == data(TransferReferencePack.settingsKey) && r.boldFont == data(TransferHeaderFont.boldSettingsKey) &&
            r.regularFont == data(TransferHeaderFont.regularSettingsKey) && r.payerName == (defaults.string(forKey: "bankStatementAccountName") ?? "") &&
            r.payerIBAN == (defaults.string(forKey: "bankStatementIBAN") ?? "")
    }
    private func prepare(_ value: Result) {
        guard !preparing, let approvalMonth else { return }
        let source = inputs
        preparing = true
        approvalError = nil
        Task {
            defer { preparing = false }
            do {
                let date = Date.now, period = MonthName.sortKey(month.name)
                let batch = try record?.batch()
                let current = batch?.parts.compactMap { $0.portion(.current) } ?? entities
                // Approval can otherwise proceed with warnings after a group failed to generate.
                for entry in current {
                    if let account = entry.account, !account.iban.isEmpty, !account.swift.isEmpty,
                       !TransferRules.swiftMatchesIBAN(account.swift, account.iban) {
                        throw NSError(domain: "TransferFiles", code: 1, userInfo: [NSLocalizedDescriptionKey:
                            entry.group.title + " · " + tr("رمز SWIFT لا يطابق مصرف الآيبان.", "SWIFT does not match the IBAN bank.")])
                    }
                }
                let (files, failures) = try await MonthlyTransferApproval.capture(month: approvalMonth, figures: figures,
                    report: value.report, revision: revision, entities: entities, batch: batch, links: links, library: library, date: date)
                for file in files where file.ext.lowercased() == "csv" { try TransferRules.validateSavedCSV(file.data) }
                guard try sourceMatches(source, approvalMonth) else { throw TransferWordDraftGenerator.Failure.sourceChanged }
                let tax: MobileTaxMonth?
                if period > 202611, let gross = value.bank.breakdown["شركة عراق الجوال"] {
                    tax = try MobileTaxMonth.fromFood(gross, period: period, judicial: nil)
                } else { tax = nil }
                let categories = Dictionary(grouping: batch?.parts.map(\.entity) ?? entities, by: { LinkedLetterTransfers.sourceID($0) })
                let frozenRows = value.report.rows.map { line in
                    var frozen = line
                    frozen.category = categories[line.id]?.first?.category.rawValue ??
                        (line.books.isEmpty ? TransferCategory.unresolved.rawValue : TransferCategory.anbar.rawValue)
                    return frozen
                }
                let saved = MonthlyTransferApproval(id: UUID(), period: period, month: month.name, approvedAt: Int64(date.timeIntervalSince1970),
                    required: value.report.required, rows: frozenRows, warnings: value.report.warnings + failures,
                    payer: batch?.payer ?? revision.payerName, payerAccount: batch?.iban ?? revision.payerIBAN,
                    entries: current.map { .init(title: $0.group.title, beneficiary: $0.beneficiaryName, account: $0.account, amount: $0.group.total, category: $0.category) },
                    tax: tax, files: files)
                proposalInputs = source
                proposal = saved
                if saved.report.complete { commit() } else { confirmApproval = true }
            } catch { approvalError = error.localizedDescription }
        }
    }

    private func commit() {
        guard let saved = proposal, let source = proposalInputs else { return }
        defer { proposal = nil }
        Task {
            do {
                try await MonthlyTransferApproval.change(month:saved.month) { all in
                    guard let approvalMonth, try sourceMatches(source, approvalMonth),
                          !all.contains(where: { $0.period == saved.period && $0.cancelledAt == nil })
                    else { throw TransferWordDraftGenerator.Failure.sourceChanged }
                    all.append(saved)
                }
            } catch { approvalError = error.localizedDescription }
        }
    }

    private func confirmButton(_ difference: TransferBookCoverage.Discrepancy) -> some View {
        Button(tr("تأكيد الكتب", "Confirm letters"), systemImage: "checkmark") {
            confirmations[month.name] = difference
            if reviewAction == nil { dismiss() }
        }
    }

    private func discrepancy<Actions: View>(_ report: TransferBookCoverage, _ difference: TransferBookCoverage.Discrepancy,
                                           @ViewBuilder actions: () -> Actions) -> some View {
        let rows = difference.rows
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                Label(tr("تنبيه مطابقة الكتب", "Letter amount discrepancy") + " · " + month.name, systemImage: "exclamationmark.triangle.fill")
                Text(tr("أساس الدفعة \(Money.format(report.required)) · مجموع الكتب \(Money.format(report.covered))",
                        "Batch basis \(Money.format(report.required)) · Letter total \(Money.format(report.covered))"))
                if report.missing > 0 { Text(tr("إجمالي النقص", "Total shortfalls") + " " + Money.format(report.missing)) }
                if report.excess > 0 { Text(tr("إجمالي الزيادة", "Total excess") + " " + Money.format(report.excess)) }
                ForEach(Array(rows.prefix(3))) { row in discrepancyLine(row) }
                if rows.count > 3 {
                    DisclosureGroup(tr("بقية الفروقات (\(rows.count - 3))", "More differences (\(rows.count - 3))")) {
                        ForEach(Array(rows.dropFirst(3))) { row in discrepancyLine(row) }
                    }.tint(.red)
                }
                let remainder = report.required - report.rows.reduce(0) { $0 + $1.expected }
                if remainder != 0 {
                    Text(tr("فرق بين أساس الدفعة وتفصيل البنود", "Batch basis differs from the item breakdown") + " · " + delta(remainder))
                }
            }.fontWeight(.bold).foregroundStyle(.red)
            actions()
        }
    }

    private func discrepancyLine(_ row: TransferBookCoverage.Line) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.title + " · " + delta(row.difference))
            if row.id == "bank-difference" {
                Text(tr("راجِع استقطاعات كشف البنك وملف الجهات.", "Review the bank statement and deduction sources."))
            } else {
                Text(tr("المطلوب \(Money.format(row.expected)) · في الكتب \(Money.format(row.current + row.deferred))",
                        "Expected \(Money.format(row.expected)) · In letters \(Money.format(row.current + row.deferred))"))
                Text((row.books.isEmpty ? row.notes : row.books).joined(separator: "، "))
            }
        }.font(.footnote)
    }

    private func delta(_ amount: Double) -> String {
        (amount > 0 ? tr("نقص", "Shortfall") : tr("زيادة", "Excess")) + " " + Money.format(abs(amount))
    }

    @ViewBuilder private func summary(_ report: TransferBookCoverage) -> some View {
        metric(tr("المطلوب حسب كشف البنك", "Required by bank statement"), report.required)
        metric(tr("الموزّع على الكتب", "Allocated to letters"), report.covered)
        let net = report.required - report.covered
        let offset = net == 0 && (report.missing > 0 || report.excess > 0)
        LabeledContent(tr("الفرق", "Difference"), value: net == 0 ? Money.format(0) : delta(net))
            .bold().foregroundStyle(net != 0 || offset ? Color.red : Color.primary)
        if offset {
            Text(tr("توجد فروق بين البنود", "Individual items have differences")).font(.footnote.bold()).foregroundStyle(.red)
        }
    }

    private var detail: some View {
        List {
            if let value = result, value.inputs == inputs {
                let report = value.report
                if let difference = report.discrepancy {
                    discrepancy(report, difference) {
                        if confirmations[month.name] != difference { confirmButton(difference) }
                    }
                }
                Section {
                    Label(report.complete ? tr("جميع المبالغ مغطّاة", "All amounts covered") : tr("تحتاج المطابقة إلى مراجعة", "Review required"),
                          systemImage: report.complete ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .foregroundStyle(report.complete ? Color.green : Color.orange)
                    summary(report)
                    DisclosureGroup(tr("تفاصيل الاحتساب", "Calculation details")) {
                        metric(tr("مجموع كشف البنك", "Bank statement total"), value.bank.bankTotal + value.manual.total)
                        metric(tr("رواتب البطاقة", "Card salaries"), value.bank.cardNet)
                        metric(tr("الإجازات المتراكمة", "Accumulated leave"), value.manual.accumulatedLeave)
                        metric(tr("المكافآت", "Rewards"), value.manual.employeeRewards)
                        ForEach(value.manual.additions) { item in metric(item.label, item.amount) }
                    }
                    ForEach(report.warnings, id: \.self) { Text($0).foregroundStyle(.orange) }
                } header: { Text(month.name) } footer: {
                    Text(tr("تبيّن المطابقة المبالغ المدرجة في الكتب. يُتابع تنفيذ التحويل بصورة مستقلة.", "Coverage shows amounts allocated to letters. Execution is tracked separately."))
                }
                Section {
                    Picker(tr("عرض البنود", "Items"), selection: $all) {
                        Text(tr("تحتاج مراجعة", "Needs review")).tag(false)
                        Text(tr("كل البنود", "All items")).tag(true)
                    }.pickerStyle(.segmented)
                    ForEach(report.rows.filter { all || $0.needsReview }) { row in
                        DisclosureGroup {
                            metric(tr("مبلغ كشف البنك", "Bank amount"), row.expected)
                            metric(tr("الشاملة", "Current batch"), row.current)
                            metric(tr("المؤجلة", "Deferred batch"), row.deferred)
                            if !row.books.isEmpty { Text(row.books.joined(separator: "، ")) }
                            if row.needsReview, record == nil,
                               let entity = entities.first(where: { $0.payrollRecipient == nil && row.id == "deduction|" + $0.group.title }),
                               entity.category == .anbar, TransferRules.issues(entity).isEmpty {
                                if row.books.isEmpty, entity.account != nil {
                                    CreateEntityLetterButton(entry: entity, month: month.name, revision: revision)
                                }
                                Button(tr("ربط الجهة بكتاب", "Link entity to a letter"), systemImage: "link") {
                                    pending = LinkChoice(entity: entity, source: inputs)
                                }
                            }
                            ForEach(row.notes, id: \.self) { Text($0).foregroundStyle(.orange) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(row.title)
                                if row.difference != 0 {
                                    Text((row.difference > 0 ? tr("متبقٍ", "Remaining") : tr("زيادة", "Excess")) + "  " + Money.format(abs(row.difference)))
                                        .font(.footnote).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
                if !report.complete && record == nil { Section { reviewLinks() } }
            } else if let failure {
                Text(failure).foregroundStyle(.red)
            } else { ProgressView().frame(maxWidth: .infinity) }
        }
        .navigationTitle(tr("مطابقة كتب التحويل", "Transfer letter coverage"))
        .sheet(item: $pending) { choice in
            NavigationStack {
                List {
                    Section {
                        ForEach(TransferLetterDraftKind.allCases.filter { $0.requiresEntity &&
                            ($0 != .anbar || TransferRules.isAnbarBankSource(choice.entity.group.title)) }) { book in
                            Button(book.title) { saveLink(choice, book: book) }
                        }
                    } header: { Text(choice.entity.group.title) }
                }
                .navigationTitle(tr("ربط الجهة بكتاب", "Link entity to a letter"))
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { pending = nil } } }
            }
            .presentationDetents([.medium, .large])
        }
        .alert(tr("تعذّر حفظ الربط", "Could not save link"), isPresented: Binding(get: { linkError != nil }, set: { if !$0 { linkError = nil } })) {
            Button(tr("حسناً", "OK")) { linkError = nil }
        } message: { Text(linkError ?? "") }
        .task(id: inputs) { await load() }
    }

    private func saveLink(_ choice: LinkChoice, book: TransferLetterDraftKind) {
        pending = nil
        do {
            guard inputs == choice.source, record == nil,
                  BankStatementCache.shared.revision(for: month.name) == month.revision,
                  !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting,
                  !ContractBatchStore.busy else { throw TransferWordDraftGenerator.Failure.sourceChanged }
            let link = TransferLetterEntityLinks.Link(choice.entity)
            guard TransferLetterEntityLinks.resolve(link, candidates: entities.filter { $0.payrollRecipient == nil },
                      accountLinks: revision.payrollLinks)?.id == choice.id else { throw TransferWordDraftGenerator.Failure.sourceChanged }
            var saved = try TransferLetterEntityLinks.decode(links)
            saved[book.rawValue] = link
            links = try JSONEncoder().encode(saved)
            BackupManager.shared.markChanged()
        } catch { linkError = error.localizedDescription }
    }

    private func metric(_ title: String, _ value: Double) -> some View { LabeledContent(title, value: Money.format(value)).amountMenu(value) }

    private func apply(_ value: Result) {
        if let previous = confirmations[month.name], previous != value.report.discrepancy {
            confirmations.removeValue(forKey: month.name)
        }
        updateGroupTotals?(value.report.groupTotals, value.pendingCount)
        result = value
    }

    private func load() async {
        let source = inputs
        failure = nil
        if let previous = RecentBookCoverage.shared.latest, previous.inputs == source {
            apply(previous)
            return
        }
        if result?.inputs != source { updateGroupTotals?([:], 0) }
        do {
            let bank = try await BankStatementCache.shared.summary(for: source.key)
            try Task.checkCancellation()
            let manual = try source.manual.isEmpty ? [:] : JSONDecoder().decode([String: BankManualAmounts].self, from: source.manual)
            let task = Task.detached(priority: .userInitiated) { [record, entities, figures] in
                let batch = try record?.batch()
                let books = try batch == nil ? LinkedLetterTransfers.coverage(entities, revision: source.revision, saved: source.links, library: source.library) : [:]
                let amounts = PayrollItems.decodeSummary(source.itemSummary) ?? [:]
                let available = Set(amounts.filter { $0.value.total > 0 }.keys)
                let templates = try source.revision.customization.isEmpty ? TransferLetterCustomizationStore() :
                    JSONDecoder().decode(TransferLetterCustomizationStore.self, from: source.revision.customization)
                var treasury: [String: [String: Double]] = [:]
                for id in ["treasury_schools"] {
                    let names = TreasuryLetterRules.sources(book: id, saved: templates.effective(for: id).letterTemplate?.treasuryItems, available: available)
                    let selected = names.compactMap { $0 }
                    if Set(selected).count == names.count {
                        treasury[id] = amounts.filter { selected.contains($0.key) }.mapValues(\.total)
                    }
                }
                let report = TransferBookCoverage.calculate(bank: bank, figures: figures, entities: entities, batch: batch, individual: books,
                    stale: batch.map { $0.importedAt != source.key.importedAt } ?? false, treasury: treasury)
                let pending = LinkedLetterTransfers.anbarWithoutLetter(entities, covered: books)
                return (report, pending.count)
            }
            let (report, pendingCount) = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled, inputs == source else { return }
            let value = Result(pendingCount: pendingCount, report: report, bank: bank, manual: manual[bank.month] ?? BankManualAmounts(), inputs: source)
            RecentBookCoverage.shared.latest = value
            apply(value)
        } catch {
            guard !Task.isCancelled, inputs == source else { return }
            updateGroupTotals?([:], 0)
            result = nil
            failure = error.localizedDescription
        }
    }
}
