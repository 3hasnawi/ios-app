"""MacLedger, directory containing the synthetic valid.zip from windows/Checks/fixture.py."""
import os, base64, hashlib, json, subprocess, sys, tempfile, zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

titles = ["مديرية تنفيذ النور", "مديرية التنفيذ الثانية", "مديرية تنفيذ الربيع"]
month = "أيلول 2026"
def verify(path, expected):
    with zipfile.ZipFile(path) as z:
        def xml(name):
            return ET.fromstring(z.read("xl/" + name))
        sheets = [s.attrib["name"] for s in xml("workbook.xml").findall(".//{*}sheet")]
        assert sorted(sheets) == sorted(expected), sheets
        strings = ["".join(v.itertext()) for v in xml("sharedStrings.xml")] if "xl/sharedStrings.xml" in z.namelist() else []
        for i, name in enumerate(sheets, 1):
            cells = {}
            for c in xml(f"worksheets/sheet{i}.xml").iterfind(".//{*}c"):
                val = c.findtext("{*}v", default="")
                if c.get("t") == "s": val = strings[int(val)]
                if c.get("t") == "inlineStr": val = "".join(c.find("{*}is").itertext())
                cells[c.get("r")] = val
            n = titles.index(name)+1
            assert "الرتبة" in cells.values() and any("ضبارة" in v for v in cells.values()), cells
            assert "مفوض" in cells.values() and "اسم تجريبي" in cells.values(), cells
            assert "123 في 2026/9/1" in cells.values(), cells
            assert not any("مستبعد" in v for v in cells.values()), cells
            values = [float(v) for key,v in cells.items() if key.startswith("D") and v and v.replace(".","").isdigit()]
            assert values == ([400,600,1000] if n == 1 else [1000*n,1000*n]), cells
            print("PASS",name,values)

def run(engine, source, root, bad):
    with zipfile.ZipFile(source) as z:
        data = {k:z.read(k) for k in z.namelist()}
    manifest = json.loads(data.pop("manifest.json"))
    months = list(map(json.loads,data["months.jsonl"].splitlines()))
    def row(title,value,note="123 في 2026/9/1",person="اسم تجريبي",period=month):
        return dict(month=period, name=person, rank="مفوض", title=title, amount=value, note=note)
    rows = [row(titles[0],400),row(titles[0],600),row(titles[1],2000),row(titles[2],None if bad else 3000),
            row(titles[0],None,"⟦حالة الاستقطاع:موقوف⟧","مستبعد"),
            row("مصرف تجريبي",9000),row("جهة أخرى",7000),
            row(titles[1],5000,person="مستبعد",period="تشرين الأول 2026")]
    for item in months: item["deductionCount"] = sum(r["month"]==item["name"] for r in rows)
    for k,items in [("months",months),("deductions",rows)]:
        data[k+".jsonl"]=b"".join(json.dumps(v,ensure_ascii=False).encode()+b"\n" for v in items)
    h=hashlib.sha256()
    for k,v in sorted(data.items()):
        if k!="employees.jsonl": h.update(k.encode()+b"\0"+hashlib.sha256(v).digest())
    manifest.update(deductions=len(rows),supportingDigest=base64.b64encode(h.digest()).decode())
    with zipfile.ZipFile(root/"base.zip","w") as z:
        z.writestr("manifest.json",json.dumps(manifest))
        for k,v in data.items(): z.writestr(k,v)
    (root/"report-session").touch()
    env = dict(os.environ, HOME=str(root), TMPDIR=str(root),
               MAHASIBI_REPORT_SHA=hashlib.sha256((root/"base.zip").read_bytes()).hexdigest(),
               MAHASIBI_REPORT_INDEX=str(root/"reports.db"))
    with subprocess.Popen([engine,root],env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE) as worker:
        try:
            check_worker(root,worker,bad)
        finally:
            worker.stdin.close()
            assert worker.wait(timeout=15)==0

def check_worker(root,worker,bad):
    def query(names=None):
        q=dict(operation="report",month=month,kind="directorateOptions" if names is None else "directorateExcel",mode="excel",compare=json.dumps(names))
        (root/"request.json").write_text(json.dumps(q))
        (root/"result.json").unlink(missing_ok=True)
        worker.stdin.write(b"1")
        worker.stdin.flush()
        assert worker.stdout.read(1)==b"\x01"
        return json.loads((root/"result.json").read_text())
    options=query()
    assert "directorates" in options,options
    assert sorted(v["title"] for v in options["directorates"]) == sorted(titles),options
    out=root/"report.xlsx"
    for selected in [titles[:2],titles]:
        result=query(selected)
        if bad and selected==titles:
            assert titles[2] in result.get("error",""),result
        else:
            assert result.get("hasExcel"),result
            verify(out,selected)
    for selection in [[],[titles[0]]*2,["مصرف تجريبي"]]:
        assert "error" in query(selection)
    assert query(titles[:2]).get("hasExcel")
    verify(out,titles[:2])

if __name__ == "__main__":
    for bad in (False,True):
        with tempfile.TemporaryDirectory() as tmp:
            run(Path(sys.argv[1]).resolve(),Path(sys.argv[2])/"valid.zip",Path(tmp),bad)
