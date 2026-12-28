"""Build a disposable v17 Mac fixture from the shared fictional separate-trust ZIP."""
import base64, hashlib, json, plistlib, sys, uuid, zipfile, random
from pathlib import Path

def pack(x):
    return json.dumps(x,ensure_ascii=False,separators=(',',':')).encode()

with zipfile.ZipFile(sys.argv[1]) as z:
    files={k:z.read(k) for k in z.namelist()}
m=json.loads(files.pop('manifest.json'))
books=json.loads(files['books/index.json'])
ledger=json.loads(plistlib.loads(files['salary-trust.plist']))
entry=ledger['entries'][0]
ledger['entries'].append(dict(entry,month=10,id=str(uuid.UUID(int=213)),amount=3300))
files['salary-trust.plist']=plistlib.dumps(pack(ledger),fmt=plistlib.FMT_BINARY)
files['ledger-parts.json']=b'[]'
if "--leave" in sys.argv:
    settings=json.loads(files["settings.json"])
    leave=plistlib.dumps(pack({"version":1,"rows":[]}),fmt=plistlib.FMT_BINARY)
    settings["accumulatedLeavePaymentsV1"]=base64.b64encode(leave).decode()
    files["settings.json"]=pack(settings)
    m.update(contentVersion=12,leavePayments=0)
rng=random.Random(237)
size=int(sys.argv[3])*100000
hashes={}
with zipfile.ZipFile(sys.argv[2],'x') as out:
    def add(k,v):
        out.writestr(k,v)
        if k!='employees.jsonl': hashes[k]=hashlib.sha256(v).digest()
    for i in range(10):
        ident=str(uuid.UUID(int=501+i)).upper()
        books.append(dict(books[0],id=ident,title='اختبار '+str(i)))
        pdf=files['books/'+books[0]['id']+'.pdf'].split(b'xref')[0]
        pdf+=b'4 0 obj\n<< /Length %d >>\nstream\n'%size+rng.randbytes(size)+b'\nendstream\nendobj\n'
        table=b'xref\n0 5\n0000000000 65535 f \n'+b''.join(b'%010d 00000 n \n'%pdf.index(b'%d 0 obj'%n) for n in range(1,5))
        add('books/'+ident+'.pdf',pdf+table+b'trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF'%len(pdf))
    files['books/index.json']=pack(books)
    for k,v in files.items(): add(k,v)
    digest=hashlib.sha256(b''.join(k.encode()+b'\0'+v for k,v in sorted(hashes.items()))).digest()
    m.update(books=len(books),version=17,salaryTrustEntries=2,supportingDigest=base64.b64encode(digest).decode())
    out.writestr('manifest.json',pack(m))
