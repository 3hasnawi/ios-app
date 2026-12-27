"""Exercise the production batch/CSV/letter plan and type-check the iPhone UI without an app build."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
app = root / "SalaryApp"
tests = Path(__file__).parent

def section(file, start, end):
    text = (app / file).read_text()
    return text[text.index(start):text.index(end, text.index(start))]

with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    types = section("TransferWordDocument.swift", "nonisolated enum TransferWordDocument", "    static func")
    # Only the three document value types are needed.
    types = types[:types.index("case pageBreak") + len("case pageBreak")] + "\n    }\n}\n"
    arabic = (app / "ArabicText.swift").read_text().split("enum Money")[0]
    rules = section("TransferFiles.swift", "    static func validIBAN", "    /// الجزء المحلي")
    rules += section("TransferFiles.swift", "    static func safeField", "    static func issues")
    rules += section("TransferFiles.swift", "    static let csvHeader", "    static func csv")
    category = section("TransferFiles.swift", "nonisolated enum TransferCategory", "nonisolated struct TransferEntity")
    common = work / "Shared.swift"
    snapshot = section("Models.swift", "nonisolated struct PayrollColumnSnapshot:", "/// ترميز سريع")
    common.write_text(arabic + "\n" + snapshot + "\n" + types + "\n" + category + "\nenum TransferRules {\n" + rules + "\n}\n" +
        (tests / "Support.swift").read_text())
    with common.open("a") as output:
        output.write(section("ReportExport.swift", "nonisolated struct ReportSheet:", "    /// عرض كل عمود") + "}\n")
        output.write("extension ReportSheet {\n" + section("ReportExport.swift", "    static func easternDigits(", "    static var defaultHeader") + "}\n")
        output.write("extension TransferWordValues {\n" + section("TransferWordValues.swift", "    static func groupedAmount(", "    /// تُطلب") + "}\n")
        output.write(section("Models.swift", "nonisolated enum MonthName", "extension PayrollMonth"))
        output.write(section("TransferLetterCustomValues.swift", "nonisolated enum TransferLetterCustomValues", "    /// شهر الصادر") + "}\n")
        output.write((app / "CustomTransferTemplate.swift").read_text() + "\n")
        output.write("extension TransferWordGroupDraft {\n" + section("TransferWordGroupDraft.swift", "    static func signatureCells(", "    static func bodyValues(")
                     + section("TransferWordGroupDraft.swift", "    static func referenceText(", "    /// تبقى مساحة") + "}\n")
    # Exercise the same workbook cells without the app's ZIPFoundation dependency.
    with common.open("a") as output:
        output.write("import Foundation\nnonisolated enum XLSXWriter {\n")
        output.write(section("ReportExport.swift", "    static func validate(_ sheet:", "    /// ملف بعدة أوراق"))
        output.write(section("ReportExport.swift", "    static func letter(_ index:", "    private static let contentTypes"))
        output.write("""
    static func write(_ sheet: ReportSheet, to url: URL) throws {
        try validate(sheet)
        let xml = worksheet(sheet)
        precondition(xml.contains("ملخص المصارف") && xml.contains("اسم المنتسب"))
        let gap = 4 + sheet.refundBankCount
        precondition(!xml.contains(#"<row r="\\#(gap)""#))
        let last = sheet.rows.count + 4
        precondition(xml.contains("<f>SUM(C\\(gap + 2):C\\(last))</f>"))
        try Data(xml.utf8).write(to: url)
    }
}
""")
    renderer = work / "Renderer.swift"
    # The macOS CLI has no iOS file-protection class. Keep the real PDFKit checks.
    render_source = (app / "TransferAdaptivePDF.swift").read_text().replace("import UIKit", "import AppKit")
    renderer.write_text(render_source.replace("try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)", ""))
    report = work / "ReportPDF.swift"
    report_code = ("import UIKit\n" + section("ReportExport.swift", "nonisolated enum PDFReportWriter", "// MARK: - نافذة التصدير")
                   + (app / "ReportFont.swift").read_text() + (app / "EntityDeductionPDF.swift").read_text()
                   + (app / "PDFText.swift").read_text().split("/// تجهيز ملفات التصدير")[0])
    report.write_text(report_code.replace("import UIKit", "#if os(macOS)\nimport AppKit\n#else\nimport UIKit\n#endif"))
    mac = [str(renderer), str(tests / "MacPDF.swift"), str(root / "ci/report_layout_test/UIKitPreviewStubs.swift")]
    files = [str(report), str(app / "BoundedFile.swift"), str(app / "RefundCSVRecovery.swift"), str(app / "TransferHeaderFont.swift"), str(app / "ReportTableStyle.swift"), str(common), str(app / "ArabicAmountWords.swift"), str(app / "EmployeeRefund.swift"), str(app / "EmployeeRefundExport.swift")]
    treasury = work / "TreasuryTable.swift"
    treasury.write_text("import Foundation\n" +
        section("TransferLetterFigures.swift", "nonisolated struct TransferLetterFigures:", "    var effectiveContractNominalShare") + "}\n" +
        section("TransferWordTables.swift", "nonisolated enum TransferWordTables", "    static func contracts(") + "}\n")
    subprocess.run(["swiftc", "-o", str(work / "test"), *mac, *files, str(treasury), str(app / "TransferLetterBody.swift"), str(app / "TransferLetterCustomization.swift"),
                    str(tests / "main.swift")], check=True)
    subprocess.run([str(work / "test")], cwd=root, check=True)
    model = section("Models.swift", "@Model\nfinal class Employee", "    var items: [String: Double]")
    model = model[:model.index("    init(")] + """
    init(name: String) { self.name = name; nameKey = ArabicText.normalize(name); matchKey = ArabicText.matchKey(name); rank = ""; workplace = "" }
    var details: [String:String] { detailsData.flatMap { try? JSONDecoder().decode([String:String].self, from: $0) } ?? [:] }
    var rawColumns: PayrollColumnSnapshot? { PayrollColumnSnapshot.decode(rawColumnsData) }
}
"""
    ios = work / "IOS.swift"
    ios.write_text("import Foundation\nimport SwiftData\n" + model + (tests / "IOS.support").read_text())
    target = work / "Target.swift"
    target.write_text("import SwiftData\n" + section("RefundSearchEntrySheet.swift", "struct RefundSearchTarget:", "struct RefundSearchEntrySheet:"))
    shared = [str(app / "TransferLetterBody.swift"), str(app / "TransferLetterCustomization.swift"), str(app / "RefundBackup.swift"), str(app / "BackupLineReader.swift"), str(app / "RefundStorage.swift"), str(ios), str(app / "RefundPayrollSearch.swift"), str(app / "RefundDraft.swift")]
    # Avoid iOS-only protection flags in the unsigned macOS test harness.
    # The iPhone type check below still reads the original sources.
    host_shared = list(shared)
    for index, file in enumerate(shared):
        if Path(file).name in ("RefundBackup.swift", "RefundStorage.swift"):
            local = work / Path(file).name
            local.write_text(Path(file).read_text().replace(".completeFileProtection", "[]"))
            host_shared[index] = str(local)
    subprocess.run(["swiftc", "-parse-as-library", "-o", str(work / "draft-test"), *mac, *files, *host_shared,
                    str(target), str(tests / "DraftTest.swift")], check=True)
    subprocess.run([str(work / "draft-test")], check=True)
    preview = work / "StatementPreview.swift"
    preview.write_text("import SwiftUI\nimport PDFKit\n"
                       + section("EmployeeDeductions.swift", "struct StatementPDF:", "extension EmployeeDeductionStatement")
                       + section("DesignSystem.swift", "nonisolated enum ReportSymbols", "struct ReportActionButton")
                       + "struct ReportToolbarLabel:" + (app / "DesignSystem.swift").read_text().split("struct ReportToolbarLabel:", 1)[1]
                       + section("ReportPreview.swift", "struct PDFPreview:", "/// يحمّل صفوف الكشف")
                       + "enum AppSettings { enum Numerals { case arabicIndic, latin }; static let numerals = Numerals.latin; static var isEnglish: Bool { false } }\n"
                       + "enum PerfLog { static func record(_ name: String, since: Date) {} }\n")
    # يغطّي فحص التطبيق الكامل المحرر الفعلي؛ هنا نعزل شاشة الإعادات عن قاعدة الرواتب.
    editor = work / "EditorInterface.swift"
    editor.write_text("import SwiftUI\n" + section("CustomTransferTemplatesView.swift", "struct CustomTransferTemplateEditor: View", "    private var accounts:")
                      + "    var body: some View { EmptyView() }\n}\n")
    header = editor.read_text().replace("import SwiftUI", "import SwiftUI\nenum ContractTransferPhase { case current, deferred }")
    editor.write_text(header[:header.index("    @Environment")] + "    @State private var template: CustomTransferTemplate\n"
                      + header[header.index("    let monthName:"):])
    with editor.open("a") as out:
        out.write("\n" + section("ContractTransferBatch.swift", "@MainActor\nfinal class ContractDelivery", "extension ContractTransferArchive {\n    /// Called only"))
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
    subprocess.run(["xcrun", "swiftc", "-typecheck", "-sdk", sdk, "-target", "arm64-apple-ios26.0",
                    *files, str(editor), str(preview), str(app / "FloatingContextMenu.swift"), str(app / "OneDriveAuthorizationReply.swift"), str(app / "OneDriveTrialView.swift"), str(app / "TransferAdaptivePDF.swift"), str(app / "DocumentPicker.swift"), *shared, str(app / "RefundAmountField.swift"), str(app / "RefundHistoryView.swift"), str(app / "EmployeeRefundView.swift"), str(app / "RefundSearchEntrySheet.swift")], check=True)
