"""Run with MacLedger and a synthetic backup (format 16, no contract payroll)."""
import json
import base64
import hashlib
import plistlib
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path
from xml.etree import ElementTree


def fixture(destination):

    def encode(x):
        return json.dumps(x, ensure_ascii=False).encode()

    def b(x):
        return base64.b64encode(x).decode()
    with zipfile.ZipFile(sys.argv[2]) as z:
        f = {n: z.read(n) for n in z.namelist()}
    s = json.loads(f['settings.json'])
    ledger = {}
    archive = {'sources': {}, 'approvals': {}}
    for (i, month) in enumerate(['تشرين الثاني 2023', 'آذار 2024', 'آب 2025', 'أيلول 2025']):
        names = ['أحمد سالم', 'احمد سالم', 'علي مكرر', 'علي مكرر'] if i else ['أحمد سالم', 'تاريخي فقط']
        rows = [dict(name=name, rank='عقود', workplace='فرع ' + str(j + 1), nominal=100000 * (j + 1), withheld=5000 * (j + 1)) for (j, name) in enumerate(names)]
        archive['sources'][month] = rows
        if i == 2:
            continue
        approved = [dict(name=row['name'], rank='عقود', amount=(j + 1) * 17000, withheld=row['withheld'], nominal=row['nominal']) for (j, row) in enumerate(rows)]
        total = sum((r['amount'] for r in approved))
        ledger[month] = dict(actual=total, general=0, basis=total, count=len(rows), entries=[], approvedRows=approved)
    for (k, value) in [('contractGuaranteeSettlementsV1', ledger), ('contractPayrollArchiveV1', archive)]:
        s[k] = b(plistlib.dumps(encode(value), fmt=plistlib.FMT_BINARY))
    f['settings.json'] = encode(s)
    m = json.loads(f['manifest.json'])
    assert m['version'] == 16 and m['contentVersion'] <= 15
    m['contentVersion'] = 15
    m['supportingDigest'] = b(hashlib.sha256(b''.join((k.encode() + b'\x00' + hashlib.sha256(v).digest() for (k, v) in sorted(f.items()) if k not in ('manifest.json', 'employees.jsonl')))).digest())
    f['manifest.json'] = encode(m)
    with zipfile.ZipFile(destination, 'w', zipfile.ZIP_DEFLATED) as z:
        for (k, v) in f.items():
            z.writestr(k, v)


def check(name, total, start=0, end=0, split=False):
    request = dict(operation="report", kind="contractShares" if split else "contractPerson",
                   month="أيلول 2025", name=name, compare=str(start), entity=str(end))
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        fixture(folder / "base.zip")
        (folder / "request.json").write_text(json.dumps(request))
        run = subprocess.run([sys.argv[1], tmp], capture_output=True, timeout=90)
        result = json.loads((folder / "result.json").read_text())
        html = folder / "report.html"
        excel = folder / "report.xlsx"
        if total is None:
            assert result.get("error") and not html.exists() and not excel.exists(), result
            print(name, result["error"])
            return
        run.check_returncode()
        assert result.get("hasExcel"), result
        text = html.read_text()
        assert name in text and f">{total:,}<" in text, name
        if split:
            assert ">5,000<" in text and ">12,000<" in text
        with zipfile.ZipFile(excel) as book:
            sheet = ElementTree.fromstring(book.read("xl/worksheets/sheet1.xml"))
            assert str(total) in [cell.text for cell in sheet.findall(".//{*}v")]
        print(name, total, "PASS")


if __name__ == "__main__":
    check("أحمد سالم", 51000)
    check("احمد سالم", 68000)
    check("أحمد سالم", 34000, 202403, 202509, True)
    check("تاريخي فقط", 34000)
    check("علي مكرر", None)
    check("غير موجود", None)
