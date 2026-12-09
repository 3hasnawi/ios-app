import SwiftUI

struct ContractEditorRequest: Identifiable {
    let id = UUID()
    let bank: BankStatementSummary
    let saved: ContractSettlement?
}

struct ContractSettlementEditor: View {
    let request: ContractEditorRequest
    let didSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var actual = ""
    @State private var revised = ""
    @State private var selected = -1
    @State private var error: String?
    @State private var working = false
    @State private var choices: [ContractGuaranteeRow] = []

    var body: some View {
        NavigationStack {
            Form {
                Section(request.bank.month) {
                    Picker("نوع التسوية",selection: $mode) {
                        Text("تسوية عامة للشهر").tag(0)
                        Text("تعديل مبلغ اسم").tag(1)
                        if request.saved != nil { Text("إلغاء تسويات الشهر").tag(2) }
                    }
                    if mode != 2 {
                        LabeledContent("المبلغ المحوّل فعلياً") {
                            TextField("0", text: $actual).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                    }
                    if mode == 1 {
                        Picker("الاسم ومحل العمل",selection: $selected) {
                            Text("اختر اسماً").tag(-1)
                            ForEach(choices.indices,id: \.self) { i in Text(choices[i].name+" · "+choices[i].workplace).tag(i) }
                        }
                        if choices.indices.contains(selected), let value=choices[selected].original {
                            LabeledContent("مبلغ الاسم الأصلي", value: value.formatted(.number.precision(.fractionLength(0...8)).locale(AppSettings.locale)))
                            LabeledContent("مبلغ الاسم بعد التسوية") {
                                TextField("0", text: $revised).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            }
                        }
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("تسوية ضمان العقود")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("حفظ") { Task { await save() } }.disabled(working || mode == 1 && !choices.indices.contains(selected)) }
            }
        }
        .task {
            actual=NSDecimalNumber(decimal:request.saved?.actual ?? Decimal(request.bank.contractContribution)).stringValue
            choices=Dictionary(grouping:request.bank.contractPeople) { [$0.name,$0.workplace] }.values
                .compactMap { $0.count == 1 && $0[0].original != nil ? $0[0] : nil }.sorted { $0.name < $1.name }
        }
        .onChange(of:selected) { _,i in
            guard choices.indices.contains(i), let original=choices[i].original else { return }
            let person=choices[i]
            let value=request.saved?.entries.first { $0.name==person.name && $0.workplace==person.workplace }?.revised ?? original
            revised=NSDecimalNumber(decimal:value).stringValue
        }
    }
    private func save() async {
        guard !working else { return }
        working=true; defer {working=false}
        do {
            let month=request.bank.month
            let revision=BankStatementCache.shared.revision(for:month)
            let fresh=try await BankStatementEngine(modelContainer:SharedModel.container).summary(month:month,includingContractPeople:true)
            var book=try ContractSettlement.stored()
            guard book[month]==request.saved, revision==BankStatementCache.shared.revision(for:month),
                  !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting, !BackupManager.shared.isWorking,
                  fresh.contractNominal==request.bank.contractNominal, fresh.contractRetirement==request.bank.contractRetirement,
                  fresh.contractCount==request.bank.contractCount else { throw ContractSettlement.Failure.stale }
            if mode == 2 { book.removeValue(forKey:month) }
            else {
                guard let amount=Self.value(actual) else { throw ContractSettlement.Failure.invalid }
                book[month]=try ContractSettlement.edit(fresh.contractPeople,previous:request.saved,actual:amount,
                    person:mode==1 ? choices[selected] : nil,revised:mode==1 ? Self.value(revised) : nil)
            }
            UserDefaults.standard.set(try JSONEncoder().encode(book), forKey:ContractSettlement.key)
            BackupManager.shared.markSettingChanged(ContractSettlement.key)
            didSave();dismiss()
        } catch { self.error=error.localizedDescription }
    }
    static func value(_ text: String) -> Decimal? {
        let normalized = text.trimmingCharacters(in:.whitespacesAndNewlines).map { c -> String in
            if let d=c.wholeNumberValue { return String(d) }
            return c=="٫" ? "." : String(c)
        }.joined()
        guard normalized.range(of:#"^(?:[0-9]+|[0-9]{1,3}(?:[,٬][0-9]{3})+)(?:\.[0-9]{1,3})?$"#,options:.regularExpression) != nil else { return nil }
        let digits = normalized.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "٬", with: "")
        return Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX"))
    }
}
