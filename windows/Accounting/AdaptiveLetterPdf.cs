using System.Globalization;
using System.Text.RegularExpressions;
using SkiaSharp;
using SkiaSharp.HarfBuzz;
using UglyToad.PdfPig;

namespace SalaryDesktop.Core;

/// خطوط الكتب كما في الآيفون: Times New Roman للترويسة والمتن والتواقيع والهامش، Arial للعنوان والجداول، وساكال العريض للعدد والتاريخ.
public sealed record LetterFonts(byte[] TimesRegular, byte[] TimesBold, byte[] ArialRegular, byte[] ArialBold, byte[] SakkalBold, byte[] Logo)
{
    /// خطوط ويندوز المثبتة (Times New Roman وArial بوزنيهما) مع خط ساكال المعتمد في النسخة. عند غياب أحدها يُستعمل الخط المعطى بديلاً
    /// حتى لا يتعذر إعداد الكتاب، لكن المطابقة البصرية للآيفون تتطلب خطوط ويندوز القياسية.
    public static LetterFonts Resolve(byte[] sakkalBold, byte[] tableFont, byte[] logo)
    {
        var folder = Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
        byte[] Read(string file, byte[] fallback)
        {
            try { var path = Path.Combine(folder, file); return folder.Length > 0 && File.Exists(path) ? File.ReadAllBytes(path) : fallback; }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { return fallback; }
        }
        return new LetterFonts(Read("times.ttf", sakkalBold), Read("timesbd.ttf", sakkalBold), Read("arial.ttf", tableFont), Read("arialbd.ttf", tableFont), sakkalBold, logo);
    }
}

public sealed record LetterParagraph(string Text, string Font = "Times New Roman", int HalfPoints = 28, bool Bold = false, bool Centered = false, bool FitWritingSpace = false);
public sealed record LetterTable(IReadOnlyList<string> Headers, IReadOnlyList<string[]> Rows, string Font = "Arial", int HalfPoints = 22,
    int[]? ColumnWeights = null, bool ShowBorders = true, bool BoldLastRow = false, double WidthFraction = 1, bool AlignRight = false,
    bool TreasuryNames = false);
public sealed record LetterBlock(LetterParagraph? Paragraph = null, LetterTable? Table = null, bool PageBreak = false)
{
    public static LetterBlock Of(LetterParagraph paragraph) => new(paragraph);
    public static LetterBlock Of(LetterTable table) => new(null, table);
    public static LetterBlock Break { get; } = new(null, null, true);
}

/// نقل مباشر لمنشئ «مسودة PDF» في الآيفون (TransferAdaptivePDF): كتاب A4 تُقاس سطوره وخلاياه قبل الرسم، بنفس المواضع والخطوط والأحجام،
/// ويُرفض أي قص للمحتوى. الإحداثيات من أعلى الصفحة بالنقاط.
public static class AdaptiveLetterPdf
{
    private const float PageWidth = 595.3f, PageHeight = 841.9f, Margin = 38, Bottom = 803, ContentWidth = 519.3f;

    private sealed class Face(byte[] bytes) : IDisposable
    {
        private readonly byte[] source = bytes;
        private readonly SKData data = SKData.CreateCopy(bytes);
        public SKTypeface Typeface { get; private set; } = null!;
        public SKShaper Shaper { get; private set; } = null!;
        /// مقاييس السطر من جدول hhea كما يقرؤها Core Text في الآيفون (ويندوز قد يعتمد مقاييس OS/2 الأكبر فتختلف المسافات).
        public (float Ascent, float Descent, float Gap)? Metrics { get; private set; }
        public Face Load()
        {
            Typeface = SKTypeface.FromData(data) ?? throw new InvalidDataException("تعذّر فتح خط الكتاب."); Shaper = new SKShaper(Typeface);
            Metrics = Hhea(source);
            return this;
        }
        private static (float, float, float)? Hhea(byte[] font)
        {
            int U16(int at) => at + 2 <= font.Length ? (font[at] << 8) | font[at + 1] : throw new IndexOutOfRangeException();
            int U32(int at) => (U16(at) << 16) | U16(at + 2);
            try
            {
                int head = -1, hhea = -1, tables = U16(4);
                for (int i = 0; i < tables && i < 512; i++)
                {
                    var record = 12 + 16 * i;
                    var tag = System.Text.Encoding.ASCII.GetString(font, record, 4);
                    if (tag == "head") head = U32(record + 8); else if (tag == "hhea") hhea = U32(record + 8);
                }
                if (head < 0 || hhea < 0) return null;
                var units = U16(head + 18);
                if (units is < 16 or > 16384) return null;
                float ascent = (short)U16(hhea + 4), descent = -(short)U16(hhea + 6), gap = (short)U16(hhea + 8);
                return ascent > 0 && descent >= 0 ? (ascent / units, descent / units, Math.Max(0, gap) / units) : null;
            }
            catch (Exception ex) when (ex is IndexOutOfRangeException or ArgumentException) { return null; }
        }
        public void Dispose() { Shaper?.Dispose(); Typeface?.Dispose(); data.Dispose(); }
    }
    private sealed record TextLine(string Text, Face Face, float Size, bool Underline, bool Justify, float Height, float Ascent);
    private abstract record Draw;
    private sealed record LineDraw(TextLine Line, SKRect Rect, float Flush, bool White = false) : Draw;
    private sealed record BoxDraw(SKRect Rect, bool Shaded, bool Treasury = false, bool Header = false) : Draw;
    private sealed record LogoDraw(SKRect Rect) : Draw;

    private sealed class Fonts(LetterFonts source) : IDisposable
    {
        private readonly Dictionary<string, Face> faces = new(StringComparer.Ordinal);
        public Face For(string family, bool bold)
        {
            var key = family == "Sakkal Majalla" ? "sakkal" : family == "Arial" ? (bold ? "arial-bold" : "arial") : (bold ? "times-bold" : "times");
            if (faces.TryGetValue(key, out var face)) return face;
            var bytes = key switch { "sakkal" => source.SakkalBold, "arial-bold" => source.ArialBold, "arial" => source.ArialRegular, "times-bold" => source.TimesBold, _ => source.TimesRegular };
            if (bytes.Length is 0 or > 30_000_000) throw new InvalidDataException("خط الكتاب غير صالح.");
            face = new Face(bytes).Load(); faces[key] = face;
            return face;
        }
        public void Dispose() { foreach (var face in faces.Values) face.Dispose(); }
    }

    private static SKPaint Paint(Face face, float size) => new() { Typeface = face.Typeface, TextSize = size, IsAntialias = true, SubpixelText = true, Color = SKColors.Black };

    // ——— ترتيب السطر من اليمين لليسار (اتجاه الفقرة في الآيفون RTL دائماً) ———
    // الكلمات تُرتب من اليمين، والأرقام والكلمات اللاتينية تبقى من اليسار لليمين داخل الكلمة، والأقواس المحايدة تُعكس كما في نظام الاتجاه الثنائي.
    private static readonly Regex Strong = new(@"[A-Za-z0-9٠-٩۰-۹](?:[A-Za-z0-9٠-٩۰-۹.,/:٬٫-]*[A-Za-z0-9٠-٩۰-۹])?", RegexOptions.CultureInvariant);
    private static bool IsArabicLetter(char c) => c >= '\u0600' && char.IsLetter(c);
    private static string Reverse(string value) => string.Concat(value.EnumerateRunes().Reverse());
    private static string Mirror(string value) => string.Concat(value.Select(c => c switch { '(' => ')', ')' => '(', '[' => ']', ']' => '[', '{' => '}', '}' => '{', '<' => '>', '>' => '<', '«' => '»', '»' => '«', _ => c }));
    /// الأرقام الهندية من خط عربي يرسمها HarfBuzz من اليمين، فتُعكس قبل التشكيل لتظهر بترتيبها الصحيح.
    private static string LeftToRight(string run) => run.Any(c => c is >= '٠' and <= '٩' or >= '۰' and <= '۹') && !run.Any(char.IsAsciiLetter) ? Reverse(run) : run;
    private sealed record Piece(string Text, bool SpaceBefore);
    private static List<Piece> Pieces(string line)
    {
        var tokens = line.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        static bool Latin(string token) { var m = Strong.Match(token); return m.Success && m.Length == token.Length && token.Any(char.IsAsciiLetter); }
        var result = new List<Piece>();
        for (int i = 0; i < tokens.Length;)
        {
            if (Latin(tokens[i]))
            {
                // كلمات لاتينية متتالية تبقى بترتيبها من اليسار.
                var j = i; while (j < tokens.Length && Latin(tokens[j])) j++;
                for (int k = j - 1; k >= i; k--) result.Add(new Piece(tokens[k], result.Count > 0));
                i = j; continue;
            }
            var first = true;
            var token = tokens[i]; var at = 0;
            void Part(string text, bool strong)
            {
                if (text.Length == 0) return;
                var shaped = strong ? LeftToRight(text) : text.Any(IsArabicLetter) ? text : Reverse(Mirror(text));
                result.Add(new Piece(shaped, first && result.Count > 0)); first = false;
            }
            foreach (Match match in Strong.Matches(token))
            {
                Part(token[at..match.Index], false);
                Part(match.Value, true);
                at = match.Index + match.Length;
            }
            Part(token[at..], false);
            i++;
        }
        return result;
    }
    private static float Space(Face face, SKPaint paint) => face.Shaper.Shape(" ", paint).Width;
    private static float Width(string line, Face face, SKPaint paint)
    {
        var space = Space(face, paint); float width = 0;
        foreach (var piece in Pieces(line)) width += face.Shaper.Shape(piece.Text, paint).Width + (piece.SpaceBefore ? space : 0);
        return width;
    }
    private static void DrawLine(SKCanvas canvas, Face face, SKPaint paint, string line, float right, float baseline, float extraGap = 0)
    {
        var space = Space(face, paint) + extraGap;
        foreach (var piece in Pieces(line))
        {
            if (piece.SpaceBefore) right -= space;
            var width = face.Shaper.Shape(piece.Text, paint).Width;
            canvas.DrawShapedText(face.Shaper, piece.Text, right - width, baseline, paint);
            right -= width;
        }
    }

    /// تقسيم السطور مثل CTTypesetter: عند المسافات، والكلمة الأطول من السطر تُقسم على الحروف، وفاصل السطر يُنهي السطر.
    private static List<TextLine> Lines(string text, Face face, float size, float width, bool underline = false, bool justify = false, float spacing = 3, string? kashida = null, bool body = false)
    {
        if (text.Length > 100_000 || width <= 8) throw new InvalidDataException("بيانات الكتاب غير مكتملة.");
        var result = new List<TextLine>();
        if (text.Length == 0) return result;
        using var paint = Paint(face, size);
        text = text.Replace("\r\n", "\n", StringComparison.Ordinal);
        if (!paint.ContainsGlyphs(text.Replace("\n", "").Replace("\u2028", ""))) throw new InvalidDataException("خط الكتاب لا يدعم بعض الحروف؛ راجع النص.");
        var metrics = paint.FontMetrics;
        float ascent = -metrics.Ascent, descent = metrics.Descent, leading = metrics.Leading;
        if (face.Metrics is { } m) { ascent = m.Ascent * size; descent = m.Descent * size; leading = m.Gap * size; }
        var height = MathF.Ceiling(ascent + descent + leading) + spacing;
        // U+2028 is a manual line break within the paragraph. Keep its
        // position even when the user hasn't typed on the next line yet.
        for (int start = 0; start < text.Length;)
        {
            int end = text.AsSpan(start).IndexOfAny('\n', '\u2028');
            end = end < 0 ? text.Length : start + end;
            bool softBreak = body && end < text.Length && text[end] == '\u2028';
            var segment = text[start..end];
            start = end + 1;
            var lines = new List<string>();
            var line = "";
            foreach (var word in segment.Split(' ', StringSplitOptions.RemoveEmptyEntries))
            {
                var proposed = line.Length == 0 ? word : line + " " + word;
                if (Width(proposed, face, paint) <= width) { line = proposed; continue; }
                if (line.Length > 0) { lines.Add(line); line = ""; }
                var rest = word;
                while (Width(rest, face, paint) > width)
                {
                    var fit = 0;
                    for (int n = 1; n <= rest.Length && Width(rest[..n], face, paint) <= width; n++) fit = n;
                    if (fit == 0) throw new InvalidDataException("لا يتسع أحد الحقول أو جدول المجموعة بوضوح؛ راجع البيانات.");
                    lines.Add(rest[..fit]); rest = rest[fit..];
                }
                line = rest;
            }
            lines.Add(line);
            for (int i = 0; i < lines.Count; i++)
            {
                if (Width(lines[i], face, paint) > width + 0.5f) throw new InvalidDataException("لا يتسع أحد الحقول أو جدول المجموعة بوضوح؛ راجع البيانات.");
                var isLast = i == lines.Count - 1;
                bool manual = isLast && softBreak;
                bool fill = manual || (justify && !isLast);
                var rendered = manual ? StretchManualLine(lines[i], width, face, paint)
                    : fill ? Stretch(lines[i], width, face, paint, kashida) : lines[i];
                result.Add(new TextLine(rendered, face, size, underline, fill, height, ascent));
                if (result.Count > 20_000) throw new InvalidDataException("لا يتسع أحد الحقول أو جدول المجموعة بوضوح؛ راجع البيانات.");
            }
        }
        return result;
    }

    // One join per word. Prefer broad strokes, then joins near the middle.
    // Do not split lam-alef, combining marks, manual elongation or identifiers.
    private static int JoinSlot(string word)
    {
        const string joining = "بتثجحخسشصضطظعغفقكلمنهيئ";
        const string following = "ابتثجحخدذرزسشصضطظعغفقكلمنهويأإآؤئىة";
        if (word.Length < 3 || word.Contains("الله", StringComparison.Ordinal) ||
            word.Any(c => c == 'ـ' || char.IsDigit(c) || char.IsAsciiLetter(c) || c is '{' or '}')) return -1;
        int best = -1, score = int.MinValue;
        for (int i = 1; i < word.Length; i++)
        {
            char a = word[i-1], b = word[i];
            if (!joining.Contains(a) || !following.Contains(b) || (a == 'ل' && "اأإآٱ".Contains(b))) continue;
            if (i+1 < word.Length && CharUnicodeInfo.GetUnicodeCategory(word[i+1]) == UnicodeCategory.NonSpacingMark) continue;
            int rank = ("سشصض".Contains(a) ? 8 : 0) - Math.Abs(2*i - word.Length);
            if (rank > score) { best = i; score = rank; }
        }
        return best;
    }

    private static string StretchManualLine(string line, float width, Face face, SKPaint paint)
    {
        if (line.Length is < 2 or > 4096) return line;
        var words = line.Split(' ');
        float budget = width - Width(line, face, paint);
        if (budget < .5f) return line;
        var slots = words.Select(JoinSlot).ToArray();
        var indices = Enumerable.Range(0,words.Length).Where(i => slots[i] >= 0).ToArray();
        if (indices.Length == 0) return line;

        // Spread a small number of strokes across the entire line, then
        // revisit words only if there is still a large gap to fill.
        float unit = Math.Max(1, Width("ـ",face,paint));
        int count = Math.Clamp((int)(budget/unit),1,indices.Length);
        // Allocate whole runs in one shaping pass per word, including
        // single-word lines. Keep all non-joining tokens intact.
        for (int n = 0; n < count; n++) {
            int i = indices[(2*n+1)*indices.Length/(2*count)];
            int strokes = (int)(budget / (count-n) / unit);
            if (strokes < 1) continue;
            var candidate = words[i].Insert(slots[i], new string('ـ',strokes));
            float cost = Width(candidate,face,paint) - Width(words[i],face,paint);
            if (cost <= 0 || cost > budget) continue;
            words[i] = candidate;
            budget -= cost;
        }
        for (int pass = 0; pass < 2 && budget > 0; pass++)
        {
            bool changed = false;
            for (int n = 0; n < count; n++)
            {
                int i = indices[(2*n+1)*indices.Length/(2*count)];
                var candidate = words[i].Insert(slots[i],"ـ");
                float cost = Width(candidate,face,paint) - Width(words[i],face,paint);
                if (cost <= 0 || cost > budget) continue;
                words[i] = candidate;
                budget -= cost;
                changed = true;
            }
            if (!changed) break;
        }
        var result = string.Join(" ",words);
        return Width(result,face,paint) <= width ? result : line;
    }

    static string Stretch(string line,float width,Face face,SKPaint paint,string? level)
    {
        float fraction=level switch{"low"=>.6f,"medium"=>.8f,"high"=>.95f,_=>0};
        if(fraction==0||line.Length is <2 or >4096)return line;
        const string joining="بتثجحخسشصضطظعغفقكلمنهيئ";
        const string following="ابتثجحخدذرزسشصضطظعغفقكلمنهويأإآؤئىة";
        var positions=Enumerable.Range(1,line.Length-1).Where(i=>joining.Contains(line[i-1])&&following.Contains(line[i])&&!(line[i-1]=='ل'&&"اأإآٱ".Contains(line[i]))).ToArray();
        if(positions.Length==0)return line;
        float original=Width(line,face,paint),limit=Math.Min(width-.5f,original+Math.Max(0,width-original)*fraction);
        if(limit<=original)return line;
        var result=line;var added=new int[positions.Length];
        for(int attempt=0;attempt<Math.Min(48,positions.Length*2);attempt++){
            int slot=attempt%positions.Length;
            int index=positions[slot];
            for(int prior=0;prior<=slot;prior++)index+=added[prior];
            string candidate=result.Insert(index,"ـ");
            if(Width(candidate,face,paint)<=limit){result=candidate;added[slot]++;}
        }
        return result;
    }
    public static byte[] Write(IReadOnlyList<LetterBlock> blocks, LetterFonts source, bool group, int signatureOffset, IReadOnlyList<string> required, LetterTemplate? template=null, bool singlePageBankRefund=false, bool customBook=false)
    {
        if (!singlePageBankRefund) return Render(blocks,source,group,signatureOffset,required,template,null,customBook);
        // نقيس الكتاب كاملاً مع اللجنة والتذييل قبل اعتماد حجم الجدول، كما في الآيفون.
        for (int cap=19; cap>=16; cap--) {
            try { return Render(blocks,source,group,signatureOffset,required,template,cap,customBook); }
            catch (RefundPageFit) { }
        }
        throw new InvalidDataException("لا يتسع كتاب المصارف في صفحة واحدة. راجع حجم الخط أو موضع التواقيع في قالب الدفعة.");
    }

    private sealed class RefundPageFit : Exception { }

    private static byte[] Render(IReadOnlyList<LetterBlock> blocks, LetterFonts source, bool group, int signatureOffset, IReadOnlyList<string> required, LetterTemplate? template,int? refundCap,bool customBook)
    {
        bool compact=refundCap.HasValue;
        if (signatureOffset is < -60 or > 60 || blocks.Count < 7 || blocks[0].Paragraph is not { } header || blocks[1].Paragraph is not { } reference)
            throw new InvalidDataException("بيانات الكتاب غير مكتملة.");
        int Size(string part,int fallback)=>template?.Size(part,fallback)??fallback;
        header=header with{HalfPoints=Size("header",header.HalfPoints)};
        reference=reference with{HalfPoints=Size("reference",reference.HalfPoints)};
        const string attachmentHeading = "المرفقات:";
        var value = template?.Attachments?.ReplaceLineEndings("\n").Trim() ?? "";
        if (value.StartsWith(attachmentHeading, StringComparison.Ordinal))
            value = value[attachmentHeading.Length..].Trim();
        if (value.Length > 0) {
            var copy = blocks.ToList();
            var extra = LetterTemplate.FormatNumbers(value);
            var index = copy.FindIndex(b => b.Paragraph?.Text.StartsWith(attachmentHeading, StringComparison.Ordinal) == true);
            if (customBook) {
                copy.InsertRange(copy.FindIndex(b => b.Table != null), [
                    LetterBlock.Of(new LetterParagraph(attachmentHeading, HalfPoints: 24, Bold: true)),
                    LetterBlock.Of(new LetterParagraph(extra, HalfPoints: 22, Bold: true))
                ]);
            } else if (index >= 0) {
                var previous = copy[index].Paragraph!;
                if (!previous.Text.EndsWith(extra, StringComparison.Ordinal))
                    copy[index] = LetterBlock.Of(previous with { Text = previous.Text + "\n" + extra });
            } else {
                var attachment = new LetterParagraph(attachmentHeading + "\n" + extra, HalfPoints: 22);
                copy.Insert(copy.FindIndex(b => b.Table != null), LetterBlock.Of(attachment));
            }
            blocks = copy;
        }
        using var fonts = new Fonts(source);
        Face FaceOf(LetterParagraph p) => fonts.For(p.Font, p.Bold || p.Font == "Sakkal Majalla");
        float SizeOf(int halfPoints) => halfPoints is >= 12 and <= 96 ? halfPoints / 2f : throw new InvalidDataException("بيانات الكتاب غير مكتملة.");
        const float headingWidth = 190;
        var headerLines = Lines(header.Text, FaceOf(header), SizeOf(header.HalfPoints), headingWidth);
        // بخط ساكال يتسع العدد والتاريخ في سطرين كما في الآيفون؛ إن كان الخط البديل أعرض يُصغَّر قليلاً بدل رفض الكتاب.
        var refLines = Lines(reference.Text, FaceOf(reference), SizeOf(reference.HalfPoints), headingWidth);
        for (int size = reference.HalfPoints - 1; size >= 24 && refLines.Sum(l => l.Height) > 58; size--)
            refLines = Lines(reference.Text, FaceOf(reference), SizeOf(size), headingWidth);
        if (headerLines.Count == 0 || refLines.Count == 0 || headerLines.Sum(l => l.Height) > 123 || refLines.Sum(l => l.Height) > 58)
            throw new InvalidDataException("الترويسة أو العدد والتاريخ لا تتسع في موضعها؛ اختصر النص.");

        var pages = new List<List<Draw>> { new() };
        float y = 23, limit = compact ? Bottom : 590;
        var expectingFooter = false; float? signatureEnd = null;
        void Add(Draw draw) => pages[^1].Add(draw);
        void NextPage() { if (compact) throw new RefundPageFit(); if (pages.Count >= 4000) throw new InvalidDataException("لا يتسع أحد الحقول أو جدول المجموعة بوضوح؛ راجع البيانات."); pages.Add(new()); y = Margin; }
        void AddLines(IEnumerable<TextLine> items, float x, float width, float flush)
        {
            foreach (var line in items)
            {
                if (y + line.Height > limit) NextPage();
                Add(new LineDraw(line, SKRect.Create(x, y, width, line.Height), flush));
                y += line.Height;
            }
        }

        // مواضع ثابتة من هيئة النماذج: الترويسة يساراً وشعار الجمهورية وسط الصفحة.
        Add(new LogoDraw(SKRect.Create(271.2f, 36.1f, 86.4f, 107.9f)));
        AddLines(headerLines, 28, headingWidth, 0.5f);
        y = MathF.Max(150, y + 8);
        AddLines(refLines, 28, headingWidth, 1);
        y = MathF.Max(compact ? 200 : 220, y + (compact ? 5 : 12));
        var afterBreak = false; var needsClosing = false;
        void AddClosing()
        {
            needsClosing = false;
            var text = template?.ClosingText ?? LetterTemplate.DefaultClosing;
            if (string.IsNullOrWhiteSpace(text)) return;
            var closing = new LetterParagraph(text, "Times New Roman", Size("closing",32), true, true);
            y += compact ? 6 : 15;
            AddLines(Lines(closing.Text, FaceOf(closing), SizeOf(closing.HalfPoints), ContentWidth), Margin, ContentWidth, 0.5f);
        }

        for (int blockIndex = 0; blockIndex < blocks.Count - 2; blockIndex++)
        {
            var block = blocks[blockIndex + 2];
            if (block.PageBreak)
            {
                if (expectingFooter) throw new InvalidDataException("بيانات الكتاب غير مكتملة.");
                NextPage(); limit = Bottom; afterBreak = true;
                continue;
            }
            if (block.Paragraph is { } p)
            {
                if (needsClosing && p.Text.StartsWith("المرفقات:", StringComparison.Ordinal)) AddClosing();
                if (blockIndex == 2)
                {
                    y += compact ? 7 : 18;
                    needsClosing = true;
                }
                var opening = template?.OpeningText ?? LetterTemplate.DefaultOpening;
                if (blockIndex == 2 && !string.IsNullOrWhiteSpace(opening))
                {
                    var salutation = new LetterParagraph(opening, "Times New Roman", Size("salutation",28), true);
                    AddLines(Lines(salutation.Text, FaceOf(salutation), SizeOf(salutation.HalfPoints), ContentWidth), Margin, ContentWidth, 1);
                    y += 7;
                }
                string? part=expectingFooter?"footer":afterBreak?null:blockIndex switch{0=>"recipient",1=>"subject",2=>"body",_=>!customBook && p.Text.StartsWith("المرفقات:")?"attachments":null};
                bool isBody=part=="body";
                if(part!=null)p=p with{HalfPoints=Size(part,p.HalfPoints),Bold=isBody?(template?.BodyBold??p.Bold):p.Bold};
                float spacing=isBody?template?.BodySpacing switch{"compact"=>0,"wide"=>8,_=>3}:expectingFooter?0:3;
                bool justify=isBody&&(template?.BodyAlignment is null or "justified");
                var face = FaceOf(p);
                var size = SizeOf(p.HalfPoints);
                if (p.FitWritingSpace)
                {
                    using var paint = Paint(face, size);
                    p = p with { Text = GroupLetterPdf.FitFooter(p.Text, ContentWidth, line => Width(line, face, paint)) };
                }
                var ls = Lines(p.Text, face, size, ContentWidth, p.Centered && p.Text.StartsWith("م /", StringComparison.Ordinal), justify, spacing, template?.BodyKashida, body:isBody);
                if (expectingFooter)
                {
                    var footerHeight = ls.Sum(l => l.Height); const float footerBottom = 832;
                    if (signatureEnd is not { } end || footerHeight > footerBottom - Margin) throw new InvalidDataException("الهامش السفلي لا يتسع؛ اختصر النص.");
                    y = footerBottom - footerHeight; limit = footerBottom;
                    if (y < end + 8) throw compact ? new RefundPageFit() : new InvalidDataException("موضع اللجنة يتداخل مع المتن أو الهامش السفلي؛ عدّل موضع اللجنة أو اختصر النص.");
                    expectingFooter = false;
                }
                AddLines(ls, Margin, ContentWidth, isBody ? template?.BodyAlignment switch{"left"=>0,"center"=>0.5f,_=>1} : p.Centered ? 0.5f : 1);
                if (ls.Count > 0 && !(customBook && p.Text == attachmentHeading)) y += 6;
                continue;
            }
            if (block.Table is not { } table) throw new InvalidDataException("بيانات الكتاب غير مكتملة.");
            if (needsClosing && table.ShowBorders && !afterBreak) { AddClosing(); y += compact ? 4 : 18; }
            if(table.TreasuryNames){
                y-=12;
                AddLines(Lines("الأسماء",fonts.For("Times New Roman",true),11,ContentWidth,underline:true),
                    Margin,ContentWidth,1);
                y+=9;
            }
            var count = table.Headers.Count == 0 ? (table.Rows.FirstOrDefault()?.Length ?? 0) : table.Headers.Count;
            var weights = table.ColumnWeights ?? Enumerable.Repeat(1, count).ToArray();
            if (count is <= 0 or > 12 || weights.Length != count || weights.Any(w => w <= 0) || table.Rows.Any(r => r.Length != count) || table.Rows.Count >= 50_000 || table.WidthFraction is <= 0 or > 1)
                throw new InvalidDataException("بيانات الكتاب غير مكتملة.");
            var sum = weights.Sum(); var tableWidth = ContentWidth * (float)table.WidthFraction;
            var widths = weights.Select(w => tableWidth * w / sum).ToArray();
            if (widths.Any(w => w <= 10)) throw new InvalidDataException("لا يتسع أحد الحقول أو جدول المجموعة بوضوح؛ راجع البيانات.");
            var tableRight = table.AlignRight ? PageWidth - Margin : Margin + (ContentWidth + tableWidth) / 2;
            var groupTable = group && afterBreak; var signature = !table.ShowBorders;
            table=table with{HalfPoints=Size(signature?"signatures":"table",table.HalfPoints)};
            if(signature)tableRight+=template?.SignatureHorizontalOffset??0;
            var chosen = !signature && compact ? Math.Min(table.HalfPoints,refundCap!.Value) : table.HalfPoints;

            (List<TextLine>[] Cells, float Height) Layout(IReadOnlyList<string> values, bool bold, int halfPoints)
            {
                if (values.Count != count) throw new InvalidDataException("بيانات الكتاب غير مكتملة.");
                var face = fonts.For(table.Font, bold || table.TreasuryNames); var size = SizeOf(halfPoints);
                bool tight = groupTable || table.TreasuryNames || (compact && !signature);
                float spacing = tight ? 0.5f : (signature ? 1 : 3), padding = tight ? 2 : 6, tallest = 0;
                var cells = new List<TextLine>[count];
                for (int i = 0; i < count; i++)
                {
                    if (signature)
                    {
                        if(values[i].Length==0){cells[i]=[];continue;}
                        var parts = values[i].Split('\n');
                        if (parts.Length != 4) throw new SignatureFit();
                        var single = new List<TextLine>();
                        foreach (var part in parts)
                        {
                            List<TextLine> measured;
                            try { measured = Lines(part, face, size, widths[i] - 8, spacing: spacing); }
                            catch (InvalidDataException) { throw new SignatureFit(); }
                            if (measured.Count != 1) throw new SignatureFit();
                            single.AddRange(measured);
                        }
                        cells[i] = single;
                    }
                    else cells[i] = Lines(values[i], face, size, widths[i] - 8, spacing: spacing);
                    tallest = MathF.Max(tallest, cells[i].Sum(l => l.Height));
                }
                var height = MathF.Max(MathF.Ceiling(halfPoints / 2f * 1.3f) + padding, tallest + padding);
                if (height > Bottom - Margin) throw new InvalidDataException("لا يتسع أحد الحقول أو جدول المجموعة بوضوح؛ راجع البيانات.");
                return (cells, height);
            }
            void DrawRow(IReadOnlyList<string> values, bool bold)
            {
                var (cells, height) = Layout(values, bold, chosen);
                if (y + height > limit) throw new InvalidDataException("لا يتسع أحد الحقول أو جدول المجموعة بوضوح؛ راجع البيانات.");
                var right = tableRight;
                for (int i = 0; i < count; i++)
                {
                    right -= widths[i];
                    var rect = SKRect.Create(right, y, widths[i], height);
                    bool headerCell=table.TreasuryNames && ReferenceEquals(values,table.Headers);
                    if (table.ShowBorders) Add(new BoxDraw(rect, bold, table.TreasuryNames, headerCell));
                    var top = y + (height - cells[i].Sum(l => l.Height)) / 2;
                    var align=table.TreasuryNames && !headerCell && i is 2 or 4 ? 1f : 0.5f;
                    foreach (var line in cells[i]) { Add(new LineDraw(line, SKRect.Create(right + 4, top, widths[i] - 8, line.Height), align, headerCell)); top += line.Height; }
                }
                y += height;
            }

            if (signature)
            {
                if (table.Rows.Count != 1) throw new InvalidDataException("بيانات الكتاب غير مكتملة.");
                if (needsClosing) AddClosing();
                var found = false;
                for (int size = table.HalfPoints; size >= Math.Min(24,table.HalfPoints); size--)
                {
                    try { if (Layout(table.Rows[0], true, size).Height <= 125) { chosen = size; found = true; break; } }
                    catch (SignatureFit) { }
                }
                if (!found) throw new InvalidDataException("أحد أسماء اللجنة أو صفاتها لا يتسع في سطر التوقيع؛ راجع أسماء اللجنة.");
                var signatureStart = compact && signatureOffset==0 ? MathF.Max(610,y+8) : 610f+signatureOffset;
                var signatureHeight = Layout(table.Rows[0], true, chosen).Height;
                if (y + 8 > signatureStart || signatureStart + signatureHeight > Bottom) throw compact ? new RefundPageFit() : new InvalidDataException("موضع اللجنة يتداخل مع المتن أو الهامش السفلي؛ عدّل موضع اللجنة أو اختصر النص.");
                y = signatureStart; limit = Bottom;
                DrawRow(table.Rows[0], true);
                signatureEnd = y; expectingFooter = true;
                continue;
            }
            if (groupTable)
            {
                var found = false;
                for (int size = table.HalfPoints; size >= 14; size--)
                {
                    float needed = 0;
                    if (table.Headers.Count > 0) needed += Layout(table.Headers, true, size).Height;
                    for (int i = 0; i < table.Rows.Count; i++) needed += Layout(table.Rows[i], table.BoldLastRow && i == table.Rows.Count - 1, size).Height;
                    if (y + needed <= limit) { chosen = size; found = true; break; }
                }
                if (!found) throw new InvalidDataException("جدول المجموعة لا يتسع في صفحة واحدة بوضوح؛ راجع أطوال الأسماء وعدد الجهات.");
            }
            if (table.Headers.Count > 0)
            {
                if (y + Layout(table.Headers, true, chosen).Height > limit) NextPage();
                DrawRow(table.Headers, true);
            }
            for (int i = 0; i < table.Rows.Count; i++)
            {
                var bold = table.BoldLastRow && i == table.Rows.Count - 1;
                if (y + Layout(table.Rows[i], bold, chosen).Height > limit)
                {
                    if (groupTable) throw new InvalidDataException("جدول المجموعة لا يتسع في صفحة واحدة بوضوح؛ راجع أطوال الأسماء وعدد الجهات.");
                    NextPage();
                    if (table.Headers.Count > 0) DrawRow(table.Headers, true);
                }
                DrawRow(table.Rows[i], bold);
            }
            y += compact ? 3 : 8;
        }
        if (expectingFooter) throw new InvalidDataException("بيانات الكتاب غير مكتملة.");

        using var logo = SKBitmap.Decode(source.Logo) ?? throw new InvalidDataException("تعذّر فتح شعار الكتاب.");
        using var memory = new MemoryStream();
        using (var pdf = PdfOutput.Create(memory))
        {
            using var stroke = new SKPaint { Color = SKColors.Black, Style = SKPaintStyle.Stroke, StrokeWidth = ReportTableStyle.BorderWidth, IsAntialias = true };
            using var shade = new SKPaint { Color = new SKColor(240, 240, 240), Style = SKPaintStyle.Fill };
            using var underline = new SKPaint { Color = SKColors.Black, Style = SKPaintStyle.Stroke, StrokeWidth = 0.7f, IsAntialias = true };
            using var image = new SKPaint { FilterQuality = SKFilterQuality.High, IsAntialias = true };
            foreach (var operations in pages)
            {
                var canvas = pdf.BeginPage(PageWidth, PageHeight);
                canvas.Clear(SKColors.White);
                foreach (var operation in operations)
                {
                    switch (operation)
                    {
                        case LogoDraw logoDraw: canvas.DrawBitmap(logo, logoDraw.Rect, image); break;
                        case BoxDraw box:
                            if(box.Shaded){
                                shade.Color=box.Header?new SKColor(31,78,120):box.Treasury?new SKColor(221,235,247):new SKColor(240,240,240);
                                canvas.DrawRect(box.Rect,shade);
                            }
                            stroke.StrokeWidth=box.Treasury?0.45f:ReportTableStyle.BorderWidth;
                            canvas.DrawRect(box.Rect,stroke);
                            break;
                        case LineDraw draw:
                        {
                            var line = draw.Line; if (line.Text.Length == 0) break;
                            using var paint = Paint(line.Face, line.Size);
                            if(draw.White)paint.Color=SKColors.White;
                            var baseline = draw.Rect.Top + line.Ascent;
                            var width = Width(line.Text, line.Face, paint);
                            var gaps = line.Justify ? Pieces(line.Text).Count(p => p.SpaceBefore) : 0;
                            if (gaps > 0)
                            {
                                // ضبط الأسطر كما في الآيفون: المسافة الزائدة توزع بين الكلمات.
                                DrawLine(canvas, line.Face, paint, line.Text, draw.Rect.Right, baseline, MathF.Max(0, draw.Rect.Width - width) / gaps);
                                break;
                            }
                            var x = draw.Rect.Left + (draw.Rect.Width - width) * draw.Flush;
                            DrawLine(canvas, line.Face, paint, line.Text, x + width, baseline);
                            if (line.Underline) canvas.DrawLine(x, baseline + 2, x + width, baseline + 2, underline);
                            break;
                        }
                    }
                }
                pdf.EndPage();
            }
            pdf.Close();
        }
        var bytes = memory.ToArray();
        Verify(bytes, pages.Count, required);
        return bytes;
    }

    private sealed class SignatureFit : Exception { }

    /// يقرأ نص الملف الناتج ويتأكد من وجود الحسابات والمبالغ المطلوبة قبل تسليم الكتاب (مثل الآيفون).
    private static string Key(string value) => new string(value.Select(c => c is >= '٠' and <= '٩' ? (char)('0' + c - '٠') : c is >= '۰' and <= '۹' ? (char)('0' + c - '۰') : char.ToUpperInvariant(c))
        .Where(c => char.IsAsciiLetterOrDigit(c)).ToArray());
    private static void Verify(byte[] bytes, int pages, IReadOnlyList<string> required)
    {
        using var document = PdfDocument.Open(bytes);
        if (document.NumberOfPages != pages) throw new InvalidDataException("تعذّر التحقق من صفحات مسودة الكتاب.");
        var text = new System.Text.StringBuilder();
        for (int i = 1; i <= document.NumberOfPages; i++)
        {
            var page = document.GetPage(i);
            if (Math.Abs(page.Width - PageWidth) > 2 || Math.Abs(page.Height - PageHeight) > 2 || page.Letters.Count == 0) throw new InvalidDataException("تعذّر التحقق من صفحات مسودة الكتاب.");
            text.Append(Key(string.Concat(page.Letters.Select(l => l.Value))));
        }
        var all = text.ToString();
        foreach (var value in required)
        {
            var expected = Key(value);
            if (expected.Length == 0 || !all.Contains(expected, StringComparison.Ordinal)) throw new InvalidDataException("تعذّر التحقق من الحسابات أو المبالغ في الكتاب الناتج.");
        }
    }

    // ——— قيم مشتركة بين الكتب (TransferWordGroupDraft في الآيفون) ———

    private static readonly string[] MonthNamesList = ["كانون الثاني", "شباط", "آذار", "نيسان", "أيار", "حزيران", "تموز", "آب", "أيلول", "تشرين الأول", "تشرين الثاني", "كانون الأول"];
    public static string Eastern(string value) => string.Concat(value.Select(c => c is >= '0' and <= '9' ? (char)('٠' + c - '0') : c));
    public static string Grouped(long amount) => amount.ToString("#,0", CultureInfo.InvariantCulture);
    public static string MonthName(int month) => MonthNamesList[month - 1];
    public static string ReferenceText(string number, string date) => $"العدد: {Eastern(number)}\nالتاريخ:{new string('\u00A0', 14)}{date}";
    private static string CommitteeMonthYear(string date,bool namedMonth)
    {
        var parts=date.Split('/',StringSplitOptions.TrimEntries);
        if(parts.Length!=3 || !int.TryParse(TransferPreparation.NormalizeAccount(parts[1]),
            NumberStyles.None,CultureInfo.InvariantCulture,out var month) || month is <1 or >12)return date;
        // يبقى اليوم فارغاً للتوقيع اليدوي حتى عند إدخال تاريخ كامل.
        var label=namedMonth?MonthName(month):parts[1];
        return $" / {label} / {parts[2]}";
    }
    public static string[] SignatureCells(GroupLetterSettings settings, string date)
    {
        string[] roles=["معاون مدير تدقيق","العميد","لواء الشرطة الحقوقي"], jobs=["المصروفات","مدير الحسابات","قائد شرطة محافظة الأنبار"];
        date=settings.Template?.SignatureDate(date)??date;
        var rows=new List<string>();
        var fields=new[]{settings.First,settings.Second,settings.Third};
        for(int i=0;i<fields.Length;i++){
            if(string.IsNullOrWhiteSpace(fields[i]))continue;
            var parts=fields[i].ReplaceLineEndings("\n").Trim().Split('\n',StringSplitOptions.TrimEntries);
            if(parts.Length==1)parts=[roles[i],parts[0],jobs[i]];
            if(parts.Length!=3||parts.Any(string.IsNullOrWhiteSpace))throw new InvalidDataException("أدخل العنوان الوظيفي والاسم والمنصب في ثلاثة أسطر لكل توقيع.");
            // نربط اسم الشهر بصاحب التوقيع الثالث حتى عند إخفاء بقية التواقيع.
            var signatureDate=CommitteeMonthYear(date,namedMonth:i==2);
            rows.Add(string.Join('\n',parts)+"\n"+signatureDate);
        }
        return rows.Count switch{1=>["","",rows[0]],2=>[rows[0],"",rows[1]],3=>rows.ToArray(),_=>throw new InvalidDataException("أدخل توقيعاً واحداً على الأقل في إعدادات كشف البنك، أو في المسودة إذا كان الكتاب مسودة.")};
    }
    /// الكتل الأولى في كل الكتب: الترويسة، العدد والتاريخ، الجهة، الموضوع، المتن.
    public static List<LetterBlock> Opening(GroupLetterSettings settings, string date, string body,string recipient="مصرف الرافدين / فرع الأنبار") =>
    [
        LetterBlock.Of(new LetterParagraph(settings.Header, "Times New Roman", 32, true)),
        LetterBlock.Of(new LetterParagraph(ReferenceText(settings.Number, date), "Times New Roman", 36, true)),
        LetterBlock.Of(new LetterParagraph("إلى / "+(settings.Template?.Recipient??recipient), "Arial", 32, true, true)),
        LetterBlock.Of(new LetterParagraph("م / "+(settings.Template?.Subject??"تحويل مبلغ"), "Arial", 32, true, true)),
        LetterBlock.Of(new LetterParagraph(body, "Times New Roman", 28)),
    ];
    public static LetterBlock Signatures(GroupLetterSettings settings, string date) =>
        LetterBlock.Of(new LetterTable([], [SignatureCells(settings, date)], "Times New Roman", 32, [1, 1, 1], ShowBorders: false));
    public static LetterBlock Footer(GroupLetterSettings settings, bool fitWritingSpace = false) => LetterBlock.Of(new LetterParagraph(settings.Footer, "Times New Roman", 24, true, FitWritingSpace: fitWritingSpace));
    public static LetterBlock Attachment(int count) => LetterBlock.Of(new LetterParagraph($"المرفقات:\nقائمة أسماء عدد ({Eastern(count.ToString(CultureInfo.InvariantCulture))})", "Times New Roman", 24, true));
}
