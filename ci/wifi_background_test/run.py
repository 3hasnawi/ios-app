"""Run the iPhone transfer coordinator with a controllable scheduler and transport."""
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
source = (here.parents[1] / "SalaryApp/WiFiBackupView.swift").read_text()
start = source.index("@MainActor @Observable\nfinal class WiFiTransfer")
end = source.index("\nstruct WiFiBackupView:", start)
local = (here.parents[1] / "SalaryApp/LocalBackupWork.swift").read_text()
local = local[local.index("@MainActor"):]
attributes = (here.parents[1] / "SalaryApp/TransferActivityState.swift").read_text().replace("import ActivityKit", "")
with tempfile.TemporaryDirectory() as folder:
    work = Path(folder)
    (work / "Coordinator.swift").write_text("import Foundation\nimport Observation\n" + source[start:end] + "\n" + local + "\n" + attributes)
    subprocess.run(["swiftc", "Coordinator.swift", here / "Checks.swift", "-o", "check"], cwd=work, check=True)
    subprocess.run([work / "check"], cwd=work, check=True, timeout=30)
