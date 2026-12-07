import SwiftUI

nonisolated struct FoodNoteEdits {
    static let key = "foodContractNotesV1"
    var values: [String: String]
    static func read(_ data: Data?) throws -> Self {
        guard let data else { return Self(values: [:]) }
        return try Self(values: JSONDecoder().decode([String: String].self, from: data))
    }
    static func current() throws -> Self { try read(UserDefaults.standard.data(forKey: key)) }
    static func field(_ row: FoodContractReport.Row, month: String) -> String {
        let number = NSDecimalNumber(string: String(row.amount), locale: Locale(identifier: "en_US_POSIX")).stringValue
        return [month, row.item, number].joined(separator: "\u{1f}")
    }
    func text(_ row: FoodContractReport.Row, month: String) -> String {
        values[Self.field(row, month: month)] ?? row.notes
    }
}

struct FoodNoteEditor: View {
    let month: String
    let rows: [FoodContractReport.Row]
    let original: Data?
    @State private var draft = FoodNoteEdits(values: [:])
    @State private var ready = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(rows) { row in
                        let key = FoodNoteEdits.field(row, month: month)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(Money.format(row.amount) + " د.ع").font(.headline)
                            TextField(tr("ملاحظة الكشف", "Statement note"), text: Binding(
                                get: { draft.text(row, month: month) },
                                set: { draft.values[key] = $0 == row.notes ? nil : $0 }
                            ), axis: .vertical)
                            if draft.values[key] != nil {
                                Button(tr("استعادة ملاحظة الرواتب", "Restore payroll note")) { draft.values[key] = nil }
                                    .buttonStyle(.borderless).font(.footnote)
                            }
                        }
                    }
                } header: { Text(month) }
            }
            .navigationTitle(tr("تعديل الملاحظات", "Edit notes")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("حفظ", "Save")) { save() }.disabled(!ready) }
            }
        }
        .presentationDetents([.medium, .large])
        .task { do { draft = try FoodNoteEdits.read(original); ready = true } catch { self.error = error.localizedDescription } }
        .alert(tr("تعديل الملاحظات", "Edit notes"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK")) { error = nil }
        } message: { Text(error ?? "") }
    }
    private func save() {
        do {
            guard UserDefaults.standard.data(forKey: FoodNoteEdits.key) == original,
                  !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy else {
                throw SalaryTrust.invalid(tr("تغيّرت البيانات أو توجد عملية جارية. أعد فتح المحرر.", "Data changed or another operation is in progress. Reopen the editor."))
            }
            if try FoodNoteEdits.read(original).values != draft.values {
                UserDefaults.standard.set(try JSONEncoder().encode(draft.values), forKey: FoodNoteEdits.key)
                BackupManager.shared.markChanged()
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
