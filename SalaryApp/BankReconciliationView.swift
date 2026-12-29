import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// دفتر محلي للمراجعة مقابل كشف المصرف الورقي، لا يثبت حصول الحركات آلياً.
struct BankReconciliationView: View {
    private var foodTotal: Double? { summary.breakdown["شركة عراق الجوال"] }
    let month: String
    let summary: BankStatementSummary
    let manual: BankManualAmounts
    let figures: TransferLetterFigures?
    let figuresFailure: String?
    let sourcesCurrent: Bool
    let refreshFailure: String?
    let entities: [TransferEntity]?
    @AppStorage(BankReconciliation.settingsKey) private var stored = Data()
    @AppStorage("bankStatementAccountName") private var accountName = ""
    @AppStorage("bankStatementIBAN") private var accountIBAN = ""
    @AppStorage("bankStatementBranch") private var accountBranch = "الأنبار"
    @AppStorage("bankStatementLocalAccount") private var localAccount = ""
    @State private var period: BankReconciliation.Period
    // Only reuse a validated ledger while its source still matches the stored bytes.
    @State private var validatedLedger: BankReconciliation.Ledger?
    @State private var loadedBytes: Data?
    @State private var calculations = PeriodTotals()
    private final class PeriodTotals {
        private var input: BankReconciliation.Period?
        private var result: BankReconciliation.Totals?

        func value(for period: BankReconciliation.Period) -> BankReconciliation.Totals? {
            if input != period {
                result = try? BankReconciliation.calculate(period)
                input = period
            }
            return result
        }
    }
    @State private var isLoaded = false
    @State private var editor: MovementDraft?
    @State private var pdf: URL?
    @State private var pdfPeriod: BankReconciliation.Period?
    @State private var pdfAccount: BankReconciliation.AccountDetails?
    @State private var pdfSources: [Suggestion] = []
    @State private var pdfDate = Date()
    @State private var pdfComplete = false
    @State private var preparing = false
    @State private var error: String?
    @State private var showConfirm = false
    @State private var showSuggestions = false
    @State private var showConfirmPeriod = false
    @State private var showManualConfirmation = false
    @State private var showUnconfirm = false
    @State private var draggedMovementID: UUID?

    @State private var showStamp = false
    @State private var stampText = ""

    init(month: String, summary: BankStatementSummary, manual: BankManualAmounts, figures: TransferLetterFigures?, figuresFailure: String?, entities: [TransferEntity]?, sourcesCurrent: Bool = true, refreshFailure: String? = nil) {
        self.sourcesCurrent = sourcesCurrent
        self.refreshFailure = refreshFailure
        self.month = month; self.summary = summary; self.manual = manual; self.figures = figures; self.figuresFailure = figuresFailure; self.entities = entities
        let now = Date()
        var initial = BankReconciliation.Period(month: month, start: now, end: now)
        initial.memberFirst = "باسم فواز نواف"; initial.memberSecond = "حميد زيدان خلف"
        initial.signatureDefaultsInitialized = true
        _period = State(initialValue: initial)
    }
    private var account: BankReconciliation.AccountDetails {
        .init(name: accountName, branch: accountBranch, localAccount: localAccount, iban: accountIBAN)
    }
    private var totals: BankReconciliation.Totals? { calculations.value(for: period) }
    private var unmatched: Int { period.movements.filter { !$0.matched }.count }
    private var unresolvedCount: Int { entities?.filter { $0.category == .unresolved }.count ?? 0 }
    private var incompleteSources: Int {
        entities?.filter { $0.category != .unresolved && !TransferRules.issues($0).isEmpty }.count ?? 0
    }
    private var missingSuggestions: Int {
        let used = Set(period.movements.compactMap(\.sourceID))
        return suggestedAmounts.filter { !used.contains($0.id) }.count
    }
    private var staleSources: [BankReconciliation.Movement] {
        let current = Dictionary(suggestedAmounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return period.movements.filter { movement in
            guard let id = movement.sourceID else { return false }
            guard let item = current[id] else { return true }
            return item.amount != movement.amount || Set(item.sourceLineIDs) != Set(movement.sourceLineIDs ?? []) || movement.direction != .debit
        }
    }
    private var contractAmount: Double? {
        summary.reconciliationContractAmount(figures: figures, acceptedMissing: period.acceptedContractMissing,
                                             acceptedAmount: period.acceptedContractAmount)
    }
    private var fundingDatesMatch: Bool {
        let funding = period.movements.filter { $0.isFunding == true }
        return !funding.isEmpty && funding.allSatisfy { BankReconciliation.day($0.date) == BankReconciliation.day(period.start) }
    }
    private var isComplete: Bool { totals?.fullyDisbursed == true }
    private var previewIsCurrent: Bool {
        pdfPeriod == period && pdfAccount == account && pdfSources == suggestedAmounts && pdfComplete == (period.isConfirmed || isComplete)
    }
    private var canEdit: Bool { isLoaded && !BackupManager.shared.isWorking && !ImportCenter.shared.isBusy && !StaffImportState.shared.isImporting }
    /// الفترة المعتمدة مقفلة للقراءة حتى «إلغاء الاعتماد» (مثل ويندوز).
    private var editable: Bool { canEdit && !period.isConfirmed }
    private func confirmedText(_ value: BankReconciliation.Period) -> String {
        guard let date = value.confirmedAt else { return "" }
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: AppSettings.locale,
                                    calendar: BankReconciliation.dayCalendar, timeZone: BankReconciliation.dayCalendar.timeZone)
        return "\(BankReconciliation.displayDate(date))، \(date.formatted(time))"
    }
    private func status(_ value: BankReconciliation.Period) -> String {
        if value.isConfirmed { return tr("معتمدة \(confirmedText(value))", "Confirmed \(confirmedText(value))") }
        if (try? BankReconciliation.calculate(value).fullyDisbursed) == true { return tr("مطابق · بانتظار الاعتماد", "Balanced · awaiting confirmation") }
        let matched = value.movements.filter(\.matched).count
        return tr("قيد العمل · \(Num.format(matched)) من \(Num.format(value.movements.count)) مؤشرة", "In progress · \(matched) of \(value.movements.count) checked")
    }
    private var visibleMovements: [BankReconciliation.Movement] {
        totals?.lines.map(\.movement) ?? period.movements
    }
    private var savedPeriods: [BankReconciliation.Period] {
        (validatedLedger?.periods ?? []).filter { $0.month == month }
    }
    var body: some View {
        List {
            if !sourcesCurrent {
                if let refreshFailure {
                    Label(refreshFailure, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                } else {
                    ProgressView(tr("جارٍ تحديث مبالغ الشهر", "Refreshing monthly amounts"))
                }
            }
            Group {
                periodSection
                summarySection
                addMovementSection
                movementSection
                finishSection
            }
            .disabled(!sourcesCurrent)
        }
        .environment(\.timeZone, BankReconciliation.dayCalendar.timeZone)
        .navigationTitle(tr("مطابقة حساب المصرف", "Bank account reconciliation"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .sheet(item: $editor) { draft in
            NavigationStack {
                BankReconciliationMovementEditor(draft: draft, period: period, error: $error) { movement in
                    var candidate = period
                    if let index = candidate.movements.firstIndex(where: { $0.id == movement.id }) {
                        candidate.movements[index] = BankReconciliation.replacing(candidate.movements[index], with: movement)
                    } else { candidate.movements.append(movement) }
                    return persist(candidate)
                }
            }
        }
        .sheet(isPresented: $showSuggestions) { NavigationStack { suggestions } }
        .fullScreenCover(isPresented: Binding(get: { pdf != nil }, set: { if !$0 { if let pdf { try? FileManager.default.removeItem(at: pdf) }; pdf = nil } })) {
            if let pdf, let pdfPeriod, let pdfAccount {
                BankReconciliationPreview(url: pdf, current: previewIsCurrent, excel: {
                    try await BankReconciliationPDF.excel(pdfPeriod, complete: pdfComplete, account: pdfAccount, issuedAt: pdfDate)
                })
            }
        }
        .confirmationDialog(tr("معاينة كشف المطابقة", "Preview reconciliation"), isPresented: $showConfirm, titleVisibility: .visible) {
            Button(tr("معاينة PDF", "Preview PDF")) { preview() }
        } message: { Text(tr("راجع الرصيد والحركات غير المؤشرة مع كشف المصرف الورقي قبل اعتماد الكشف.", "Review the balance and unchecked movements against the paper bank statement before accepting the statement.")) }
        .confirmationDialog(tr("اعتماد مطابقة الفترة", "Confirm reconciliation"), isPresented: $showConfirmPeriod, titleVisibility: .visible) {
            Button(tr("متابعة الاعتماد", "Continue")) {
                if isComplete { confirmPeriod() }
                else { showManualConfirmation = true }
            }
        } message: {
            Text(tr("راجعت الحركات والرصيد مع كشف المصرف الورقي. بعد الاعتماد تُقفل الفترة حتى إلغاء الاعتماد.", "I reviewed the movements and balance against the paper bank statement. Confirmation locks the period until removed."))
        }
        .alert(tr("تنبيهات المطابقة", "Reconciliation alerts"), isPresented: $showManualConfirmation) {
            Button(tr("أعتمد يدوياً رغم التنبيهات", "Confirm manually despite alerts"), role: .destructive) { confirmPeriod() }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("توجد تنبيهات في الملخص. أؤكد أنني راجعتها مع كشف المصرف وأتحمل مسؤولية الاعتماد اليدوي.", "There are alerts in the summary. I reviewed them against the bank statement and accept responsibility for manual confirmation."))
        }
        .confirmationDialog(tr("إلغاء اعتماد الفترة", "Remove confirmation"), isPresented: $showUnconfirm, titleVisibility: .visible) {
            Button(tr("إلغاء الاعتماد للتعديل", "Remove confirmation to edit"), role: .destructive) {
                var candidate = period; candidate.confirmedAt = nil; persist(candidate)
            }
        } message: { Text(tr("تعود الفترة «قيد العمل» للتعديل، ويلزم اعتمادها من جديد بعد المراجعة.", "The period returns to in progress for editing and must be confirmed again after review.")) }
        .alert(tr("رسم الطابع العدلي المسجّل", "Recorded judicial stamp"), isPresented: $showStamp) {
            TextField(tr("المبلغ بالدينار", "Amount in IQD"), text: $stampText).keyboardType(.decimalPad)
            Button(tr("اعتماد", "Confirm")) {
                if let n = AnnualDeductionAmount.parse(stampText) { confirmPeriod(judicial: Decimal(n)) }
                else { error = tr("راجع مبلغ الطابع العدلي.", "Check the judicial stamp amount.") }
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        }
        .alert(tr("تعذّرت العملية", "Operation failed"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(error ?? "") }
    }
    @ViewBuilder private var periodSection: some View {
        Section {
            if savedPeriods.count > 1 {
                Picker(tr("فترة محفوظة", "Saved period"), selection: Binding(get: { period.id }, set: { id in
                    if let saved = savedPeriods.first(where: { $0.id == id }) { period = BankReconciliation.preparedSignatures(saved) }
                })) { ForEach(savedPeriods) { value in Text("\(BankReconciliation.displayDate(value.start)) – \(BankReconciliation.displayDate(value.end)) · \(status(value))").tag(value.id) } }
            }
            if savedPeriods.contains(where: { $0.id == period.id }) {
                Label(status(period), systemImage: period.isConfirmed ? "lock.fill" : (isComplete ? "checkmark.circle.fill" : "pencil.circle"))
                    .foregroundStyle(period.isConfirmed || isComplete ? Color.green : Color.orange)
            }
            LabeledContent(tr("شهر التمويل والبيانات", "Funding and data month"), value: month)
            Group {
                BankReconciliationDateRow(title: tr("من", "From"), date: $period.start)
                BankReconciliationDateRow(title: tr("إلى", "To"), date: $period.end)
                BankReconciliationIntegerField(title: tr("الرصيد الافتتاحي", "Opening balance"), amount: $period.openingBalance)
            }.disabled(period.isConfirmed)
            Button(tr("حفظ الفترة", "Save period"), systemImage: "checkmark.circle") { persist(period) }.disabled(!editable)
            if let saved = savedPeriods.first(where: { $0.id == period.id }), saved != period {
                Button(tr("استعادة الفترة المحفوظة", "Restore saved period"), systemImage: "arrow.uturn.backward") { period = BankReconciliation.preparedSignatures(saved) }
            }
        } header: { Text(tr("الفترة", "Period")) } footer: {
            Text(tr("ابدأ بتمويل الشهر السابق وانتهِ قبل التمويل الجديد؛ يمكنك إدخال حركات يوم التمويل الجديد السابقة له. أدخل التمويل كدائن، ولا تضفه إلى الرصيد الافتتاحي مرة أخرى.", "Start at the previous funding and stop before the new funding; earlier movements on the new funding date may be included. Enter funding as a credit and do not count it again in the opening balance."))
        }
    }
    @ViewBuilder private var summarySection: some View {
        if let totals {
            Section(tr("ملخص الحساب", "Account summary")) {
                if !period.isConfirmed && !totals.fullyDisbursed && account.isIncomplete {
                    Label(tr("أكمل اسم الحساب والفرع وIBAN من إعداد الحساب لتظهر في الكشف.", "Complete the account name, branch and IBAN in Account settings so they appear on the statement."), systemImage: "info.circle")
                        .foregroundStyle(.orange)
                }
                LabeledContent(tr("التمويل", "Funding"), value: Money.format(Double(totals.funding)))
                LabeledContent(tr("مجموع الدائن", "Total credits"), value: Money.format(Double(totals.credits)))
                LabeledContent(tr("مجموع المدين", "Total debits"), value: Money.format(Double(totals.debits)))
                LabeledContent(tr("الرصيد الختامي", "Closing balance"), value: Money.format(Double(totals.balance)))
                if totals.fullyDisbursed {
                    Label(tr("مطابق · صُرف كامل المبلغ", "Balanced · fully disbursed"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if !period.isConfirmed {
                    ForEach(totals.outstandingRefunds) { item in
                        Label(tr("متبقي من \(item.movement.description): \(Money.format(Double(item.remaining)))", "Remaining from \(item.movement.description): \(Money.format(Double(item.remaining)))"), systemImage: "arrow.uturn.backward.circle")
                            .foregroundStyle(.orange)
                    }
                    if totals.funding > 0 && !fundingDatesMatch { Label(tr("تاريخ التمويل لا يوافق بداية الفترة؛ راجعه قبل الاعتماد.", "The funding date does not match the period start; review it before accepting."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if totals.funding == 0 { Label(tr("لم تُسجّل حركة التمويل بعد.", "No funding movement has been recorded."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if totals.balance != 0 { Label(tr("الرصيد الختامي ليس صفراً.", "The closing balance is not zero."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if unresolvedCount > 0 { Label(tr("\(Num.format(unresolvedCount)) جهة لم تُصنّف؛ مجموعاتها غير مكتملة.", "\(Num.format(unresolvedCount)) entities are unclassified; their groups are incomplete."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if incompleteSources > 0 { Label(tr("\(Num.format(incompleteSources)) جهة تحتاج مراجعة بياناتها في «تحويلات مالية».", "\(Num.format(incompleteSources)) entities need data review in Financial transfers."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if missingSuggestions > 0 { Label(tr("\(Num.format(missingSuggestions)) مبالغ مقترحة لم تُدرج؛ راجعها قبل اعتماد الكشف.", "\(Num.format(missingSuggestions)) suggested amounts were not added; review them before accepting the statement."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if !summary.executionMatched && (summary.executionCount > 0 || summary.bankDeductions != 0) { Label(tr("استقطاعات المصارف لا تطابق ملف جهات التنفيذ أو بيانات المطابقة ناقصة.", "Bank deductions do not match the execution data, or reconciliation data is incomplete."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if summary.missingNet > 0 {
                        Label(tr("بعض الرواتب بلا صافي؛ راجع المبالغ قبل الاعتماد.", "Some payroll rows lack net pay. Review the amounts before accepting."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    if summary.unreviewedContractNominal > 0 && contractAmount == nil {
                        Label(tr("بعض العقود بلا راتب اسمي؛ راجع مبلغ الضمان قبل الاعتماد.", "Some contracts lack nominal pay. Review the contribution before accepting."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    if !staleSources.isEmpty { Label(tr("تغيّرت مصادر مبالغ مقترحة؛ احذف الحركات المتأثرة وأضفها بعد المراجعة.", "Suggested source amounts changed; remove affected movements and add them again after review."), systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                    if unmatched > 0 { Label(tr("\(Num.format(unmatched)) حركة لم تؤشر مطابقتها مع الكشف الورقي.", "\(Num.format(unmatched)) movements are not checked against the paper statement."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
            }
        } else {
            Section { Text(tr("الفترة أو بيانات الحركات غير صالحة؛ راجعها قبل التصدير.", "The period or movement data is invalid; review it before exporting.")).foregroundStyle(.red) }
        }
    }
    @ViewBuilder private var addMovementSection: some View {
        if !period.isConfirmed, !isComplete, let figuresFailure {
            Section { Text(tr("تعذّر تحميل بعض مبالغ الكتب: \(figuresFailure)", "Some letter amounts could not be loaded: \(figuresFailure)")).foregroundStyle(.orange) }
        }
        Section {
            Button(tr("إضافة حركة", "Add movement"), systemImage: "plus.circle") { editor = MovementDraft(date: period.start) }.disabled(!editable)
            Button(tr("المبالغ المقترحة من التطبيق", "Suggested amounts from the app"), systemImage: "tray.and.arrow.down") { showSuggestions = true }.disabled(!editable)
        } footer: { Text(tr("أدخل تاريخ التنفيذ كما يظهر في كشف المصرف؛ تأكيد كتاب أو احتساب راتب لا يثبت تنفيذ حركة مصرفية.", "Enter the execution date shown on the bank statement; a confirmed letter or calculated salary is not proof of a bank movement.")) }
    }
    @ViewBuilder private var movementSection: some View {
        let movements = visibleMovements
        let staleIDs = Set(staleSources.map(\.id))
        Section {
            if period.movements.isEmpty { Text(tr("لا توجد حركات بعد.", "No movements yet.")).foregroundStyle(.secondary) }
            ForEach(movements) { movement in
                HStack(alignment: .top) {
                    Button {
                        var candidate = period
                        guard let index = candidate.movements.firstIndex(where: { $0.id == movement.id }) else { return }
                        candidate.movements[index].matched.toggle()
                        persist(candidate)
                    } label: { Image(systemName: movement.matched ? "checkmark.circle.fill" : "circle").foregroundStyle(movement.matched ? Color.green : Color.secondary) }
                    .buttonStyle(.plain).disabled(!editable)
                    Button { editor = MovementDraft(movement) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(movement.description).foregroundStyle(.primary)
                            if !period.isConfirmed && staleIDs.contains(movement.id) { Text(tr("تغيّر المصدر؛ احذف الحركة وأعد إضافتها.", "Source changed; delete and re-add this movement.")).font(.caption).foregroundStyle(.red) }
                            Text("\(BankReconciliation.displayDate(movement.date)) · \(movement.direction.title)")
                                .font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain).disabled(!editable)
                    Text(Money.format(Double(movement.amount))).font(.subheadline.monospacedDigit())
                    if editable {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(.secondary)
                            .padding(.leading, 8)
                            .accessibilityLabel(tr("اسحب لترتيب الحركة في اليوم نفسه", "Drag to reorder the movement within the same day"))
                            .onDrag {
                                draggedMovementID = movement.id
                                return NSItemProvider(object: movement.id.uuidString as NSString)
                            }
                    }
                }
                .contentShape(Rectangle())
                .appContextMenu(movement.description, icon: "arrow.left.arrow.right", detail: BankReconciliation.displayDate(movement.date) + " · " + movement.direction.title) {
                    CopyAmount(Double(movement.amount))
                    if editable {
                        ContextAction(tr("تعديل الحركة", "Edit movement"), systemImage: "pencil") { editor = MovementDraft(movement) }
                        ContextAction(movement.matched ? tr("إلغاء تأشير المطابقة", "Uncheck movement") : tr("تأشير المطابقة", "Check movement"), systemImage: movement.matched ? "circle" : "checkmark.circle") {
                            var candidate = period
                            if let index = candidate.movements.firstIndex(where: { $0.id == movement.id }) {
                                candidate.movements[index].matched.toggle()
                                persist(candidate)
                            }
                        }
                        if let index = movements.firstIndex(where: { $0.id == movement.id }) {
                            if index > 0 && BankReconciliation.day(movements[index - 1].date) == BankReconciliation.day(movement.date) {
                                ContextAction(tr("تحريك للأعلى", "Move up"), systemImage: "arrow.up") { moveMovement(movement.id, to: movements[index - 1].id) }
                            }
                            if index + 1 < movements.count && BankReconciliation.day(movements[index + 1].date) == BankReconciliation.day(movement.date) {
                                ContextAction(tr("تحريك للأسفل", "Move down"), systemImage: "arrow.down") { moveMovement(movement.id, to: movements[index + 1].id) }
                            }
                        }
                    }
                    ContextAction(tr("نسخ المبلغ", "Copy amount"), systemImage: "doc.on.doc") { copyToClipboard(String(movement.amount)) }
                    ContextAction(tr("نسخ البيان", "Copy description"), systemImage: "doc.on.doc") { copyToClipboard(movement.description) }
                    if editable {
                        ContextAction(tr("حذف الحركة", "Delete movement"), systemImage: "trash", role: .destructive) {
                            var candidate = period; candidate.movements.removeAll { $0.id == movement.id }; persist(candidate)
                        }
                    }
                }
                .onDrop(of: [UTType.text], delegate: ReconciliationMovementDrop(target: movement.id, dragging: $draggedMovementID) { source, target in
                    moveMovement(source, to: target)
                })
                .swipeActions {
                    Button(role: .destructive) {
                        var candidate = period; candidate.movements.removeAll { $0.id == movement.id }; persist(candidate)
                    } label: { Label(tr("حذف", "Delete"), systemImage: "trash") }.disabled(!editable)
                }
            }
        } header: { Text(tr("الحركات", "Movements")) } footer: { Text(tr("اضغط الدائرة بعد مراجعة الحركة. اسحب علامة الترتيب لحركات اليوم نفسه، أو اضغط مطولاً لخيارات الحركة.", "Check the circle after review. Drag the handle to reorder movements on the same day, or long-press for options.")) }
    }

    private func moveMovement(_ sourceID: UUID, to targetID: UUID) {
        guard editable, sourceID != targetID else { return }
        do { persist(try BankReconciliation.reorder(period, sourceID: sourceID, targetID: targetID)) }
        catch { self.error = error.localizedDescription }
    }
    @ViewBuilder private var finishSection: some View {
        Group {
        Section(tr("عضو اللجنة الأول · اليمين", "First committee member · right")) {
            TextField(tr("الرتبة", "Rank"), text: Binding(get: { period.firstRank ?? "عقيد الشرطة" }, set: { period.firstRank = $0 }))
            TextField(tr("الاسم", "Name"), text: $period.memberFirst)
            TextField(tr("المنصب", "Position"), text: Binding(get: { period.firstPosition ?? "مدير قسم التدقيق والرقابة الداخلية" }, set: { period.firstPosition = $0 }))
            LabeledContent(tr("تاريخ التوقيع · اليوم يُكتب يدوياً", "Signature date · enter the day by hand"), value: BankReconciliation.signatureDate(for: period))
        }
        Section(tr("عضو اللجنة الثاني · اليسار", "Second committee member · left")) {
            TextField(tr("الرتبة", "Rank"), text: Binding(get: { period.secondRank ?? "العميد" }, set: { period.secondRank = $0 }))
            TextField(tr("الاسم", "Name"), text: $period.memberSecond)
            TextField(tr("المنصب", "Position"), text: Binding(get: { period.secondPosition ?? "مدير الحسابات" }, set: { period.secondPosition = $0 }))
            LabeledContent(tr("تاريخ التوقيع · اليوم يُكتب يدوياً", "Signature date · enter the day by hand"), value: BankReconciliation.signatureDate(for: period))
            Button(tr("حفظ بيانات اللجنة", "Save committee details"), systemImage: "checkmark.circle") { persist(period) }.disabled(!editable)
        }
        }.disabled(period.isConfirmed)
        Section {
            if period.isConfirmed {
                Label(tr("اعتُمدت مطابقة هذه الفترة \(confirmedText(period)) وهي مقفلة للقراءة.", "This period was confirmed \(confirmedText(period)) and is read-only."), systemImage: "lock.fill")
                    .foregroundStyle(.green)
                Button(tr("معاينة الكشف المعتمد", "Preview confirmed statement"), systemImage: "doc.text.magnifyingglass") { preview() }
                    .disabled(!canEdit || totals == nil || preparing)
                Button(tr("إلغاء الاعتماد للتعديل", "Remove confirmation to edit"), systemImage: "lock.open", role: .destructive) { showUnconfirm = true }
                    .disabled(!canEdit || preparing)
            } else {
                if !period.movements.isEmpty && !isComplete {
                    Text(tr("راجع التنبيهات والكشف الورقي قبل الاعتماد؛ الكشف قبل الاعتماد يظهر «مسودة».", "Review the alerts and paper statement before confirming; the statement shows Draft until then."))
                        .font(.footnote).foregroundStyle(.orange)
                }
                Button(tr("اعتماد مطابقة الفترة", "Confirm reconciliation"), systemImage: "checkmark.shield") { showConfirmPeriod = true }
                    .disabled(!editable || totals?.canConfirm != true || preparing)
                if !isComplete && unmatched > 0 && !period.movements.isEmpty {
                    Text(tr("أشّر كل الحركات أولاً (بقي \(Num.format(unmatched))).", "Check all movements first (\(unmatched) left).")).font(.footnote).foregroundStyle(.secondary)
                }
                Button(tr("معاينة الكشف PDF", "Preview PDF"), systemImage: "doc.text.magnifyingglass") { if isComplete { preview() } else { showConfirm = true } }
                    .disabled(!canEdit || totals == nil || period.movements.isEmpty || preparing)
            }
            if preparing { ProgressView() }
        }
    }
    private var suggestions: some View {
        List {
            Section {
                ForEach(suggestedAmounts, id: \.id) { suggestion in
                    Button {
                        showSuggestions = false
                        let next = MovementDraft(date: period.start, description: suggestion.title, amount: suggestion.amount, sourceID: suggestion.id, sourceLineIDs: suggestion.sourceLineIDs)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { editor = next }
                    } label: {
                        LabeledContent(suggestion.title, value: Money.format(Double(suggestion.amount)))
                    }.disabled(period.movements.contains { $0.sourceID == suggestion.id })
                }
                if suggestedAmounts.isEmpty { Text(tr("لا توجد مبالغ مقترحة متاحة.", "No suggested amounts are available.")).foregroundStyle(.secondary) }
            } footer: { Text(tr("مبالغ مقترحة للمراجعة فقط. المجموعات والجهات من بيانات الشهر، وتاريخ التنفيذ يُختار من كشف المصرف. بعض الكتب قد تعتمد أكثر من بند؛ راجع الكشف وتجنب إضافة مبلغ مسجل سابقاً يدوياً.", "Suggestions are for review only. Groups and entities use monthly data; choose the execution date from the bank statement. Some books may cover multiple items; avoid re-adding manually recorded amounts.")) }
        }.navigationTitle(tr("المبالغ المقترحة", "Suggested amounts"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("تم", "Done")) { showSuggestions = false } } }
    }
    private struct Suggestion: Identifiable, Equatable { let id: String; let title: String; let amount: Int64; var sourceLineIDs: [String] = [] }
    private var suggestedAmounts: [Suggestion] {
        var values: [Suggestion] = []
        func add(_ id: String, _ title: String, _ value: Double, sourceLines: [String] = []) {
            guard value.isFinite, value > 0, value.rounded() == value, value <= Double(BankReconciliation.maximumAmount) else { return }
            values.append(.init(id: "\(month)|\(id)", title: title, amount: Int64(value), sourceLineIDs: sourceLines))
        }
        add("card", tr("رواتب البطاقة", "Card salaries"), summary.cardNet)
        add("cash", tr("رواتب الكاش", "Cash salaries"), summary.cashNet, sourceLines: ["payroll|\(month)|cashSalary"])
        add("unclassified", tr("رواتب غير مصنفة", "Unclassified salaries"), summary.unclassifiedNet)
        add("leave", tr("الإجازات المتراكمة", "Accumulated leave"), manual.accumulatedLeave)
        add("rewards", tr("مكافآت منتسبين", "Employee rewards"), manual.employeeRewards)
        for item in manual.additions { add(item.sourceKey, item.label, item.amount) }
        if let figures {
            func payrollIDs(_ values: [String]) -> [String] { values.map { "payroll|\(month)|\($0)" } }
            add("foodCompany", tr("شركة عراق الجوال", "Iraq Al-Jawwal Company"), figures.foodCompany, sourceLines: payrollIDs(["foodCompany"]))
            add("foodTax", tr("ضريبة عقد الإطعام", "Food contract tax"), figures.foodTax, sourceLines: payrollIDs(["foodTax"]))
            add("treasury", tr("الضريبة والحماية الاجتماعية", "Tax and social protection"), figures.treasuryTotal, sourceLines: payrollIDs(["incomeTax", "socialProtection"]))
        }
        if let contractAmount {
            add("contracts", tr("الضمان الاجتماعي للعقود", "Contract social security"), contractAmount,
                sourceLines: ["payroll|\(month)|contractNominal", "payroll|\(month)|contractRetirement"])
        }
        if let entities {
            let unresolved = entities.contains { $0.category == .unresolved }
            for category in [TransferCategory.rafidain, .otherBanks] {
                let group = entities.filter { $0.category == category }
                if !unresolved, !group.isEmpty, group.allSatisfy({ TransferRules.issues($0).isEmpty }) {
                    add("group|\(category.rawValue)", category.title, group.reduce(0.0) { $0 + $1.group.total }, sourceLines: group.map(\.id))
                }
            }
            for entity in entities where entity.category == .anbar && entity.missingAmounts == 0 {
                add("individual|\(entity.id)", entity.group.title, entity.group.total, sourceLines: [entity.id])
            }
        }
        return values
    }
    private func load() {
        do {
            let bytes = stored
            let data = try BankReconciliation.decode(bytes)
            loadedBytes = bytes
            validatedLedger = data
            if let value = data.periods.last(where: { $0.month == month }) {
                period = BankReconciliation.preparedSignatures(value)
            }
            isLoaded = true
        } catch { self.error = error.localizedDescription; isLoaded = false }
    }
    @discardableResult private func persist(_ value: BankReconciliation.Period, judicial: Decimal? = nil) -> Bool {
        guard canEdit else { return false }
        do {
            _ = try BankReconciliation.calculate(value)
            guard var ledger = validatedLedger, loadedBytes == stored else {
                isLoaded = false
                error = tr("تغيّر دفتر المطابقة. أعد فتح الفترة قبل الحفظ.", "The ledger changed. Reopen the period before saving.")
                return false
            }
            let before = ledger.periods
            if let index = ledger.periods.firstIndex(where: { $0.id == value.id }) { ledger.periods[index] = value }
            else { ledger.periods.append(value) }
            try BankReconciliation.checkLocked(before: before, after: ledger.periods)
            let key = MonthName.sortKey(value.month)
            if value.isConfirmed, !before.contains(where: { $0.id == value.id && $0.isConfirmed }),
               (202601...202611).contains(key), let foodTotal, !(ledger.taxMonths ?? []).contains(where: { $0.period == key }) {
                let snapshot = try MobileTaxMonth.fromFood(foodTotal, period: key, judicial: judicial)
                try MobileTaxMonth.validate([snapshot])
                ledger.taxMonths = (ledger.taxMonths ?? []) + [snapshot]
            }
            let data = try JSONEncoder().encode(ledger)
            validatedLedger = ledger
            loadedBytes = data
            stored = data
            period = value
            BackupManager.shared.markChanged(); return true
        } catch { self.error = error.localizedDescription; return false }
    }
    private func confirmPeriod(judicial: Decimal? = nil) {
        guard editable, totals?.canConfirm == true else {
            error = tr("تغيّرت بيانات الفترة؛ راجع الحركات قبل الاعتماد.", "The period changed; review the movements before confirming.")
            return
        }
        var candidate = period
        candidate.confirmedAt = Date()
        let key = MonthName.sortKey(candidate.month)
        if (202601...202606).contains(key), foodTotal != nil, judicial == nil,
           validatedLedger?.taxMonths?.contains(where: { $0.period == key }) != true {
            stampText = ""; showStamp = true; return
        }
        persist(candidate, judicial: judicial)
    }
    private func preview() {
        guard persist(period) else { return }
        let snapshot = period
        let accountSnapshot = account
        let complete = period.isConfirmed || isComplete
        let sources = suggestedAmounts
        preparing = true
        Task {
            defer { preparing = false }
            do {
                let issued = Date()
                let url = try await BankReconciliationPDF.make(snapshot, complete: complete, account: accountSnapshot, issuedAt: issued)
                guard snapshot == period, accountSnapshot == account, sources == suggestedAmounts, complete == (period.isConfirmed || isComplete) else {
                    try? FileManager.default.removeItem(at: url); throw BankReconciliation.Failure.invalid
                }
                pdfDate = issued; pdfPeriod = snapshot; pdfAccount = accountSnapshot; pdfSources = sources; pdfComplete = complete; pdf = url
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ReconciliationMovementDrop: DropDelegate {
    let target: UUID
    @Binding var dragging: UUID?
    let move: (UUID, UUID) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        dragging != nil && info.hasItemsConforming(to: [UTType.text])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        guard let source = dragging, let provider = info.itemProviders(for: [UTType.text]).first else { return false }
        dragging = nil
        _ = provider.loadObject(ofClass: NSString.self) { value, _ in
            guard let value = value as? NSString, value as String == source.uuidString else { return }
            DispatchQueue.main.async { move(source, target) }
        }
        return true
    }
}

private struct MovementDraft: Identifiable {
    var id = UUID()
    var date: Date
    var description = ""
    var amount: Int64 = 0
    var direction = BankReconciliation.Direction.debit
    var sourceID: String? = nil
    var sourceLineIDs: [String]? = nil
    var refundOf: UUID? = nil
    var isRefund = false
    var isFunding = false
    init(date: Date, description: String = "", amount: Int64 = 0, sourceID: String? = nil, sourceLineIDs: [String]? = nil) {
        self.date = date; self.description = description; self.amount = amount; self.sourceID = sourceID; self.sourceLineIDs = sourceLineIDs
    }
    init(_ value: BankReconciliation.Movement) {
        id = value.id; date = value.date; description = value.description; amount = value.amount; direction = value.direction
        sourceID = value.sourceID; sourceLineIDs = value.sourceLineIDs; refundOf = value.refundOf; isRefund = value.isRefund == true; isFunding = value.isFunding == true
    }
    var movement: BankReconciliation.Movement {
        .init(id: id, date: date, description: description, amount: amount, direction: direction, sourceID: sourceID, sourceLineIDs: sourceLineIDs, refundOf: refundOf, isRefund: isRefund, isFunding: isFunding)
    }
}

private struct BankReconciliationMovementEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: MovementDraft
    let period: BankReconciliation.Period
    @Binding var error: String?
    let save: (BankReconciliation.Movement) -> Bool
    var body: some View {
        Form {
            BankReconciliationDateRow(title: tr("تاريخ المصرف", "Bank date"), date: $draft.date)
            TextField(tr("البيان", "Description"), text: $draft.description)
            Picker(tr("نوع الحركة", "Direction"), selection: $draft.direction) { ForEach(BankReconciliation.Direction.allCases, id: \.self) { Text($0.title).tag($0) } }
                .onChange(of: draft.direction) { if draft.direction == .credit { draft.refundOf = nil } else { draft.isRefund = false; draft.isFunding = false } }
            BankReconciliationIntegerField(title: tr("المبلغ", "Amount"), amount: $draft.amount)
            if draft.direction == .credit {
                Toggle(tr("تمويل الشهر السابق", "Previous month's funding"), isOn: $draft.isFunding)
                    .onChange(of: draft.isFunding) { if draft.isFunding { draft.isRefund = false } }
                Toggle(tr("مبلغ مسترجع من جهة", "Refund from an entity"), isOn: $draft.isRefund)
                    .onChange(of: draft.isRefund) { if draft.isRefund { draft.isFunding = false } }
            }
            if draft.direction == .debit {
                Picker(tr("مرتبط بمبلغ مسترجع", "Related refund"), selection: $draft.refundOf) {
                    Text(tr("غير مرتبط", "Not linked")).tag(Optional<UUID>.none)
                    ForEach(period.movements.filter { $0.direction == .credit && $0.isRefund == true }) { value in
                        Text("\(value.description) · \(Money.format(Double(value.amount)))").tag(Optional(value.id))
                    }
                }
            }
            if BankReconciliation.day(draft.date) == BankReconciliation.day(period.end) {
                Text(tr("أدرج في اليوم الأخير الحركات التي سبقت التمويل الجديد فقط؛ التمويل الجديد لا يدخل في الكشف.", "On the final day, include only movements before the new funding; the new funding does not belong to this statement.")).font(.footnote).foregroundStyle(.orange)
            }
        }
        .navigationTitle(tr("حركة الحساب", "Account movement"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button(tr("حفظ", "Save")) { if save(draft.movement) { dismiss() } }.disabled(draft.amount <= 0 || draft.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }
        .alert(tr("تعذّر حفظ الحركة", "Could not save movement"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK"), role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}

private struct BankReconciliationIntegerField: View {
    let title: String
    @Binding var amount: Int64
    var body: some View {
        RefundAmountField(title, identifier: "reconciliationAmount", text: Binding(
            get: { amount == 0 ? "" : Num.digits(String(amount)) },
            set: { if let value = BankReconciliation.inputAmount($0) { amount = value } }
        ), acceptsText: { BankReconciliation.inputAmount($0) != nil })
        .frame(minHeight: 44)
    }
}

private struct BankReconciliationPreview: View {
    let url: URL
    let current: Bool
    let excel: () async throws -> URL
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !current { Text(tr("تغيّرت البيانات؛ أغلق المعاينة وأعد إعداد الكشف.", "Data changed; close the preview and prepare the statement again.")).foregroundStyle(.orange).padding() }
                PDFPreview(url: url)
            }
                .navigationTitle(tr("كشف المطابقة", "Reconciliation statement"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("تم", "Done")) { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { PrintPreviewButton(url: current ? url : nil) }
                    ToolbarItem(placement: .primaryAction) { ReportFileShareMenu(pdf: { url }, excel: excel).id(current).disabled(!current) }
                }
        }
    }
}

extension BankReconciliationPDF {
    static func excel(_ period: BankReconciliation.Period, complete: Bool, account: BankReconciliation.AccountDetails, issuedAt: Date) async throws -> URL {
        try await ReportFiles.table(name: "كشف مطابقة حساب البنك", format: .excel) {
            let totals = try BankReconciliation.calculate(period)
            var rows: [[String]] = [], credits: [Double?] = [], debits: [Double?] = [], balances: [Double?] = []
            func append(_ date: String, _ label: String, _ credit: Int64?, _ debit: Int64?, _ balance: Int64?) {
                rows.append([date, label, "", "", ""])
                credits.append(credit.map { Double($0) }); debits.append(debit.map { Double($0) }); balances.append(balance.map { Double($0) })
            }
            if period.openingBalance != 0 { append(date(period.start), "الرصيد الافتتاحي", nil, nil, period.openingBalance) }
            for line in totals.lines {
                let movement = line.movement
                append(date(movement.date), movement.description, movement.direction == .credit ? movement.amount : nil,
                       movement.direction == .debit ? movement.amount : nil, line.balance)
            }
            append("", "المجموع", totals.credits, totals.debits, totals.balance)
            for first in [true, false] {
                append("", BankReconciliation.signatureLines(period, first: first, issuedAt: issuedAt).joined(separator: " · "), nil, nil, nil)
            }
            let title = (complete ? "" : "مسودة · ") + "كشف مطابقة حساب البنك · " + date(period.start) + " – " + date(period.end)
            var sheet = ReportSheet(header: [account.name, account.branch, account.iban, "IQD"].joined(separator: " · "), title: title,
                                    columns: [.init(title: "التاريخ", width: 18, kind: .text), .init(title: "البيان", width: 58, kind: .text),
                                              .init(title: "دائن", width: 22, kind: .text), .init(title: "مدين", width: 22, kind: .text),
                                              .init(title: "الرصيد", width: 22, kind: .text)],
                                    rows: rows, amounts: Array(repeating: 0, count: rows.count), showTotal: false)
            sheet.workbookNumbers = [2: credits, 3: debits, 4: balances]
            return sheet
        }
    }
}
