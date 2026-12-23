"""Extend the Windows test fixtures with small reader-specific cases."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile

folder = Path(sys.argv[1])
with zipfile.ZipFile(folder / "valid.zip") as archive:
    files = {name: archive.read(name) for name in archive.namelist()}

for case in ("bad-pay", "future", "missing", "legacy", "v17", "v17-split"):
    data = files.copy()
    manifest = json.loads(data.pop("manifest.json"))
    pay = json.loads(data["employees.jsonl"])
    if case == "future":
        manifest["version"] = 99
    elif case == "missing":
        del data["employees.jsonl"]
    elif case == "legacy":
        manifest["version"] = 5
        del data["payroll-headers.json"]
        for key in ("headerOffset", "headerIndex", "rawColumns"):
            del pay[key]
        for key in ("contentVersion", "payrollDigest", "supportingDigest"):
            del manifest[key]
        data["employees.jsonl"] = json.dumps(pay).encode()
    elif case == "bad-pay":
        pay["net"] += 1
        data["employees.jsonl"] = json.dumps(pay).encode()
    elif case in ("v17", "v17-split"):
        import base64
        manifest["version"] = 17
        data["ledger-parts.json"] = b"[]"
        if case == "v17-split":
            settings = json.loads(data["settings.json"])
            ledger = base64.b64decode(settings.pop("bankReconciliations"))
            data["settings.json"] = json.dumps(settings).encode()
            data["ledger-parts.json"] = json.dumps([dict(kind="setting", key="bankReconciliations", size=len(ledger))]).encode()
            data["ledger-part-0-0.bin"] = ledger
        digest = hashlib.sha256()
        for name, blob in sorted(data.items()):
            if name != "employees.jsonl":
                digest.update(name.encode() + bytes([0]) + hashlib.sha256(blob).digest())
        manifest["supportingDigest"] = base64.b64encode(digest.digest()).decode()
    with zipfile.ZipFile(folder / (case + ".zip"), "w", zipfile.ZIP_DEFLATED) as output:
        output.writestr("manifest.json", json.dumps(manifest))
        for name, blob in data.items():
            output.writestr(name, blob)

# Keep the original supporting digest when simulating corruption.
with zipfile.ZipFile(folder / "v17-split.zip") as source:
    part = "ledger-part-0-0.bin"
    for case in ("missing-part", "changed-part"):
        with zipfile.ZipFile(folder / (case + ".zip"), "w", zipfile.ZIP_DEFLATED) as output:
            for name in source.namelist():
                blob = source.read(name)
                if name == part:
                    if case == "missing-part":
                        continue
                    blob = bytes([blob[0] ^ 1]) + blob[1:]
                output.writestr(name, blob)
