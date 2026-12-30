using System.Globalization;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using Claunia.PropertyList;
using SkiaSharp;
using SkiaSharp.HarfBuzz;

namespace SalaryDesktop.Core;

public static class ReportTableStyle
{
    public const float BorderWidth = 1;
    // Same palette as the execution and contract tables in Core/Statements.cs.
    public static readonly SKColor Rule = SKColor.Parse("#264B40"), Title = SKColor.Parse("#193C32"),
        Border = SKColor.Parse("#4A6259"), Heading = SKColor.Parse("#E4EEE9"),
        Alternate = SKColor.Parse("#F6F8F7"), Total = SKColor.Parse("#DFEAE4"),
        Ink = SKColor.Parse("#182923"), HeadingInk = SKColor.Parse("#18382D"), TotalInk = SKColor.Parse("#173C2F");
}

public enum ReportColumnKind { Serial, Text, Amount }
public sealed record ReportColumn(string Title, double Width, ReportColumnKind Kind);

/// كشف بالشكل المعتمد في الآيفون: رأس (اسم الجهة) ← شريط أزرق بعنوان الكشف ← رؤوس الأعمدة ← الصفوف ← سطر المجموع.
/// قيم الصفوف نصوص، وعمود المبلغ رقم في Amounts؛ ونص غير فارغ في خانة المبلغ (مثل «غير محتسب») يُعرض بدل الرقم ومبلغه صفر.
public sealed record ReportSheet(string Header, string Title, IReadOnlyList<ReportColumn> Columns, IReadOnlyList<string[]> Rows, IReadOnlyList<decimal> Amounts, bool ShowTotal = true, bool ForcePortrait = false)
{
    public string? StatementDate { get; init; }
    public int SummaryCount { get; init; }
    public bool IsRefundRoster { get; init; }
    public string[] SummaryTitles { get; init; } = [];
    public bool IsDetailHeader(int row) => SummaryCount > 0 && row == SummaryCount;
    public int SerialAt(int row) => SummaryCount > 0 && row > SummaryCount ? row - SummaryCount : row + 1;
    public string Heading(int column, int firstRow = 0) => firstRow < SummaryCount ? SummaryTitles[column] : Columns[column].Title;
    public bool BoldDetailRows { get; init; }
    public bool FitMonthlyTrustRows { get; init; }
    public const string DefaultHeader = "قيادة شرطة محافظة الانبار";
    public decimal Total => Amounts.Sum();
    public int AmountColumn => Columns.ToList().FindIndex(c => c.Kind == ReportColumnKind.Amount);
    public bool HasTotal => ShowTotal && AmountColumn > 0;
    /// A4 بالعرض إذا كان مجموع عرض الأعمدة أكبر مما تتسعه الصفحة بالطول.
    public bool Landscape => !ForcePortrait && Columns.Sum(c => c.Width) > 96;

    public static string Eastern(string text) => string.Concat(text.Select(c => c is >= '0' and <= '9' ? (char)('٠' + c - '0') : c));
    public static string Money(decimal value) => value.ToString("#,0.##", CultureInfo.GetCultureInfo("en-US"));

    /// اسم الجهة من إعدادات نسخة الآيفون (نفس مفتاح reportHeader)، وإلا الافتراضي.
    public static string HeaderFor(BackupSnapshot snapshot)
    {
        if (!snapshot.SettingsPlists.TryGetValue("reportHeader", out var data)) return DefaultHeader;
        try { return AccountingPlist.Parse(data) is NSString text && !string.IsNullOrWhiteSpace(text.Content) ? text.Content.Trim() : DefaultHeader; }
        catch (Exception ex) when (ex is not OutOfMemoryException) { return DefaultHeader; }
    }

    public void Validate()
    {
        if (Columns.Count == 0 || Columns.Count > 40 || Rows.Count > 200_000) throw new InvalidDataException("الكشف فارغ أو أكبر من الحد المدعوم.");
        if (SummaryCount > 0 && (SummaryCount >= Rows.Count - 1 || SummaryTitles.Length != Columns.Count))
            throw new InvalidDataException("راجع صفوف الملخص وعناوين الكشف.");
        if (Rows.Any(r => r.Length != Columns.Count)) throw new InvalidDataException("صفوف الكشف لا تطابق أعمدته.");
        if (AmountColumn >= 0 ? Amounts.Count != Rows.Count : Amounts.Count != 0) throw new InvalidDataException("مبالغ الكشف لا تطابق صفوفه.");
        if (Columns.Count(c => c.Kind == ReportColumnKind.Amount) > 1) throw new InvalidDataException("الكشف يدعم عمود مبلغ واحداً.");
    }

    /// عرض كل عمود بحسب أطول قيمة فيه، مع حد أدنى وأعلى (مثل الآيفون).
    public ReportSheet Fitted()
    {
        var maxAmount = Money(Math.Max(Total, Amounts.Count == 0 ? 0 : Amounts.Max())).Length;
        var columns = Columns.Select((column, c) =>
        {
            var longest = column.Kind switch
            {
                ReportColumnKind.Serial => Rows.Count.ToString(CultureInfo.InvariantCulture).Length,
                ReportColumnKind.Amount => maxAmount,
                _ => Rows.Count == 0 ? 0 : Rows.Max(r => r[c].Length)
            };
            var factor = column.Kind == ReportColumnKind.Text ? 1.08 : 1.3;
            var width = Math.Min(48, Math.Max(Math.Max(column.Title.Length + 2, longest * factor + 3), column.Kind == ReportColumnKind.Serial ? 5 : 8));
            return column with { Width = Math.Round(width) };
        }).ToArray();
        return this with { Columns = columns };
    }

    /// اسم ملف آمن من العنوان.
    public static string FileName(string title) => string.Concat(title.Select(c => Path.GetInvalidFileNameChars().Contains(c) || c is '/' or ':' ? '-' : c)).Trim();
}

/// حفظ ذري: ملف مؤقت في المجلد نفسه ثم استبدال، فلا يبقى ملف ناقص عند الفشل.
public static class ReportFiles
{
    public static void Save(byte[] bytes, string destination, string extension, Action? record = null)
    {
        var target = Path.GetFullPath(destination);
        if (!string.Equals(Path.GetExtension(target), extension, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException($"اختر ملفاً بالامتداد {extension}.");
        var directory = Path.GetDirectoryName(target) ?? throw new InvalidDataException("مجلد الحفظ غير صالح.");
        var temporary = Path.Combine(directory, ".report-" + Guid.NewGuid().ToString("N") + ".tmp");
        try
        {
            using (var file = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536, FileOptions.WriteThrough)) { file.Write(bytes); file.Flush(true); }
            using (var file = File.OpenRead(temporary)) if (!SHA256.HashData(file).AsSpan().SequenceEqual(SHA256.HashData(bytes))) throw new InvalidDataException("تعذّر التحقق من الملف المحفوظ.");
            if (record == null) { File.Move(temporary, target, true); return; }

            // Publish before marking a batch prepared. Keep the previous export
            // beside it only until the application's revision is committed.
            var previous = File.Exists(target) ? temporary + ".previous" : null;
            if (previous != null) File.Replace(temporary, target, previous);
            else File.Move(temporary, target);
            bool MatchesExport(Stream file) => SHA256.HashData(file).AsSpan().SequenceEqual(SHA256.HashData(bytes));
            try
            {
                using var published = File.OpenRead(target);
                if (!MatchesExport(published)) throw new IOException("تغيّر الملف بعد التصدير.");
                record();
            }
            catch (Exception failure)
            {
                try
                {
                    using (var current = File.OpenRead(target))
                        if (!MatchesExport(current)) throw new IOException("تغيّر الملف خارج التطبيق.");
                    if (previous != null) File.Move(previous, target, true);
                    else File.Delete(target);
                }
                catch (Exception rollback)
                {
                    throw new IOException("تعذّر تسجيل التصدير والتراجع عن الملف. راجع " + target +
                        (previous == null ? "" : " والملف السابق " + previous), new AggregateException(failure, rollback));
                }
                throw;
            }
            if (previous != null)
                try { File.Delete(previous); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
        finally { try { File.Delete(temporary); } catch (IOException) { } catch (UnauthorizedAccessException) { } }
    }
}

/// ملفات Excel بالتنسيق المعتمد (اتجاه من اليمين، ألوان، حدود، دمج، معادلة المجموع).
public static class XlsxReport
{
    internal static string Letter(int index)
    {
        var n = index + 1; var s = "";
        while (n > 0) { var r = (n - 1) % 26; s = (char)('A' + r) + s; n = (n - 1) / 26; }
        return s;
    }
    internal static string Esc(string text) => new string(text.Where(c => c is '\n' or '\t' || c >= ' ').ToArray())
        .Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;");
    internal static string Text(string reference, string text, int style) =>
        $"<c r=\"{reference}\" s=\"{style}\" t=\"inlineStr\"><is><t xml:space=\"preserve\">{Esc(text)}</t></is></c>";
    internal static string Number(decimal value) => value.ToString(value == decimal.Truncate(value) ? "0" : "0.############", CultureInfo.InvariantCulture);

    public static byte[] Generate(ReportSheet sheet) => Package([("الكشف", Worksheet(sheet))], sheet.SummaryCount > 0 ? RefundStyles : Styles, sheet.SummaryCount > 0 ? "$1:$2" : "$1:$3");
    public static byte[] Generate(IReadOnlyList<(string Name, ReportSheet Sheet)> sheets) => Package(sheets.Select(s => (s.Name, Worksheet(s.Sheet))).ToArray(),
        sheets.All(s => s.Sheet.FitMonthlyTrustRows) ? Styles.Replace("wrapText=\"1\"", "shrinkToFit=\"1\"") : Styles, "$1:$3");

    internal static string Worksheet(ReportSheet sheet)
    {
        sheet.Validate();
        var last = Letter(sheet.Columns.Count - 1);
        var rows = new StringBuilder();
        rows.Append("<row r=\"1\" ht=\"24\" customHeight=\"1\">").Append(Text("A1", sheet.Header, 1)).Append("</row>");
        var title = sheet.StatementDate == null ? sheet.Title : sheet.Title + "   ·   " + sheet.StatementDate;
        var titleHeight = sheet.IsRefundRoster ? Math.Min(409, 30 * Math.Max(1, (int)Math.Ceiling(title.Length / 65d))) : 30;
        rows.Append($"<row r=\"2\" ht=\"{titleHeight}\" customHeight=\"1\">").Append(Text("A2", title, 2));
        for (int c = 1; c < sheet.Columns.Count; c++) rows.Append($"<c r=\"{Letter(c)}2\" s=\"2\"/>");
        rows.Append("</row><row r=\"3\" ht=\"22\" customHeight=\"1\">");
        for (int c = 0; c < sheet.Columns.Count; c++) rows.Append(Text($"{Letter(c)}3", sheet.Heading(c), 3));
        rows.Append("</row>");
        for (int i = 0; i < sheet.Rows.Count; i++)
        {
            // نترك صفاً فارغاً خارج حدود الجدولين.
            var r = i + 4 + (sheet.SummaryCount > 0 && i >= sheet.SummaryCount ? 1 : 0);
            // في كشف الجهة العمودي تلتف الأسماء والإضبارات الطويلة داخل خلايا Excel.
            var lines = sheet.ForcePortrait && !sheet.FitMonthlyTrustRows ? sheet.Columns.Select((column, c) => column.Kind == ReportColumnKind.Text
                ? Math.Max(1, (int)Math.Ceiling(sheet.Rows[i][c].Length / Math.Max(1d, column.Width - 3))) : 1).Max() : 1;
            var height = sheet.ForcePortrait ? Math.Min(409, Math.Max(24, lines * 16 + 6)) : 20;
            rows.Append($"<row r=\"{r}\" ht=\"{height}\" customHeight=\"1\">");
            for (int c = 0; c < sheet.Columns.Count; c++)
            {
                var reference = $"{Letter(c)}{r}";
                if (sheet.IsDetailHeader(i)) { rows.Append(Text(reference, sheet.Columns[c].Title, 3)); continue; }
                rows.Append(sheet.Columns[c].Kind switch
                {
                    ReportColumnKind.Serial => $"<c r=\"{reference}\" s=\"5\"><v>{sheet.SerialAt(i)}</v></c>",
                    ReportColumnKind.Amount => sheet.Rows[i][c].Length > 0 ? Text(reference, sheet.Rows[i][c], 4) : $"<c r=\"{reference}\" s=\"6\"><v>{Number(sheet.Amounts[i])}</v></c>",
                    _ => Text(reference, sheet.Rows[i][c], sheet.BoldDetailRows ? 11 : sheet.ForcePortrait ? (ReportPdf.IsNameColumn(sheet.Columns[c]) ? 11 : 10) : 4)
                });
            }
            rows.Append("</row>");
        }
        var totalRow = sheet.Rows.Count + 4 + (sheet.SummaryCount > 0 ? 1 : 0); var amount = sheet.AmountColumn;
        var merges = new List<string> { $"A1:{last}1", $"A2:{last}2" };
        if (sheet.HasTotal)
        {
            rows.Append($"<row r=\"{totalRow}\" ht=\"22\" customHeight=\"1\">");
            for (int c = 0; c < sheet.Columns.Count; c++)
            {
                var reference = $"{Letter(c)}{totalRow}";
                if (c == 0) rows.Append(Text(reference, "المجموع", 7));
                else if (c == amount)
                {
                    var col = Letter(amount); var firstDetail = sheet.SummaryCount > 0 ? sheet.SummaryCount + 6 : 4;
                    var formula = sheet.Rows.Count == 0 ? "0" : $"SUM({col}{firstDetail}:{col}{totalRow - 1})";
                    rows.Append($"<c r=\"{reference}\" s=\"8\"><f>{formula}</f><v>{Number(sheet.Total)}</v></c>");
                }
                else rows.Append($"<c r=\"{reference}\" s=\"{(c < amount ? 7 : 9)}\"/>");
            }
            rows.Append("</row>");
            if (amount > 1) merges.Add($"A{totalRow}:{Letter(amount - 1)}{totalRow}");
        }
        var cols = string.Concat(sheet.Columns.Select((c, i) => $"<col min=\"{i + 1}\" max=\"{i + 1}\" width=\"{c.Width.ToString(CultureInfo.InvariantCulture)}\" customWidth=\"1\"/>"));
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
            "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">" +
            "<sheetPr><pageSetUpPr fitToPage=\"1\"/></sheetPr>" +
            "<sheetViews><sheetView rightToLeft=\"true\" " + (sheet.SummaryCount > 0 ? "showGridLines=\"0\" " : "") + "workbookViewId=\"0\"><pane ySplit=\"3\" topLeftCell=\"A4\" activePane=\"bottomLeft\" state=\"frozen\"/><selection pane=\"bottomLeft\" activeCell=\"A4\" sqref=\"A4\"/></sheetView></sheetViews>" +
            "<sheetFormatPr defaultRowHeight=\"20\"/>" + $"<cols>{cols}</cols><sheetData>{rows}</sheetData>" +
            $"<mergeCells count=\"{merges.Count}\">{string.Concat(merges.Select(m => $"<mergeCell ref=\"{m}\"/>"))}</mergeCells>" +
            "<printOptions horizontalCentered=\"1\"/><pageMargins left=\"0.4\" right=\"0.4\" top=\"0.5\" bottom=\"0.5\" header=\"0.3\" footer=\"0.3\"/>" +
            $"<pageSetup paperSize=\"9\" orientation=\"{(sheet.Landscape ? "landscape" : "portrait")}\" fitToWidth=\"1\" fitToHeight=\"{(sheet.IsRefundRoster ? 1 : 0)}\"/></worksheet>";
    }

    internal static byte[] Package(IReadOnlyList<(string Name, string Xml)> sheets, string styles, string? printTitles)
    {
        if (sheets.Count == 0) throw new InvalidDataException("لا توجد أوراق للتصدير.");
        var names = sheets.Select(s => SheetName(s.Name)).ToArray();
        for (int i = 0; i < names.Length; i++) for (int j = 0; j < i; j++) if (string.Equals(names[i], names[j], StringComparison.OrdinalIgnoreCase)) names[i] = SheetName(names[i][..Math.Min(names[i].Length, 27)] + " " + (i + 1));
        var overrides = string.Concat(sheets.Select((_, i) => $"<Override PartName=\"/xl/worksheets/sheet{i + 1}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"));
        var types = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
            "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
            "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" + overrides +
            "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>";
        var defined = printTitles is null ? "" : "<definedNames>" + string.Concat(names.Select((n, i) => $"<definedName name=\"_xlnm.Print_Titles\" localSheetId=\"{i}\">'{Esc(n.Replace("'", "''"))}'!{printTitles}</definedName>")) + "</definedNames>";
        var book = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><bookViews><workbookView/></bookViews><sheets>" +
            string.Concat(names.Select((n, i) => $"<sheet name=\"{Esc(n)}\" sheetId=\"{i + 1}\" r:id=\"rId{i + 1}\"/>")) + "</sheets>" + defined + "</workbook>";
        var rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
            string.Concat(sheets.Select((_, i) => $"<Relationship Id=\"rId{i + 1}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet{i + 1}.xml\"/>")) +
            $"<Relationship Id=\"rId{sheets.Count + 1}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>";
        const string rootRels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>";
        using var output = new MemoryStream();
        using (var zip = new ZipArchive(output, ZipArchiveMode.Create, true))
        {
            void Add(string path, string text) { var entry = zip.CreateEntry(path, CompressionLevel.Optimal); using var stream = entry.Open(); stream.Write(new UTF8Encoding(false).GetBytes(text)); }
            Add("[Content_Types].xml", types); Add("_rels/.rels", rootRels); Add("xl/workbook.xml", book); Add("xl/_rels/workbook.xml.rels", rels); Add("xl/styles.xml", styles);
            for (int i = 0; i < sheets.Count; i++) Add($"xl/worksheets/sheet{i + 1}.xml", sheets[i].Xml);
        }
        return output.ToArray();
    }

    /// اسم الورقة: حتى 31 حرفاً بلا الرموز الممنوعة في Excel.
    internal static string SheetName(string name)
    {
        var clean = new string(name.Where(c => c is not ('/' or '\\' or '?' or '*' or '[' or ']' or ':')).ToArray()).Trim().Trim('\'');
        if (clean.Length == 0) clean = "الكشف";
        return clean.Length > 31 ? clean[..31] : clean;
    }

    internal const string Styles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
        "<numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"#,##0\"/></numFmts>" +
        "<fonts count=\"5\"><font><sz val=\"11\"/><name val=\"Arial\"/></font><font><b/><sz val=\"14\"/><name val=\"Arial\"/></font><font><b/><sz val=\"15\"/><color rgb=\"FFFFFFFF\"/><name val=\"Arial\"/></font><font><b/><sz val=\"11\"/><name val=\"Arial\"/></font><font><b/><sz val=\"12\"/><name val=\"Arial\"/></font></fonts>" +
        "<fills count=\"4\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FF193C32\"/><bgColor indexed=\"64\"/></patternFill></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFE4EEE9\"/><bgColor indexed=\"64\"/></patternFill></fill></fills>" +
        "<borders count=\"2\"><border><left/><right/><top/><bottom/><diagonal/></border><border><left style=\"thin\"><color rgb=\"FF4A6259\"/></left><right style=\"thin\"><color rgb=\"FF4A6259\"/></right><top style=\"thin\"><color rgb=\"FF4A6259\"/></top><bottom style=\"thin\"><color rgb=\"FF4A6259\"/></bottom><diagonal/></border></borders>" +
        "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"12\">" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>" +
        "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"2\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"3\" fillId=\"3\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"3\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"164\" fontId=\"4\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"3\" fillId=\"3\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"164\" fontId=\"4\" fillId=\"3\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"3\" borderId=\"1\" xfId=\"0\" applyFill=\"1\" applyBorder=\"1\"/>" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" readingOrder=\"2\" wrapText=\"1\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"3\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" readingOrder=\"2\" wrapText=\"1\"/></xf>" +
        "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>";
    private const string RefundStyles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
        "<numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"#,##0\"/></numFmts>" +
        "<fonts count=\"5\"><font><sz val=\"11\"/><name val=\"Arial\"/></font><font><b/><sz val=\"10\"/><name val=\"Arial\"/></font><font><b/><sz val=\"15\"/><color rgb=\"FF193C32\"/><name val=\"Arial\"/></font><font><b/><sz val=\"11\"/><name val=\"Arial\"/></font><font><b/><sz val=\"12\"/><name val=\"Arial\"/></font></fonts>" +
        "<fills count=\"4\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFDFEAE4\"/><bgColor indexed=\"64\"/></patternFill></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFE4EEE9\"/><bgColor indexed=\"64\"/></patternFill></fill></fills>" +
        "<borders count=\"3\"><border><left/><right/><top/><bottom/><diagonal/></border><border><left style=\"thin\"><color rgb=\"FF4A6259\"/></left><right style=\"thin\"><color rgb=\"FF4A6259\"/></right><top style=\"thin\"><color rgb=\"FF4A6259\"/></top><bottom style=\"thin\"><color rgb=\"FF4A6259\"/></bottom><diagonal/></border><border><left/><right/><top/><bottom style=\"medium\"><color rgb=\"FF264B40\"/></bottom><diagonal/></border></borders>" +
        "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"12\">" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>" +
        "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"2\" applyBorder=\"1\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" readingOrder=\"2\" wrapText=\"1\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"3\" fillId=\"3\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"3\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"164\" fontId=\"4\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"3\" fillId=\"2\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"164\" fontId=\"4\" fillId=\"2\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"2\" borderId=\"1\" xfId=\"0\" applyFill=\"1\" applyBorder=\"1\"/>" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" readingOrder=\"2\" wrapText=\"1\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"3\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" readingOrder=\"2\" wrapText=\"1\"/></xf>" +
        "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>";
}

/// خطوط الكشوف وشعار العلامة المائية (من ويندوز ومجلد البرنامج).
public sealed record ReportAssets(byte[] Regular, byte[] Bold, byte[]? Watermark)
{
    public static ReportAssets Load(string? watermarkPath)
    {
        var fonts = Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
        var regular = Path.Combine(fonts, "arial.ttf"); var bold = Path.Combine(fonts, "arialbd.ttf");
        if (!File.Exists(regular)) throw new InvalidDataException("خط Arial غير موجود في ويندوز؛ لا يمكن إنشاء الكشف بالخط المعتمد.");
        var regularBytes = File.ReadAllBytes(regular);
        return new(regularBytes, File.Exists(bold) ? File.ReadAllBytes(bold) : regularBytes,
            watermarkPath is not null && File.Exists(watermarkPath) ? File.ReadAllBytes(watermarkPath) : null);
    }
}

/// رسم الكشوف PDF بخط Arial، مع شعار الوزارة علامة مائية وتذييل في كل صفحة.
public sealed class ReportCanvas : IDisposable
{
    public const string Footer = "( قيادة شرطة محافظة الانبار - قسم الحسابات )";
    private readonly SKData regularData, boldData; private readonly SKTypeface regular, bold; private readonly SKShaper regularShaper, boldShaper;
    private readonly SKBitmap? watermark;
    private readonly MemoryStream output = new(); private readonly SKDocument document;
    private readonly DateTime stamp;
    public SKCanvas Canvas { get; private set; } = null!;
    public float PageWidth { get; private set; }
    public float PageHeight { get; private set; }

    public ReportCanvas(ReportAssets assets, DateTime stamp)
    {
        regularData = SKData.CreateCopy(assets.Regular); boldData = SKData.CreateCopy(assets.Bold);
        regular = SKTypeface.FromData(regularData) ?? throw new InvalidDataException("تعذّر فتح خط Arial.");
        bold = SKTypeface.FromData(boldData) ?? regular;
        regularShaper = new SKShaper(regular); boldShaper = new SKShaper(bold);
        if (assets.Watermark is { } logo) watermark = SKBitmap.Decode(logo);
        document = PdfOutput.Create(output);
        this.stamp = stamp;
    }

    public SKPaint Paint(float size, bool isBold, SKColor? color = null) =>
        new() { Typeface = isBold ? bold : regular, TextSize = size, IsAntialias = true, Color = color ?? SKColors.Black };
    private SKShaper Shaper(SKPaint paint) => paint.Typeface == bold ? boldShaper : regularShaper;

    public void BeginPage(bool landscape)
    {
        PageWidth = landscape ? 842 : 595; PageHeight = landscape ? 595 : 842;
        Canvas = document.BeginPage(PageWidth, PageHeight); Canvas.Clear(SKColors.White);
        if (watermark is not null)
        {
            var side = Math.Min(PageWidth, PageHeight) * 0.62f; var aspect = (float)watermark.Height / Math.Max(1, watermark.Width);
            var rect = SKRect.Create(PageWidth / 2 - side / 2, PageHeight / 2 - side * aspect / 2, side, side * aspect);
            using var paint = new SKPaint { Color = SKColors.White.WithAlpha(26), FilterQuality = SKFilterQuality.High, IsAntialias = true };
            Canvas.DrawBitmap(watermark, rect, paint);
        }
    }

    /// التذييل: يميناً اسم القسم، وفي الوسط رقم الصفحة، ويساراً تاريخ ووقت التصدير (مثل كشوف الآيفون).
    public void EndPage(int page, int total)
    {
        float margin = 28, lineY = PageHeight - 26, baseline = PageHeight - 13;
        using var line = new SKPaint { Color = new SKColor(158, 158, 158), StrokeWidth = .5f, IsAntialias = true };
        Canvas.DrawLine(margin, lineY, PageWidth - margin, lineY, line);
        using var footerPaint = Paint(8.5f, true, new SKColor(64, 64, 64)); using var small = Paint(8.5f, false, new SKColor(64, 64, 64));
        var third = (PageWidth - margin * 2) / 3;
        Text(footerPaint, Footer, PageWidth - margin - third * 1.4f, PageWidth - margin, baseline, Align.Right);
        Text(small, $"صفحة {ReportSheet.Eastern(page.ToString(CultureInfo.InvariantCulture))} من {ReportSheet.Eastern(total.ToString(CultureInfo.InvariantCulture))}", PageWidth / 2 - third / 2, PageWidth / 2 + third / 2, baseline, Align.Center);
        var time = ReportSheet.Eastern(stamp.ToString("yyyy/MM/dd   h:mm", CultureInfo.InvariantCulture)) + (stamp.Hour < 12 ? " ص" : " م");
        Text(small, time, margin, margin + third, baseline, Align.Left);
        document.EndPage();
    }

    public void EndPage()=>document.EndPage();

    public enum Align { Right, Center, Left }

    public float Width(SKPaint paint, string text) => ReconciliationPdf.Width(Clean(text), Shaper(paint), paint);
    public List<string> Lines(SKPaint paint, string text, float width) => ReconciliationPdf.Wrap(Clean(text), Shaper(paint), paint, width);
    private static string Clean(string text) => new string(text.Where(c => c >= ' ' && c != '‏' && c != '‎').ToArray()).Trim();

    /// نص داخل مساحة؛ يصغر الخط قليلاً ثم يُختصر بـ "…" بدل أن يتجاوز الخلية (الأرقام لا تُختصر).
    public void Text(SKPaint paint, string text, float left, float right, float baseline, Align align, bool shrinkOnly = false, bool fitCell = false)
    {
        text = Clean(text); if (text.Length == 0) return;
        var shaper = Shaper(paint); var size = paint.TextSize; var room = right - left - 8;
        while (ReconciliationPdf.Width(text, shaper, paint) > room && paint.TextSize > Math.Max(6.5f, size - 2.5f)) paint.TextSize -= .5f;
        if (!fitCell && !shrinkOnly && ReconciliationPdf.Width(text, shaper, paint) > room)
        {
            var runes = text.EnumerateRunes().ToList();
            while (runes.Count > 1 && ReconciliationPdf.Width(string.Concat(runes) + "…", shaper, paint) > room) runes.RemoveAt(runes.Count - 1);
            text = string.Concat(runes).TrimEnd() + "…";
        }
        var width = ReconciliationPdf.Width(text, shaper, paint);
        if (fitCell && width > room && room > 0)
        {
            // نطبّق التحجيم على النص المشكّل كاملاً، بما في ذلك الأرقام والاتجاهات المختلطة.
            paint.TextSize *= (room - 0.5f) / width;
            width = ReconciliationPdf.Width(text, shaper, paint);
        }
        var edge = align switch { Align.Right => right - 4, Align.Left => left + 4 + width, _ => left + (right - left + width) / 2 };
        ReconciliationPdf.DrawRight(Canvas, shaper, paint, text, edge, baseline);
        paint.TextSize = size;
    }

    public void Fill(SKRect rect, SKColor color) { using var paint = new SKPaint { Color = color, Style = SKPaintStyle.Fill }; Canvas.DrawRect(rect, paint); }
    public void Stroke(SKRect rect, SKColor color, float width) { using var paint = new SKPaint { Color = color, Style = SKPaintStyle.Stroke, StrokeWidth = width, IsAntialias = true }; Canvas.DrawRect(rect, paint); }

    public byte[] Finish()
    {
        document.Close();
        var bytes = output.ToArray();
        if (bytes.Length < 5 || !bytes.AsSpan(0, 5).SequenceEqual("%PDF-"u8)) throw new InvalidDataException("تعذّر إنشاء ملف PDF.");
        return bytes;
    }

    public void Dispose()
    {
        document.Dispose(); output.Dispose(); regularShaper.Dispose(); boldShaper.Dispose();
        if (!ReferenceEquals(bold, regular)) bold.Dispose(); regular.Dispose(); regularData.Dispose(); boldData.Dispose(); watermark?.Dispose();
    }
}

/// الكشف المعتمد PDF: A4 بالطول أو بالعرض بحسب عرض الأعمدة، يتكرر العنوان ورؤوس الأعمدة في كل صفحة، والمجموع في آخر صفحة.
/// وضوح الأسماء (طلب المالك): عمود الاسم بخط Arial عريض 11.5 وبقية النصوص عادي 10.5، صف لا يقل عن 24 نقطة مع تظليل متناوب،
/// والنص الطويل ينزل إلى سطر آخر بدل أن يصغر خطه أو يُختصر.
public static class ReportPdf
{
    private static readonly SKColor Dark = new(31, 79, 120), Light = new(222, 235, 247), Line = new(155, 184, 212), Zebra = new(243, 247, 251);
    private const float RefundGap = 12;
    private const float Margin = 28, MinRow = 24, TitleHeight = 30, ColumnsHeight = 24, NameSize = 11.5f, TextSize = 10.5f;

    /// عمود الاسم يُبرز (الاسم، الاسم الكامل، اسم المنتسب…).
    public static bool IsNameColumn(ReportColumn column) => column.Kind == ReportColumnKind.Text && (column.Title.Contains("الاسم", StringComparison.Ordinal) || column.Title.StartsWith("اسم", StringComparison.Ordinal));

    private static bool UseNameFont(ReportSheet sheet, ReportColumn column) =>
        sheet.BoldDetailRows || IsNameColumn(column) || (sheet.FitMonthlyTrustRows && column.Title is "الرتبة" or "Rank" or "Full name");

    private const float DateWidth = 94, TitleLineStep = 22;
    private static float TitleBlockHeight(int lines) => TitleHeight + (lines - 1) * TitleLineStep;
    private sealed record Layout(ReportSheet Sheet, float[] Widths, float[] Xs, List<string>[][] Cells, float[] Heights, List<(int First, int End)> Pages, float DetailSize, List<string> TitleLines);

    public static byte[] Generate(IReadOnlyList<ReportSheet> sheets, ReportAssets assets, DateTime stamp)
    {
        if (sheets.Count == 0) throw new InvalidDataException("لا يوجد كشف للتصدير.");
        foreach (var sheet in sheets) sheet.Validate();
        using var canvas = new ReportCanvas(assets, stamp);
        var layouts = sheets.Select(s => Prepare(canvas, s)).ToArray();
        var total = layouts.Sum(l => l.Pages.Count); var page = 0;
        foreach (var layout in layouts)
            for (int p = 0; p < layout.Pages.Count; p++) { canvas.BeginPage(layout.Sheet.Landscape); Render(canvas, layout, p); canvas.EndPage(++page, total); }
        return canvas.Finish();
    }

    private static Layout Prepare(ReportCanvas canvas, ReportSheet sheet, float detailSize = NameSize)
    {
        bool compact = sheet.StatementDate != null;
        float side = compact ? 37 : Margin;
        float width = sheet.Landscape ? 842 : 595, height = sheet.Landscape ? 595 : 842, tableWidth = width - side * 2;
        var widths = Widths(canvas, sheet, tableWidth);
        var xs = new float[widths.Length]; var x = width - side;
        for (int i = 0; i < widths.Length; i++) { x -= widths[i]; xs[i] = x; }
        using var name = canvas.Paint(detailSize, true); using var text = canvas.Paint(TextSize, false);
        var cells = sheet.Rows.Select(row => row.Select((value, c) => sheet.Columns[c].Kind switch
        {
            // يبقى الآيبان في سطر واحد، ويضبط الرسم حجمه داخل الخلية.
            ReportColumnKind.Text when sheet.FitMonthlyTrustRows || (sheet.IsRefundRoster && c == 3) => [value],
            ReportColumnKind.Text => canvas.Lines(UseNameFont(sheet, sheet.Columns[c]) ? name : text, value, widths[c] - 8),
            ReportColumnKind.Amount when value.Length > 0 => canvas.Lines(text, value, widths[c] - 8),
            _ => [value],
        }).ToArray()).ToArray();
        var spacing = Math.Max(name.FontSpacing, text.FontSpacing);
        var textHeights = cells.Select(row => MathF.Ceiling(row.Max(l => l.Count) * spacing)).ToArray();
        var heights = textHeights.Select(h => compact ? Math.Max(20, h + 4) : Math.Max(MinRow, h + 8)).ToArray();
        if (sheet.SummaryCount > 0) heights[sheet.SummaryCount] = ColumnsHeight + RefundGap;
        // توزيع الصفوف على الصفحات بارتفاعاتها الفعلية، مع ترك مكان سطر المجموع في الصفحة الأخيرة.
        List<string> titleLines = [sheet.Title];
        if (sheet.IsRefundRoster) {
            using var title = canvas.Paint(18, true);
            titleLines = canvas.Lines(title, sheet.Title, tableWidth - DateWidth - 8);
        }
        var tableTop = (compact ? 34 : Margin) + 24 + TitleBlockHeight(titleLines.Count) + ColumnsHeight; var bottom = height - (compact ? 49 : Margin + 18); var room = bottom - tableTop;
        if (sheet.IsRefundRoster && heights.Sum() + ColumnsHeight > room)
        {
            // نضغط الفراغات أولاً، ثم نعيد قياس الأسماء عند الحاجة فقط.
            for (int i = 0; i < heights.Length; i++)
                if (!sheet.IsDetailHeader(i)) heights[i] = Math.Max(16, textHeights[i] + 2);
            if (detailSize > 10 && heights.Sum() + ColumnsHeight > room)
                return Prepare(canvas, sheet, 10);
        }
        if (sheet.FitMonthlyTrustRows)
        {
            var available = room - (sheet.HasTotal ? ColumnsHeight : 0);
            for (int reduction = 1; reduction <= 9 && heights.Sum() > available; reduction++)
                heights = textHeights.Select(h => Math.Max(MinRow - reduction, h + Math.Max(1, 8 - reduction))).ToArray();
        }
        if (heights.Any(h => h > room - ColumnsHeight)) throw new InvalidDataException("أحد صفوف الكشف أطول من صفحة كاملة؛ صدّر Excel.");
        var pages = new List<(int First, int End)>(); var first = 0; float used = 0;
        for (int i = 0; i < heights.Length; i++)
        {
            var reserve = sheet.IsDetailHeader(i) ? heights[i+1] + (i+2 == heights.Length && sheet.HasTotal ? ColumnsHeight : 0) : 0;
            if (used + heights[i] + reserve > room) {
                pages.Add((first, i)); first = i; used = 0;
                if (sheet.IsDetailHeader(i)) continue;
            }
            used += heights[i];
        }
        if (sheet.HasTotal && used + ColumnsHeight > room && heights.Length > 0)
        {
            // في كشف الأمانات الشهري يبقى آخر قيد مع المجموع.
            var split = heights.Length - 1;
            pages.Add((first, split));
            first = split;
        }
        pages.Add((first, heights.Length));
        return new Layout(sheet, widths, xs, cells, heights, pages, detailSize, titleLines);
    }

    private static float[] MonthlyWidths(ReportCanvas canvas, ReportSheet sheet, float tableWidth)
    {
        using var heading = canvas.Paint(11, true);
        using var serial = canvas.Paint(10.5f, true);
        using var amount = canvas.Paint(11, true);
        using var name = canvas.Paint(NameSize, true);
        using var text = canvas.Paint(TextSize, false);
        float Width(string value, SKPaint font) => MathF.Ceiling(canvas.Width(font, value)) + 9;
        var widths = sheet.Columns.Select(c => Width(c.Title, heading)).ToArray();
        var typical = widths.ToArray(); var longest = widths.ToArray();
        var textColumns = new List<int>();
        for (int c = 0; c < widths.Length; c++)
        {
            switch (sheet.Columns[c].Kind)
            {
                case ReportColumnKind.Serial:
                    widths[c] = Math.Max(widths[c], Width(Math.Max(sheet.Rows.Count, 1).ToString(CultureInfo.InvariantCulture), serial));
                    break;
                case ReportColumnKind.Amount:
                    widths[c] = Math.Max(widths[c], Math.Max(Width(ReportSheet.Money(sheet.Amounts.DefaultIfEmpty().Max()), amount),
                        Width(ReportSheet.Money(sheet.Total), name)));
                    break;
                case ReportColumnKind.Text:
                    textColumns.Add(c);
                    var font = UseNameFont(sheet, sheet.Columns[c]) ? name : text;
                    var measured = new Dictionary<string, float>();
                    var samples = sheet.Rows.Select(row => {
                        if (!measured.TryGetValue(row[c], out var sample)) measured[row[c]] = sample = Width(row[c], font);
                        return sample;
                    }).Order().ToArray();
                    if (samples.Length > 0)
                    {
                        typical[c] = Math.Max(widths[c], samples[(samples.Length - 1) * 9 / 10]);
                        longest[c] = Math.Max(widths[c], samples[^1]);
                    }
                    break;
            }
        }
        float remaining = tableWidth - widths.Sum();
        if (remaining < 0) throw new InvalidDataException("لا تتسع عناوين الكشف ومبالغه داخل الصفحة العمودية.");
        foreach (var target in new[] { typical, longest })
        {
            var need = textColumns.Sum(c => Math.Max(0, target[c] - widths[c]));
            if (need <= 0) continue;
            float fraction = Math.Min(1, remaining / need);
            foreach (int c in textColumns) widths[c] += Math.Max(0, target[c] - widths[c]) * fraction;
            remaining = Math.Max(0, remaining - need);
        }
        if (textColumns.Count > 0) widths[textColumns.MaxBy(c => sheet.Columns[c].Width)] += remaining;
        return widths;
    }

    /// التسلسل والمبالغ (ومنها المجموع) تظهر كاملة؛ والباقي يوزّع على أعمدة النص بنسبتها.
    private static float[] Widths(ReportCanvas canvas, ReportSheet sheet, float tableWidth)
    {
        if (sheet.FitMonthlyTrustRows) return MonthlyWidths(canvas, sheet, tableWidth);
        var sum = sheet.Columns.Sum(c => c.Width);
        var widths = sheet.Columns.Select(c => (float)(c.Width / sum) * tableWidth).ToArray();
        var fixedColumns = new HashSet<int>();
        using var serial = canvas.Paint(10.5f, true); using var amount = canvas.Paint(11, true); using var head = canvas.Paint(11, true);
        for (int c = 0; c < sheet.Columns.Count; c++)
        {
            float need = sheet.Columns[c].Kind switch
            {
                ReportColumnKind.Serial => Math.Max(canvas.Width(serial, Math.Max(sheet.Rows.Count, 1).ToString(CultureInfo.InvariantCulture)), canvas.Width(head, sheet.Columns[c].Title)) + 14,
                ReportColumnKind.Amount => Math.Max(Math.Max(canvas.Width(amount, ReportSheet.Money(Math.Max(Math.Abs(sheet.Total), sheet.Amounts.Count == 0 ? 0 : sheet.Amounts.Max(a => Math.Abs(a))))), canvas.Width(amount, ReportSheet.Money(sheet.Total))), canvas.Width(head, sheet.Columns[c].Title)) + 16,
                _ => 0
            };
            if (need > widths[c]) { widths[c] = need; fixedColumns.Add(c); }
        }
        // عند اتساع عمود المبالغ نأخذ المساحة من الأسماء دون تضييق الآيبان.
        if (sheet.IsRefundRoster) fixedColumns.Add(3);
        var excess = widths.Sum() - tableWidth;
        var flexible = Enumerable.Range(0, widths.Length).Where(i => !fixedColumns.Contains(i) && sheet.Columns[i].Kind == ReportColumnKind.Text).ToArray();
        var flexibleTotal = flexible.Sum(i => widths[i]);
        if (excess > 0 && flexibleTotal > excess) foreach (var i in flexible) widths[i] -= excess * widths[i] / flexibleTotal;
        if (sheet.ForcePortrait && (widths.Any(w => w <= 8) || widths.Sum() > tableWidth + 0.5f))
            throw new InvalidDataException("تعذّر احتواء الأرقام في الصفحة العمودية؛ صدّر Excel.");
        return widths;
    }

    private static void Render(ReportCanvas canvas, Layout layout, int page)
    {
        var sheet = layout.Sheet; var widths = layout.Widths; var xs = layout.Xs;
        bool compact = sheet.StatementDate != null;
        float side = compact ? 37 : Margin;
        var width = canvas.PageWidth; var tableWidth = width - side * 2; var headerTop = compact ? 34 : Margin;
        var line = compact ? ReportTableStyle.Border : Line;
        var light = compact ? ReportTableStyle.Heading : Light;
        var zebra = compact ? ReportTableStyle.Alternate : Zebra;
        var ink = compact ? ReportTableStyle.Ink : SKColors.Black;
        SKRect Cell(int c, float y, float h) => SKRect.Create(xs[c], y, widths[c], h);

        using var header = canvas.Paint(compact ? 10 : 14, true, ink);
        using var titlePaint = canvas.Paint(compact ? 18 : 14, true, compact ? ReportTableStyle.Title : SKColors.White);
        using var head = canvas.Paint(11, true, compact ? ReportTableStyle.HeadingInk : SKColors.Black);
        using var text = canvas.Paint(TextSize, false); using var name = canvas.Paint(layout.DetailSize, true, ink);
        using var serial = canvas.Paint(10.5f, true, ink); using var amount = canvas.Paint(11, true, ink);
        using var totalPaint = canvas.Paint(11.5f, true, compact ? ReportTableStyle.TotalInk : SKColors.Black);
        var titleRect = SKRect.Create(side, headerTop + 24, tableWidth, TitleBlockHeight(layout.TitleLines.Count));
        if (sheet.StatementDate is {} period) {
            canvas.Text(header, sheet.Header, side, width-side, headerTop+14, ReportCanvas.Align.Right, true);
            canvas.Fill(SKRect.Create(side,headerTop+20,tableWidth,1.5f),ReportTableStyle.Rule);
            var dateWidth = sheet.IsRefundRoster ? DateWidth : 130;
            for (int i = 0; i < layout.TitleLines.Count; i++)
                canvas.Text(titlePaint, layout.TitleLines[i], side+dateWidth, width-side, titleRect.Top+19+i*TitleLineStep, ReportCanvas.Align.Right, true);
            using var date = canvas.Paint(10,true,SKColor.Parse("#43584F"));
            canvas.Text(date, period, side, side+dateWidth, titleRect.Top+19, ReportCanvas.Align.Left);
        } else {
            canvas.Text(header, sheet.Header, Margin, width - Margin, headerTop + 16, ReportCanvas.Align.Center);
            canvas.Fill(titleRect, Dark);
            canvas.Text(titlePaint, sheet.Title, titleRect.Left, titleRect.Right, titleRect.Top + 20, ReportCanvas.Align.Center);
        }
        var columnsY = titleRect.Bottom;
        for (int c = 0; c < sheet.Columns.Count; c++)
        {
            var r = Cell(c, columnsY, ColumnsHeight); canvas.Fill(r, light); canvas.Stroke(r, line, ReportTableStyle.BorderWidth);
            canvas.Text(head, sheet.Heading(c, layout.Pages[page].First), r.Left, r.Right, r.Top + 16, ReportCanvas.Align.Center);
        }
        // أسطر الخلية في وسطها عمودياً.
        void Lines(SKPaint paint, IReadOnlyList<string> lines, SKRect r, ReportCanvas.Align align, bool number)
        {
            var spacing = paint.FontSpacing; var start = r.Top + (r.Height - lines.Count * spacing) / 2 - paint.FontMetrics.Ascent;
            for (int k = 0; k < lines.Count; k++) canvas.Text(paint, lines[k], r.Left, r.Right, start + k * spacing, align, number, sheet.FitMonthlyTrustRows);
        }
        var y = columnsY + ColumnsHeight; var (first, end) = layout.Pages[page];
        for (int i = first; i < end; i++)
        {
            var h = layout.Heights[i];
            if (sheet.IsDetailHeader(i)) {
                if (first == i) continue; // رأس الصفحة يحمل عناوين المنتسبين.
                y += RefundGap;
                h -= RefundGap;
                for (int c = 0; c < sheet.Columns.Count; c++) {
                    var cell = Cell(c, y, h);
                    canvas.Fill(cell, light); canvas.Stroke(cell, line, ReportTableStyle.BorderWidth);
                    canvas.Text(head, sheet.Columns[c].Title, cell.Left, cell.Right, cell.MidY + 4, ReportCanvas.Align.Center);
                }
                y += h;
                continue;
            }
            if (sheet.SerialAt(i) % 2 == 0) canvas.Fill(SKRect.Create(xs[^1], y, tableWidth, h), zebra);
            for (int c = 0; c < sheet.Columns.Count; c++)
            {
                var r = Cell(c, y, h); canvas.Stroke(r, line, ReportTableStyle.BorderWidth);
                var lines = layout.Cells[i][c];
                switch (sheet.Columns[c].Kind)
                {
                    case ReportColumnKind.Serial: Lines(serial, [sheet.SerialAt(i).ToString(CultureInfo.InvariantCulture)], r, ReportCanvas.Align.Center, true); break;
                    case ReportColumnKind.Amount:
                        if (sheet.Rows[i][c].Length > 0) Lines(compact ? amount : text, lines, r, ReportCanvas.Align.Center, true);
                        else Lines(amount, [ReportSheet.Money(sheet.Amounts[i])], r, ReportCanvas.Align.Center, true);
                        break;
                    default: Lines(UseNameFont(sheet, sheet.Columns[c]) ? name : text, lines, r, compact && (c == 3 || (i < sheet.SummaryCount && c == 4)) ? ReportCanvas.Align.Center : ReportCanvas.Align.Right, true); break;
                }
            }
            y += h;
        }
        if (page == layout.Pages.Count - 1 && sheet.HasTotal)
        {
            var amountColumn = sheet.AmountColumn;
            for (int c = 0; c < sheet.Columns.Count; c++) canvas.Fill(Cell(c, y, ColumnsHeight), compact ? ReportTableStyle.Total : Light);
            var label = Cell(0, y, ColumnsHeight); for (int c = 1; c < amountColumn; c++) label = SKRect.Union(label, Cell(c, y, ColumnsHeight));
            canvas.Stroke(label, line, ReportTableStyle.BorderWidth);
            for (int c = amountColumn; c < sheet.Columns.Count; c++) canvas.Stroke(Cell(c, y, ColumnsHeight), line, ReportTableStyle.BorderWidth);
            canvas.Text(totalPaint, "المجموع", label.Left, label.Right, y + 16, ReportCanvas.Align.Center);
            var cell = Cell(amountColumn, y, ColumnsHeight);
            canvas.Text(totalPaint, ReportSheet.Money(sheet.Total), cell.Left, cell.Right, y + 16, ReportCanvas.Align.Center, true);
        }
    }
}
