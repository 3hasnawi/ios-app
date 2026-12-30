import SwiftUI
import SwiftData

private struct ExecutionBookSource: Hashable {
    let month: BankStatementCache.Key
    let archive: Data
    let accounts: Data
    let categories: Data
    let links: Data
}

struct GroupedExecutionsView: View {
    @Query(sort: [SortDescriptor(\PayrollMonth.sortKey, order: .reverse)]) private var months: [PayrollMonth]
    @LedgerStorage(ContractTransferArchive.key) private var archive = Data()
    @AppStorage(ExecutionAccountStore.storageKey) private var accounts = Data()
    @AppStorage(TransferRules.settingsKey) private var categories = Data()
    @AppStorage("transferPayrollAccountLinks") private var links = Data()
    @State private var month: String
    @State private var cache = BankStatementCache.shared
    @State private var loaded: ExecutionBookSource?
    @State private var book: GroupedExecutionBook?
    @State private var issue: String?
    @State private var allDirectorates = false

    init(initialMonth: String) { _month = State(initialValue: initialMonth) }

    private var source: ExecutionBookSource? {
        months.first { $0.name == month }.map {
            ExecutionBookSource(month: cache.key(for: $0), archive: archive, accounts: accounts, categories: categories, links: links)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker(tr("نوع الكشف", "Report"), selection: $allDirectorates) {
                Text(tr("كتب المصارف", "Bank books")).tag(false)
                Text(EntityCategory.directorates.title).tag(true)
            }.pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 8)
            if allDirectorates {
                DirectorateWorkbook(month: $month, months: months.map(\.name), source: source?.month)
                    .id(source?.month)
            } else if let source, loaded == source, let book {
                ExecutionBookPicker(book: book, months: months.map(\.name), month: $month)
                    .id(source)
            } else if let issue, loaded == source {
                ContentUnavailableView(tr("تعذّر إعداد الكشف", "Could not prepare report"), systemImage: "exclamationmark.triangle", description: Text(issue))
            } else if source == nil {
                ContentUnavailableView(tr("لا توجد بيانات للشهر", "No data for this month"), systemImage: "calendar")
            } else {
                ProgressView(tr("قراءة جهات الكتاب", "Loading book entities"))
            }
        }
        .navigationTitle(WorkReport.transferGroupAgencies.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: allDirectorates ? nil : source) { if !allDirectorates { await load(source) } }
    }

    private func load(_ request: ExecutionBookSource?) async {
        book = nil; issue = nil; loaded = nil
        guard let request else { return }
        do {
            let frozen = try await Task.detached(priority: .userInitiated) { () throws -> GroupedExecutionBook? in
                guard let record = try ContractTransferArchive.read(request.archive).activeRecord(for: request.month.name) else { return nil }
                return GroupedExecutionBook(batch: try record.batch())
            }.value
            let result: GroupedExecutionBook
            if let frozen { result = frozen }
            else {
                let (groups, missing) = try await cache.groups(for: request.month)
                let rows = try await ReportEngine(modelContainer: SharedModel.container).deductionRows(month: request.month.name, byEntity: false)
                result = try await Task.detached(priority: .userInitiated) {
                    let overrides = request.categories.isEmpty ? [:] : try JSONDecoder().decode([String:String].self, from: request.categories)
                    let entities = TransferEntityResolution.make(groups: groups, missing: missing, figures: nil,
                        accounts: try ExecutionAccountStore.decode(request.accounts), categories: overrides,
                        payrollLinks: try TransferAccountLinks.decode(request.links), linksValid: true)
                    return GroupedExecutionBook(entities: entities, rows: rows)
                }.value
            }
            guard !Task.isCancelled, request == source else { return }
            book = result; loaded = request
        } catch {
            guard !Task.isCancelled, request == source else { return }
            issue = error.localizedDescription; loaded = request
        }
    }
}

private struct ExecutionBookPicker: View {
    let book: GroupedExecutionBook
    let months: [String]
    @Binding var month: String
    @State private var category = TransferCategory.rafidain
    @State private var phase = ContractTransferPhase.current
    @State private var excluded: Set<String> = []
    @State private var generating = false
    @State private var preview: StatementPDF?
    @State private var ownedURL: URL?
    @State private var error: String?

    private var bookTitle: String {
        category == .rafidain ? tr("الرافدين", "Rafidain") : tr("الرشيد والمصارف الأخرى", "Rasheed and other banks")
    }
    private var phaseTitle: String { book.deferred == nil ? tr("الدفعة الشاملة", "Full batch") : phase.title }

    var body: some View {
        let sections = book.sections(category, phase: phase)
        let selected = sections.filter { !excluded.contains($0.id) }
        List {
            Section {
                Picker(tr("شهر الكشف", "Month"), selection: $month) {
                    ForEach(months, id: \.self) { Text($0).tag($0) }
                }
                Picker(tr("كتاب المجموعة", "Group book"), selection: $category) {
                    Text(tr("الرافدين", "Rafidain")).tag(TransferCategory.rafidain)
                    Text(tr("الرشيد والمصارف الأخرى", "Rasheed and other banks")).tag(TransferCategory.otherBanks)
                }
                if book.deferred != nil {
                    Picker(tr("الدفعة", "Batch"), selection: $phase) {
                        ForEach(ContractTransferPhase.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } else { LabeledContent(tr("الدفعة", "Batch"), value: phaseTitle) }
            }
            Section(tr("الجهات المشمولة", "Included entities")) {
                if sections.isEmpty { Text(tr("لا توجد جهات تنفيذ ضمن هذا الكتاب.", "No execution entities in this book.")).foregroundStyle(.secondary) }
                ForEach(sections) { item in
                    let included = !excluded.contains(item.id)
                    Button {
                        if included { excluded.insert(item.id) } else { excluded.remove(item.id) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(included ? Color.accentColor : Color.secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.entity.group.title).font(.headline)
                                Text(tr("عدد القيود", "Rows") + " · " + Num.format(item.rows.count)).font(.caption).foregroundStyle(.secondary)
                                if !item.matches {
                                    Text(tr("راجع مبالغ القيود", "Review the row amounts") + " · " + Money.format(item.detailTotal))
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            }
                            Spacer(minLength: 4)
                            Text(Money.format(item.entity.group.total)).monospacedDigit()
                        }.padding(.vertical, 2).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(included ? .isSelected : [])
                }
            }
        }
        .disabled(generating)
        .onChange(of: category) { excluded.removeAll() }
        .onChange(of: phase) { excluded.removeAll() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(tr("مجموع المحدد", "Selected total")).font(.caption)
                        Text(Money.format(selected.reduce(0) { $0 + $1.entity.group.total })).font(.headline).monospacedDigit()
                    }
                    Spacer()
                    Text(tr("الجهات", "Entities") + "　" + Num.format(selected.count) + " / " + Num.format(sections.count)).font(.subheadline)
                }
                Button { generating = true } label: {
                    HStack { if generating { ProgressView() }; Text(generating ? tr("تجهيز الكشف", "Preparing report") : tr("معاينة PDF", "Preview PDF")) }
                        .frame(maxWidth: .infinity, minHeight: 34)
                }.buttonStyle(.borderedProminent).disabled(generating || selected.isEmpty || !selected.allSatisfy(\.matches))
            }.padding(.horizontal).padding(.vertical, 8).background(.bar)
        }
        .task(id: generating) {
            guard generating else { return }
            do {
                let title = bookTitle + " · " + phaseTitle
                let url = try await GroupedExecutionBook.file(selected, title: title, format: .pdf)
                guard !Task.isCancelled else { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()); return }
                ownedURL = url
                preview = StatementPDF(url: url, excel: { try await GroupedExecutionBook.file(selected, title: title, format: .excel) })
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            generating = false
        }
        .fullScreenCover(item: $preview, onDismiss: clearFile) { file in StatementPreview(file: file) }
        .onDisappear { if preview == nil { clearFile() } }
        .alert(tr("تعذّر إعداد الكشف", "Could not prepare report"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK")) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func clearFile() {
        if let ownedURL { try? FileManager.default.removeItem(at: ownedURL.deletingLastPathComponent()) }
        ownedURL = nil
    }
}

private struct DirectorateWorkbook: View {
    @Binding var month: String
    let months: [String]
    let source: BankStatementCache.Key?
    @State private var groups: [ReportGroup] = []
    @State private var invalid: Set<String> = []
    @State private var excluded: Set<String> = []
    @State private var loading = true
    @State private var exporting = false
    @State private var issue: String?
    @Environment(\.modelContext) private var context

    var body: some View {
        let selected = groups.filter { !excluded.contains($0.title) }
        List {
            Section {
                Picker(tr("شهر الاستقطاعات", "Month"), selection: $month) {
                    ForEach(months, id: \.self) { Text($0).tag($0) }
                }
            } footer: {
                Text(tr("ملف Excel واحد، ورقة لكل مديرية من استقطاعات الشهر كاملة.", "One Excel workbook with a sheet per directorate for the full month."))
            }
            if loading { ProgressView() }
            else if groups.isEmpty && issue == nil {
                Text(tr("لا توجد قيود فعّالة لمديريات التنفيذ في هذا الشهر.", "No active directorate deductions this month."))
            } else if !groups.isEmpty {
                Section {
                    ForEach(groups) { group in
                        let included = !excluded.contains(group.title)
                        Button {
                            if included { excluded.insert(group.title) } else { excluded.remove(group.title) }
                            issue = nil
                        } label: {
                            HStack {
                                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(included ? Color.accentColor : Color.secondary)
                                Text(group.title)
                                Spacer()
                                if invalid.contains(group.title) {
                                    Text(tr("راجع المبالغ", "Check amounts")).foregroundStyle(.orange)
                                } else { Text(Money.format(group.total)).monospacedDigit() }
                            }.frame(minHeight: 36).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(included ? .isSelected : [])
                    }
                } header: {
                    HStack {
                        Text(tr("المحدد", "Selected") + " · " + Num.format(selected.count))
                        Spacer()
                        Button(excluded.isEmpty ? tr("إلغاء تحديد الكل", "Clear all") : tr("تحديد الكل", "Select all")) {
                            excluded = excluded.isEmpty ? Set(groups.map(\.title)) : []
                            issue = nil
                        }
                    }
                }
            }
        }
        .disabled(exporting)
        .safeAreaInset(edge: .bottom) {
            VStack {
                if let issue { Text(issue).font(.footnote).foregroundStyle(.red) }
                Button { exporting = true } label: {
                    Label(tr("تصدير Excel", "Export Excel"), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }.buttonStyle(.borderedProminent).disabled(exporting || selected.isEmpty)
            }.padding().background(.bar)
        }
        .task {
            defer { loading = false }
            guard let source else { return }
            do {
                let result = try await ReportEngine(modelContainer: context.container)
                    .directorates(month: source.name, expected: source.deductions)
                groups = result.groups
                invalid = result.invalid
            } catch { issue = error.localizedDescription }
        }
        .task(id: exporting) {
            guard exporting, let source else { return }
            defer { exporting = false }
            do {
                let sheets = try await ReportEngine(modelContainer: context.container)
                    .directorateSheets(month: source.name, expected: source.deductions, selected: selected)
                try Task.checkCancellation()
                let url = try await BulkExport.excel(sheets, category: .directorates, month: source.name, summary: false)
                if Task.isCancelled { try? FileManager.default.removeItem(at: url); return }
                ActivityShare.present([url])
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}
