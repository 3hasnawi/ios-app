"""Fictional archive encoded independently with Apple's field order and binary plists."""
import base64
import hashlib
import json
import pathlib
import plistlib
import struct
import sys
import uuid
import zipfile

dest = pathlib.Path(sys.argv[1])
dest.mkdir(parents=True, exist_ok=True)


def pack(obj):
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode()


def b64(raw):
    return base64.b64encode(raw).decode()


def plist(obj):
    return b64(plistlib.dumps(obj, fmt=plistlib.FMT_BINARY))


def lines(rows):
    return b"".join(pack(r) + b"\n" for r in rows)


names = ["شباط 2025", "أيلول 2026", "تشرين الأول 2026", "تشرين الثاني 2026"]
people = ["آدم نوري مثال", "بتول علي مثال", "جاسم سعد مثال", "دعاء باسم مثال", "رنا سعد مثال",
          "سالم قاسم مثال", "شهد وليد مثال", "علي ناصر مثال", "ليلى عادل مثال", "يوسف كريم مثال"]
entities = ["مديرية تنفيذ النور", "مصرف الأفق / فرع المدينة", "مديرية تنفيذ الربيع"]
cuts = []
months = []
for index, month in enumerate(names):
    for i, name in enumerate(people):
        entity = entities[1 if i % 3 else (2 if index == 3 else 0)]
        cuts.append(dict(month=month, name=name, title=entity, note=f"{170+i} / {2024+i%2} في ١٢/٣",
                         rank=["موظف", "مفوض", "رقيب"][i%3], amount=10000*(1+i)+1000*index))
    months.append(dict(name=month, importedAt=0, employeeCount=1 if index==3 else 0, deductionCount=len(people)))

u64 = lambda n: struct.pack(">Q", n)
field = lambda b: u64(len(b)) + b if b is not None else b"\xff"*8
header=b'["A"]'
raw=b'{"headers":,"values":["B"]}'
offset=raw.index(b",")
employee=dict(month=names[-1],name=people[0],rank="موظف",workplace="مركز تجريبي",net=100000,
              rawColumns=b64(raw),headerIndex=0,headerOffset=offset)
digest=hashlib.sha256(b"".join(field(employee[k].encode()) for k in ("month","name","rank","workplace"))+
                      u64(1)+struct.pack(">d",employee["net"])+field(None)+field(None)+field(raw[:offset]+header+raw[offset:])).digest()

def movement(description, amount, direction, date):
    return dict(id=str(uuid.uuid4()),description=description,amount=amount,direction=direction,date=date,matched=True)


period=dict(id=str(uuid.uuid4()),month=names[-1],start=815000000,end=817500000,openingBalance=0,
            memberFirst="",memberSecond="", movements=[movement("تمويل الشهر",580000,"credit",815000000),
            movement("تحويل استقطاعات الجهات",580000,"debit",815086400)])
bank=dict(version=1,periods=[period])
book_id = str(uuid.UUID(int=42)).upper()
# Build a one-page PDF with a valid cross-reference table.
pdf = bytearray(b"%PDF-1.4\n")
offsets = [0]
for number, body in enumerate((b"<< /Type /Catalog /Pages 2 0 R >>",
                               b"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
                               b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>"), 1):
    offsets.append(len(pdf))
    pdf.extend(f"{number} 0 obj\n".encode()+body+b"\nendobj\n")
xref=len(pdf)
pdf.extend(b"xref\n0 4\n0000000000 65535 f \n")
for pos in offsets[1:]:
    pdf.extend(f"{pos:010} 00000 n \n".encode())
pdf.extend(f"trailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF".encode())
(dest/"original-book.pdf").write_bytes(pdf)
books=[dict(id=book_id,title="كتاب تجريبي",month=names[-1],pages=1,createdAt=0,entity=entities[0])]
entries={"books/index.json":pack(books),"books/"+book_id+".pdf":pdf,"deductions.jsonl":lines(cuts),"months.jsonl":lines(months),
         "employees.jsonl":lines([employee]),"staff.jsonl":b"","accounts.jsonl":b"",
         "payroll-headers.json":pack([b64(header)]),
         "settings.json":pack({"bankReconciliations":plist(pack(bank)),"reportHeader":plist("قيادة شرطة محافظة الانبار")})}
support=hashlib.sha256()
for name, data in sorted(entries.items()):
    if name!="employees.jsonl":
        support.update(name.encode()+b"\0"+hashlib.sha256(data).digest())
entries["manifest.json"]=pack(dict(version=12,contentVersion=5,createdAt=0,months=names,employees=1,deductions=len(cuts),
                                    staff=0,accounts=0,books=1,payrollDigest=b64(digest),supportingDigest=b64(support.digest())))
for label in ("valid","damaged"):
    with zipfile.ZipFile(dest/(label+".zip"),"w",zipfile.ZIP_DEFLATED) as archive:
        for name,data in entries.items():
            if label=="damaged" and name=="deductions.jsonl":
                data=data.replace(b'10000',b'90000',1)
            archive.writestr(name,data)

def write_variant(label, contents, manifest):
    digest = hashlib.sha256()
    for name, data in sorted(contents.items()):
        if name not in ("manifest.json", "employees.jsonl"):
            digest.update(name.encode()+b"\0"+hashlib.sha256(data).digest())
    manifest["supportingDigest"] = b64(digest.digest())
    with zipfile.ZipFile(dest/(label+".zip"), "w", zipfile.ZIP_DEFLATED) as archive:
        for name, data in {**contents, "manifest.json": pack(manifest)}.items():
            archive.writestr(name, data)


letter = dict(header="اختبار", number="١/٢٢/ح/", recipient="مصرف وهمي", first="", second="", third="", signatureOffset=0, footer="")
batch_id = str(uuid.UUID(int=54)).upper()
snapshot = dict(batchID=batch_id, rows=[], banks={}, source="اختبار", date=0, payer="", account="",
                letters=dict(rafidain=letter, otherBanks=letter))
v14 = dict(entries)
v14["refunds.jsonl"] = lines([dict(id=i, contents=b64(pack(snapshot))) for i in ("draft", batch_id)])
manifest = json.loads(entries["manifest.json"])
write_variant("refunds", v14, dict(manifest, version=14, refundBatchCount=1, hasRefundDraft=True))
# Recompute supportingDigest so these exercise the decoder, not the checksum.
for label, bad in [("missing-rows", {k:v for k,v in snapshot.items() if k!="rows"}),
                   ("invalid-date", dict(snapshot,date=1e20)),
                   ("bad-person", dict(snapshot,rows=[dict(amount="10",candidate=dict(id={},month=names[-1],person=dict(payrollBIC=dict(empty={}))))]))]:
    data=lines([dict(id=batch_id,contents=b64(pack(bad)))])
    write_variant(label,dict(entries,**{"refunds.jsonl":data}),dict(manifest,version=14,refundBatchCount=1,hasRefundDraft=False))
for label, iban, local in [("bad-iban",123,None),("bad-local","",123),("local-only","","000000000000001")]:
    data=lines([dict(entity="تجربة",iban=iban,branch="",swift="",localAccount=local)])
    write_variant(label,dict(entries,**{"accounts.jsonl":data}),dict(manifest,accounts=1))
# Same synthetic cases as APPLE_HANDOFF. Each corrupt archive differs in a
# single field, with a new manifest digest so it reaches the data decoder.
def apple_case(label):
    payer = "IQ34RAFB123000000000001"
    receiver = "IQ96RDBA123000000000001"
    account = dict(entity="مصرف تجريبي", branch="الرشيد", iban=receiver, swift="RDBAIQBA")
    if label != "absent-local":
        account["localAccount"] = None if label == "null-local" else ""
    if label == "numeric-iban":
        account["iban"] = 123
    if label == "numeric-local":
        account["localAccount"] = 123
    person = dict(name="منتسب تجريبي", rank="موظف", workplace="قسم تجريبي", iban=receiver,
                  bank="الرشيد", payrollBIC=dict(value=dict(_0="RDBAIQBA")))
    if label == "missing-name":
        del person["name"]
    if label == "unknown-bic":
        person["payrollBIC"] = dict(unknown={})
    store = str(uuid.UUID(int=42)).upper()
    identity = dict(implementation=dict(storeIdentifier=store, entityName="Employee", primaryKey="p1",
                                        isTemporary=False, uriRepresentation="x-coredata://"+store+"/Employee/p1"))
    row = dict(candidate=dict(id=identity, month=names[-1], person=person), amount="25000")
    saved = dict(snapshot, rows=[row], banks=dict(RDBA=dict(name="الرشيد",bic="RDBAIQBA")),
                 account=payer, payer="جهة اختبار", letters=dict(rafidain=letter, otherBanks=dict(letter)))
    draft = dict(snapshot,batchID=str(uuid.UUID(int=55)).upper())
    if label == "no-saved-rows":
        del saved["rows"]
    if label == "no-draft-rows":
        del draft["rows"]
    if label == "bad-date":
        saved["date"] = 1e20
    if label == "no-heading":
        del saved["letters"]["otherBanks"]["header"]
    reward = 12.5 if label == "fractional-reward" else 0 if label == "empty-draft" else 13
    manual = {names[-1]:dict(accumulatedLeave=0,employeeRewards=reward,singleList=0)}
    settings = dict(json.loads(entries["settings.json"]),bankStatementManualAmounts=plist(pack(manual)))
    records = [dict(id=batch_id,contents=b64(pack(saved)))]
    # The empty-draft variant specifically includes the draft alongside history.
    if label not in ("absent-local","null-local","empty-local"):
        records.append(dict(id="draft",contents=b64(pack(draft))))
    data = dict(entries, **{"accounts.jsonl":lines([account]), "refunds.jsonl":lines(records), "settings.json":pack(settings)})
    write_variant("apple-"+label, data, dict(manifest,version=14,accounts=1,refundBatchCount=1,hasRefundDraft=len(records)==2))


for case in ("absent-local","empty-local","null-local","empty-draft","whole-reward","numeric-iban","numeric-local",
             "no-saved-rows","no-draft-rows","bad-date","missing-name","unknown-bic","no-heading","fractional-reward"):
    apple_case(case)
duplicated = dict(entries)
duplicated["employees.jsonl"] = lines([employee, employee])
full_row = b"".join(field(employee[k].encode()) for k in ("month","name","rank","workplace")) + u64(1) + struct.pack(">d",employee["net"]) + field(None) + field(None) + field(raw[:offset]+header+raw[offset:])
write_variant("duplicate", duplicated, dict(manifest, employees=2, payrollDigest=b64(hashlib.sha256(full_row*2).digest())))


# نفس دفتر الأمانات في الصيغتين، ونسخ تالفة ببصمات محسوبة بعد التغيير.
trust_row = dict(id=str(uuid.UUID(int=212)), name="اسم أمانة تجريبي", rank="موظف", workplace="قسم",
                 year=2026, month=11, amount=4800, caseStatus="", note="تجربة", importedStatus="",
                 legacyPaid=False, reviewPending=False, payments=[], bookIds=[book_id])
trust_plist = plistlib.dumps(pack(dict(version=2, openingImported=True, entries=[trust_row])), fmt=plistlib.FMT_BINARY)
legacy_settings = dict(json.loads(entries["settings.json"]), salaryTrustLedgerV1=b64(trust_plist))
trust_manifest = dict(manifest, contentVersion=11, salaryTrustEntries=1)
legacy_trust = dict(entries, **{"settings.json": pack(legacy_settings)})
write_variant("embedded-trust", legacy_trust, trust_manifest)
split_trust = dict(entries, **{"salary-trust.plist": trust_plist})
write_variant("separate-trust", split_trust, dict(trust_manifest, version=15))
write_variant("duplicate-trust", dict(split_trust, **{"settings.json": pack(legacy_settings)}), dict(trust_manifest, version=15))
write_variant("missing-trust", entries, dict(trust_manifest, version=15))
write_variant("wrong-trust-count", split_trust, dict(trust_manifest, version=15, salaryTrustEntries=2))

# سجل اعتماد بملفين معروفين للتحقق من استرجاع المحتوى نفسه.
approval = dict(id=str(uuid.UUID(int=230)), period=202611, month=names[-1], approvedAt=1,
                required=100, rows=[], warnings=[], payer="جهة تجريبية", payerAccount="", entries=[],
                files=[dict(title="كتاب تجريبي", ext="pdf", data=b64(pdf)),
                       dict(title="دفعة تجريبية", ext="csv", data=b64(b"test,100\r\n"))])
approved_settings = dict(json.loads(entries["settings.json"]), monthlyTransferApprovalsV1=plist(pack([approval])))
approved = dict(v14, **{"settings.json": pack(approved_settings)})
approved_manifest = dict(manifest, version=16, approvalCount=1, refundBatchCount=1, hasRefundDraft=True)
write_variant("approved", approved, approved_manifest)
legacy_conflict = dict(approval, entries=[dict(title="جهة تجريبية",amount=100,category="otherBanks",
    account=dict(entity="جهة تجريبية",iban="IQ96RDBA123000000000001",swift="RAFBIQBA",branch="مصرف الرشيد"))])
legacy_settings = dict(approved_settings, monthlyTransferApprovalsV1=plist(pack([legacy_conflict])))
write_variant("legacy-conflict",dict(v14,**{"settings.json":pack(legacy_settings)}),dict(approved_manifest))
# Independently encoded Apple-compatible split settings and a pre-fix Windows amount.
key = "monthlyTransferApprovalsV1"
part = base64.b64decode(approved_settings[key])
split = dict(approved, **{"settings.json": entries["settings.json"],
                          "ledger-parts.json": pack([dict(kind="setting", key=key, size=len(part))]),
                          "ledger-part-0-0.bin": part})
write_variant("split-approval", split, dict(approved_manifest, version=17))
trust_v17 = dict(approved_manifest, version=17, salaryTrustEntries=1, contentVersion=11)
write_variant("split-approval-trust", dict(split, **{"salary-trust.plist": trust_plist}), dict(trust_v17))
parts = json.loads(split["ledger-parts.json"])
parts.append(dict(kind="setting", key="salaryTrustLedgerV1", size=len(trust_plist)))
write_variant("segmented-trust", dict(split, **{"salary-trust.plist": b"", "ledger-parts.json": pack(parts),
                                             "ledger-part-1-0.bin": trust_plist}), dict(trust_v17))
legacy_bank = {names[-1]: dict(accumulatedLeave=12.5, employeeRewards=0, singleList=0)}
settings = dict(json.loads(entries["settings.json"]), bankStatementManualAmounts=plist(pack(legacy_bank)))
write_variant("fractional-bank", dict(entries, **{"settings.json": pack(settings)}), dict(manifest))
write_variant("approved-with-trust", dict(approved, **{"salary-trust.plist": trust_plist}),
              dict(approved_manifest, salaryTrustEntries=1, contentVersion=11))
write_variant("missing-approval", v14, approved_manifest)
write_variant("wrong-approval-count", approved, dict(approved_manifest, approvalCount=2))

device_preferences = dict(homePinnedWorkItems=plist("salaryTrust|bankStatement"), appAppearance=plist("dark"),
                          appNumerals=plist("arabicIndic"), appTextSize=plist(4), windowsContentTextLevel=plist(2),
                          homeTileLayout=plist("old-layout"), bankStatementMonth=plist(names[-1]))
write_variant("legacy-preferences", dict(entries, **{"settings.json": pack(dict(json.loads(entries["settings.json"]), **device_preferences))}),
              dict(manifest))
