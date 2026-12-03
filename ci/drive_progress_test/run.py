from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as temp:
    work = Path(temp)
    # ActivityKit is iPhone-only. Compile the same Codable state on the test host.
    state = (root / "SalaryApp/TransferActivityState.swift").read_text()
    (work / "State.swift").write_text(state.replace("import ActivityKit", "protocol ActivityAttributes {}"))
    subprocess.run(["swiftc", root / "SalaryApp/DriveDownloadPart.swift", work / "State.swift",
                    Path(__file__).with_name("main.swift"), "-o", work / "test"], check=True)
    subprocess.run([work / "test"], check=True)
