"""Check actual pages exported from the installed copy using a separate PDF engine."""
from pathlib import Path
import re
import sys

import pymupdf

screens, native = map(Path, sys.argv[1:])
for path in sorted([*screens.glob("*.pdf"), *native.glob("*.pdf")]):
    with pymupdf.open(path) as document:
        assert len(document) > 0, path
        for page in document:
            width, height = sorted((page.rect.width, page.rect.height))
            assert abs(width - 595.3) < 2 and abs(height - 841.9) < 2, (path, page.rect)
            # Sample the paper outside the printable content on all four sides, away from the footer.
            w, h = page.rect.width, page.rect.height
            for x, y in [(5, h / 2), (w - 5, h / 2), (w / 2, 5), (w / 2, h - 5)]:
                patch = page.get_pixmap(clip=pymupdf.Rect(x - 2, y - 2, x + 2, y + 2), alpha=False)
                assert min(patch.samples) >= 250, (path, page.number, "tinted paper margin", x, y)
            words = page.get_text("words")
            assert len(words) > 5, (path, page.number)
            for x0, y0, x1, y1, *_ in words:
                assert x0 >= -1 and y0 >= -1 and x1 <= page.rect.width + 1 and y1 <= page.rect.height + 1, (path,page.number,x0,y0,x1,y1)
            if path.stem == "agency-long":
                # استبعاد تذييل الورقة والتحقق من أن آخر حبر في الجدول خط كامل.
                image = page.get_pixmap(matrix=pymupdf.Matrix(2, 2), colorspace=pymupdf.csGRAY, alpha=False)
                pixels = image.samples
                last = -1
                for y in range(image.height - 60, 0, -1):
                    row = pixels[y * image.stride : y * image.stride + image.width]
                    if min(row) >= 180:
                        continue
                    if last < 0:
                        last = y
                    if sum(v < 180 for v in row) > image.width * 0.75:
                        break
                    assert last - y <= 3, (path, page.number, "open bottom border")
                else:
                    raise AssertionError((path, page.number, "missing table"))
        if path.stem == "agency-long":
            assert len(document) >= 4
            assert "16,290" in document[-1].get_text(), "Missing final amount"
            # Header labels, not just the page number, must be repeated on each page.
            tops = [{w[4] for w in p.get_text("words") if w[1] < 140} for p in document]
            assert len(set.intersection(*tops)) > 4
        if path.stem == "employee-years":
            assert len(document) == 2 and all(p.rect.width > p.rect.height for p in document)
            assert all(str(year) in document[0].get_text() for year in range(2022,2026))
            assert "2026" in document[-1].get_text() and "61,770" in document[-1].get_text()
        if path.stem == "bank-month":
            assert len(document) == 1 and document[0].rect.height > document[0].rect.width
        if path.stem == "bank-long":
            assert len(document) >= 3
            for page in document:
                assert len([w for w in page.get_text("words") if w[1] > 817]) >= 4
            chars = [c for block in document[-1].get_text("rawdict")["blocks"]
                     for line in block.get("lines", []) for span in line["spans"] for c in span["chars"]
                     if c["c"] in "٠١٢٣٤٥٦٧٨٩/" and 780 < c["origin"][1] < 817]
            # ترتيب المحارف الفعلي من يسار الورقة إلى يمينها، لكل توقيع على حدة.
            for right_column in (True, False):
                signature = [c for c in chars if (c["origin"][0] > document[-1].rect.width / 2) == right_column]
                visual = "".join(c["c"] for c in sorted(signature, key=lambda c: c["origin"][0]))
                assert visual == "٢٠٢٦/١٢/", (path, right_column, visual)
        if path.stem == "command":
            assert len(document) == 1 and document[0].rect.width > document[0].rect.height
        print("PASS printed", path.name, len(document), "A4 pages with selectable text")
