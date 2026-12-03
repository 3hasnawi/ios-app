using System.IO;
using SkiaSharp;
using Tesseract;

namespace AnbarPayroll.Desktop;

internal static class ArchiveTableCells
{
    internal static List<Rect> Find(byte[] image, CancellationToken token)
    {
        using var source = SKBitmap.Decode(image) ?? throw new InvalidDataException("تعذّرت قراءة صورة الصفحة.");
        using var bitmap = source.Copy(SKColorType.Gray8) ?? throw new InvalidDataException("تعذّر تحليل صورة الصفحة.");
        var pixels = bitmap.Bytes;
        int width = bitmap.Width, height = bitmap.Height, stride = bitmap.RowBytes;
        var rules = new List<(int First, int Last)>();
        var cells = new List<Rect>();
        if (width < 40 || height < 32) return cells;
        for (int y = 0; y < height; y++) {
            if (y % 64 == 0) token.ThrowIfCancellationRequested();
            int run = 0;
            for (int x = 0; x < width; x += 3) {
                run = pixels[y * stride + x] < 232 ? run + 3 : 0;
                if (run >= width / 5) { Append(rules, y); break; }
            }
        }
        for (int i = 1; i < rules.Count; i++) {
            token.ThrowIfCancellationRequested();
            int top = rules[i - 1].Last + 2, bottom = rules[i].First - 1, h = bottom - top;
            if (h < 14) continue;
            var dividers = new List<(int First, int Last)>();
            for (int x = 0; x < width; x++) {
                int dark = 0;
                for (int j = 0; j < 12; j++)
                    if (pixels[(top + j * (h - 1) / 11) * stride + x] < 232) dark++;
                if (dark >= 11) Append(dividers, x);
            }
            var spans = new List<(int First, int Last)>();
            if (dividers.Count >= 3) {
                for (int j = 1; j < dividers.Count; j++)
                    if (dividers[j].First - dividers[j - 1].Last >= 34)
                        spans.Add((dividers[j - 1].Last + 2, dividers[j].First - 2));
            } else {
                int start = -1, last = 0;
                for (int x = 0; x < width; x++) {
                    int y = top;
                    while (y < bottom && pixels[y * stride + x] >= 185) y++;
                    if (y == bottom) continue;
                    if (start >= 0 && x - last > Math.Max(32, width / 30)) {
                        spans.Add((start, last));
                        start = -1;
                    }
                    if (start < 0) start = x;
                    last = x;
                }
                if (start >= 0) spans.Add((start, last));
                if (spans.Count < 2) continue;
            }
            foreach (var span in spans) {
                int left = span.Last, right = span.First, first = bottom, last = top;
                for (int y = top; y < bottom; y++)
                    for (int x = span.First; x <= span.Last; x++)
                        if (pixels[y * stride + x] < 185) {
                            left = Math.Min(left, x); right = Math.Max(right, x);
                            first = Math.Min(first, y); last = Math.Max(last, y);
                        }
                if (right - left < 2 || last - first < 3) continue;
                int x1 = Math.Max(0, left - 6), y1 = Math.Max(top, first - 6);
                cells.Add(new Rect(x1, y1, Math.Min(width, right + 7) - x1, Math.Min(bottom, last + 7) - y1));
            }
        }
        return cells;
    }

    static void Append(List<(int First, int Last)> bands, int point)
    {
        if (bands.Count > 0 && bands[^1].Last + 1 == point) bands[^1] = (bands[^1].First, point);
        else bands.Add((point, point));
    }
}
