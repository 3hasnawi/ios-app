"""Run against a locally built MacLedger with synthetic records only."""
import base64
import json
from pathlib import Path
import subprocess
import tempfile
import zipfile

engine = Path(__file__).resolve().parents[1] / 'LedgerBuild/MacLedger'
name = 'منتسب اختبار التعارض'
months = ['كانون الثاني 2026', 'شباط 2026', 'آذار 2026', 'نيسان 2026']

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

good = profile(['١٢٣','123'], ['123'])
assert good['matched'] and not good['notes'] and good['annual'][0]['statement']['total']==100
mixed = profile(['١٢٣','123','456','456'], ['123'], True)
assert len(mixed['salaries'])==3 and len(mixed['history'])==3
assert all(any(m in note for note in mixed['notes']) for m in months)
assert mixed['warnings'] and len(mixed['comparisons'])==3 and mixed['annual'][0]['error']
assert not mixed['roster'] and len(mixed['rosters'])==1
staff = profile(['123'], ['123','123'])
assert not staff['warnings'] and staff['notes'] and len(staff['rosters'])==2 and len(staff['salaries'])==1
dup = profile(['123','123'], ['123'], True)
assert dup['warnings'] and len(dup['salaries'])==1 and len(dup['history'])==1 and dup['annual'][0]['error']
assert profile(['123'], ['456'])['notes']
assert not profile(['','0'], [])['notes']
print('PASS clean, mixed numbers, duplicate payroll, duplicate staff, staff mismatch, empty IDs')

changed = profile(['123','123','456'], ['123'])
assert changed['numberChanged'] and not changed['warnings'] and changed['roster']
assert not changed['matched'] and len(changed['salaries'])==3 and len(changed['comparisons'])==3
assert len(changed['history'])==3 and len(changed['annual'][0]['periods'])==12
assert 'statement' not in changed['annual'][0]
print('PASS name match, number change is informational only, no automatic combined total')
