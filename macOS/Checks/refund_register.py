"""Run with the MacLedger executable and a synthetic refunds.zip from windows/Checks/fixture.py."""
import io,xml.etree.ElementTree as ET
import subprocess as sp,sys,pathlib as pl,json,base64,zipfile,hashlib,datetime as dt,uuid,tempfile
temp_root=tempfile.TemporaryDirectory()
D=pl.Path(temp_root.name)
exe=pl.Path(sys.argv[1]).resolve()
def run(data,op,batch_id="",month="",**fields):
 with tempfile.TemporaryDirectory(dir=D) as temp:
    p=pl.Path(temp)
    (p/"base.zip").write_bytes(data)
    (p/"request.json").write_text(json.dumps(dict(operation="finance",page="refunds",month=month,op=op,id=batch_id,**fields)))
    proc=sp.run([exe,temp],capture_output=True)
    res=json.loads((p/"result.json").read_text())
    assert not res.get("error"),res
    if res.get('file'):
        return res,{f.suffix:f.read_bytes() for f in p.glob("out.*")}
    return res,(p/"backup.zip").read_bytes() if (p/"backup.zip").exists() else None
def b64(x):return base64.b64encode(x).decode()
def pack(o):return json.dumps(o,ensure_ascii=False,separators=(',',':')).encode()
with zipfile.ZipFile(sys.argv[2]) as z: files={n:z.read(n) for n in z.namelist()}
raw=json.loads(files["refunds.jsonl"].splitlines()[0])
b=json.loads(base64.b64decode(raw['contents']))
def account(number,code='RAFB'):
 base=code+str(number).zfill(15)
 n=int(''.join(str(ord(c)-55) if c.isalpha() else c for c in base+'IQ00'))
 return f'IQ{98-n%97:02d}'+base
def identity(n):
 store=str(uuid.UUID(int=1)).upper()
 return dict(implementation=dict(entityName="Employee",storeIdentifier=store,primaryKey=f"p{n}",isTemporary=False,uriRepresentation=f"x-coredata://{store}/Employee/p{n}"))
items=[]
for i,when in enumerate(['2025-12-03','2026-02-19','2026-02-03','2025-11-06']):
 x=b.copy()
 x.update(payer='دافع تجريبي',account=account(1),date=(dt.date.fromisoformat(when)-dt.date(2001,1,1)).days*86400+43200,source="دفعة تجريبية "+str(i),batchID=str(uuid.UUID(int=100+i)).upper())
 if i!=3:
    x['rows']=[dict(candidate=dict(id=identity(2),month="شباط 2025",person=dict(name="منتسب تجريبي",rank="موظف",workplace="قسم",iban=account(2),bank="الرافدين",payrollBIC=dict(value={"_0":"RAFBIQB1001"}))),amount="42000")]
 if i==2:
    for n,code,bic,name in [(3,'RAFB','RAFBIQB1001','الرافدين'),(4,'RDBA','RDBAIQB1500','الرشيد')]:
        x['rows'].append(dict(candidate=dict(id=identity(n),month="شباط 2025",person=dict(name=f"مستفيد {n}",rank="موظف",workplace="قسم",iban=account(n,code),bank=name,payrollBIC=dict(value={"_0":bic}))),amount=str(n*1000)))
 items.append(pack(dict(id=x['batchID'] if i!=3 else "draft",contents=b64(pack(x)))))
files["refunds.jsonl"]=b'\n'.join(items)+b'\n'
m=json.loads(files['manifest.json'])
m.update(refundBatchCount=3,supportingDigest=b64(hashlib.sha256(b''.join(n.encode()+b'\0'+hashlib.sha256(v).digest() for n,v in sorted(files.items()) if n not in ('manifest.json','employees.jsonl'))).digest()))
files["manifest.json"]=pack(m)
with zipfile.ZipFile(D/'sample.zip','w',zipfile.ZIP_DEFLATED) as z:
 for n,v in files.items():z.writestr(n,v)
data=(D/'sample.zip').read_bytes()
page,_=run(data,'refunds')

assert page==run(data,'refunds',month='تشرين الثاني 2026')[0]
print([(r['refund']['date'],r['value']) for r in page['rows']])
assert [r['refund']['date'] for r in page['rows']]==['2026-02-19','2026-02-03','2025-12-03','2025-11-06']
for row in page['rows']:
 c=row['commands'][0]
 op=c['op']; assert op=='refundOpen'
 details,_=run(data,op,c['id'],row['refund']['payrollMonth'])
 assert row['refund']['source'] in details['info']
 assert 'refundMeta' in [a['op'] for a in details['actions']]
 meta,_=run(data,'refundMeta',c['id'],row['refund']['payrollMonth'])
 assert {f['key']:f['value'] for f in meta['fields']}['date']==row['refund']['date']
print("PASS each batch opens with its date and edit options")

batch_id=page['rows'][1]['commands'][0]['id']
def detail(op,**fields):return run(data,op,batch_id,'شباط 2025',**fields)
opened,_=detail('refundOpen')
batch=opened['refundBatch']
assert batch['total']=='49,000' and batch['count']==3
assert [(r['count'],r['total']) for r in batch['banks']]==[(2,'45,000'),(1,'4,000')],opened
assert any(a['op']=='refundRemove' and a['mode']=='delete' for a in opened['actions'])
report,output=detail('refundList')
assert output['.pdf'].startswith(b'%PDF')
def inspect_sheet(blob, workplace=False):
 with zipfile.ZipFile(io.BytesIO(blob)) as book:
    style=book.read('xl/styles.xml')
    assert all(color in style for color in (b'FF4A6259',b'FFE4EEE9',b'FF193C32',b'FFDFEAE4'))
    assert b'FF1F4E79' not in style
    doc=ET.fromstring(book.read('xl/worksheets/sheet1.xml'))
    rows=[[''.join(c.itertext()) for c in r] for r in doc.findall('.//{*}row')]
    setup=doc.find('.//{*}pageSetup')
    assert setup.get('orientation')=='portrait' and setup.get('fitToHeight')=='1'
    assert 'دفعة تجريبية 2' in rows[1][0]
    assert rows[5][-1]==('محل العمل' if workplace else 'المصرف')
    if workplace:assert all(row[-1]=='قسم' for row in rows[6:9])
    assert 'كشف إعادة المبالغ' in rows[1][0] and '2026/02/03' in rows[1][0]
    assert rows[2][1]=='ملخص المصارف' and [r[2] for r in rows[3:5]]==['45,000','4,000'],rows
    assert doc.findall('.//{*}row')[5].get('r')=='7'
    assert doc.find('.//{*}f').text=='SUM(C8:C10)'
    assert rows[5][1]=='اسم المنتسب' and [r[0] for r in rows[6:9]]==['1','2','3']
    assert sum(int(r[2]) for r in rows[6:9])==49000 and rows[9][2].endswith('49000')
inspect_sheet(output['.xlsx'])
_,alternate=detail('refundList',workplace='1')
inspect_sheet(alternate['.xlsx'],True)
assert alternate['.pdf'].startswith(b'%PDF')
_,archive=detail('refundBundle')
with zipfile.ZipFile(io.BytesIO(archive['.zip'])) as z:
 assert len(z.namelist())==6,z.namelist()
 inspect_sheet(next(z.read(n) for n in z.namelist() if n.endswith('.xlsx')))
 for row in opened['rows']:
    c=row['commands'][0]
    if c['op']=='refundLetter':
        assert detail(c['op'],key=c['key'])[1]['.pdf'].startswith(b'%PDF')
    if c['op']=='refundCsv':
        assert detail(c['op'],key=c['key'])[1]['.csv']==next(z.read(n) for n in z.namelist() if n.endswith(c['key']+'.csv'))
for key,other in [('rafidain_group','other_banks_group'),('other_banks_group','rafidain_group')]:
 letter,_=detail('refundLetter',key=key)
 assert letter['letterKind']=='refund' and letter['marker']==batch_id and letter['info']==key
 form=letter['refundTemplate']
 form['body']='اختبار التمديد\u2028'+form['body']
 text=json.dumps(form,ensure_ascii=False)
 assert detail('refundLetter',key=key,refundTemplate=text)[1]['.pdf'].startswith(b'%PDF')
 result,updated=detail('refundTemplateSave',key=key,refundTemplate=text)
 assert result['changed']
 def reload(op,**fields):return run(updated,op,batch_id,'شباط 2025',**fields)[0]
 assert reload('refundLetter',key=key)['refundTemplate']['body']==form['body']
 assert 'اختبار التمديد' not in reload('refundLetter',key=other)['refundTemplate']['body']
 assert reload('refundOpen')['refundBatch']==batch
 with zipfile.ZipFile(io.BytesIO(updated)) as z:
    def records(blob):
        return {row['id']:json.loads(base64.b64decode(row['contents'])) for row in map(json.loads,blob.splitlines())}
    before,after=records(files['refunds.jsonl']),records(z.read('refunds.jsonl'))
    after[batch_id].pop('letters')
    before[batch_id].pop('letters',None)
    assert before==after
print('PASS both refund templates, manual stretch, live preview, saved fields and isolation')
_,removed=detail('refundRemove')
assert run(removed,'refunds')[0]['rows']==page['rows'][:1]+page['rows'][2:]
print('PASS bank counts, report summary and totals, letters, CSV, ZIP and deletion of one saved batch')

k=page['rows'][0]['commands'][0]['id']
res,changed=run(data,'refundSave',k,'شباط 2025',date='2027-01-04',source='دفعة معدلة',payer='دافع تجريبي',account=account(1))
assert res['marker']==k and changed
again,_=run(changed,'refunds')
assert again['rows'][0]['refund']['date']=='2027-01-04'
assert again['rows'][0]['refund']['source']=='دفعة معدلة'
assert again['rows'][1:]==page['rows'][1:]
print('PASS edited date and source, retained unrelated batches')

assert page['rows'][-1]['commands'][0]['id']=='draft'
assert page['rows'][0]['refund']['names']=='منتسب تجريبي'
assert page['rows'][0]['value']=='42,000'
assert not page['actions']
_,without=run(changed,'refundRemove','draft')
remaining,_=run(without,'refunds')
assert remaining['rows']==again['rows'][:-1]
assert {cmd['op'] for cmd in remaining['actions']}=={'refundNew','refundRead'}
print('PASS empty draft, search fields, draft removal and creation options')

# The tab reads through a long-lived report worker, not just the standalone importer.
with tempfile.TemporaryDirectory(dir=D) as sandbox:
 p=pl.Path(sandbox)
 (p/'base.zip').write_bytes(data)
 (p/'report-session').touch()
 (p/'request.json').write_bytes(pack(dict(operation='finance',op='refunds',page='refunds',month='')))
 reply=sp.run([exe,sandbox],input=b'1',capture_output=True,timeout=30,check=True)
 assert reply.stdout==b'\x01'
 assert json.loads((p/'result.json').read_bytes())==page
print('PASS report worker loads all dates without a work month')
temp_root.cleanup()
