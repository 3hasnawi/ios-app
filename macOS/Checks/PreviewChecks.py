"""Run from macOS with a directory of synthetic variants.py fixtures."""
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

if __name__=="__main__":
    fixtures = Path(sys.argv[1])
    with zipfile.ZipFile(fixtures/"valid.zip") as archive:
        row = json.loads(archive.read("employees.jsonl").splitlines()[0])
    month = row["month"]
    def test(call,root):
        assert call("","profile",name=row["name"])["name"]==row["name"]
        assert call("zeroReport",month=month)["file"]=="html"
        assert call("auditReport",month=month)["file"]=="html"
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
        def original():
            page=call("original",month=approval["month"],page="transfers",id=approval["id"],key="0")
            assert page["file"]=="pdf"
            assert (root/"out.pdf").read_bytes()==base64.b64decode(approval["files"][0]["data"])
        original()
        assert call("bankReport",month=bank["month"],id=bank["id"])["file"]=="pdf"
        original()
    session((fixtures/"approved.zip").read_bytes(),approved)
    print("PASS bank reconciliation and byte-identical approved letter before and after")
