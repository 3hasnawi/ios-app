import SwiftData
import SwiftUI

private nonisolated struct LedgerEntry: Identifiable, Sendable {
    let id: PersistentIdentifier
    let person: DeductionPerson
    let agency: String
    let amount: Double?
    let status: String?
    let reference: DeductionCaseReference?
    let searchable: String
}

extension ReportEngine {
    fileprivate func ledgerEntries(month: String) throws -> [LedgerEntry] {
        let request = FetchDescriptor<Deduction>(predicate: #Predicate { $0.month == month })
        var entries: [LedgerEntry] = []
        for record in try modelContext.fetch(request) {
            try Task.checkCancellation()
            let person = DeductionPerson(key: record.matchKey, name: record.employeeName, detail: record.rank)
            let reference = DeductionCaseReference(note: record.note, amount: record.amount)
            let searchable = ArabicText.latinDigits(person.key + " " + ArabicText.matchKey(reference?.id ?? ""))
            entries.append(LedgerEntry(id: record.persistentModelID, person: person, agency: record.title,
                                       amount: record.amount, status: DeductionStatus.read(record.note, amount: record.amount),
                                       reference: reference, searchable: searchable))
        }
        // Cache the normalized name once; a month's ledger can have thousands of entries.
        return entries.sorted {
            if $0.person.key != $1.person.key { return $0.person.key < $1.person.key }
            if $0.agency != $1.agency { return $0.agency < $1.agency }
            return ($0.reference?.id ?? "") < ($1.reference?.id ?? "")
        }
    }
}

private nonisolated struct LedgerFilter: Hashable {
    var agency: String?
    var search = ""
}

private nonisolated struct LedgerResult: Sendable {
    let rows: [LedgerEntry]
    let people: Int
    let total: Double
    let hasAmounts: Bool

    init(_ entries: [LedgerEntry], filter: LedgerFilter) throws {
        let query = ArabicText.normalize(ArabicText.latinDigits(ArabicText.cleanQuery(filter.search)))
        let tokens = query.split(separator: " ")
        var selected: [LedgerEntry] = []
        var names = Set<String>()
        var sum = 0.0
        var amounts = false
        for row in entries {
            try Task.checkCancellation()
            if let agency = filter.agency, agency != row.agency { continue }
            guard tokens.allSatisfy({ row.searchable.contains($0) }) else { continue }
            selected.append(row)
            if !row.person.key.isEmpty { names.insert(ArabicText.latinDigits(row.person.key)) }
            if let amount = row.amount { sum += amount; amounts = true }
        }
        rows = selected
        people = names.count
        total = sum
        hasAmounts = amounts
    }

    func preview(month: String, format: ExportFormat = .pdf) async throws -> URL {
        let numeric = rows.filter { $0.amount != nil }
        let entities = Dictionary(grouping: numeric, by: \.agency).map { agency, records in
            let reportRows = records.enumerated().compactMap { i, entry -> ReportRow? in
                guard let amount = entry.amount else { return nil }
                return ReportRow(id: i, name: entry.person.name, rank: entry.person.detail, workplace: "",
                                 amount: amount, note: entry.reference?.title ?? "", entity: agency, personKey: entry.person.key)
            }
            let group = ReportGroup(kind: .deductions, month: month, title: agency, count: 0, total: 0, byEntity: false)
            return BulkExport.Entity(group: group.forMonth(month, rows: reportRows), rows: reportRows)
        }
        if let single = entities.first, entities.count == 1 {
            return try await ReportFiles.file(group: single.group, rows: single.rows, format: format)
        }
        if format == .excel { return try await BulkExport.excel(entities, category: .all, month: month, summary: true) }
        return try await BulkExport.pdf(entities, category: .all, month: month, summary: true)
    }
}

struct IPadDeductionLedger: View {
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse)]) private var months: [PayrollMonth]
    @AppStorage("reportMonth") private var selectedMonth = ""

    private var month: PayrollMonth? { months.first { $0.name == selectedMonth } ?? months.first }

    var body: some View {
        NavigationStack {
            Group {
                if let month {
                    LedgerMonthView(month: month.name) {
                        Picker(tr("الشهر", "Month"), selection: Binding(get: { month.name }, set: { selectedMonth = $0 })) {
                            ForEach(months) { item in Text(item.name).tag(item.name) }
                        }
                    }
                    .id("\(month.name)|\(month.importedAt.timeIntervalSince1970)|\(month.deductionCount)|\(StaffImportState.shared.version)")
                } else {
                    ContentUnavailableView(tr("لا توجد أشهر محفوظة", "No saved months"), systemImage: "calendar")
                }
            }
            .navigationTitle(tr("الاستقطاعات", "Deductions"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct LedgerMonthView<MonthPicker: View>: View {
    let month: String
    @ViewBuilder let monthPicker: () -> MonthPicker
    @State private var entries: [LedgerEntry]?
    @State private var agencies: [String] = []
    @State private var filter = LedgerFilter()
    @State private var applied: LedgerFilter?
    @State private var result: LedgerResult?
    @State private var selected: LedgerEntry?
    @State private var preview: StatementPDF?
    @State private var preparing = false
    @State private var error: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 720 && !typeSize.isAccessibilitySize
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    HStack {
                        monthPicker()
                        Picker(tr("جهة التنفيذ", "Agency"), selection: $filter.agency) {
                            Text(tr("كل الجهات", "All agencies")).tag(String?.none)
                            ForEach(agencies, id: \.self) { Text($0.orDash).tag(Optional($0)) }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                        if wide { searchBox }
                        previewButton
                    }
                    if !wide { searchBox }
                }
                .padding(12)
                Divider()
                if let result, applied == filter {
                    ledgerBody(result, width: geometry.size.width, wide: wide)
                    Divider()
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 20) { totals(result) }
                        VStack(alignment: .leading, spacing: 2) { totals(result) }
                    }
                    .font(.subheadline.weight(.semibold)).padding(10)
                    .frame(maxWidth: .infinity).background(.bar)
                } else if let error, entries == nil {
                    ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .sheet(item: $selected) { entry in
            NavigationStack {
                List {
                    Section {
                        LabeledContent(tr("الرتبة", "Rank"), value: entry.person.detail.orDash)
                        LabeledContent(tr("الاسم", "Name"), value: entry.person.name).personMenu(entry.person.name, month: month, entity: entry.agency)
                        LabeledContent(tr("المبلغ", "Amount"), value: entry.status ?? Money.format(entry.amount))
                        LabeledContent(tr("جهة التنفيذ", "Agency"), value: entry.agency.orDash)
                        LabeledContent(tr("رقم الإضبارة", "Case reference"), value: entry.reference?.title ?? "—")
                        LabeledContent(tr("الشهر", "Month"), value: month)
                    }
                    NavigationLink(tr("كشف استقطاعات المنتسب", "Employee deduction statement")) {
                        EmployeeDeductionsView(initialPerson: entry.person, initialEntity: entry.agency, initialReference: entry.reference)
                    }
                }
                .navigationTitle(tr("تفاصيل القيد", "Entry details"))
                .toolbar { Button(tr("إغلاق", "Close")) { selected = nil } }
            }
        }
        .fullScreenCover(item: $preview) { StatementPreview(file: $0) }
        .alert(tr("تعذّر تجهيز الكشف", "Couldn't prepare the statement"),
               isPresented: Binding(get: { entries != nil && error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK")) { error = nil }
        } message: { Text(error ?? "") }
        .task {
            let container = SharedModel.container, month = month
            do {
                let work = Task.detached(priority: .userInitiated) {
                    let rows = try await ReportEngine(modelContainer: container).ledgerEntries(month: month)
                    return (rows, Set(rows.map(\.agency)).sorted())
                }
                let (rows, titles) = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                agencies = titles
                entries = rows
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        .task(id: FilterRequest(loaded: entries != nil, filter: filter)) {
            guard let entries else { return }
            let requested = filter
            do {
                if !requested.search.isEmpty { try await Task.sleep(for: .milliseconds(150)) }
                let work = Task.detached(priority: .userInitiated) { try LedgerResult(entries, filter: requested) }
                let value = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                guard requested == filter else { return }
                result = value
                applied = requested
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private struct FilterRequest: Hashable { let loaded: Bool; let filter: LedgerFilter }

    private var searchBox: some View {
        TextField(tr("بحث بالاسم أو رقم الإضبارة", "Search by name or case reference"), text: $filter.search)
            .textFieldStyle(.roundedBorder).autocorrectionDisabled()
    }

    private var previewButton: some View {
        Button {
            guard let result, applied == filter else { return }
            let requested = filter
            preparing = true
            Task {
                defer { preparing = false }
                do {
                    let file = try await result.preview(month: month)
                    if requested == filter { preview = StatementPDF(url: file, excel: { try await result.preview(month: month, format: .excel) }) }
                } catch { self.error = error.localizedDescription }
            }
        } label: {
            if preparing { ProgressView() }
            else { Label(tr("معاينة", "Preview"), systemImage: "eye") }
        }
        .buttonStyle(.borderedProminent)
        .disabled(preparing || applied != filter || result?.hasAmounts != true)
    }

    @ViewBuilder private func ledgerBody(_ result: LedgerResult, width: CGFloat, wide: Bool) -> some View {
        if result.rows.isEmpty {
            ContentUnavailableView(tr("لا توجد قيود مطابقة", "No matching entries"), systemImage: "list.bullet.rectangle")
                .frame(maxHeight: .infinity)
        } else {
            let available = max(0, width - 32)
            ledgerLine(nil, width: available, wide: wide)
                .font(.subheadline.bold()).padding(.horizontal, 16).padding(.vertical, 8)
                .background(Color(.secondarySystemBackground))
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(result.rows) { row in
                        Button { selected = row } label: {
                            ledgerLine(row, width: available, wide: wide)
                                .frame(minHeight: 46).padding(.horizontal, 16).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
        }
    }

    private func ledgerLine(_ row: LedgerEntry?, width: CGFloat, wide: Bool) -> some View {
        HStack(spacing: 0) {
            if wide { cell(row?.person.detail.orDash ?? tr("الرتبة", "Rank"), width * 0.13) }
            cell(row?.person.name ?? tr("الاسم", "Name"), width * (wide ? 0.26 : 0.63)).personMenu(row?.person.name ?? "", month: month, entity: row?.agency ?? "")
            cell(row.map { $0.status ?? Money.format($0.amount) } ?? tr("المبلغ", "Amount"), width * (wide ? 0.16 : 0.37))
                .monospacedDigit()
            if wide {
                cell(row?.agency.orDash ?? tr("جهة التنفيذ", "Agency"), width * 0.25)
                cell(row.map { $0.reference?.title ?? "—" } ?? tr("رقم الإضبارة", "Case reference"), width * 0.2)
            }
        }
    }

    private func cell(_ text: String, _ width: CGFloat) -> some View {
        Text(verbatim: text).multilineTextAlignment(.leading).padding(.trailing, 6)
            .frame(width: width, alignment: .leading)
    }

    @ViewBuilder private func totals(_ result: LedgerResult) -> some View {
        Text(tr("مجموع الاستقطاعات", "Total deductions") + "  " + Money.format(result.total))
        Text(tr("المنتسبون", "Employees") + "  " + Num.format(result.people))
        Text(tr("القيود", "Entries") + "  " + Num.format(result.rows.count))
    }
}
