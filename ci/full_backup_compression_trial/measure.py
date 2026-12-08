"""Measure already compressed full backups with generated payroll and PDF images."""
import base64
import io
import json
from pathlib import Path
import random
import shutil
import subprocess
import sys
import tempfile
import time
from hashlib import sha256
from zipfile import ZIP_DEFLATED, ZipFile

from PIL import Image
from repack import repack


def line(obj):
    return (json.dumps(obj, ensure_ascii=False, separators=(',', ':')) + '\n').encode()


def make_rows(archive, months):
    rng = random.Random(1471)
    for member in ('employees.jsonl', 'deductions.jsonl'):
        with archive.open(member, 'w') as out:
            for month in range(months):
                for employee in range(25000):
                    salary = rng.randrange(400000, 2200000)
                    record = {'name': f'منتسب تجريبي {employee}', 'month': f'{2026 + month // 12}-{month % 12 + 1:02d}'}
                    if member == 'employees.jsonl':
                        values = [employee, salary, salary // 10, 'مركز تجريبي', rng.randrange(100000), employee % 53]
                        record.update(rank='موظف', net=salary, rawColumns=base64.b64encode(line(values)).decode())
                    else:
                        record.update(title=f'جهة {employee % 11}', amount=salary // 10, note=str(employee % 59))
                    out.write(line(record))


def sha_file(path):
    with path.open('rb') as f:
        return sha256_stream(f)


def sha256_stream(f):
    digest = sha256()
    while data := f.read(1024 * 1024):
        digest.update(data)
    return digest.digest()


def measure(directory, months):
    medium, heavy = directory / 'level6.zip', directory / 'level9.zip'
    with ZipFile(medium, 'x', ZIP_DEFLATED, compresslevel=6) as z:
        make_rows(z, months)
        rng = random.Random(1539)
        n = 0
        while z.fp.tell() < 400_000_000:
            # ملفات صور PDF مستقلة لمحاكاة أثر الدفاتر الممسوحة المخزنة مسبقاً بصيغة JPEG.
            image = Image.frombytes('RGB', (1400, 1000), rng.randbytes(4200000))
            doc = io.BytesIO()
            image.save(doc, format='PDF', quality=80, resolution=150)
            z.writestr(f'books/{n:04}.pdf', doc.getbuffer())
            n += 1
    print(f'generated {n} PDF files and {months * 50000} accounting rows', flush=True)
    t = time.monotonic()
    repack(medium, heavy)
    print(f'verified repack seconds {time.monotonic()-t:.1f}')
    for p in (medium, heavy):
        with ZipFile(p) as z:
            book = sum(f.compress_size for f in z.infolist() if f.filename.endswith('.pdf'))
            rows = sum(f.compress_size for f in z.infolist() if f.filename.endswith('.jsonl'))
            print(p.name, p.stat().st_size, 'rows', rows, 'PDF', book)
    outer = directory / 'outer.zst'
    subprocess.run(['zstd', '-q', '-9', '-T1', str(medium), '-o', str(outer)], check=True)
    with subprocess.Popen(['zstd', '-qdc', str(outer)], stdout=subprocess.PIPE) as process:
        restored = sha256_stream(process.stdout)
        if process.wait() or restored != sha_file(medium):
            raise ValueError('outer layer round-trip failed')
    print('external zstd on full ZIP', outer.stat().st_size, 'byte-identical')
    # قياس المساحة الممكنة بصيغة نقل جديدة على البيانات الجدولية فقط.
    with ZipFile(medium) as z:
        total = 0
        for f in z.infolist():
            if not f.filename.endswith('.jsonl'):
                continue
            raw = directory / f.filename
            with z.open(f) as src, raw.open('xb') as dst:
                shutil.copyfileobj(src, dst)
            subprocess.run(['zstd', '-q', '-9', '-T1', str(raw)], check=True)
            path = Path(str(raw) + '.zst')
            with subprocess.Popen(['zstd', '-qdc', str(path)], stdout=subprocess.PIPE) as process:
                if sha256_stream(process.stdout) != sha_file(raw) or process.wait() != 0:
                    raise ValueError('member round-trip failed')
            total += path.stat().st_size
        print('zstd before ZIP on accounting members', total, 'byte-identical')


if __name__ == '__main__':
    with tempfile.TemporaryDirectory(dir=sys.argv[1]) as temp:
        measure(Path(temp), int(sys.argv[2]) if len(sys.argv) > 2 else 12)
