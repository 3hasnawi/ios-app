"""Run with the MacLedger executable and the directory prepared by variants.py."""
import hashlib
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import zipfile

engine, fixtures = (Path(arg).resolve() for arg in sys.argv[1:])
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    cache = root / "reports.db"
    for attempt, label in enumerate(("valid", "valid", "valid", "bad-pay")):
        if attempt == 2:
            cache.write_bytes(b"damaged cache")
        stage = root / str(attempt)
        stage.mkdir()
        data = (fixtures / (label + ".zip")).read_bytes()
        (stage / "base.zip").write_bytes(data)
        (stage / "report-session").touch()
        env = dict(HOME=tmp, TMPDIR=tmp, DOTNET_EnableDiagnostics="0",
                   MAHASIBI_REPORT_SHA=hashlib.sha256(data).hexdigest(),
                   MAHASIBI_REPORT_INDEX=str(cache))
        with zipfile.ZipFile(stage / "base.zip") as archive:
            pay = json.loads(archive.read("employees.jsonl"))
        def run(kind, **fields):
            query = dict(operation="report", kind=kind, **fields)
            (stage / "request.json").write_text(json.dumps(query))
            worker.stdin.write(b"1")
            worker.stdin.flush()
            assert worker.stdout.read(1) == b"\x01"
            return json.loads((stage / "result.json").read_bytes())

        with subprocess.Popen([engine, stage], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, env=env) as worker:
            try:
                result = run("ledgerRows", compare="0:0:0")
                if label == "bad-pay":
                    assert "error" in result
                    assert cache.read_bytes() == valid_cache
                    continue
                assert "rows" in result, result
                if attempt == 0:
                    expected = result
                    stamp = cache.stat().st_mtime_ns
                if attempt == 1:
                    assert stamp == cache.stat().st_mtime_ns
                assert result == expected
                assert "error" not in run("salary", month=pay["month"], name=pay["name"])
                assert (stage / "report.pdf").read_bytes().startswith(b"%PDF")
                valid_cache = cache.read_bytes()
                db = sqlite3.connect(cache.as_uri() + "?mode=ro", uri=True)
                try:
                    assert db.execute("PRAGMA quick_check").fetchone() == ("ok",)
                    assert db.execute("SELECT count(*) FROM payidentity").fetchone() == (1,)
                    assert db.execute("SELECT count(*) FROM people").fetchone() == (0,)
                    assert not db.execute("SELECT 1 FROM sqlite_master WHERE name='profile_rows'").fetchone()
                finally:
                    db.close()
            finally:
                worker.stdin.close()
                assert worker.wait(timeout=15) == 0
print("PASS report index, salary PDF, warm reuse, corrupt cache recovery and payroll integrity")
