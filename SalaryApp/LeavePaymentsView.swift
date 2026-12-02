import SwiftUI
import UniformTypeIdentifiers

struct LeavePaymentLabel: View {
    let row: LeavePayment
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.name).font(.headline)
            Text([row.rank, row.month, String(row.year)].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary)
            Text(tr("المبلغ المستلم", "Received") + "  " + Money.format(Double(row.amount)) + " " + tr("د.ع", "IQD"))
                .monospacedDigit()
            if !row.note.isEmpty { Text(row.note).font(.subheadline).foregroundStyle(.secondary) }
        }.padding(.vertical, 3)
    }
}

struct LeavePaymentsView: View {
    @AppStorage(LeaveRegister.key) private var data = Data()
    @State private var query = ""
    @State private var rows: [LeavePayment] = []
    @State private var importing = false, adding = false, busy = false, confirm = false
    @State private var pending: [LeavePayment] = []
    @State private var baseline = Data()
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
                ForEach(rows) { LeavePaymentLabel(row: $0) }
            }
        }
        .navigationTitle(WorkReport.leavePayments.title)
        .searchable(text: $query, prompt: tr("بحث باسم المنتسب","Search by name"))
        .task(id: SearchKey(data: data, query: query)) {
            do {
                let result = try await LeavePaymentSearch.shared.find(query, data: data)
                try Task.checkCancellation()
                rows = result
            } catch { if !Task.isCancelled { rows = []; message = error.localizedDescription } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { result in
            guard case .success(let url) = result else { return }
            baseline = data
            let original = data
            busy = true
            Task {
                defer { busy = false }
                do {
                    pending = try await Task.detached {
                        let ids = Set(try LeaveRegister.decode(original).rows.map(\.id))
                        return try LeavePayment.workbook(url).filter { !ids.contains($0.id) }
                    }.value
                    if pending.isEmpty { message = tr("كل دفعات الملف محفوظة مسبقاً.","All payments in this file are already saved.") }
                    else { confirm = true }
                } catch { message = error.localizedDescription }
            }
        }
        .alert(tr("استيراد الإجازات المتراكمة","Import accumulated leave"), isPresented: $confirm) {
            Button(tr("حفظ","Save")) {
                do { try save(pending, expected: baseline) } catch { message = error.localizedDescription }
                pending = []
            }
            Button(tr("إلغاء","Cancel"), role: .cancel) { pending = [] }
        } message: { Text(tr("عدد الدفعات الجديدة", "New payments") + " · " + Num.format(pending.count)) }
        .alert(tr("الإجازات المتراكمة","Accumulated leave"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(tr("حسناً","OK")) { message = nil }
        } message: { Text(message ?? "") }
        .sheet(isPresented: $adding) { LeaveEntryForm { try save([$0], expected: data) } }
    }
    private struct SearchKey: Equatable { let data: Data; let query: String }
    private func save(_ additions: [LeavePayment], expected: Data) throws {
        guard !blocked, expected == data else { throw LeaveRegister.Failure.changed }
        var ledger = try LeaveRegister.decode(data)
        ledger.rows += additions
        try ledger.validate()
        data = try JSONEncoder().encode(ledger)
        BackupManager.shared.markSettingChanged(LeaveRegister.key)
    }
}

private struct LeaveEntryForm: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = "", rank = "", amount = "", month = "", year = "", note = ""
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
