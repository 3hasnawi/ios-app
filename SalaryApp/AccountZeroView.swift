import SwiftUI
import UniformTypeIdentifiers

struct AccountZeroView: View {
    let initialMonth: String
    @AppStorage(AccountZeroForm.key) private var stored: Data?
    @State private var pdf: URL?
    @State private var form: AccountZeroForm?
    @State private var loaded: Data?
    @State private var error: String?
    @State private var editing: Session?
    private struct Session: Identifiable {
        let id = UUID()
        let original: Data?
        let form: AccountZeroForm
    }
    var body: some View {
        Group {
            if let pdf { PDFPreview(url: pdf) }
            else if let error { ContentUnavailableView(error, systemImage: "doc") }
            else { ProgressView(tr("جارٍ تجهيز المعاينة…", "Preparing preview…")) }
        }
        .navigationTitle(WorkReport.accountZero.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let form, let pdf {
                    ReportShareMenu(pdf: { ActivityShare.present([pdf]) }, excel: { exportWorkbook(form, beside: pdf) })
                }
                Button(tr("تعديل", "Edit"), systemImage: "pencil") {
                    if let form { editing = Session(original: loaded, form: form) }
                }.disabled(form == nil || loaded != stored)
            }
        }
        .task(id: stored) {
            cleanup()
            form = nil; error = nil
            let data = stored
            do {
                let doc = try data.map(AccountZeroForm.decode) ?? .blank(initialMonth)
                form = doc; loaded = data
                let url = try await PDFWork.run {
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let url = folder.appendingPathComponent("تصفير حساب.pdf")
                    do { try PDFReportWriter.write(doc.report(), to: url); return url }
                    catch { try? FileManager.default.removeItem(at: folder); throw error }
                }
                if Task.isCancelled { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                else { pdf = url }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        .onDisappear { cleanup() }
        .sheet(item: $editing) { session in
            AccountZeroEditor(form: session.form) { edited in
                guard !BackupManager.shared.isWorking, !ImportCenter.shared.isBusy, !StaffImportState.shared.isImporting,
                      UserDefaults.standard.data(forKey: AccountZeroForm.key) == session.original else {
                    throw SalaryTrust.invalid(tr("تغيّرت البيانات أو توجد عملية جارية. أعد فتح الكشف.", "Data changed or another operation is in progress. Reopen the report."))
                }
                try edited.validate()
                stored = try JSONEncoder().encode(edited)
                BackupManager.shared.markChanged()
            }
        }
        .alert(tr("تصفير حساب", "Account zeroing"), isPresented: Binding(get: { pdf != nil && error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("حسناً", "OK")) { error = nil }
        } message: { Text(error ?? "") }
    }
    private func cleanup() {
        if let pdf { try? FileManager.default.removeItem(at: pdf.deletingLastPathComponent()) }
        pdf = nil
    }
    private func exportWorkbook(_ form: AccountZeroForm, beside pdf: URL) {
        Task {
            do {
                let file = pdf.deletingPathExtension().appendingPathExtension("xlsx")
                try await PDFWork.run { try XLSXWriter.write(form.report(), to: file) }
                ActivityShare.present([file])
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct AccountZeroEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var form: AccountZeroForm
    let save: (AccountZeroForm) throws -> Void
    @State private var row = 0
    @State private var importing = false
    @State private var reading = false
    @State private var error: String?
    init(form: AccountZeroForm, save: @escaping (AccountZeroForm) throws -> Void) {
        _form = State(initialValue: form)
        self.save = save
    }
    private let english = ["No.", "Ministry", "Department", "Bank", "Account number", "Branch", "Branch number", "IBAN", "Funding type", "Account type", "Balance", "Currency", "Account purpose", "Opening date", "First deposit", "Last withdrawal"]
    private func field(_ index: Int) -> some View {
        let label = tr(AccountZeroForm.fields[index], english[index])
        return LabeledContent(label) {
            TextField(label, text: $form.accounts[row][index]).multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                if form.accounts.count > 1 {
                    Picker(tr("الحساب", "Account"), selection: $row) {
                        ForEach(form.accounts.indices, id: \.self) { i in Text("\(i + 1) · \(form.accounts[i][3])").tag(i) }
                    }
                }
                Section {
                    LabeledContent(tr("الشهر", "Month")) {
                        TextField(tr("الشهر والسنة", "Month and year"), text: $form.month).multilineTextAlignment(.trailing)
                    }
                    field(10)
                    field(14)
                    field(15)
                }
                Section {
                    DisclosureGroup(tr("تفاصيل الحساب", "Account details")) {
                        LabeledContent(tr("عنوان الكشف", "Report title")) {
                            TextField(tr("العنوان", "Title"), text: $form.title).multilineTextAlignment(.trailing)
                        }
                        ForEach(AccountZeroForm.fields.indices.filter { ![10,14,15].contains($0) }, id: \.self) { field($0) }
                    }
                }
                Button(tr("قراءة نموذج Excel", "Load Excel form"), systemImage: "square.and.arrow.down") { importing = true }
            }
            .navigationTitle(tr("تعديل تصفير حساب", "Edit account zeroing")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("إلغاء", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("حفظ", "Save")) {
                        do { try save(form); dismiss() } catch { self.error = error.localizedDescription }
                    }
                }
            }
            .disabled(reading)
            .overlay { if reading { ProgressView() } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { result in
                guard case .success(let url) = result else { return }
                reading = true
                Task {
                    defer { reading = false }
                    do { let incoming = try await Task.detached { try AccountZeroForm.readWorkbook(url) }.value; row = 0; form = incoming }
                    catch { self.error = error.localizedDescription }
                }
            }
            .alert(tr("تصفير حساب", "Account zeroing"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(tr("حسناً", "OK")) { error = nil }
            } message: { Text(error ?? "") }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .interactiveDismissDisabled(reading)
    }
}
