"""Run after windows/Checks/fixture.py with separate-trust.zip as input."""
import sys, subprocess, tempfile, zipfile, hashlib, json, base64, random
from pathlib import Path
rng=random.Random(237)
def pack(obj):
    return json.dumps(obj,ensure_ascii=False,separators=(',',':')).encode()
with tempfile.TemporaryDirectory() as tmp:
    raw=Path(tmp)/'raw.zip'
    subprocess.run([sys.executable,str(Path(__file__).with_name('section_fixture.py')),sys.argv[1],str(raw),'20'],check=True)
    with zipfile.ZipFile(raw) as f:
        files={n:f.read(n) for n in f.namelist()}
# Model uncompressed scans with blank margins, preserving stream sizes and xref offsets.
if "--margins" in sys.argv:
    for k,v in list(files.items()):
        if k.endswith(".pdf") and b"\nstream\n" in v:
            i=v.index(b"\nstream\n")+8
            files[k]=v[:i]+b"\xff"*1000000+v[i+1000000:]
m=json.loads(files.pop('manifest.json'))
months=list(map(json.loads,files['months.jsonl'].splitlines()))
cuts=list(map(json.loads,files['deductions.jsonl'].splitlines()))
for row in months:
    row['deductionCount']*=5000
files['months.jsonl']=b''.join(pack(row)+b'\n' for row in months)
files['deductions.jsonl']=b''.join(pack(dict(row,name=row['name']+' '+str(i),amount=rng.randrange(1,50000)*100,note=str(rng.randrange(100000))))+b'\n' for row in cuts for i in range(5000))
m['deductions']=len(cuts)*5000
m['supportingDigest']=base64.b64encode(hashlib.sha256(b''.join(k.encode()+b'\0'+hashlib.sha256(v).digest() for k,v in sorted(files.items()) if k!='employees.jsonl')).digest()).decode()
files['manifest.json']=pack(m)
with zipfile.ZipFile(sys.argv[2],'x') as out:
    for k,v in files.items():
        out.writestr(k,v,compress_type=zipfile.ZIP_STORED if k.endswith('.pdf') else zipfile.ZIP_DEFLATED,compresslevel=1)
print('original bytes',sum(map(len,files.values())))
