"""Run against the locally built MacLedger, using disposable synthetic archives only."""
import base64
import hashlib
import io
import json
import plistlib
import zipfile
import subprocess
import tempfile
import sys
from pathlib import Path

engine = Path(__file__).resolve().parents[1] / "LedgerBuild" / "MacLedger"
month = "أيار 2026"
person = "موظف تجريبي"
agency = "جهة وهمية"


def run(base, operation, csv=None, period=month, reject=False, sheet=None, **fields):
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        if base:
            (folder / "base.zip").write_bytes(base)
        if csv:
            (folder / "input.csv").write_text(csv, encoding="utf-8-sig")
        if sheet:
            import xlsxwriter
            with xlsxwriter.Workbook(folder / "input.xlsx") as workbook:
                page = workbook.add_worksheet()
                page.write_row(0,0,["Entity","IBAN"])
                page.write_row(1,0,sheet)
        request = dict(operation=operation, month=period, filename="input.csv", **fields)
        (folder / "request.json").write_text(json.dumps(request))
        result = subprocess.run([engine, folder], capture_output=True)
        reply = json.loads((folder / "result.json").read_text())
        out = folder / "backup.zip"
        if base:
            assert (folder / "base.zip").read_bytes() == base
        if reject:
            assert result.returncode and reply["error"] and not out.exists(), reply
            return
        assert result.returncode == 0, reply
        return (out.read_bytes() if out.exists() else base), reply


def load_month(base, period, amount):
    base, _ = run(base, "import", f"الاسم,الرتبة,محل العمل,صافي الراتب,طريقة الدفع,مجموع استقطاعات المصارف,صندوق شهداء الشرطة,الرعاية الصحية,النشاط الرياضي,الضريبة,الحماية الاجتماعية,شركة عراق الجوال\n{person},أولى,قسم,100000,بطاقة,{amount},0,0,0,0,0,0\n", period, part="salary")
    return run(base, "import", f"الاسم;الرتبة;جهة التنفيذ;المبلغ;الملاحظة\n{person};أولى;{agency};{amount};12\n", period, part="deduction")[0]


def finance(op, **fields):
    global data
    data, result = run(data, "finance", page="transfers", op=op, **fields)
    return result


data = load_month(None, month, 3000)
source = "deduction|" + agency
assert any(c["op"]=="choose" and c["id"]==source for r in finance("differences")["rows"] for c in r["commands"])
assert not any(c["op"]=="approve" for c in finance("review")["actions"])
assert finance("transfers")["transferSummary"]["allocated"]=="0"
finance("saveAccount", entity="مستفيد", branch="مصرف الرافدين فرع الأنبار", iban="IQ06TEST123000000000001", swift="TESTIQBAAAA",local="")
assert any(c["op"] == "payer" for c in finance("choose",id=source)["actions"])
run(data, "finance", page="transfers", op="link", id=source, key="مستفيد", reject=True)
finance("bankSettingsSave", payer="دافع", iban="IQ76TEST123000000000002",
        leave="0", reward="0", items="[]", sign1="أول", sign2="ثاني", sign3="ثالث")
assert "IQ76TEST123000000000002" in str(finance("payer")["fields"])
payer_fields = finance("payer")["fields"]
finance("link",id=source,key="مستفيد")
assert finance("payer")["fields"] == payer_fields

def can_create():
    return any(c["op"] == "createLinked" for c in finance("choose", id=source)["actions"])


assert can_create()
assigned, _ = run(data, "finance", page="transfers",op="assign",id=source,key="water")
finance("createLinked", id=source)
assert not can_create()
run(data, "finance", page="transfers", op="createLinked", id=source, reject=True)
for period, value in ((month, 3000), ("حزيران 2026", 6500)):
    if period != month:
        data = load_month(data, period, value)
    report = finance("transfers", period=period)["transferSummary"]
    assert report["allocated"] == report["required"] == report["covered"] == f"{value:,}", report
    assert report["difference"] == "0"
    assert all(r["amount"] == "0" for r in report["distribution"] if r["pending"])
print("PASS review action, IBAN link, unique saved letter, next month amount after restore")

def settings_of(archive):
    with zipfile.ZipFile(io.BytesIO(archive)) as z:
        return json.loads(z.read("settings.json"))

def read_setting(archive, key):
    return json.loads(plistlib.loads(base64.b64decode(settings_of(archive)[key])))

def legacy_links(archive, builtin=False):
    # Synthetic legacy ZIP with a built-in and a custom letter for the same item.
    with zipfile.ZipFile(io.BytesIO(archive)) as z:
        files = {name:z.read(name) for name in z.namelist()}
    settings = settings_of(archive)
    if builtin:
        settings["transferLetterEntityLinks"] = settings_of(assigned)["transferLetterEntityLinks"]
    else:
        library = read_setting(archive, "customTransferTemplatesV1")
        library["templates"][0]["transferLink"].pop("individualOnly")
        settings["customTransferTemplatesV1"] = base64.b64encode(plistlib.dumps(json.dumps(library).encode(),fmt=plistlib.FMT_BINARY)).decode()
    files["settings.json"] = json.dumps(settings).encode()
    manifest = json.loads(files["manifest.json"])
    digest = hashlib.sha256()
    for name in sorted(set(files)-{"manifest.json","employees.jsonl"}):
        digest.update(name.encode()+bytes([0])+hashlib.sha256(files[name]).digest())
    manifest["supportingDigest"] = base64.b64encode(digest.digest()).decode()
    files["manifest.json"] = json.dumps(manifest).encode()
    output = io.BytesIO()
    with zipfile.ZipFile(output,"w",zipfile.ZIP_DEFLATED) as z:
        for name,blob in files.items():
            z.writestr(name,blob)
    return output.getvalue()

clean = data
run(clean,"finance",page="transfers",op="assign",id=source,key="water",reject=True)
assert any(c["op"]=="replaceLetter" and c["key"]=="water" for row in finance("choose",id=source)["rows"] for c in row["commands"])
finance("replaceLetter",id=source,key="water")
assert read_setting(data,"customTransferTemplatesV1")["templates"][0]["transferLink"]["inactive"]
assert finance("transfers")["transferSummary"]["covered"]=="3,000"
conflict = legacy_links(clean, builtin=True)
data = conflict
options = [cmd["key"] for row in finance("choose",id=source)["rows"] for cmd in row["commands"] if cmd["op"]=="selectLetter"]
for index in ("0","1"):
    run(data,"finance",page="transfers",op="book",id=index,reject=True)
assert len(options)==2 and "water" in options, (options,finance("choose",id=source))
assert not any(c["op"]=="approve" for c in finance("review")["actions"])
assert finance("transfers")["transferSummary"]["allocated"]=="0"
run(data,"finance",page="transfers",op="selectLetter",id=source,key="unknown",reject=True)
for winner in options:
    data = conflict
    finance("selectLetter",id=source,key=winner)
    run(data,"finance",page="transfers",op="selectLetter",id=source,key=winner,reject=True)
    old = read_setting(clean,"customTransferTemplatesV1")
    after = read_setting(data,"customTransferTemplatesV1")
    assert after["templates"][0]["transferLink"].pop("inactive",False) == (winner=="water")
    assert old == after
    assert bool(read_setting(data,"transferLetterEntityLinks")["water"].get("inactive")) == (winner!="water")
    for period, value in ((month,3000),("حزيران 2026",6500)):
        result = finance("transfers",period=period)["transferSummary"]
        assert result["covered"]==result["allocated"]==f"{value:,}" and result["difference"]=="0",result
print("PASS duplicate refused, both resolutions, stale action refused, retained template, later month and ZIP reload")
data = clean

def change_account(iban,branch):
    global data
    original = data
    preview = finance("reviewAccount", id="مستفيد", entity="مستفيد", branch=branch, iban=iban, swift="TESTIQBAAAA", local="")
    assert data == original and iban in preview["info"] and agency in str(preview["rows"]),preview
    action, = preview["actions"]
    finance(action["op"],id=action["id"],key=action["key"])
    assert finance("payer")["fields"] == payer_fields
    for period,value in [(month,"3,000"),("حزيران 2026","6,500")]:
        report=finance("transfers",period=period)["transferSummary"]
        assert report["required"]==report["allocated"]==report["covered"]==value,report

change_account("IQ49TEST123000000000003","مصرف الرافدين فرع الأنبار")
assert not can_create()
change_account("IQ06TEST123000000000001","مصرف الرشيد")
before_group_test = data
data = legacy_links(data)
choices = [cmd["key"] for row in finance("choose",id=source)["rows"] for cmd in row["commands"] if cmd["op"]=="selectLetter"]
assert choices == ["other_banks_group"],choices
run(data,"finance",page="transfers",op="group",id=choices[0],key="csv",reject=True)
finance("selectLetter",id=source,key=choices[0])
assert read_setting(data,"customTransferTemplatesV1")["templates"][0]["transferLink"]["inactive"]
assert finance("transfers")["transferSummary"]["allocated"]=="3,000"
finance("group",id=choices[0],key="csv")
print("PASS conflicting group CSV blocked until selection, grouped item once, custom template retained")
data = before_group_test
change_account("IQ49TEST123000000000003","مصرف الرافدين فرع الأنبار")
assert not can_create()
print("PASS account review, changed IBAN, moved to group and back without duplicate coverage")

run(data, "finance", page="accounts", op="reviewAccount", id="مستفيد", entity="مستفيد", branch="مصرف الرشيد",
    iban="IQ49TEST123000000000003", swift="RAFB IQBA", local="", reject=True)
run(data, "finance", page="accounts", op="saveAccount", entity="مختلف", branch="مصرف الرشيد",
    iban="IQ49TEST123000000000003", swift="TESTIQBAAAA", local="", reject=True)
if "--xlsx" in sys.argv:
    item=["مستفيد","IQ06TEST123000000000001"]
    base,review=run(data,"finance",page="accounts",op="importAccounts",sheet=item)
    assert base==data and "IQ49TEST123000000000003" in str(review["rows"]) and item[1] in str(review["rows"])
    data,_=run(data,"finance",page="accounts",op="saveAccounts",sheet=item)
    assert not can_create()
    assert finance("transfers")["transferSummary"]["allocated"]=="3,000"
    print("PASS Excel account update, partial columns retained and book still linked")
