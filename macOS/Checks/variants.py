"""Extend the Windows test fixtures with small reader-specific cases."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile

folder = Path(sys.argv[1])
with zipfile.ZipFile(folder / "valid.zip") as archive:
    files = {name: archive.read(name) for name in archive.namelist()}

for case in ("bad-pay", "future", "missing", "legacy", "v17"):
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
    elif case == "v17":
        import base64
        manifest["version"] = 17
        data["ledger-parts.json"] = b"[]"
        digest = hashlib.sha256()
        for name, blob in sorted(data.items()):
            if name != "employees.jsonl":
                digest.update(name.encode() + bytes([0]) + hashlib.sha256(blob).digest())
        manifest["supportingDigest"] = base64.b64encode(digest.digest()).decode()
    with zipfile.ZipFile(folder / (case + ".zip"), "w", zipfile.ZIP_DEFLATED) as output:
        output.writestr("manifest.json", json.dumps(manifest))
        for name, blob in data.items():
            output.writestr(name, blob)
