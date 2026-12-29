import SwiftUI
import SwiftData

struct ApprovalBadge: View {
    let approved: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(approved ? tr("معتمدة", "Approved") : tr("اعتماد", "Approve"), systemImage: approved ? "checkmark.seal.fill" : "checkmark.seal")
                .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                .background((approved ? Color.green : Color.secondary).opacity(0.14), in: Capsule())
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.borderless).foregroundStyle(approved ? Color.green : Color.secondary)
        .accessibilityLabel(approved ? tr("إلغاء اعتماد الدفعة الشاملة", "Cancel monthly batch approval") : tr("اعتماد الدفعة الشاملة", "Approve monthly batch"))
        .accessibilityIdentifier("monthlyBatchApproval")
    }
}

struct PendingMonthlyApprovalSection: View {
    var message: String?
    var body: some View {
        Section {
            HStack {
                Text(tr("الفرق", "Difference"))
                Text("—").foregroundStyle(.secondary)
                Spacer()
                ApprovalBadge(approved: false) {}.disabled(true)
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text(tr("الدفعة الشاملة", "Monthly batch")) }
    }
}

struct MonthlyApprovalView: View {
    let record: MonthlyTransferApproval
    @State private var cancelling = false
    @State private var error: String?
    @State private var document: URL?
    @State private var differences = false

    var body: some View {
        Section {
            LabeledContent("المطلوب حسب كشف البنك", value: Money.format(record.required)).amountMenu(record.required)
            LabeledContent("الموزّع على الكتب", value: Money.format(record.report.covered)).amountMenu(record.report.covered)
            HStack {
                Text("الفرق"); Text(Money.format(record.required - record.report.covered)).amountMenu(record.required - record.report.covered).monospacedDigit(); Spacer()
                if record.cancelledAt == nil {
                    ApprovalBadge(approved: true) { cancelling = true }
                }
            }
            if let discrepancy = record.report.discrepancy {
                DisclosureGroup(isExpanded: $differences) {
                    ForEach(discrepancy.rows) { line in detail(line) }
                } label: { Text(record.report.differenceNotice).bold().foregroundStyle(.red) }
            }
            ForEach(Array(record.warnings.enumerated()), id: \.offset) { _, message in Text(message).font(.footnote) }
        } header: { Text(tr("الدفعة الشاملة", "Monthly batch") + " · " + record.month) } footer: {
            Text("اعتُمدت " + MonthlyTransferApproval.stamp(record.approvedAt) + (record.cancelledAt.map { " · أُلغي الاعتماد " + MonthlyTransferApproval.stamp($0) } ?? ""))
        }
        Section("الكتب والملفات المعتمدة") {
            ForEach(record.files.indices, id: \.self) { i in
                let file = record.files[i]
                Button { open(file) } label: { Label(file.title + " · " + file.ext.uppercased(), systemImage: "doc") }
            }
            DisclosureGroup("تفاصيل التوزيع") { ForEach(record.rows) { detail($0) } }
            DisclosureGroup("حسابات الدفعة") {
                Text(record.payer + " · " + record.payerAccount).accountMenu(record.payerAccount)
                ForEach(record.entries.indices, id: \.self) { i in
                    let e = record.entries[i]
                    VStack(alignment: .leading) {
                        LabeledContent(e.beneficiary ?? e.title, value: Money.format(e.amount)).amountMenu(e.amount)
                        if let account = e.account { Text(account.branch + " · " + account.iban).font(.footnote).accountMenu(account.iban) }
                    }
                }
            }
        }
        .alert("إلغاء اعتماد الدفعة؟", isPresented: $cancelling) {
            Button("إلغاء الاعتماد", role: .destructive) {
                Task {
                    do {
                        try await MonthlyTransferApproval.change(month:record.month) { all in
                            guard let i = all.firstIndex(where: { $0.id == record.id && $0.cancelledAt == nil }) else { throw TransferWordDraftGenerator.Failure.sourceChanged }
                            all[i].files = []
                            all[i].cancelledAt = Int64(Date.now.timeIntervalSince1970)
                        }
                    } catch { self.error = error.localizedDescription }
                }
            }
            Button("رجوع", role: .cancel) {}
        } message: { Text("تعود الدفعة للمراجعة ويُعلّق قيد الأمانات الضريبية المرتبط بها.") }
        .fullScreenCover(isPresented: Binding(get: { document != nil }, set: { if !$0 { document = nil } }), onDismiss: {
            if let folder { try? FileManager.default.removeItem(at: folder); self.folder = nil }
        }) {
            if let document {
                NavigationStack {
                    Group {
                        if document.pathExtension == "pdf" { PDFPreview(url: document) }
                        else { ScrollView([.vertical,.horizontal]) { Text((try? String(contentsOf: document, encoding: .utf8)) ?? "").font(.caption.monospaced()) } }
                    }.toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(tr("إغلاق", "Close"), systemImage: "xmark") { self.document = nil }
                        }
                        ToolbarItemGroup(placement: .primaryAction) {
                            if document.pathExtension == "pdf" { PrintPreviewButton(url: document) }
                            ShareLink(item: document)
                        }
                    }
                }
            }
        }
        if let error { Text(error).foregroundStyle(.red) }
    }
    @State private var folder: URL?
    private func open(_ file: MonthlyTransferApproval.File) {
        do {
            guard ["pdf","csv"].contains(file.ext) else { throw CocoaError(.fileReadUnknown) }
            if file.ext == "csv" { try TransferRules.validateSavedCSV(file.data) }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            folder = dir
            let url = dir.appendingPathComponent(file.title.replacingOccurrences(of: "/", with: "-") + "." + file.ext)
            try file.data.write(to: url, options: [.atomic,.completeFileProtection])
            document = url
        } catch { self.error = error.localizedDescription }
    }
    private func detail(_ line: TransferBookCoverage.Line) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(line.title).bold()
            Text("المطلوب " + Money.format(line.expected) + " · الشاملة " + Money.format(line.current) + " · المؤجلة " + Money.format(line.deferred))
            if line.difference != 0 { Text((line.difference > 0 ? "نقص " : "زيادة ") + Money.format(abs(line.difference))).bold().foregroundStyle(.red) }
            Text((line.books + line.notes).joined(separator: "، ")).foregroundStyle(.secondary)
        }.font(.footnote)
    }
}
