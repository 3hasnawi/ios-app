"""Run from macOS after publishing LedgerBuild, using only synthetic backups."""
from PreviewChecks import trust
import time
import io
import json
import xml.etree.ElementTree as ET
import zipfile
import os
import subprocess
import tempfile
from pathlib import Path

engine = Path("LedgerBuild/MacLedger").resolve()
backup = None

def call(op, reject=False, **fields):
    global backup
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        if backup:
            (root / "base.zip").write_bytes(backup)
        request = dict(operation="finance", page="trust", month="", op=op, **fields)
        (root / "request.json").write_text(json.dumps(request))
        result = subprocess.run([engine, root], capture_output=True, env=dict(os.environ, MAC_LEDGER_FIXTURES="1"))
        page = json.loads((root / "result.json").read_text())
        if reject:
            assert result.returncode == 1 and page["error"] and not (root / "backup.zip").exists()
            return
        assert result.returncode == 0, result.stderr.decode()
        if page["changed"]:
            backup = (root / "backup.zip").read_bytes()
        if page["file"] == "xlsx":
            return (root / "out.xlsx").read_bytes()
        if op=="trustMonthly":
            return (root / "out.pdf").read_bytes()
        if page["file"] == "pdf":
            assert (root / "out.pdf").read_bytes().startswith(b"%PDF")
            return (root / "out.xlsx").read_bytes()
        return page

def profile(name):
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        (root / "base.zip").write_bytes(backup)
        (root / "request.json").write_text(json.dumps(dict(operation="profile", name=name)))
        subprocess.run([engine, root], check=True, capture_output=True)
        assert (root / "base.zip").read_bytes() == backup
        return json.loads((root / "result.json").read_text())["trusts"]

for i in range(1, 5):
    call("trustCreate", year="2026", number=str(i), name="منتسب تجريبي", amount=str(i*1000))
call("trustCreate", year="2026", number="1", name="اسم آخر", amount="900")
home = call("trust")
assert not {"trustImport","trustCash"}.intersection(a["op"] for a in home["actions"])
assert len(home["rows"]) == 2
person = next(r for r in home["rows"] if r["trust"]["count"] == 4)["commands"][0]["id"]
def months():
    return call("trustPerson", id=person)["rows"]
rows = months()
assert [r["trust"]["amount"] for r in rows] == [4000,3000,2000,1000]
ids = [r["commands"][0]["id"] for r in rows]
call("trustSave", id=ids[0], amount="4200", payment="500", note="تعديل تجريبي")
entries = profile("مُنتسب تجريبي")
assert [r["amount"] for r in entries] == [4200, 3000, 2000, 1000]
assert entries[0]["remaining"] == 3700 and entries[0]["payments"][0]["amount"] == 500
assert entries[0]["note"] == "تعديل تجريبي"
call("trustSave", id=ids[0], amount="400", reject=True)
def pay(keys, expected):
    review = call("trustReview", id=person, key=json.dumps(keys))
    cmd = review["actions"][0]
    assert json.loads(cmd["key"]) == expected
    call("trustPaySave", id=person, key=cmd["key"])
pay(ids[::2], {ids[0]:3700, ids[2]:2000})
assert [r["trust"]["paid"] for r in months()] == [4200,0,2000,0]
call("trustReview", id=person, key=json.dumps(ids), reject=True)
assert next(f for f in home["fields"] if f["key"]=="status")["options"] == ["مصروف","غير مصروف","مصروف جزئياً"]
mixed = call("trust", status="مصروف جزئياً", search="تجريبي")["rows"]
assert len(mixed)==1 and mixed[0]["trust"]["paid"]==6200 and mixed[0]["trust"]["amount"]==10200
assert not call("trust", status="مصروف", search="تجريبي")["rows"]
assert not call("trust", status="غير مصروف", search="تجريبي")["rows"]
assert call("trust",status="مصروف",period=rows[0]["title"])["rows"][0]["trust"]["paid"]==4200
assert not call("trust",status="مصروف جزئياً",period=rows[1]["title"])["rows"]
partial = call("trust", status="غير مصروف", period=rows[1]["title"])
assert len(partial["rows"]) == 1 and partial["rows"][0]["trust"]["amount"] == 3000
sheet = call("trustSelected", key=json.dumps([person]), status="غير مصروف", period=rows[1]["title"])
def cells(data):
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        styles = archive.read("xl/styles.xml").upper()
        assert b"FF4A6259" in styles and b"FF1F4E79" not in styles
        xml = ET.fromstring(archive.read("xl/worksheets/sheet1.xml"))
        return {cell.get("r"): "".join(cell.itertext()) for cell in xml.findall(".//{*}c")}
mixedSheet=cells(call("trustSelected", key=json.dumps([person]), status="مصروف جزئياً"))
assert mixedSheet["H8"]=="4000"
start = time.perf_counter()
for _ in range(3):
    sheet = call("trustSelected", key=json.dumps([person]), status="غير مصروف", period=rows[1]["title"])
    filtered = cells(sheet)
trust(backup,person,ids,rows[1]["title"],cells,time.perf_counter()-start)
assert filtered["B4"] == "منتسب تجريبي" and filtered["F4"] == filtered["H5"] == "3000"
selected = cells(call("trustMonths", id=person, key=json.dumps(ids[1::2])))
assert {selected["F4"], selected["F5"]} == {"3000", "1000"} and selected["H6"] == "4000"
call("trustReview", id=person, key=json.dumps([ids[1], "unknown"]), reject=True)
pay(ids[1::2], {ids[1]:3000, ids[3]:1000})
assert call("trust", status="غير مصروف")["rows"][0]["trust"]["amount"] == 900
settled = profile("منتسب تجريبي")
call("trustDelete", id=ids[0], reject=True)
assert profile("منتسب تجريبي") == settled and all(r["remaining"] == 0 for r in settled)
assert len(months()) == 4 and sum(r["trust"]["paid"] for r in months()) == 10200
call("trustCreate", year="2026", number="5", name="منتسب تجريبي", amount="50")
unpaid = months()[0]
assert unpaid["trust"]["amount"] == 50
call("trustDelete", id=unpaid["commands"][0]["id"])
assert profile("منتسب تجريبي") == settled
print("PASS filtered reports, settlement, duplicate prevention, protected paid and isolated unpaid deletion")

call("trustCreate", year="2025", number="12", name="منتسب سنة مختلفة", amount="100")
call("trustCreate", year="2026", number="12", name="منتسب تجريبي باسم طويل لاختبار العرض في سطر واحد", rank="رئيس عرفاء", workplace="مديرية شرطة تجريبية / شعبة الحسابات والتدقيق ومتابعة شؤون المنتسبين", amount="177699996")
years=[a["key"] for a in call("trust")["actions"] if a["op"]=="trustExcel" and a["key"]]
assert years==["2026","2025"]
call("trustExcel",key="2027",reject=True)
xlsx=call("trustExcel",key="2026",status="مصروف",search="غير موجود")
with zipfile.ZipFile(io.BytesIO(xlsx)) as book:
    tabs=ET.fromstring(book.read("xl/workbook.xml")).findall(".//{*}sheet")
    assert len(tabs)==12 and tabs[0].get("name")=="كانون الثاني" and tabs[-1].get("name")=="كانون الأول"
    for i,total in enumerate([1900,2000,3000,4200]+[0]*7+[177699996],1):
        rows=ET.fromstring(book.read(f"xl/worksheets/sheet{i}.xml")).findall(".//{*}row")
        assert len(rows[2])==5 and len(rows)==4+(2 if i==1 else int(total>0))
        cell=rows[-1].find("{*}c[@r='D"+rows[-1].get("r")+"']")
        assert int(cell.findtext("{*}v"))==total
        assert cell.findtext("{*}f")==("0" if total==0 else f"SUM(D4:D{len(rows)-1})")
pdf=call("trustMonthly",period="كانون الأول 2026")
assert pdf.startswith(b"%PDF")
print("PASS annual sheets, exact totals, empty months, year isolation and long monthly PDF")
