"""Pass MacLedger and a synthetic single-month payroll archive containing food items and default notes."""
import tempfile, subprocess, json, shutil, zipfile, sys
from pathlib import Path
exe = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as d:
    root = Path(d)
    src = Path(sys.argv[2])
    month = json.loads(zipfile.ZipFile(src).read('employees.jsonl').splitlines()[0])['month']

    def call(kind, **kw):
        with tempfile.TemporaryDirectory(dir=root) as folder:
            p = Path(folder)
            shutil.copy(src, p / 'base.zip')
            req = dict(operation='report', kind=kind, month=month)
            req.update(kw)
            (p / 'request.json').write_text(json.dumps(req))
            if req['operation'] == 'finance' and req.get('op') == 'foodSave':
                subprocess.run([exe, p], check=True)
            else:
                (p / 'report-session').touch()
                subprocess.run([exe, p], input=b'1', check=True, stdout=subprocess.PIPE)
            result = json.loads((p / 'result.json').read_bytes())
            assert 'error' not in result, result.get('error')
            if kind in ('food', 'foodSubscribers'):
                assert (p / 'report.pdf').read_bytes().startswith(b'%PDF')
                assert zipfile.is_zipfile(p / 'report.xlsx')
                if kind == 'food':
                    with zipfile.ZipFile(p / 'report.xlsx') as z:
                        assert 'ملاحظة تجريبية' in z.read('xl/worksheets/sheet1.xml').decode()
            if result.get('changed'):
                shutil.copy(p / 'backup.zip', root / 'next.zip')
            return result
    data = call('foodOverview')
    print('groups', len(data['groups']), data['count'], flush=True)

    def save(d, footer, size):
        call('', operation='finance', op='foodSave', notes=json.dumps(d), footer=json.dumps(footer), size=str(size))
    edits = {g['id']: '' for g in data['groups']}
    edits[data['groups'][0]['id']] = 'ملاحظة تجريبية'
    save(edits, 'اختبار\nإجازة', 18)
    src = root / 'next.zip'
    new = call('foodOverview')
    assert new['footer'] == 'اختبار\nإجازة' and new['size'] == 18 and ({g['id']: g['note'] for g in new['groups']} == edits)
    for k in ['count', 'total', 'company', 'tax', 'fund']:
        assert new[k] == data[k]
    call('food')
    call('foodSubscribers', entity=new['groups'][0]['id'])
    assert call('', operation='finance', op='tax')['title'] == 'أمانات ضريبية'
    save({g['id']: g['original'] for g in data['groups']}, data['originalFooter'], data['defaultSize'])
    assert call('foodOverview') == data
    print('PASS save/reopen, totals, PDF, XLSX, subscriber sheet, tax, restore')
