"""Exercise one staged import with both payroll and deductions in disposable MacLedger stores."""
import json
import sys
import tempfile
import subprocess
from pathlib import Path

engine=Path(__file__).resolve().parents[1]/"LedgerBuild"/"MacLedger"
month="كانون الأول 2026"
data=None

def call(op,files=None, page="deferred", reject=False, **fields):
    global data
    with tempfile.TemporaryDirectory() as path:
        root=Path(path)
        if data:
            (root/"base.zip").write_bytes(data)
        req=dict(operation="finance",op=op, page=page,month=month, **fields)
        if files:
            req=dict(operation="importBatch",items=[])
            if "--xlsx" in sys.argv:
                import xlsxwriter
                filename="batch-0.xlsx"
                req["items"].append(dict(filename=filename,part="both",month=month))
                with xlsxwriter.Workbook(root/filename) as workbook:
                    for part,body in files.items():
                        sheet=workbook.add_worksheet("الرواتب" if part=="salary" else "الاستقطاعات")
                        for row,line in enumerate(body.splitlines()):
                            sheet.write_row(row,0,line.split("," if part=="salary" else ";"))
                files={}
            for i,(part,body) in enumerate(files.items()):
                filename=f"batch-{i}.csv"
                req["items"].append(dict(filename=filename,part=part,month=month))
                (root/filename).write_text(body,encoding="utf-8-sig")
        (root/"request.json").write_text(json.dumps(req))
        result=subprocess.run([engine,root],capture_output=True)
        answer=json.loads((root/"result.json").read_text())
        if reject:
            assert result.returncode!=0 and "تغيّر استيراد" in answer["error"] and not (root/"backup.zip").exists(),answer
            return
        assert result.returncode==0,answer
        if (root/"backup.zip").exists():
            data=(root/"backup.zip").read_bytes()
        return answer

def load(amount,rank="عقود"):
    salary="الاسم,الرتبة,محل العمل,صافي الراتب,طريقة الدفع,مجموع استقطاعات المصارف,صندوق شهداء الشرطة,الرعاية الصحية,النشاط الرياضي,الضريبة,الحماية الاجتماعية,شركة عراق الجوال,الاسمي,التوقيفات التقاعدية\n"
    cuts="الاسم;الرتبة;جهة التنفيذ;المبلغ;الملاحظة\n"
    for name,r,num in [("موظف تجريبي","شرطي",8000),("ثاني تجريبي",rank,amount)]:
        salary+=f"{name},{r},قسم,100000,بطاقة,{num},0,0,0,0,0,0,50000,1000\n"
        cuts+=f"{name};{r};جهة وهمية;{num};12\n"
    if "--salary-first" in sys.argv or "--cuts-first" in sys.argv:
        files = [("salary",salary),("deduction",cuts)]
        if "--cuts-first" in sys.argv:
            files.reverse()
        first = call("",dict(files[:1]))["splitNotices"]
        if rank=="عقود" and amount!=2000:
            assert len(first)==1 and "توقّف تصدير" in first[0],first
            assert any("تغيّر" in msg for msg in call("deferred")["warnings"])
            call("group",id="other_banks_group",key="csv",reject=True)
        last = call("",dict(files[1:]))["splitNotices"]
        return last or first
    return call("",dict(salary=salary,deduction=cuts))["splitNotices"]

assert load(2000)==[]
call("savePayer",payer="دافع",account="IQ76TEST123000000000002")
call("saveAccount",entity="جهة وهمية",branch="مصرف الرشيد فرع تجريبي",iban="IQ06TEST123000000000001",swift="TESTIQBAAAA",local="")
def active():
    page=call("deferred")
    return next(c["id"] for c in page["actions"] if c["op"]=="cancelSplit")

assert "9,000" in call("deferred")["info"]
call("split")
previous=active()
review=call("reviewAccount",page="accounts",id="جهة وهمية",entity="جهة وهمية",branch="مصرف الرشيد فرع تجريبي",iban="IQ49TEST123000000000003",swift="TESTIQBAAAA",local="")
assert any(month in row["title"] for row in review["rows"]),review
assert previous==active()
call("saveAccount",page="accounts",id="جهة وهمية",key=review["actions"][0]["key"])
assert active()!=previous and "2,000" in call("deferred")["info"]
previous=active()
notices=load(4000)
assert len(notices)==1 and "11,000" in notices[0],notices
assert active()!=previous
assert "4,000" in call("deferred")["info"]
assert call("group",id="other_banks_group",key="csv")["file"]
assert "8,000" in call("transfers",page="transfers")["info"]
call("prepared", id="deferred|group|otherBanks")
notices=load(6000)
assert len(notices)==1 and "13,000" in notices[0] and "أعد التصدير" in notices[0],notices
page=call("deferred")
assert "6,000" in page["info"] and any("مجهز 1" in r["detail"] for r in page["rows"]),page
assert "أُلغي الفصل" in load(6000,"شرطي")[0]
assert "14,000" in call("transfers",page="transfers")["info"]
assert all(c["op"]!="cancelSplit" for c in call("deferred")["actions"])
print("PASS",sys.argv[1:] or "one batch", "refresh, current and deferred totals, CSV, history, zero hold")
