"""Run against a locally built MacLedger with synthetic records only."""
import base64
import json
from pathlib import Path
import subprocess
import tempfile
import zipfile

engine = Path(__file__).resolve().parents[1] / 'LedgerBuild/MacLedger'
name = 'منتسب اختبار التعارض'
months = ['تشرين الثاني 2026','كانون الأول 2026','كانون الثاني 2027','شباط 2027']

def profile(ids, staff, duplicate=False):
    pay = []
    for month, number in zip(months, ids):
        detail = json.dumps({'الرقم الموحد': number}).encode()
        pay.append(dict(name=name, month=month, rank='اختبار', workplace='وهمي', net=1000,
                        details=base64.b64encode(detail).decode()))
    if duplicate:
        pay.append(dict(pay[-1], net=2000))
    with tempfile.TemporaryDirectory() as workspace:
        path = Path(workspace)
        with zipfile.ZipFile(path / 'base.zip', 'w') as z:
            z.writestr('manifest.json', '{"version":12}')
            z.writestr('settings.json', '{}')
            def lines(key, rows):
                z.writestr(key+'.jsonl', ''.join(json.dumps(r)+'\n' for r in rows))
            lines('months', (dict(name=m, employeeCount=sum(r['month']==m for r in pay), deductionCount=1) for m in months[:len(ids)]))
            lines('employees', pay)
            lines('deductions', (dict(name=name, month=m, title='اختبار', amount=50, note='', rank='') for m in months[:len(ids)]))
            lines('staff', (dict(name=name, mother='', stat='', unified=n, rank='', status='', workplace='') for n in staff))
        (path/'request.json').write_text(json.dumps(dict(operation='profile',name=name)))
        result = subprocess.run([engine,path],capture_output=True)
        assert result.returncode == 0, (result.stderr,[(p.name,p.read_text()[:200]) for p in path.glob('*.txt')])
        return json.loads((path/'result.json').read_text())

assert not profile(['123'],['123']).get('number')
good = profile(['123','٠٠٤٥٦'], ['777'])
assert good['number']=='00456' and good['numberMonth']==months[1] and good['roster']
assert not good['warnings'] and not good['notes'] and good['annual'][0]['statement']['total']==100
changed = profile(['123','٠٠٤٥٦','00456','987'],['555'])
assert changed['numberChanged'] and not changed.get('number') and not changed['warnings']
assert len(changed['notes'])==3 and all(any(m in note for note in changed['notes']) for m in months[1:])
for key in ('history','salaries'):
    assert next(r for r in changed[key] if r['month']==months[0])['unified']==''
assert len(changed['history'])==4 and [a['statement']['total'] for a in changed['annual']]==[100,100]
staff = profile(['123','456'], ['123','456'])
assert not staff['warnings'] and staff['notes'] and len(staff['rosters'])==2 and staff['number']=='456'
assert not profile(['123','٠٠','12A'], ['456']).get('number')
dup = profile(['1','22','33'], ['55'], True)
assert dup['warnings'] and dup['number']=='22' and len(dup['salaries'])==2
assert dup['annual'][0]['error'] and dup['annual'][1]['statement']['total']==100
print('PASS trust cutoff, name matching, staff, number changes, duplicates by year')
