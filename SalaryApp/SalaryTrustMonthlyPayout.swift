import SwiftUI

struct SalaryTrustMonthlyPayout: View {
    let person: SalaryTrust.Person
    @Binding var stored: Data
    let onSaved: () -> Void
    @State private var fields: [String: String] = [:]
    @State private var review: Review?
    @State private var message: String?

    private struct Review: Identifiable {
        let id = UUID()
        let base: Data
        let amounts: [String: Int64]
        let entries: [SalaryTrust.Entry]
    }

    private var due: [SalaryTrust.Entry] { person.entries.filter { !$0.reviewPending && $0.remaining > 0 } }
    private var amounts: [String: Int64]? {
        var values: [String: Int64] = [:]
        for entry in due {
            let raw = ArabicText.latinDigits(fields[entry.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "٬", with: ",")
            if raw.isEmpty { continue }
            guard raw.range(of: #"^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)$"#, options: .regularExpression) != nil,
                  let value = Int64(raw.replacingOccurrences(of: ",", with: "")), value <= entry.remaining else { return nil }
            if value > 0 { values[entry.id] = value }
        }
        return values
    }

    var body: some View {
        if !due.isEmpty {
            Section(tr("الأشهر المستحقة", "Outstanding months")) {
                ForEach(due) { entry in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(SalaryTrust.monthLabel(entry.year * 100 + entry.month))
                            Text(tr("المتبقي", "Remaining") + " " + Money.format(Double(entry.remaining))).font(.caption)
                        }
                        Spacer()
                        TextField(tr("يصرف الآن", "Pay now"), text: Binding(get: { fields[entry.id] ?? "" }, set: { fields[entry.id] = $0 }))
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 120)
                            .accessibilityLabel(tr("مبلغ صرف", "Payment for") + " " + SalaryTrust.monthLabel(entry.year * 100 + entry.month))
                    }
                }
                Button(tr("صرف كامل المتبقي لكل الأشهر", "Pay all outstanding balances")) {
                    fields = Dictionary(uniqueKeysWithValues: due.map { ($0.id, String($0.remaining)) })
                }
                if let amounts {
                    LabeledContent(tr("مجموع الصرف الآن", "Payment total"), value: Money.format(Double(amounts.values.reduce(0,+))))
                    Button(tr("مراجعة الصرف", "Review payout")) {
                        review = Review(base: stored, amounts: amounts, entries: due.filter { amounts[$0.id] != nil })
                    }.buttonStyle(.borderedProminent).tint(.teal).disabled(amounts.isEmpty)
                } else {
                    Text(tr("أدخل مبلغاً صحيحاً ضمن المتبقي لكل شهر.", "Enter whole amounts within each month's balance.")).foregroundStyle(.red)
                }
            }
            .onChange(of: stored) { _, _ in fields.removeAll() }
            .sheet(item: $review) { draft in
                NavigationStack {
                    List {
                        Text(person.name).font(.headline)
                        ForEach(draft.entries) { entry in
                            LabeledContent(SalaryTrust.monthLabel(entry.year * 100 + entry.month), value: Money.format(Double(draft.amounts[entry.id] ?? 0)))
                        }
                        LabeledContent(tr("مجموع الصرف", "Payment total"), value: Money.format(Double(draft.amounts.values.reduce(0,+))))
                        Button(tr("تأكيد الصرف", "Confirm payout")) {
                            do {
                                let ledger = try SalaryTrust.recordingPayments(in: SalaryTrust.decode(draft.base), personID: person.id, amounts: draft.amounts)
                                try SalaryTrustStore.save(ledger, expected: draft.base)
                                fields.removeAll()
                                onSaved()
                            } catch { message = error.localizedDescription }
                            review = nil
                        }
                    }.navigationTitle(tr("مراجعة الصرف", "Review payout"))
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("الرجوع", "Back")) { review = nil } } }
                }
            }
            .alert(tr("تعذّر الصرف", "Payout failed"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(tr("حسناً", "OK"), role: .cancel) {}
            } message: { Text(message ?? "") }
        }
    }
}
