#!/usr/bin/env python3
"""Exercise the production spreadsheet XML and validation without building the iOS app."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / "SalaryApp/ReportExport.swift").read_text()
validation_start = source.index("    static func validate(_ sheet:")
validation_end = source.index("    /// ملف بعدة أوراق", validation_start)
methods_start = source.index("    static func letter(_ index:")
methods_end = source.index("    private static let contentTypes", methods_start)
production = "import AppKit\nenum ReportFont { static func bold(_ size: CGFloat) -> NSFont { NSFont(name: \"Arial-BoldMT\", size: size) ?? NSFont.boldSystemFont(ofSize: size) } }\nenum XLSXWriter {\n" + source[validation_start:validation_end] + source[methods_start:methods_end] + "\n}\n"
sheet = source[source.index("struct ReportSheet:"):source.index('    /// "ايلول 2026"')]
# Fixtures inject invalid amounts and long cells to exercise validation.
sheet = sheet.replace("let rows: [[String]]", "var rows: [[String]]").replace("let amounts: [Double]", "var amounts: [Double]")
stubs = 'import Foundation\nfunc tr(_ ar: String, _ en: String) -> String { ar }\n' + sheet + "}\n"
with tempfile.TemporaryDirectory(prefix="salary-xlsx-layout-") as temp:
    directory = Path(temp)
    (directory / "Production.swift").write_text(production)
    health = (root / "SalaryApp/HealthCareReport.swift").read_text()
    start = health.index("    private static func sheet(")
    end = health.index("    // MARK: - PDF", start)
    health_production = health[start:end].replace("private static", "static")
    health_stubs = '''import Foundation
struct ReportRow { let name: String; let rank: String; let amount: Double }
enum HealthCareReport {
    static func isExact(_ value: Double) -> Bool { value.truncatingRemainder(dividingBy: 3500) == 0 }
    static func family(_ value: Double) -> Int { max(1, Int((value / 3500).rounded())) }
    static func familyText(_ value: Double) -> String { isExact(value) ? String(family(value)) : String(format: "%.2f", value / 3500) }
    static func title(month: String, others: Bool) -> String { "رعاية " + month }
'''
    (directory / "Health.swift").write_text(health_stubs + health_production + "}\n")
    audit = (root / "SalaryApp/Audit.swift").read_text()
    salary = (root / "SalaryApp/SalaryAudit.swift").read_text()
    models = salary[salary.index("nonisolated enum SalaryChangeKind"):salary.index("nonisolated struct SalaryAudit:")]
    method = audit[audit.index("static func salarySheet("):audit.index("    /// الكشف الشامل:")]
    checks = audit[audit.index("nonisolated struct SharedPayrollNumber"):audit.index("// MARK: - فحوص")]
    group_logic = salary[salary.index("        var idRows:"):salary.index('        checks.append(AuditCheck(id: "ids"')]
    checks += """struct Snapshot {
        let name, key, jobNumber, unified, printedJob, printedUnified: String
    }
    func duplicateNumbers(_ employees: [Snapshot]) -> [AuditRow] {
    """ + group_logic + "return idRows\n}\n"
    deductions = (root / "SalaryApp/DeductionAudit.swift").read_text()
    models += checks + deductions[deductions.index("nonisolated enum DeductionChangeKind"):deductions.index("nonisolated struct DeductionComparison")]
    method += audit[audit.index("static func deductionSheet("):audit.index("    /// kinds")]
    method += audit[audit.index("static func sheet(title:"):audit.index("    /// جدول خلاصة")]
    method += audit[audit.index("static func checkSheet("):audit.index("    static func check(_ c:")]
    digits = source[source.index("    static func easternDigits("):source.index("    static var defaultHeader")]
    (directory / "Salary.swift").write_text("import Foundation\n" + models + "enum AuditExport {\nstatic let header = \"اختبار\"\n" +
        method + "}\nextension ReportSheet {\n" + digits + "}\n")
    (directory / "Stubs.swift").write_text(stubs + "\nenum AppSettings { static let locale = Locale(identifier: \"ar_IQ\") }\n")
    importer = (root / "SalaryApp/ExcelImporter.swift").read_text()
    synonyms = importer[importer.index("    enum Synonyms {"):importer.index("    private struct EmployeeColumns")]
    employees = (root / "SalaryApp/Models.swift").read_text()
    snapshot = employees[employees.index("nonisolated struct PayrollColumnSnapshot"):employees.index("nonisolated enum PayrollItems")]
    (directory / "ProfileInput.swift").write_text("import Foundation\nenum SheetParser {\n" + synonyms + "}\n" + snapshot)
    (directory / "main.swift").write_text((root / "ci/xlsx_layout_test/main.swift").read_text())
    subprocess.run(["swiftc", "Stubs.swift", "Production.swift", "Health.swift", "Salary.swift", "ProfileInput.swift", str(root / "SalaryApp/SalaryReviewProfile.swift"), str(root / "SalaryApp/ArabicText.swift"), "main.swift", "-o", "xlsx-test"], cwd=directory, check=True)
    subprocess.run([str(directory / "xlsx-test")], cwd=directory, check=True)
