#!/usr/bin/env python3
"""Compile the production Foundation-only rules in an isolated Swift container."""
from pathlib import Path
import subprocess
import shutil
import tempfile

root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix="salary-ios-safety-") as temp:
    directory = Path(temp)
    models = (root / "SalaryApp/Models.swift").read_text()
    retention = models[models.index("nonisolated enum PayrollReplacementError"):models.index("/// شهر رواتب واحد")]
    months = models[models.index("nonisolated enum MonthName"):models.index("extension PayrollMonth {")]
    arabic = (root / "SalaryApp/ArabicText.swift").read_text().split("\nenum Money", 1)[0]
    staff = (root / "SalaryApp/StaffModel.swift").read_text().split("nonisolated enum StaffInfo {", 1)[1].split("// MARK:", 1)[0]
    storage = "\n".join((root / "SalaryApp" / name).read_text() for name in ["StorageTableUsage.swift", "SavedDataStorage.swift"])
    (directory / "Storage.swift").write_text(storage.replace("nonisolated ", "") + "\nenum StaffInfo {" + staff)
    (directory / "Rules.swift").write_text("import Foundation\n" + retention.replace("nonisolated ", "") + months.replace("nonisolated ", ""))
    (directory / "Arabic.swift").write_text(arabic.replace("nonisolated ", ""))
    (directory / "main.swift").write_text((root / "ci/ios_safety_test/main.swift").read_text())
    if shutil.which("swiftc"):
        subprocess.run(["swiftc", "Arabic.swift", "Rules.swift", "Storage.swift", "main.swift", "-o", "safety-test"], cwd=directory, check=True)
        subprocess.run([str(directory / "safety-test")], cwd=directory, check=True)
    else:
        (directory / "sqlite").mkdir()
        (directory / "sqlite/module.modulemap").write_text('module SQLite3 [system] { header "/usr/include/sqlite3.h" link "sqlite3" export * }')
        subprocess.run(["docker", "run", "--rm", "--network", "none", "-v", f"{directory}:/tests", "-w", "/tests", "swift:6.0", "bash", "-c", "swiftc -I sqlite Arabic.swift Rules.swift Storage.swift main.swift -o safety-test && ./safety-test"], check=True)
