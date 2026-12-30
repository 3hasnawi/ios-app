"""Run the production coverage and routing rules with fictional monthly data."""
from pathlib import Path
import shutil
import subprocess
import tempfile

here = Path(__file__).resolve().parent
app = here.parent / "SalaryApp"


def section(file, start, end=None):
    source = (app / (file + ".swift")).read_text()
    return source[source.index(start):source.index(end) if end else None]


rules = [
    "extension CustomTransferTemplate {\n"
    + section("CustomTransferTemplate", "    static let legacyHeading", "    enum Source") + "}",
    section("ArabicText", "nonisolated enum ArabicText", "enum Money"),
    section("Reports", "nonisolated enum ReportKind", "/// حسابات التقارير في الخلفية"),
    section("ContractOverride", "nonisolated struct ContractOverride", "nonisolated enum ContractOverrides"),
    section("BankStatement", "nonisolated struct BankStatementSummary", "/// القراءة نفسها"),
    section("FoodContractReport", "nonisolated enum FoodContractReport", "    static func applies") + "}",
    section("TransferLetterFigures", "nonisolated struct TransferLetterFigures", "@ModelActor"),
    section("ExecutionAccounts", "nonisolated struct SavedExecutionAccount", "nonisolated enum ExecutionAccountStore"),
    "enum ExecutionAccountStore {\n" + section("ExecutionAccounts", "    static func checkOwners", "    static func saveEncoded") + "}",
    section("ExecutionAccounts", "nonisolated enum BeneficiaryDirectory", "private struct AddBeneficiaryAccountView"),
    section("TransferFiles", "nonisolated enum TransferCategory", "@ModelActor"),
    section("TransferLetterDraftView", "nonisolated enum TransferLetterDraftKind", "struct TransferLetterDraftView"),
    section("TransferDraftCoverage", "nonisolated struct TransferDraftRevision", "@MainActor"),
    section("ContractTransferBatch", "nonisolated enum ContractTransferPhase", "    func validate(") + "}",
    section("TransferLetterCustomization", "nonisolated struct TransferLetterCustomization", "    var hasUnifiedTemplates"),
    section("TransferLetterCustomization", "    func effective("),
    section("TransferLetterCustomValues", "nonisolated enum TransferLetterCustomValues", "    static func bodyMonth"),
    section("TransferLetterCustomValues", "    static func normalizedAccount"),
    section("TransferAccountLinks", "nonisolated enum TransferAccountLinks"),
    section("TransferLetterEntityLinks", "nonisolated enum TransferLetterEntityLinks"),
    section("TransferBookCoverage", "nonisolated struct TransferBookCoverage"),
    section("BankReconciliation", "nonisolated struct MobileTaxMonth", "    static func validate") + "}",
    section("MonthlyTransferApproval", "nonisolated struct MonthlyTransferApproval", "    @MainActor static func prepareImport") + "}",
]
with tempfile.TemporaryDirectory() as tmp:
    directory = Path(tmp)
    model = directory / "Rules.swift"
    model.write_text("import Foundation\n" + "\n".join(rules).replace("nonisolated ", ""))
    main = directory / "main.swift"
    shutil.copyfile(here / "BookCoverageTests.swift", main)
    executable = directory / "check"
    subprocess.run(["swiftc", str(model), str(main), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
