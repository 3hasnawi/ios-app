"""Run from macOS with a directory of synthetic variants.py fixtures."""
import base64
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import zipfile

engine = Path("LedgerBuild/MacLedger").resolve()

def session(backup, test):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root/"base.zip").write_bytes(backup)
        (root/"report-session").touch()
        env = dict(HOME=tmp,TMPDIR=tmp,DOTNET_EnableDiagnostics="0")
        with subprocess.Popen([engine,root], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env) as worker:
            def call(op, operation="finance", **fields):
                for file in root.glob("out.*"):
                    file.unlink()
                request = dict(operation=operation, op=op, **fields)
                (root/"request.json").write_text(json.dumps(request))
                worker.stdin.write(b"1")
                worker.stdin.flush()
                assert worker.stdout.read(1)==b"\1"
                result = json.loads((root/"result.json").read_bytes())
                assert "error" not in result and not result.get("changed"), (op,result.get("error"))
                assert not (root/"backup.zip").exists()
                if result.get("file")=="pdf":
                    assert (root/"out.pdf").read_bytes().startswith(b"%PDF")
                if result.get("file")=="html":
                    assert (root/"out.html").stat().st_size and (root/"out.xlsx").is_file()
                    html = (root/"out.html").read_text().lower()
                    assert "#4a6259" in html and "#1f4f78" not in html and "#deebf7" not in html
                    with zipfile.ZipFile(root/"out.xlsx") as book:
                        styles = book.read("xl/styles.xml").upper()
                        assert b"4A6259" in styles and b"1F4F78" not in styles
                return result
            try:
                test(call,root)
            finally:
                worker.stdin.close()
                assert worker.wait(timeout=10)==0

def trust(backup, person, ids, period, cells, cold):
    def test(call,root):
        assert call("trust")["rows"]
        args = dict(key=json.dumps([person]),status="غير مصروف",period=period)
        start = time.perf_counter()
        for _ in range(3):
            assert call("trustSelected",**args)["file"]=="pdf"
            data = cells((root/"out.xlsx").read_bytes())
            assert data["B4"]=="منتسب تجريبي" and data["H5"]=="3000"
        elapsed = time.perf_counter()-start
        print("3 previews, isolated vs shared, seconds:", round(cold,3),round(elapsed,3))
        assert call("trustMonthly",period=period)["file"]=="pdf"
        assert not (root/"out.xlsx").exists()
        assert call("trustMonths",id=person,key=json.dumps(ids[1::2]))["file"]=="pdf"
        assert cells((root/"out.xlsx").read_bytes())["H6"]=="4000"
        assert call("trustPersonReport",id=person)["file"]=="pdf"
        assert call("trustReport")["file"]=="pdf"
        assert "changed" not in call("trustDelete",id=ids[0])
        assert len(call("trustPerson",id=person)["rows"])==4
    session(backup,test)

def shared_ids(fixtures):
    with zipfile.ZipFile(fixtures/"legacy.zip") as source:
        files={name:source.read(name) for name in source.namelist()}
    original=json.loads(files["employees.jsonl"])
    month=original["month"]
    names=["علي تجريبي","زيد تجريبي","باسم تجريبي","وسام تجريبي"]
    people=[]
    for i,name in enumerate(names):
        values={"الرقم الموحد":["00123","٠٠١٢٣","123","436"][i],"الرقم الوظيفي":["950","951","123","123"][i]}
        people.append(dict(original,name=name,details=base64.b64encode(json.dumps(values).encode()).decode()))
    files["employees.jsonl"]=b"".join(json.dumps(p).encode()+b"\n" for p in people)
    months=[json.loads(line) for line in files["months.jsonl"].splitlines()]
    for m in months:
        if m["name"]==month:m["employeeCount"]=len(people)
    files["months.jsonl"]=b"".join(json.dumps(m).encode()+b"\n" for m in months)
    files["manifest.json"]=json.dumps(dict(json.loads(files["manifest.json"]),employees=len(people))).encode()
    buf=io.BytesIO()
    with zipfile.ZipFile(buf,"w") as out:
        for path,data in files.items():out.writestr(path,data)
    def check(call,root):
        args=dict(month=month,page="audit",category="تكرار الرقم الموحّد")
        groups=call("audit",search="١٢٣",**args)["rows"]
        assert len(groups)==1 and len(call("audit",**args)["rows"])==1
        args["search"]="علي"
        result=call("audit",**args)["rows"]
        assert len(result)==1 and all(name in result[0]["detail"] for name in names[:2])
        assert not call("auditReport",**args).get("landscape")
        html=(root/"out.html").read_text()
        with zipfile.ZipFile(root/"out.xlsx") as book:
            labels=book.read("xl/sharedStrings.xml").decode()
        for text in [html,labels]:
            assert all(n in text for n in names[:2]) and not any(n in text for n in names[2:])
            assert "00123" in text and "٠٠١٢٣" in text and "السابق" not in text
        assert "<br>" in html
    session(buf.getvalue(),check)
    print("PASS shared identifier groups, search, HTML and Excel")

def approved_files(fixtures):
    # Exercise FinanceCall.directRead, not just the report worker (which loads all settings).
    import hashlib, plistlib
    with zipfile.ZipFile(fixtures/"approved.zip") as archive:
        parts={name:archive.read(name) for name in archive.namelist()}
    settings=json.loads(parts["settings.json"])
    key="monthlyTransferApprovalsV1"
    ledger=base64.b64decode(settings.pop(key))
    approval,=json.loads(plistlib.loads(ledger))
    def check(blob,index,stale=False,unavailable=False):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            (root/"base.zip").write_bytes(blob)
            request=dict(operation="finance",page="transfers",op="original",key=str(index),
                         month=approval["month"],id="" if stale else approval["id"],
                         bookDigest=hashlib.sha256(blob).hexdigest())
            (root/"request.json").write_text(json.dumps(request))
            run=subprocess.run([engine,root],env=dict(HOME=tmp,TMPDIR=tmp,DOTNET_EnableDiagnostics="0"))
            result=json.loads((root/"result.json").read_bytes())
            assert not (root/"backup.zip").exists() and not result.get("changed")
            assert next((root/"scratch").glob("*/*.zip")).read_bytes()==blob
            if unavailable or stale or index>=len(approval["files"]):
                assert run.returncode and result.get("error") and not list(root.glob("out.*"))
                return
            saved=approval["files"][index]
            assert run.returncode==0 and result.get("file")==saved["ext"], (saved["ext"],result.get("error"),result.get("warnings"))
            assert (root/("out."+saved["ext"])).read_bytes()==base64.b64decode(saved["data"])
    check((fixtures/"valid.zip").read_bytes(),1,unavailable=True)
    manifest=json.loads(parts.pop("manifest.json"))
    parts["settings.json"]=json.dumps(settings).encode()
    def split_blob(data):
        parts["ledger-parts.json"]=json.dumps([dict(kind="setting",key=key,size=len(data))]).encode()
        parts["ledger-part-0-0.bin"]=data
        digest=hashlib.sha256()
        for name,item in sorted(parts.items()):
            if name!="employees.jsonl":
                digest.update(name.encode()+bytes([0])+hashlib.sha256(item).digest())
        manifest.update(version=17,supportingDigest=base64.b64encode(digest.digest()).decode())
        buf=io.BytesIO()
        with zipfile.ZipFile(buf,"w") as out:
            for name,item in parts.items():out.writestr(name,item)
            out.writestr("manifest.json",json.dumps(manifest))
        return buf.getvalue()
    for blob in [split_blob(ledger),(fixtures/"approved.zip").read_bytes()]:
        check(blob,1)
        check(blob,0)
        check(blob,1,stale=True)
        check(blob,len(approval["files"]))
    cancelled=plistlib.dumps(json.dumps([dict(approval,cancelledAt=2)]).encode(),fmt=plistlib.FMT_BINARY)
    check(split_blob(cancelled),1,unavailable=True)
    print("PASS direct approved CSV and PDF, inline and split, stale, missing and cancelled approvals")


if __name__=="__main__":
    fixtures = Path(sys.argv[1])
    approved_files(fixtures)
    shared_ids(fixtures)
    with zipfile.ZipFile(fixtures/"valid.zip") as archive:
        row = json.loads(archive.read("employees.jsonl").splitlines()[0])
    month = row["month"]
    def test(call,root):
        assert call("","profile",name=row["name"])["name"]==row["name"]
        # A month without an approval must expose live books before any review or write.
        live=call("transfers",page="transfers",month=month)
        assert any(c["op"] in ("book","group") for r in live["rows"] for c in r["commands"])
        assert not any(c["op"]=="cancelApproval" for c in live["actions"])
        review=call("review",page="transfers",month=month)
        assert not review.get("changed") and any(c["op"]=="approve" for c in review["actions"])
        assert call("transfers",page="transfers",month=month)["actions"]==live["actions"]
        summary=live["transferSummary"]
        differences=call("differences",page="transfers",month=month)
        assert differences["info"].startswith("المطلوب "+summary["required"]+" · المغطى "+summary["covered"]+" ·")
        for issue in summary["issues"]:
            for target in issue["targets"]:
                assert target["op"] in ("choose","group","book")
                if target["op"]=="choose":
                    detail=call("choose",page="transfers",month=month,id=target["id"])
                    assert detail["rows"] or "IBAN" in detail["info"]
        assert (root/"base.zip").read_bytes()==(fixtures/"valid.zip").read_bytes()
        assert call("zeroReport",month=month)["file"]=="html"
        assert call("auditReport",month=month)["file"]=="html"
        assert "<th>الحالة</th>" in (root/"out.html").read_text()
        category="استقطاعات بلا راتب"
        call("auditReport",month=month,category=category)
        html=(root/"out.html").read_text()
        assert category in html and "<th>الحالة</th>" not in html
        assert "<th>المنتسب</th><th>السابق</th><th>الجديد</th><th>ملاحظات</th>" in html
        with zipfile.ZipFile(root/"out.xlsx") as book:
            labels=book.read("xl/sharedStrings.xml").decode()
            assert ">الحالة<" not in labels and ">السابق<" in labels and ">الجديد<" in labels
        assert call("","contractDesk",action="bankRead",month=month)["month"]==month
        assert call("","report",kind="dashboard",month=month)["month"]==month
        assert call("zeroReport",month=month)["file"]=="html"
    session((fixtures/"valid.zip").read_bytes(), test)
    print("PASS profile, zero, audit, contract, dashboard and repeat")
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder)
        (path/"base.zip").write_bytes((fixtures/"valid.zip").read_bytes())
        req = dict(operation="letters",action="list",kind="custom",month=month)
        (path/"request.json").write_text(json.dumps(req))
        subprocess.run([engine,path],check=True)
        draft=json.loads((path/"result.json").read_bytes())["blank"]
    draft.update(title="كتاب تجريبي",recipient="الحسابات",body="نص تجريبي",subject="تجربة",source="manual")
    with tempfile.TemporaryDirectory() as folder:
        path=Path(folder)
        req.update(operation="letterLayout",action="preview",template=draft)
        (path/"request.json").write_text(json.dumps(req))
        subprocess.run([engine,path],check=True,env=dict(os.environ,MAC_LEDGER_FIXTURES="1"))
        assert (path/"letter.pdf").read_bytes().startswith(b"%PDF")
        assert not (path/"base.zip").exists() and not (path/"backup.zip").exists()
        print("PASS manual letter preview without staging a backup")
    import plistlib
    import base64
    with zipfile.ZipFile(fixtures/"approved.zip") as archive:
        settings=json.loads(archive.read("settings.json"))
        approval=json.loads(plistlib.loads(base64.b64decode(settings["monthlyTransferApprovalsV1"])))[0]
        bank=json.loads(plistlib.loads(base64.b64decode(settings["bankReconciliations"])))["periods"][0]
    def approved(call,root):
        saved=call("transfers",page="transfers",month=approval["month"])
        unallocated=next(r for r in saved["rows"] if r["value"]=="PDF")["transferBook"]
        assert unallocated["amount"] is None and unallocated["notes"]
        originals=[c for r in saved["rows"] for c in r["commands"] if c["op"]=="original"]
        assert [c["key"] for c in originals]==[str(i) for i in range(len(approval["files"]))]
        assert all(c["id"]==approval["id"] for c in originals)
        def original():
            page=call("original",month=approval["month"],page="transfers",id=approval["id"],key="0")
            assert page["file"]=="pdf"
            assert (root/"out.pdf").read_bytes()==base64.b64decode(approval["files"][0]["data"])
        original()
        assert call("bankReport",month=bank["month"],id=bank["id"])["file"]=="pdf"
        original()
    session((fixtures/"approved.zip").read_bytes(),approved)
    print("PASS bank reconciliation and byte-identical approved letter before and after")

    # Offsetting shortages must remain actionable even when the net balance is zero.
    import io
    import hashlib
    with zipfile.ZipFile(fixtures/"approved.zip") as archive:
        parts={n:archive.read(n) for n in archive.namelist() if n!="manifest.json"}
        manifest=json.loads(archive.read("manifest.json"))
    pdf=approval["files"][0]
    approval["files"]=[dict(approval["files"][1],title=pdf["title"]),pdf]
    for current,expected_direction,count in [(30,0,0),(20,1,1),(40,-1,1),(30,0,2)]:
        first=40 if count==2 else 50
        approval["rows"]=[
            dict(id="a",title="جهة أولى",expected=first,current=current,deferred=20,books=[pdf["title"]],notes=[]),
            dict(id="b",title="جهة ثانية",expected=100-first,current=50,deferred=0,books=[pdf["title"]],notes=[])]
        settings["monthlyTransferApprovalsV1"]=base64.b64encode(plistlib.dumps(json.dumps([approval]).encode(),fmt=plistlib.FMT_BINARY)).decode()
        parts["settings.json"]=json.dumps(settings).encode()
        digest=hashlib.sha256()
        for name,data in sorted(parts.items()):
            if name!="employees.jsonl":
                digest.update(name.encode()+b"\0"+hashlib.sha256(data).digest())
        manifest["supportingDigest"]=base64.b64encode(digest.digest()).decode()
        buf=io.BytesIO()
        with zipfile.ZipFile(buf,"w") as out:
            for name,data in parts.items():out.writestr(name,data)
            out.writestr("manifest.json",json.dumps(manifest))
        def check_summary(call,root):
            args=dict(page="transfers",month=approval["month"])
            page=call("transfers",**args)
            summary=page["transferSummary"]
            csv,book=page["rows"][:2]
            assert "transferBook" not in csv
            assert book["transferBook"]["amount"]==str(current+50)  # exclude deferred 20
            assert len(book["transferBook"]["notes"])==count
            assert summary["required"]=="100" and summary["covered"]==str(current+70)
            assert summary["direction"]==expected_direction and summary["difference"]==str(abs(current-30))
            assert len(summary["issues"])==count
            for issue in summary["issues"]:
                target,=issue["targets"]
                assert target["op"]=="original" and target["key"]=="1"
                call(target["op"],id=target["id"],key=target["key"],**args)
                assert (root/"out.pdf").read_bytes()==base64.b64decode(pdf["data"])
            assert (root/"base.zip").read_bytes()==buf.getvalue()
        session(buf.getvalue(),check_summary)
    print("PASS coverage totals, deferred amounts, imbalance alerts and original PDF routing")
