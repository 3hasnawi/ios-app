"""Run against the locally built MacLedger, using disposable synthetic archives only."""
import json
import subprocess
import tempfile
import zipfile
from pathlib import Path

engine = Path(__file__).resolve().parents[1] / "LedgerBuild" / "MacLedger"
month = "أيار 2026"
person = "موظف تجريبي"
agency = "جهة وهمية"


def run(base, operation, csv=None, period=month, reject=False, **fields):
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        if base:
            (folder / "base.zip").write_bytes(base)
        if csv:
            (folder / "input.csv").write_text(csv, encoding="utf-8-sig")
        request = dict(operation=operation, month=period, filename="input.csv", **fields)
        (folder / "request.json").write_text(json.dumps(request))
        result = subprocess.run([engine, folder], capture_output=True)
        reply = json.loads((folder / "result.json").read_text())
        out = folder / "backup.zip"
        if base:
            assert (folder / "base.zip").read_bytes() == base
        if operation == "edit":
            assert result.returncode != 0 and "أعد استيراد" in reply["error"] and not out.exists()
            return
        if reject:
            assert result.returncode != 0 and reply["error"] and not out.exists(), reply
            return
        if operation == "report":
            assert result.returncode == 0 and not out.exists(), reply
            return reply
        assert result.returncode == 0 and out.exists(), reply
        with zipfile.ZipFile(out) as archive:
            employee, = map(json.loads, archive.read("employees.jsonl").splitlines())
            cuts = list(map(json.loads, archive.read("deductions.jsonl").splitlines()))
        return out.read_bytes(), employee, cuts


def correct(base, part, value):
    if part == "salary":
        csv = f"الاسم,الرتبة,محل العمل,صافي الراتب\n{person},أولى,قسم تجريبي,{value}\n"
    else:
        csv = f"الاسم;الرتبة;جهة التنفيذ;المبلغ;الملاحظة\n{person};أولى;{agency};{value};12\n"
    return run(base, "import", csv, part=part)


base, employee, _ = correct(None, "salary", 100000)
base, kept, cuts = correct(base, "deduction", 2000)
assert kept == employee and cuts[0]["amount"] == 2000
for part in ("salary", "deduction"):
    run(base, "edit", part=part, index=0, original=person, name=person, rank="أولى",
        place=agency, amount="9999", note="12")
base, updated, kept = correct(base, "salary", 120000)
assert updated["net"] == 120000 and kept == cuts
base, kept, cuts = correct(base, "deduction", 3000)
assert kept == updated and cuts[0]["amount"] == 3000
base, kept, cuts = run(base, "finance", op="mergeReference", person=person, agency=agency,
                       reference="12", target="34")
assert kept == updated and cuts[0]["note"] == "34"
old = "جهة سابقة"
new = "حزيران 2026"
header = "الاسم;الرتبة;جهة التنفيذ;المبلغ;الملاحظة\n"
base, _, _ = run(base, "import", header + f"{person};أولى;{agency};120;12\nثاني;أولى;{old};150;20\n", period="نيسان 2026", part="deduction")
base, _, before = run(base, "import", header + f"{person};أولى;{agency};200;22\nثاني;أولى;{agency};300;23\nثالث;أولى;أخرى;77;24\n", period=new, part="deduction")

def preview(target):
    return run(base, "report", period=new, kind="mergePreview", entity=agency, name=person,
               compare=json.dumps(dict(agency=True, month=new, reference="22", target=target)))

assert preview("")["choices"] == [old]
review = preview(old)
assert review["months"] == 1 and review["count"] == 2 and review["target"] == old
for period, target in [(month, old), (new, "غير محفوظة"), (new, "أخرى"), (new, "")]:
    run(base, "finance", period=period, op="mergeAgency", agency=agency, target=target, reject=True)
result, kept, after = run(base, "finance", period=new, op="mergeAgency", agency=agency, target=old)
assert kept == updated
assert after == [dict(row, title=old) if row["month"] == new and row["title"] == agency else row for row in before]
run(result, "finance", period=new, op="mergeAgency", agency=agency, target=old, reject=True)
print("PASS individual edits blocked, reimports, reference correction, historical choices, latest month only, stale and reverse edits rejected")
