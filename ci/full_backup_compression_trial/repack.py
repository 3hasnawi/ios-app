"""Repack synthetic qualification files and verify every payload byte."""
from hashlib import sha256
from pathlib import Path
from shutil import copyfileobj
import sys
from zipfile import ZIP_DEFLATED, ZipFile


def hashes(archive):
    result = {}
    for entry in archive.infolist():
        if entry.filename in result:
            raise ValueError("duplicate entry")
        digest = sha256()
        with archive.open(entry) as reader:
            while block := reader.read(1024 * 1024):
                digest.update(block)
        result[entry.filename] = (entry.file_size, digest.digest())
    return result


def repack(source, target, level=9):
    with ZipFile(source) as before, ZipFile(target, 'x', ZIP_DEFLATED, compresslevel=level) as after:
        for entry in before.infolist():
            with before.open(entry) as reader, after.open(entry.filename, 'w') as writer:
                copyfileobj(reader, writer, 1024 * 1024)
    with ZipFile(source) as before, ZipFile(target) as after:
        if hashes(before) != hashes(after):
            raise ValueError("restored content differs")


if __name__ == '__main__':
    src, dst = map(Path, sys.argv[1:])
    repack(src, dst)
    print(f'{src.stat().st_size} -> {dst.stat().st_size} bytes, all member hashes match')
