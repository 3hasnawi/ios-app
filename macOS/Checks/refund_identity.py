"""Run the Mac ledger with the synthetic refunds.zip from windows/Checks/fixture.py."""
import base64
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import uuid
import zipfile


def iban(n):
    value = f"RAFB123{n:012d}"
    number = "".join(str(int(c, 36)) for c in value + "IQ00")
    return f"IQ{98-int(number)%97:02d}" + value


def read_rows(data):
    return {row["id"]: base64.b64decode(row["contents"]) for row in map(json.loads, data.splitlines())}


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    with zipfile.ZipFile(sys.argv[2]) as source:
        files = {name: source.read(name) for name in source.namelist()}
    manifest = json.loads(files.pop("manifest.json"))
    draft = json.loads(read_rows(files["refunds.jsonl"])["draft"])
    person = dict(name="اختبار", rank="موظف", workplace="اختبار", iban=iban(2),
                  bank="الرافدين", payrollBIC={"value": {"_0": "RAFBIQB1001"}})
    store = str(uuid.uuid4()).upper()
    identity = dict(implementation=dict(entityName="Employee", storeIdentifier=store, primaryKey="p1",
                                        isTemporary=False, uriRepresentation=f"x-coredata://{store}/Employee/p1"))
    draft.update(payer="اختبار", account=iban(1), date=815000000,
                 rows=[dict(candidate=dict(id=identity, month="تشرين الثاني 2026", person=person), amount="100000")])
    prior = json.dumps(draft).encode()
    draft["rows"][0]["amount"] = "145000"
    old_key = str(uuid.uuid4()).upper()
    files["refunds.jsonl"] = b"".join(
        json.dumps(dict(id=key, contents=base64.b64encode(data).decode())).encode() + b"\n"
        for key, data in [(old_key, prior), ("draft", json.dumps(draft).encode())])
    digest = hashlib.sha256()
    for name, data in sorted(files.items()):
        if name != "employees.jsonl":
            digest.update(name.encode() + b"\0" + hashlib.sha256(data).digest())
    manifest["supportingDigest"] = base64.b64encode(digest.digest()).decode()
    with zipfile.ZipFile(root / "base.zip", "w", zipfile.ZIP_DEFLATED) as output:
        for name, data in files.items():
            output.writestr(name, data)
        output.writestr("manifest.json", json.dumps(manifest))
    request = dict(operation="finance", month="تشرين الثاني 2026", page="refunds", op="refundFinal", id="draft")
    (root / "request.json").write_text(json.dumps(request))
    subprocess.run([sys.argv[1], tmp], check=True)
    reply = json.loads((root / "result.json").read_bytes())
    assert not reply.get("error"), reply.get("error")
    with zipfile.ZipFile(root / "backup.zip") as output:
        rows = read_rows(output.read("refunds.jsonl"))
    assert len(rows) == 2 and rows[old_key] == prior and "draft" not in rows
    key = reply.get("marker") or reply["Marker"]
    saved = json.loads(rows[key])
    assert saved["batchID"] == key and key != draft["batchID"]
    assert saved["rows"][0]["amount"] == "145000"
    print("PASS imported refund identity collision, original bytes and selected batch")
