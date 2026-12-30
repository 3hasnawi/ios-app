"""Exercise the iPhone backup actor with real SwiftData, ZIPFoundation and fictional local stores on macOS."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
app = root / "SalaryApp"
tests = Path(__file__).resolve().parent

def read(name):
    # The macOS CLI test process lacks the iOS file-protection entitlement.
    # Only the disposable host copies are adapted. SwiftData and ZIP checks stay active.
    return (app / (name + ".swift")).read_text().replace(".completeFileProtection", "[]")

def section(text, start, end):
    return text[text.index(start):text.index(end, text.index(start))]

with tempfile.TemporaryDirectory(prefix="payroll-backup-test-") as folder:
    work = Path(folder)
    src = work / "Sources" / "BackupTests"
    src.mkdir(parents=True)
    revision = re.search(r'(?m)^  ZIPFoundation:\n(?:    [^\n]+\n)*?    revision: "([a-f0-9]{40})"', (root / "project.yml").read_text()).group(1)
    (work / "Package.swift").write_text('// swift-tools-version:6.2\nimport PackageDescription\n' +
        'let package = Package(name:"BackupTests", platforms:[.macOS(.v26)], dependencies:[.package(url:"https://github.com/weichsel/ZIPFoundation.git",revision:"' +
        revision + '")], targets:[.executableTarget(name:"BackupTests",dependencies:[.product(name:"ZIPFoundation",package:"ZIPFoundation")])], swiftLanguageModes:[.v5])')
    for name in ["TrustRestoreReview","StrongBackupZIP","BackupLedgerParts","ContractArchive","AccountZeroForm","StorageTableUsage","BankCSVLibrary","LeaveRegister","GroupedExecutionReport","HomePinnedReports","FundingApproval","RefundBackup","CompactPayrollBackup","BackupArchiveVerification","CheckedArchive","BoundedFile","BackupLineReader","SharedPayrollColumns","SalaryTrust","ContractOverride","ContractBatchPayload","ContractTransferBatch","ContractTransferDestination","ContractTransferEngine","TransferIndividualPlan","TransferGroupCSVCheck","TransferReconciliation"]:
        (src / (name + ".swift")).write_text(read(name))
    # Keep local ledger files inside this test's disposable workspace.
    (src / "LedgerFiles.swift").write_text(read("LedgerFiles").replace("URL.applicationSupportDirectory", "URL(fileURLWithPath: FileManager.default.currentDirectoryPath)"))
    (src / "BankBackupContents.swift").write_text(read("BankBackupContents"))
    reconciliation = read("BankReconciliation")
    # Omit transfer suggestions, which have no role in reading or validating saved periods.
    (src / "BankReconciliation.swift").write_text(reconciliation[:reconciliation.index("    static func groupSuggestions")] +
                                                  reconciliation[reconciliation.index("    struct Line:"):])
    backup = read("Backup")
    models = read("Models")
    accounts = read("ExecutionAccounts")
    books = section(read("OfficialBooks"), "nonisolated struct OfficialBook:", "/// يُنشأ PDF")
    # Isolate the book store; the PDF and index validation methods are the application's.
    books = section(books, "nonisolated struct OfficialBook:", "    static var root: URL") + '    static var root: URL { URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("test-books") }\n' + books[books.index("    static func file("):]
    imports = 'import Foundation\nimport SwiftData\nimport ZIPFoundation\nimport CryptoKit\nimport CoreGraphics\n'
    # Exercise the actual switch and its startup rollback inside a private directory and suite.
    (src / "RestoreSafety.swift").write_text(read("RestoreSafety").replace("FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]", "URL(fileURLWithPath: FileManager.default.currentDirectoryPath)"))
    batch = section(read("ImportCenter"), "@MainActor final class ImportBatch", "/// نوع الملف المستورد.")
    batch = batch.replace("UserDefaults.standard", "ImportFixture.defaults").replace("Bundle.main.bundleIdentifier", "ImportFixture.domain as String?").replace("defaults: .standard", "defaults: ImportFixture.defaults")
    code = [
        batch,
        section(read("TransferLetterEntityLinks"), "nonisolated enum TransferLetterEntityLinks", "    static func resolve(") + "}",
        section(read("ExcelImporter"), "nonisolated struct ImportedExecutionAccount", "/// خلل في خلية IBAN"),
        section(read("TransferBookCoverage"), "nonisolated struct ApprovalChecks", "    static func individualBooks") + "}",
        section(read("MonthlyTransferApproval"), "nonisolated struct MonthlyTransferApproval", "    @MainActor static func change(") + "}",
        "enum SharedModel {\n" + section(read("Shortcuts"), "    nonisolated private static func makeRecoveredContainer", "    static func selectDriveStore").replace("URL.applicationSupportDirectory", "URL(fileURLWithPath: FileManager.default.currentDirectoryPath)") + "}\n",
        section(read("FundingExpenses"), "nonisolated struct FundingExpenses", "    static func build(") + "}",
        section(read("Reports"), "nonisolated enum ReportKind", "/// حسابات التقارير"),
        section(read("TransferFiles"), "nonisolated enum TransferCategory", "@ModelActor"),
        section(read("TransferLetterFigures"), "nonisolated struct TransferLetterFigures", "nonisolated enum TransferLetterFigureRules"),
        section(read("HealthCareReport"), "nonisolated enum RankOrder", "/// اشتراكات"),
        section(read("FundReport"), "nonisolated enum FundReport", "    static func summary(") + "}",

        backup[backup.index("nonisolated enum BackupFormat"):backup.index("/// القراءة والكتابة")],
        section(backup, "@ModelActor\nactor BackupActor", "\n}",) + "\n}",
        "enum Restore {\n" + section(backup, "    nonisolated static func replaceVerifiedArchive", "    /// يسجل خط الأساس") + section(backup, "    nonisolated static func extractForRestore", "    private func open(") + "\n}",
        section(models, "/// شهر رواتب واحد", "/// يحفظ نتيجة"), section(models, "nonisolated enum MonthName", "extension PayrollMonth"),
        read("StaffModel").split("// MARK: - ترتيب الحقول")[0], read("ArabicText").split("enum Money")[0],
        section(accounts, "@Model\nfinal class ExecutionAccount", "/// عدد الجهات"),
        section(accounts, "nonisolated struct SavedExecutionAccount", "/// صفحة الحسابات الدائمة"),
        section(read("BankStatement"), "nonisolated struct BankStatementSummary", "/// القراءة نفسها"),
        read("ContractSettlement"),
        section(read("BankStatement"), "nonisolated enum ContractNominalValue", "/// ملخصات مؤقتة"),
        section(read("BankStatement"), "@ModelActor", "struct BankStatementView"),
        section(read("ExcelImporter"), "nonisolated enum DeductionStatus", "nonisolated enum AnnualDeductionAmount"),
        section(read("MobileTaxLedger"), "extension MobileTaxMonth", "    nonisolated static func readWorkbook") + "}",
        section(read("FoodContractReport"), "nonisolated enum FoodContractReport", "    static func rows(") + "}", books
    ]
    (src / "Production.swift").write_text(imports + "\n".join(code))
    for name in ["Support.swift","Test.swift","ContractBatchTests.swift","ImportBatchTests.swift"]:
        (src / name).write_text((tests / name).read_text())
    subprocess.run(["swift","run","-c","release","BackupTests"],cwd=work,check=True)
