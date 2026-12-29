import SwiftUI
import SwiftData
import UIKit

struct SalaryDocumentRequest: Identifiable {
    enum Kind: String {
        case report, image

        var title: String {
            switch self {
            case .report: tr("تقرير راتب PDF", "Salary report PDF")
            case .image: tr("قسيمة راتب", "Payslip")
            }
        }
    }

    let id = UUID()
    let employee: Employee
    let kind: Kind
}

struct SalaryDocumentActions: View {
    let employee: Employee
    let open: (SalaryDocumentRequest) -> Void

    var body: some View {
        ContextAction(SalaryDocumentRequest.Kind.report.title, systemImage: ReportSymbols.pdf) {
            open(.init(employee: employee, kind: .report))
        }
        ContextAction(SalaryDocumentRequest.Kind.image.title, systemImage: "photo") {
            open(.init(employee: employee, kind: .image))
        }
    }
}

struct SalaryDocumentPreview: View {
    private let employee: Employee
    private let kind: SalaryDocumentRequest.Kind
    @Query private var payroll: [Employee]
    @Query private var deductions: [Deduction]
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var copied = false
    @State private var errorText: String?
    @AppStorage("salaryReportHideZeros") private var hideZeros = false
    @AppStorage("salaryReportHidePersonal") private var hidePersonal = false
    @State private var preparedKey: String?
    @State private var reportURL: URL?
    @State private var reports: [SalaryReport] = []
    @State private var reportError: String?

    init(request: SalaryDocumentRequest) {
        employee = request.employee
        kind = request.kind
        let key = request.employee.matchKey
        let month = request.employee.month
        _payroll = Query(filter: #Predicate<Employee> { $0.month == month && $0.matchKey == key })
        _deductions = Query(filter: #Predicate { $0.month == month && $0.matchKey == key }, sort: \Deduction.title)
    }

    private var reportKey: String {
        "\(employee.month)-\(hideZeros)-\(hidePersonal)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if payroll.count != 1 {
                        Label(tr("تعذّر ربط الاستقطاعات براتب واحد في ", "Cannot identify one salary in ") + employee.month, systemImage: "exclamationmark.triangle")
                    } else {
                        switch kind {
                        case .image: imageContent
                        case .report: reportContent
                        }
                    }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("إغلاق", "Close"), systemImage: "xmark") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, AppSettings.isEnglish ? .leftToRight : .rightToLeft)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task(id: kind == .report ? reportKey : "image") {
            guard payroll.count == 1 else { return }
            switch kind {
            case .image: prepareImage()
            case .report: await makeReport()
            }
        }
    }

    // MARK: تقرير الراتب

    @ViewBuilder
    private var reportContent: some View {
        Group {
            if preparedKey == reportKey, let reportURL {
                PDFPreview(url: reportURL)
                    .frame(height: 380)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityIdentifier("salaryReportPreview")
            } else if let reportError {
                Text(reportError).foregroundStyle(.red)
            } else {
                ProgressView().frame(height: 330)
            }
        }

        let warnings = reports.flatMap { r in r.mismatches.map { "\(r.month): \($0)" } }
            + reports.filter(\.missingDetails).map { tr("\($0.month): المخصصات وبيانات الموظف غير محفوظة لهذا الشهر. أعد استيراد ملف رواتبه.",
                                                         "\($0.month): allowances and details aren't saved for this month. Re-import its payroll file.") }
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").font(.caption) }
            }
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        VStack(spacing: 0) {
            Toggle(tr("إخفاء البنود الصفرية", "Hide zero items"), isOn: $hideZeros)
                .padding(.vertical, 10)
            Divider()
            Toggle(tr("إخفاء IBAN والأرقام الشخصية", "Hide IBAN and personal numbers"), isOn: $hidePersonal)
                .padding(.vertical, 10)
        }
        .padding(.horizontal, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

        HStack(spacing: 10) {
            if preparedKey == reportKey, let reportURL {
                let snapshot = reports
                ReportFileShareMenu(pdf: { reportURL }, excel: { try await SalaryReport.workbook(snapshot) })
                    .id(reportURL)
                    .glassButtonStyle()
                    .accessibilityIdentifier("shareSalaryReport")
            }
            Button {
                if let reportURL { printReport(reportURL) }
            } label: {
                Label(tr("طباعة", "Print"), systemImage: "printer")
                    .font(.body.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .foregroundStyle(Color(red: 0.78, green: 0.16, blue: 0.16))
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color(red: 0.78, green: 0.16, blue: 0.16), lineWidth: 1.5))
            }
        }
        .buttonStyle(.plain)
        .disabled(reportURL == nil || preparedKey != reportKey)
    }

    private func printReport(_ url: URL) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.outputType = .general
        info.jobName = url.deletingPathExtension().lastPathComponent
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true)
    }

    private func makeReport() async {
        let requestedKey = reportKey
        preparedKey = nil
        reportURL = nil
        reports = []
        reportError = nil
        let hideZeros = self.hideZeros, hidePersonal = self.hidePersonal
        let inputs = [SalaryReport.Input(
            month: employee.month, name: employee.name, rank: employee.rank,
            workplace: employee.workplace, net: employee.netSalary,
            items: employee.items, details: employee.details,
            bankDeductions: deductions.filter { DeductionStatus.read($0.note, amount: $0.amount) == nil }.map { ($0.title, $0.amount ?? 0) }
        )]
        let name = employee.name
        do {
            let result = try await Task.detached(priority: .userInitiated) { () throws -> ([SalaryReport], URL) in
                let built = inputs.map { SalaryReport.make($0, hideZeros: hideZeros, hidePersonal: hidePersonal) }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent(SalaryReport.fileName(name: name, months: inputs.map(\.month)) + ".pdf")
                try SalaryReportPDF.write(built, to: url)
                return (built, url)
            }.value
            guard !Task.isCancelled, requestedKey == reportKey else {
                try? FileManager.default.removeItem(at: result.1.deletingLastPathComponent())
                return
            }
            preparedKey = requestedKey
            reports = result.0
            reportURL = result.1
        } catch {
            guard !Task.isCancelled, requestedKey == reportKey else { return }
            reportError = tr("تعذّر تجهيز التقرير: \(error.localizedDescription)", "Couldn't prepare the report: \(error.localizedDescription)")
        }
    }

    // MARK: القسيمة المختصرة

    @ViewBuilder
    private var imageContent: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityLabel(tr("صورة قسيمة الراتب", "Payslip image preview"))
            Button {
                UIPasteboard.general.image = image
                copied = true
            } label: {
                Label(copied ? tr("تم النسخ", "Copied") : tr("نسخ الصورة", "Copy image"),
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .glassButtonStyle(prominent: true)
            .accessibilityIdentifier("copyPayslipImage")
        } else if let errorText {
            ContentUnavailableView(errorText, systemImage: "exclamationmark.triangle")
        } else {
            ProgressView().frame(height: 360)
        }
    }

    private func prepareImage() {
        guard image == nil else { return }
        let visible = deductions.filter { DeductionStatus.read($0.note, amount: $0.amount) == nil }
        image = PayslipExporter.renderer(employee: employee, deductions: visible).uiImage
        if image == nil { errorText = tr("تعذّر تجهيز صورة القسيمة", "Couldn’t prepare the payslip image") }
    }
}

@MainActor
enum PayslipExporter {
    struct Files {
        let title: String
        let image: UIImage
        let imageURL: URL
        let pdfURL: URL
    }

    enum ExportError: LocalizedError {
        case renderFailed
        var errorDescription: String? { tr("فشل إنشاء الملف", "Couldn't create the file") }
    }

    static func renderer(employee: Employee, deductions: [Deduction]) -> ImageRenderer<some View> {
        // صورة النسخ والمشاركة: القسيمة المحايدة (بلا شعار ولا اسم وزارة).
        let card = PayslipDocument(style: .export, employee: employee, deductions: deductions)
            .frame(width: 390)
            .environment(\.layoutDirection, AppSettings.isEnglish ? .leftToRight : .rightToLeft)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer
    }

    static func export(employee: Employee, deductions: [Deduction]) throws -> Files {
        let renderer = renderer(employee: employee, deductions: deductions)

        guard let image = renderer.uiImage, let png = image.pngData() else { throw ExportError.renderFailed }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let title = "\(employee.name) - \(employee.month)"
        let fileName = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let imageURL = folder.appendingPathComponent(fileName + ".png")
        let pdfURL = folder.appendingPathComponent(fileName + ".pdf")
        try png.write(to: imageURL)

        var rendered = false
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let pdf = CGContext(pdfURL as CFURL, mediaBox: &box, nil) else { return }
            pdf.beginPDFPage(nil)
            draw(pdf)
            pdf.endPDFPage()
            pdf.closePDF()
            rendered = true
        }
        guard rendered else { throw ExportError.renderFailed }

        return Files(title: title, image: image, imageURL: imageURL, pdfURL: pdfURL)
    }
}
