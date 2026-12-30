import SwiftUI
import UniformTypeIdentifiers

struct LeavePaymentLabel: View {
    let row: LeavePayment
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.name).font(.headline)
            Text([row.rank, row.month, String(row.year)].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary)
            Text(tr("المبلغ المستلم", "Received") + "  " + Money.format(Double(row.amount))).amountMenu(Double(row.amount))
                .monospacedDigit()
            if !row.note.isEmpty { Text(row.note).font(.subheadline).foregroundStyle(.secondary) }
        }.padding(.vertical, 3)
    }
}

struct LeavePaymentsView: View {
    @LedgerStorage(LeaveRegister.key) private var data = Data()
    @State private var query = ""
    @State private var applied: SearchKey?
    @State private var rows: [LeavePayment] = []
    @State private var importing = false
    @State private var adding = false
    @State private var busy = false
    private struct ImportReview: Identifiable {
        let id = UUID()
        let filename: String
        let baseline: Data
        let rows: [LeavePayment]
        let additions, removals: Int
    }
    @State private var review: ImportReview?
    @State private var replacing = false
    @State private var message: String?
    private var blocked: Bool { BackupManager.shared.isWorking || ImportCenter.shared.isBusy || StaffImportState.shared.isImporting }
    var body: some View {
        List {
            Section {
                Button { adding = true } label: { Label(tr("إضافة دفعة","Add payment"), systemImage: "plus") }
                Button { importing = true } label: { Label(tr("استيراد Excel","Import Excel"), systemImage: "square.and.arrow.down") }
            }.disabled(busy || blocked)
            if busy { ProgressView() }
            Section(tr("الدفعات", "Payments") + " · " + Num.format(rows.count)) {
                ForEach(rows) { LeavePaymentLabel(row: $0).personMenu($0.name, month: $0.month + " " + String($0.year)) }
            }
        }
        .navigationTitle(WorkReport.leavePayments.title)
        .searchable(text: $query, prompt: tr("بحث باسم المنتسب","Search by name"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                let selection = rows
                ReportFileShareMenu(pdf: { try await Self.file(selection, .pdf) },
                                    excel: { try await Self.file(selection, .excel) })
                    .disabled(selection.isEmpty || applied != SearchKey(data: data, query: query) || busy)
            }
        }
        .task(id: SearchKey(data: data, query: query)) {
            do {
                let result = try await LeavePaymentSearch.shared.find(query, data: data)
                try Task.checkCancellation()
                rows = result
                applied = SearchKey(data: data, query: query)
            } catch { if !Task.isCancelled { rows = []; message = error.localizedDescription } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { result in
            guard case .success(let url) = result else { return }
            let original = data
            busy = true
            Task {
                defer { busy = false }
                do {
                    let result = try await Task.detached {
                        let oldIDs = Set(try LeaveRegister.decode(original).rows.map(\.id))
                        let incoming = try LeavePayment.workbook(url)
                        let fileIDs = Set(incoming.map(\.id))
                        return (incoming, fileIDs.subtracting(oldIDs).count, oldIDs.subtracting(fileIDs).count)
                    }.value
                    replacing = false
                    review = ImportReview(filename: url.lastPathComponent, baseline: original, rows: result.0, additions: result.1, removals: result.2)
                } catch { message = error.localizedDescription }
            }
        }
        .sheet(item: $review) { item in
            NavigationStack {
                Form {
                    Text(item.filename)
                    Picker(tr("طريقة الاستيراد","Import mode"), selection: $replacing) {
                        Text(tr("إضافة","Append")).tag(false)
                        Text(tr("استبدال","Replace")).tag(true)
                    }.pickerStyle(.segmented)
                    if replacing {
                        LabeledContent(tr("الدفعات بعد الاستبدال","Payments after replacement"), value: Num.format(item.rows.count))
                        LabeledContent(tr("دفعات حالية ستُزال","Existing payments to remove"), value: Num.format(item.removals))
                    } else {
                        LabeledContent(tr("دفعات جديدة","New payments"), value: Num.format(item.additions))
                        LabeledContent(tr("دفعات محفوظة مسبقاً","Already saved"), value: Num.format(item.rows.count - item.additions))
                    }
                }
                .navigationTitle(tr("استيراد الإجازات المتراكمة","Import accumulated leave"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء","Cancel")) { review = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(replacing ? tr("استبدال","Replace") : tr("إضافة","Append"), role: replacing ? .destructive : nil) {
                            do { try save(item.rows, expected: item.baseline, replacing: replacing) }
                            catch { message = error.localizedDescription }
                            review = nil
                        }.disabled(!replacing && item.additions == 0)
                    }
                }
            }.presentationDetents([.medium, .large])
        }
        .alert(tr("الإجازات المتراكمة","Accumulated leave"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(tr("حسناً","OK")) { message = nil }
        } message: { Text(message ?? "") }
        .sheet(isPresented: $adding) { LeaveEntryForm { try save([$0], expected: data) } }
    }
    private static func file(_ rows: [LeavePayment], _ format: ExportFormat) async throws -> URL {
        try await ReportFiles.table(name: "كشف الإجازات المتراكمة", format: format) {
            ReportSheet(header: ReportSheet.defaultHeader, title: "كشف الإجازات المتراكمة",
                        columns: [.init(title: "ت", width: 6, kind: .serial), .init(title: "الرتبة", width: 16, kind: .text),
                                  .init(title: "الاسم", width: 33, kind: .text), .init(title: "الشهر", width: 16, kind: .text),
                                  .init(title: "السنة", width: 10, kind: .text), .init(title: "المبلغ المستلم", width: 19, kind: .amount),
                                  .init(title: "الملاحظات", width: 30, kind: .text)],
                        rows: rows.map { ["", $0.rank, $0.name, $0.month, String($0.year), "", $0.note] },
                        amounts: rows.map { Double($0.amount) })
        }
    }

    private struct SearchKey: Equatable { let data: Data; let query: String }
    private func save(_ incoming: [LeavePayment], expected: Data, replacing: Bool = false) throws {
        guard !blocked, expected == data else { throw LeaveRegister.Failure.changed }
        let original = try LeaveRegister.decode(data)
        let ledger = try original.importing(incoming, replacing: replacing)
        guard ledger.rows != original.rows else { return }
        try LedgerFiles.save(JSONEncoder().encode(ledger), key: LeaveRegister.key)
        BackupManager.shared.markSettingChanged(LeaveRegister.key)
    }
}

private struct LeaveEntryForm: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var rank = ""
    @State private var amount = ""
    @State private var month = ""
    @State private var year = ""
    @State private var note = ""
    @State private var error: String?
    let save: (LeavePayment) throws -> Void
    var body: some View {
        NavigationStack {
            Form {
                TextField(tr("الاسم","Name"), text: $name)
                TextField(tr("الرتبة","Rank"), text: $rank)
                TextField(tr("المبلغ المستلم بالدينار","Received amount in IQD"), text: $amount).keyboardType(.numberPad)
                TextField(tr("الشهر","Month"), text: $month)
                TextField(tr("السنة","Year"), text: $year).keyboardType(.numberPad)
                TextField(tr("الملاحظات (اختياري)","Notes (optional)"), text: $note, axis: .vertical)
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle(tr("دفعة إجازات متراكمة","Leave payment"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء","Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("حفظ","Save")) {
                    do { try save(LeavePayment.entered(name: name, rank: rank, amount: amount, month: month, year: year, note: note)); dismiss() }
                    catch { self.error = error.localizedDescription }
                } }
            }
        }
    }
}
