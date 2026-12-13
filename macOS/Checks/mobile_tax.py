"""Check approved, cancelled and reinstated transfers. Pass MacLedger and the approved.zip test fixture."""
import json, zipfile, plistlib, base64, hashlib, tempfile, subprocess, sys, uuid
from pathlib import Path
exe = Path(sys.argv[1]).resolve()

def encode(d):
    return base64.b64encode(plistlib.dumps(json.dumps(d).encode(), fmt=plistlib.FMT_BINARY)).decode()

def tax(period, gross):
    return dict(period=period, gross=gross, fund=3000, bank=97000, tax=1746, fiscal=0, judicial=0, company=95254)
for state in ['approved', 'cancelled', 'reapproved']:
    z = zipfile.ZipFile(sys.argv[2])
    files = {k: z.read(k) for k in z.namelist()}
    m = json.loads(files.pop('manifest.json'))
    settings = json.loads(files['settings.json'])

    def read(k):
        return json.loads(plistlib.loads(base64.b64decode(settings[k])))
    bank = read('bankReconciliations')
    key = 'monthlyTransferApprovalsV1'
    a = read(key)
    bank['taxMonths'] = [tax(202511, 40000), tax(202611, 50000), tax(202612, 80000)]
    settings['bankReconciliations'] = encode(bank)
    a[0].update(period=202612, month='كانون الأول 2026', tax=tax(202612, 100000))
    if state != 'approved':
        a[0]['cancelledAt'] = 9999999999
    if state == 'reapproved':
        a.append(dict(a[0], id=str(uuid.uuid4()), cancelledAt=None, tax=tax(202612, 120000)))
    settings[key] = encode(a)
    m['approvalCount'] = len(a)
    files['settings.json'] = json.dumps(settings).encode()
    h = hashlib.sha256()
    for (k, b) in sorted(files.items()):
        if k != 'employees.jsonl':
            h.update(k.encode() + b'\x00' + hashlib.sha256(b).digest())
    m['supportingDigest'] = base64.b64encode(h.digest()).decode()
    with tempfile.TemporaryDirectory() as d:
        p = Path(d)
        with zipfile.ZipFile(p / 'base.zip', 'w') as out:
            out.writestr('manifest.json', json.dumps(m))
            for (k, b) in files.items():
                out.writestr(k, b)
        (p / 'report-session').touch()
        proc = subprocess.Popen([exe, p], stdin=subprocess.PIPE, stdout=subprocess.PIPE)

        def query(op, **kw):
            (p / 'request.json').write_text(json.dumps(dict(operation='finance', month='كانون الأول 2026', page='tax', op=op, **kw)))
            proc.stdin.write(b'1')
            proc.stdin.flush()
            assert proc.stdout.read(1) == b'\x01'
            res = json.loads((p / 'result.json').read_text())
            assert 'error' not in res, res
            return res
        result = query('tax')
        assert result['rows'][0]['amounts'][0] == {'approved': '190,000', 'cancelled': '90,000', 'reapproved': '210,000'}[state], result
        assert any(('بانتظار' in w for w in result['warnings'])) == (state == 'cancelled')
        result = query('tax', year='2025')
        assert len(result['rows']) == 2 and result['rows'][0]['amounts'][0] == '40,000'
        result = query('taxReport', year='2025')
        assert zipfile.is_zipfile(p / 'out.xlsx') and '40,000' in (p / 'out.html').read_text()
        proc.stdin.close()
        assert proc.wait() == 0
        print('PASS', state, 'filter, totals and report')
