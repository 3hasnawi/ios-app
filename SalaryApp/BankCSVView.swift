import SwiftUI
import UniformTypeIdentifiers

struct BankCSVView: View {
    private struct Summary: Identifiable {
        let id: String
        let bank: String
        let count: Int
        let total: Decimal
    }
    @State private var payer = ""
    @State private var account = ""
    @State private var information = ""
    @State private var filename = ""
    @State private var rows: [BankCSVPayment] = []
    @State private var banks: [Summary] = []
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Button(tr("استيراد Excel", "Import Excel"), systemImage: "doc.badge.plus", action: pick)
                if !filename.isEmpty { Text(verbatim: filename).foregroundStyle(.secondary) }
            }
            Section(tr("الجهة الدافعة", "Payer")) {
                TextField(tr("اسم الجهة الدافعة", "Payer name"), text: $payer)
                TextField(tr("رقم حساب الدافع (IBAN)", "Payer account (IBAN)"), text: $account)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                TextField(tr("بيانات الحوالة", "Remittance information"), text: $information, axis: .vertical)
            }
            if !banks.isEmpty {
                Section(tr("الملفات حسب المصرف", "Files by bank")) {
                    ForEach(banks) { bank in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bank.bank)
                            Text(verbatim: bank.id + " · " + Num.format(bank.count) + " " + tr("حوالة", "payments") + " · " + bank.total.formatted(.number.locale(AppSettings.locale)) + " " + tr("د.ع", "IQD")).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Button(tr("تصدير ملفات CSV", "Export CSV files"), systemImage: "square.and.arrow.up", action: export)
                    .disabled(payer.isEmpty || account.isEmpty || information.isEmpty)
            }
            if busy { ProgressView() }
        }.navigationTitle("csv").disabled(busy)
        .alert(tr("ملفات CSV", "CSV files"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(tr("إغلاق", "Close")) { message = nil }
        } message: { Text(message ?? "") }
    }

    private func pick() {
        FilePicker.present(types: [UTType(filenameExtension: "xlsx") ?? .spreadsheet], multiple: false) { urls in
            guard let url = urls.first else { return }
            rows = []; banks = []; filename = url.lastPathComponent; busy = true
            Task {
                defer { busy = false }
                do {
                    let (payments, summary) = try await Task.detached {
                        let payments = try BankCSVWorkbook.read(url)
                        let summary = Dictionary(grouping: payments, by: \.bankCode).map { code, items in
                            Summary(id: code, bank: items[0].bank.components(separatedBy: "/")[0].trimmingCharacters(in: .whitespaces),
                                    count: items.count, total: items.reduce(Decimal.zero) { $0 + Decimal($1.amount) })
                        }.sorted { $0.id < $1.id }
                        return (payments, summary)
                    }.value
                    rows = payments; banks = summary
                } catch { message = error.localizedDescription }
            }
        }
    }

    private func export() {
        let payments = rows, name = payer, iban = account, info = information
        busy = true
        Task {
            defer { busy = false }
            do {
                let urls = try await Task.detached {
                    let files = try BankCSVWorkbook.files(payments, payer: name, account: iban, information: info)
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    do {
                        return try files.keys.sorted().map { name in
                            let url = dir.appendingPathComponent(name)
                            try files[name]!.write(to: url, options: [.atomic, .completeFileProtection])
                            return url
                        }
                    } catch { try? FileManager.default.removeItem(at: dir); throw error }
                }.value
                ActivityShare.present(urls) { _ in
                    if let first = urls.first { try? FileManager.default.removeItem(at: first.deletingLastPathComponent()) }
                }
            } catch { message = error.localizedDescription }
        }
    }
}
