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
    @State private var exporting = false
    @State private var message: String?
    @State private var editing = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var hasFile: Bool { !banks.isEmpty }
    private var canExport: Bool { hasFile && !payer.isEmpty && !busy }
    private var total: Decimal { banks.reduce(0) { $0 + $1.total } }
    private let card = RoundedRectangle(cornerRadius: 20, style: .continuous)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if hasFile { overview }
                fileButton
                payerCard
                if hasFile { bankList }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(tr("حوالات CSV", "CSV transfers"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if hasFile {
                Button(action: export) {
                    HStack(spacing: 8) {
                        if exporting { ProgressView() }
                        Label(exporting ? tr("جارٍ تجهيز الملفات", "Preparing files") : tr("تصدير ملفات CSV", "Export CSV files"), systemImage: "square.and.arrow.up")
                    }
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .disabled(!canExport)
                .padding(.horizontal, 18).padding(.vertical, 8).background(.bar)
            }
        }
        .sheet(isPresented: $editing) {
            BankCSVPayerSheet(payer: payer, account: account, information: information) { name, iban, note in
                payer = name; account = iban; information = note
            }
        }
        .alert(tr("ملفات CSV", "CSV files"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(tr("إغلاق", "Close")) { message = nil }
        } message: { Text(message ?? "") }
    }

    private var overview: some View {
        VStack(spacing: 8) {
            Text(tr("إجمالي الحوالات", "Transfer total")).font(.subheadline)
            ViewThatFits(in: .horizontal) {
                Text(total.formatted(.number.locale(AppSettings.locale))).font(.system(.largeTitle, design: .rounded).weight(.bold))
                Text(total.formatted(.number.locale(AppSettings.locale))).font(.title2.bold())
            }.monospacedDigit()
            Text(tr("دينار عراقي", "Iraqi dinars")).font(.caption)
            Divider().overlay(.white.opacity(0.32)).padding(.vertical, 2)
            HStack(spacing: 16) {
                Label(tr("الحوالات", "Transfers") + "  " + Num.format(rows.count), systemImage: "arrow.left.arrow.right")
                Label(tr("المصارف", "Banks") + "  " + Num.format(banks.count), systemImage: "building.columns")
            }.font(.footnote.weight(.semibold))
        }
        .multilineTextAlignment(.center).foregroundStyle(.white)
        .frame(maxWidth: .infinity).padding(16)
        .background(LinearGradient(colors: [Color(red: 0.09, green: 0.30, blue: 0.27), Color(red: 0.08, green: 0.23, blue: 0.25)], startPoint: .topTrailing, endPoint: .bottomLeading), in: card)
        .accessibilityElement(children: .combine)
    }

    private var fileButton: some View {
        Button(action: pick) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text").font(.title3).foregroundStyle(.teal)
                    .frame(width: 40, height: 44).background(.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("ملف الحوالات", "Transfer workbook")).font(.caption).foregroundStyle(.secondary)
                    Text(filename.isEmpty ? tr("استيراد ملف Excel", "Import Excel workbook") : filename)
                        .font(.body.weight(.medium)).lineLimit(2).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if busy && !exporting { ProgressView() }
                else { Label(hasFile ? tr("تبديل", "Replace") : tr("اختيار", "Choose"), systemImage: "folder").font(.subheadline.weight(.medium)).foregroundStyle(.tint) }
            }.padding(14).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(busy)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: card)
    }

    private var payerCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(tr("بيانات الدافع والحوالة", "Payer and remittance")).font(.headline)
                Spacer()
                Button { editing = true } label: {
                    Text(payer.isEmpty ? tr("إدخال", "Enter") : tr("تعديل", "Edit"))
                        .font(.subheadline.weight(.medium)).frame(minWidth: 44, minHeight: 44)
                }.disabled(busy)
            }
            if payer.isEmpty {
                Text(tr("أدخل اسم الجهة ورقم حسابها وبيانات الحوالة.", "Enter the payer, account and remittance information."))
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(verbatim: payer).font(.body.weight(.medium))
                Text(verbatim: "\u{2066}" + account + "\u{2069}").font(.system(.subheadline, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Divider().padding(.vertical, 5)
                Label(information, systemImage: "text.alignleading").font(.subheadline)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 3).padding(.bottom, 15)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: card)
    }

    private var bankList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("الملفات حسب المصرف", "Files by bank")).font(.headline).padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(banks) { bank in
                    if bank.id != banks.first?.id { Divider() }
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: bank.bank).font(.body.weight(.medium))
                            Text(verbatim: bank.id + " · " + tr("عدد الحوالات", "Transfers") + " " + Num.format(bank.count))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        Text(bank.total.formatted(.number.locale(AppSettings.locale)) + " " + tr("د.ع", "IQD"))
                            .font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 12).accessibilityElement(children: .combine)
                }
            }.padding(.horizontal, 16).background(Color(uiColor: .secondarySystemGroupedBackground), in: card)
        }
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
                } catch { filename = ""; message = error.localizedDescription }
            }
        }
    }

    private func export() {
        let payments = rows, name = payer, iban = account, info = information
        busy = true; exporting = true
        Task {
            defer { busy = false; exporting = false }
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

private struct BankCSVPayerSheet: View {
    private enum Field { case name, account, information }
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    @State private var payer: String
    @State private var account: String
    @State private var information: String
    @State private var attempted = false
    let save: (String, String, String) -> Void

    init(payer: String, account: String, information: String, save: @escaping (String, String, String) -> Void) {
        _payer = State(initialValue: payer)
        _account = State(initialValue: account)
        _information = State(initialValue: information)
        self.save = save
    }

    private func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var iban: String { ArabicText.latinDigits(account).uppercased().filter { !$0.isWhitespace && $0 != "-" } }
    private var nameOK: Bool { TransferRules.safeField(clean(payer)) }
    private var informationOK: Bool { TransferRules.safeField(clean(information)) }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("اسم الجهة الدافعة", "Payer name")) {
                    TextField(tr("اسم الجهة كما يظهر في ملف التحويل", "Name as shown in the transfer file"), text: $payer)
                        .focused($focus, equals: .name).submitLabel(.next).onSubmit { focus = .account }
                    if attempted && !nameOK { issue(tr("راجع اسم الجهة الدافعة.", "Check the payer name.")) }
                }
                Section(tr("رقم حساب الدافع", "Payer account")) {
                    TextField("IBAN", text: $account).font(.system(.body, design: .monospaced))
                        .environment(\.layoutDirection, .leftToRight).keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .focused($focus, equals: .account).submitLabel(.next).onSubmit { focus = .information }
                    if attempted && !TransferRules.validIBAN(iban) { issue(tr("تحقّق من رقم الآيبان العراقي.", "Check the Iraqi IBAN.")) }
                }
                Section {
                    TextField(tr("وصف الحوالة", "Payment description"), text: $information, axis: .vertical)
                        .lineLimit(2...5).focused($focus, equals: .information)
                    if attempted && !informationOK { issue(tr("أدخل وصفاً صالحاً للحوالة في سطر واحد.", "Enter a valid single-line remittance description.")) }
                } header: {
                    Text(tr("بيانات الحوالة", "Remittance information"))
                } footer: {
                    Text(tr("يظهر هذا النص مع كل حوالة في ملفات المصارف.", "This text appears with each payment in the bank files."))
                }
            }.scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("الدافع والحوالة", "Payer and remittance")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("حفظ", "Save")) {
                        attempted = true
                        guard nameOK else { focus = .name; return }
                        guard TransferRules.validIBAN(iban) else { focus = .account; return }
                        guard informationOK else { focus = .information; return }
                        save(clean(payer), iban, clean(information)); dismiss()
                    }.fontWeight(.semibold)
                }
            }
        }.presentationDragIndicator(.visible)
    }

    private func issue(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
    }
}
