using System.Globalization;
using System.Text;
using System.Text.Json;
using SkiaSharp;

namespace SalaryDesktop.Core;

/// الكشوف المعتمدة المنقولة من الآيفون بنفس الأعمدة والعناوين والألوان.
public static class StandardReports
{
    internal static string Key(string name) => PayrollAnalysis.Normalize(name).Replace(" ", "", StringComparison.Ordinal);

    internal static Dictionary<string, decimal> Items(Employee employee)
    {
        if (employee.Items is null || employee.Items.Length == 0) return new(StringComparer.Ordinal);
        try { return JsonSerializer.Deserialize<Dictionary<string, decimal>>(employee.Items) ?? new(StringComparer.Ordinal); }
        catch (JsonException ex) { throw new InvalidDataException("تعذّر قراءة بنود أحد الرواتب؛ لم يُنشأ الكشف.", ex); }
    }

    public static bool IsExecutionDirectorate(string agency)
    {
        var key = PayrollAnalysis.Normalize(agency);
        return key.StartsWith("مديريه تنفيذ", StringComparison.Ordinal)
            || key.StartsWith("مديريه التنفيذ", StringComparison.Ordinal);
    }

    public static ReportSheet FitAgencyReference(string agency, ReportSheet sheet)
    {
        if (IsExecutionDirectorate(agency)) return sheet;
        return sheet with {
            Columns = [sheet.Columns[0] with {Width=6}, sheet.Columns[1] with {Width=19},
                       sheet.Columns[2] with {Width=48}, sheet.Columns[3] with {Width=23}],
            Rows = sheet.Rows.Select(row => row[..4]).ToArray()
        };
    }

    /// قائمة الاستقطاعات لجهة: ت، الرتبة، الاسم الكامل، المبلغ، رقم وتاريخ الاضبارة، ثم المجموع.
    /// عمود «جهة التنفيذ» حُذف بطلب المالك لأنه يتكرر بنفس القيمة واسم الجهة في العنوان؛ فيتسع عمود الاسم.
    /// الحالات غير المحتسبة (موقوف/هارب/محكوم) لا تدخل، والرتبة من القيد أو من راتب الشهر.
    public static ReportSheet EntityDeductions(BackupSnapshot source, string month, string entity)
    {
        var rows = source.Deductions.Where(d => d.Month == month && d.Title == entity && !PayrollAnalysis.IsInactive(d)).ToArray();
        if (rows.Length == 0) throw new InvalidDataException("لا توجد قيود محتسبة لهذه الجهة في الشهر المختار.");
        var ranks = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var employee in source.Employees.Where(e => e.Month == month)) ranks.TryAdd(Key(employee.Name), employee.Rank);
        return FitAgencyReference(entity, new ReportSheet(ReportSheet.HeaderFor(source), $"قائمة الاستقطاعات لـ شهر {ReportSheet.Eastern(month)} - {entity}",
            [new("ت", 5, ReportColumnKind.Serial), new("الرتبة", 11, ReportColumnKind.Text), new("الاسم الكامل", 34, ReportColumnKind.Text),
             new("المبلغ", 14, ReportColumnKind.Amount), new("رقم وتاريخ الاضبارة", 32, ReportColumnKind.Text)],
            rows.Select((d, i) => new[] { (i + 1).ToString(CultureInfo.InvariantCulture), d.Rank.Length > 0 ? d.Rank : ranks.GetValueOrDefault(Key(d.Name), ""), d.Name, "", d.Note }).ToArray(),
            rows.Select(d => d.Amount ?? 0m).ToArray(), ForcePortrait: true)).Fitted();
    }

    /// قائمة بند من بنود الرواتب: ت، الرتبة، الاسم الكامل، المبلغ، محل العمل (بترتيب ملف الرواتب).
    public static ReportSheet ItemList(BackupSnapshot source, string month, string item)
    {
        var people = ItemPeople(source, month, item);
        if (people.Count == 0) throw new InvalidDataException("لا توجد مبالغ لهذا البند في الشهر المختار.");
        return new ReportSheet(ReportSheet.HeaderFor(source), $"قائمة {item} لـ شهر {ReportSheet.Eastern(month)}",
            [new("ت", 5, ReportColumnKind.Serial), new("الرتبة", 11, ReportColumnKind.Text), new("الاسم الكامل", 34, ReportColumnKind.Text),
             new("المبلغ", 14, ReportColumnKind.Amount), new("محل العمل", 36, ReportColumnKind.Text)],
            people.Select((p, i) => new[] { (i + 1).ToString(CultureInfo.InvariantCulture), p.Rank, p.Name, "", p.Workplace }).ToArray(),
            people.Select(p => p.Amount).ToArray()).Fitted();
    }

    internal sealed record Person(int Index, string Name, string Rank, string Workplace, decimal Amount, decimal? Net);
    internal static List<Person> ItemPeople(BackupSnapshot source, string month, string item)
    {
        var people = new List<Person>(); var index = 0;
        foreach (var employee in source.Employees.Where(e => e.Month == month))
        {
            if (Items(employee).TryGetValue(item, out var amount) && amount != 0) people.Add(new(index, employee.Name, employee.Rank, employee.Workplace, amount, employee.Net));
            index++;
        }
        return people;
    }
}

/// كشف صندوق الشهداء حسب الفئة (ضباط 5000، موظفين 4000، مراتب 4000، عقود 2000) بشكله المعتمد.
public static class FundReport
{
    public sealed record Category(string Name, decimal Rate);
    public sealed record Row(Category Category, int Count, decimal Total);
    public static readonly Category[] Categories = [new("ضباط", 5000), new("موظفين", 4000), new("مراتب", 4000), new("عقود", 2000)];
    public static bool Applies(string title) => PayrollAnalysis.Normalize(title).Contains(PayrollAnalysis.Normalize("شهداء"), StringComparison.Ordinal);
    private static string RankKey(string rank) => string.Join(' ', PayrollAnalysis.Normalize(rank).Replace('.', ' ').Split(' ', StringSplitOptions.RemoveEmptyEntries));
    private static readonly HashSet<string> Officers = new[] { "لواء", "فريق", "فريق اول", "عميد", "عقيد", "مقدم", "رائد", "نقيب", "ملازم اول", "م اول", "م. اول", "م . اول", "ملازم" }.Select(RankKey).ToHashSet(StringComparer.Ordinal);
    /// العقود، ثم الموظفون (موظف د…)، ثم الضباط، وكل ما عداها مراتب.
    public static int CategoryOf(string rank)
    {
        var key = RankKey(rank);
        if (key.Split(' ').Any(w => w is "عقد" or "عقود")) return 3;
        if (key.StartsWith(RankKey("موظف"), StringComparison.Ordinal)) return 1;
        return Officers.Contains(key) ? 0 : 2;
    }
    public static IReadOnlyList<Row> Summary(BackupSnapshot source, string month, string item)
    {
        var counts = new int[4]; var totals = new decimal[4];
        foreach (var person in StandardReports.ItemPeople(source, month, item)) { var i = CategoryOf(person.Rank); counts[i]++; totals[i] += person.Amount; }
        return Categories.Select((c, i) => new Row(c, counts[i], totals[i])).ToArray();
    }
    public static string Title(BackupSnapshot source, string month)
    {
        var words = month.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var year = words.Length > 1 && words[^1].All(char.IsDigit) ? words[^1] : null;
        var name = year is null ? month : string.Join(' ', words[..^1]);
        return $"{ReportSheet.HeaderFor(source)} / تبرعات صندوق شهداء الشرطة لشهر( {name} )" + (year is null ? "" : $" لسنة ({ReportSheet.Eastern(year)})");
    }
    public static string FileName(string month) => ReportSheet.FileName($"كشف صندوق الشهداء حسب الفئة - {month}");

    public static byte[] Excel(IReadOnlyList<Row> rows, string title)
    {
        string[] headers = ["ت", "الرتبة", "العدد", "دعم النشاط الاجتماعي", "المجموع", "الملاحظات"]; double[] widths = [5, 16, 14, 24, 22, 24];
        var xml = new StringBuilder($"<row r=\"1\" ht=\"28\" customHeight=\"1\">{XlsxReport.Text("A1", title, 1)}</row><row r=\"2\" ht=\"26\" customHeight=\"1\">");
        for (int c = 0; c < headers.Length; c++) xml.Append(XlsxReport.Text($"{XlsxReport.Letter(c)}2", headers[c], 2));
        xml.Append("</row>");
        for (int i = 0; i < rows.Count; i++)
        {
            var r = i + 3;
            xml.Append($"<row r=\"{r}\" ht=\"26\" customHeight=\"1\"><c r=\"A{r}\" s=\"3\"><v>{i + 1}</v></c>{XlsxReport.Text($"B{r}", rows[i].Category.Name, 4)}" +
                $"<c r=\"C{r}\" s=\"5\"><v>{rows[i].Count}</v></c><c r=\"D{r}\" s=\"5\"><v>{XlsxReport.Number(rows[i].Category.Rate)}</v></c><c r=\"E{r}\" s=\"5\"><v>{XlsxReport.Number(rows[i].Total)}</v></c><c r=\"F{r}\" s=\"6\"/></row>");
        }
        var last = rows.Count + 2; var tr = last + 1;
        xml.Append($"<row r=\"{tr}\" ht=\"28\" customHeight=\"1\">{XlsxReport.Text($"A{tr}", "المجموع", 7)}<c r=\"B{tr}\" s=\"7\"/><c r=\"C{tr}\" s=\"8\"><f>SUM(C3:C{last})</f><v>{rows.Sum(r => r.Count)}</v></c>" +
            $"<c r=\"D{tr}\" s=\"8\"/><c r=\"E{tr}\" s=\"9\"><f>SUM(E3:E{last})</f><v>{XlsxReport.Number(rows.Sum(r => r.Total))}</v></c><c r=\"F{tr}\" s=\"6\"/></row>");
        var sheet = SpecialXlsx.Sheet(xml.ToString(), widths, [$"A1:F1", $"A{tr}:B{tr}"], frozen: null, tab: null, autoFilter: null);
        return XlsxReport.Package([("الكشف", sheet)], Styles, null);
    }
    private const string Styles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"#,##0\"/></numFmts>" +
        "<fonts count=\"3\"><font><sz val=\"12\"/><name val=\"Arial\"/></font><font><b/><sz val=\"15\"/><name val=\"Arial\"/></font><font><b/><sz val=\"14\"/><name val=\"Arial\"/></font></fonts>" +
        "<fills count=\"4\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFE4EEE9\"/><bgColor indexed=\"64\"/></patternFill></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFDFEAE4\"/><bgColor indexed=\"64\"/></patternFill></fill></fills>" +
        SpecialXlsx.BlackBorders + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"10\">" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>" +
        "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"2\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"164\" fontId=\"2\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyBorder=\"1\"/>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"2\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"164\" fontId=\"2\" fillId=\"2\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"164\" fontId=\"2\" fillId=\"3\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>";

    /// A4 بالطول، أرقام هندية كما في النموذج.
    public static byte[] Pdf(IReadOnlyList<Row> rows, string title, ReportAssets assets, DateTime stamp)
    {
        using var canvas = new ReportCanvas(assets, stamp); canvas.BeginPage(false);
        const float margin = 36, h = 30; float width = 595 - margin * 2;
        float[] ratios = [5, 16, 14, 24, 22, 24]; var widths = ratios.Select(r => r / ratios.Sum() * width).ToArray();
        var xs = new float[6]; var x = 595 - margin; for (int i = 0; i < 6; i++) { x -= widths[i]; xs[i] = x; }
        SKColor gray = ReportTableStyle.Heading, green = ReportTableStyle.Total;
        using var titlePaint = canvas.Paint(15, true); using var bold = canvas.Paint(13, true); using var head = canvas.Paint(12.5f, true); using var big = canvas.Paint(14, true);
        var lines = canvas.Lines(titlePaint, title, width - 8);
        for (int i = 0; i < Math.Min(2, lines.Count); i++) canvas.Text(titlePaint, lines[i], margin, 595 - margin, margin + 18 + i * 20, ReportCanvas.Align.Right);
        var y = margin + 58f;
        SKRect Cell(int c, SKColor? fill = null) { var r = SKRect.Create(xs[c], y, widths[c], h); if (fill is { } f) canvas.Fill(r, f); canvas.Stroke(r, ReportTableStyle.Border, ReportTableStyle.BorderWidth); return r; }
        void Draw(SKPaint paint, string text, SKRect r) => canvas.Text(paint, text, r.Left, r.Right, r.Top + h / 2 + paint.TextSize / 2.8f, ReportCanvas.Align.Center, true);
        string[] headers = ["ت", "الرتبة", "العدد", "دعم النشاط الاجتماعي", "المجموع", "الملاحظات"];
        for (int c = 0; c < 6; c++) Draw(head, headers[c], Cell(c, gray));
        for (int i = 0; i < rows.Count; i++)
        {
            y += h;
            Draw(bold, SpecialXlsx.EasternNumber(i + 1), Cell(0)); Draw(bold, rows[i].Category.Name, Cell(1)); Draw(bold, SpecialXlsx.EasternNumber(rows[i].Count), Cell(2));
            Draw(bold, SpecialXlsx.EasternNumber(rows[i].Category.Rate), Cell(3)); Draw(bold, SpecialXlsx.EasternNumber(rows[i].Total), Cell(4)); Cell(5);
        }
        y += h;
        var label = SKRect.Union(Cell(0, gray), Cell(1, gray)); canvas.Fill(label, gray); canvas.Stroke(label, ReportTableStyle.Border, ReportTableStyle.BorderWidth); Draw(bold, "المجموع", label);
        Draw(bold, SpecialXlsx.EasternNumber(rows.Sum(r => r.Count)), Cell(2, gray)); Cell(3, gray); Draw(big, SpecialXlsx.EasternNumber(rows.Sum(r => r.Total)), Cell(4, green)); Cell(5);
        canvas.EndPage(1, 1);
        return canvas.Finish();
    }
}

/// كشف عقد الإطعام من بند شركة عراق الجوال: المشتركون حسب مبلغ الاستقطاع، ثم صندوق الشهداء ٣٪ وضريبة ١٫٨٪ من الباقي وحصة الشركة.
public static class FoodContractReport
{
    public const int DefaultLeaveSize = 10, MinimumLeaveSize = 8, MaximumLeaveSize = 18;
    public const string DefaultLeaveNote = "يُستقطع مبلغ ٦٬٠٠٠ دينار عن كل يوم إجازة.";
    public const decimal FundRate = 0.03m, TaxRate = 0.018m;
    public sealed record Subscriber(string Name, string Workplace, string Note, decimal Amount);
    public sealed record Row(decimal Amount, IReadOnlyList<Subscriber> People)
    {
        public int Count => People.Count;
        public decimal Total => Amount * Count;
        public string Item { get; init; } = "";
        public string? CustomNote { get; init; }
        public string Notes => CustomNote ?? PayrollNotes;
        public string PayrollNotes { get; } = string.Join("، ", People.Select(p => p.Note).Where(n => n.Length > 0)
            .Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal));
    }
    private static readonly string[] Headers = ["ت", "عدد المشتركين", "مبلغ الاستقطاع", "المجموع", "ملاحظات التسوية"];
    private enum NoteColumn { Other, Settlement, SecondDeductionName }
    public sealed record Split(decimal Total)
    {
        public decimal Fund => Math.Round(Total * FundRate, MidpointRounding.AwayFromZero);
        public decimal AfterFund => Total - Fund;
        public decimal Tax => Math.Round(AfterFund * TaxRate, MidpointRounding.AwayFromZero);
        public decimal Company => AfterFund - Tax;
    }
    private static readonly string[] SplitLabels = ["مجموع الاستقطاع", "حصة صندوق الشهداء (٣٪)", "المتبقي بعد حصة الصندوق", "الضريبة (١٫٨٪ من المتبقي)", "صافي حصة شركة عراق الجوال"];
    public static bool Applies(string title) => PayrollAnalysis.Normalize(title).Contains(PayrollAnalysis.Normalize("الجوال"), StringComparison.Ordinal);
    public static IReadOnlyList<Row> Rows(BackupSnapshot source, string month, string item)
    {
        var headers = new Dictionary<string, NoteColumn>(StringComparer.Ordinal);
        NoteColumn Column(string header)
        {
            if (headers.TryGetValue(header, out var column)) return column;
            var key = StandardReports.Key(header).Replace('٢', '2').Replace('۲', '2');
            return headers[header] = key switch
            {
                "ملاحظاتالتسويه" => NoteColumn.Settlement,
                "اسمالاستقطاع2" or "2اسمالاستقطاع" => NoteColumn.SecondDeductionName,
                _ => NoteColumn.Other
            };
        }
        string ReadNote(Employee employee)
        {
            string settlement = "", secondName = "";
            void Read(NoteColumn column, string value)
            {
                switch (column)
                {
                    case NoteColumn.Settlement when settlement.Length == 0:
                        settlement = string.Join(" ", value.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
                        break;
                    case NoteColumn.SecondDeductionName when secondName.Length == 0:
                        secondName = string.Join(" ", value.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
                        break;
                }
            }
            foreach (var (header, value) in PersonProfiles.Details(employee)) Read(Column(header), value);
            if (settlement.Length == 0 && employee.RawColumns is { Length: > 0 } bytes)
            {
                using var raw = JsonDocument.Parse(bytes);
                var names = raw.RootElement.GetProperty("headers").EnumerateArray();
                var values = raw.RootElement.GetProperty("values").EnumerateArray();
                while (names.MoveNext() && values.MoveNext())
                {
                    var column = Column(names.Current.GetString() ?? "");
                    if (column == NoteColumn.Other) continue;
                    Read(column, values.Current.GetString() ?? "");
                    if (settlement.Length != 0) break;
                }
            }
            return settlement.Length == 0 ? secondName : settlement;
        }
        var people = new List<Subscriber>();
        foreach (var employee in source.Employees.Where(e => e.Month == month))
            if (StandardReports.Items(employee).TryGetValue(item, out var amount) && amount != 0)
                people.Add(new(employee.Name, employee.Workplace, ReadNote(employee), amount));
        return people.GroupBy(p => p.Amount).OrderBy(g => g.Key)
            .Select(g => new Row(g.Key, g.OrderBy(p => p.Name, StringComparer.Ordinal).ToArray()){ Item = item }).ToArray();
    }

    public static ReportSheet SubscriberSheet(string header, string month, Row row) =>
        new ReportSheet(header, $"منتسبو عقد الإطعام · {month} · {ReportSheet.Money(row.Amount)} · العدد {row.Count}",
            [new("ت", 5, ReportColumnKind.Serial), new("الاسم الكامل", 30, ReportColumnKind.Text),
             new("محل العمل", 25, ReportColumnKind.Text), new("ملاحظات التسوية", 30, ReportColumnKind.Text),
             new("مبلغ الاستقطاع", 14, ReportColumnKind.Amount)],
            row.People.Select((p, i) => new[] { (i + 1).ToString(CultureInfo.InvariantCulture), p.Name, p.Workplace, p.Note, "" }).ToArray(),
            row.People.Select(p => p.Amount).ToArray()) { BoldDetailRows = true }.Fitted();

    public static IReadOnlyList<Row> RowsForMonth(BackupSnapshot source, string month)
    {
        // عند تعدد البنود المطابقة يُفتح الأعلى مجموعاً كما في «كشوفي» على الآيفون.
        var item = TemplateLetterPdf.Summary(source, month).Where(pair => Applies(pair.Key))
            .OrderByDescending(pair => pair.Value.Total).ThenBy(pair => pair.Key, StringComparer.Ordinal)
            .Select(pair => pair.Key).FirstOrDefault();
        return item == null ? [] : Rows(source, month, item);
    }
    public static string Title(BackupSnapshot source, string month) => $"{ReportSheet.HeaderFor(source)} · كشف عقد الإطعام · شركة عراق الجوال · {ReportSheet.Eastern(month)}";
    public static string FileName(string month) => ReportSheet.FileName($"كشف عقد الاطعام - {month}");

    public static byte[] Excel(IReadOnlyList<Row> rows, string title, string leaveNote = DefaultLeaveNote, int leaveSize = DefaultLeaveSize)
    {
        var count = rows.Sum(r => r.Count); var total = rows.Sum(r => r.Total); var split = new Split(total);
        var xml = new StringBuilder($"<row r=\"1\" ht=\"26\" customHeight=\"1\">{XlsxReport.Text("A1", title, 1)}</row><row r=\"2\" ht=\"24\" customHeight=\"1\">");

        for (int c = 0; c < Headers.Length; c++) xml.Append(XlsxReport.Text($"{XlsxReport.Letter(c)}2", Headers[c], 2));
        xml.Append("</row>");
        for (int i = 0; i < rows.Count; i++)
        {
            var r = i + 3;
            xml.Append($"<row r=\"{r}\"><c r=\"A{r}\" s=\"3\"><v>{i + 1}</v></c><c r=\"B{r}\" s=\"4\"><v>{rows[i].Count}</v></c><c r=\"C{r}\" s=\"4\"><v>{XlsxReport.Number(rows[i].Amount)}</v></c><c r=\"D{r}\" s=\"4\"><f>B{r}*C{r}</f><v>{XlsxReport.Number(rows[i].Total)}</v></c>{XlsxReport.Text($"E{r}", rows[i].Notes, 9)}</row>");
        }
        var last = rows.Count + 2; var tr = last + 1;
        xml.Append($"<row r=\"{tr}\" ht=\"20\" customHeight=\"1\"><c r=\"A{tr}\" s=\"6\"/><c r=\"B{tr}\" s=\"6\"><f>SUM(B3:B{last})</f><v>{count}</v></c>{XlsxReport.Text($"C{tr}", "الإجمالي", 5)}<c r=\"D{tr}\" s=\"6\"><f>SUM(D3:D{last})</f><v>{XlsxReport.Number(total)}</v></c><c r=\"E{tr}\" s=\"6\"/></row>");
        var h = tr + 2;
        var merges = new List<string> { "A1:E1", $"A{h}:E{h}", $"A{h+1}:D{h+1}" };
        xml.Append($"<row r=\"{h}\" ht=\"24\" customHeight=\"1\">{XlsxReport.Text($"A{h}", "احتساب حصة الشركة", 2)}<c r=\"C{h}\" s=\"2\"/></row>");
        xml.Append($"<row r=\"{h + 1}\" ht=\"20\" customHeight=\"1\">{XlsxReport.Text($"A{h + 1}", "البيان", 2)}{XlsxReport.Text($"E{h + 1}", "المبلغ", 2)}</row>");
        var first = h + 2;
        var formulas = new (string Formula, decimal Value)[] { ($"D{tr}", split.Total), ($"ROUND(E{first}*{FundRate.ToString(CultureInfo.InvariantCulture)},0)", split.Fund), ($"E{first}-E{first + 1}", split.AfterFund),
            ($"ROUND(E{first + 2}*{TaxRate.ToString(CultureInfo.InvariantCulture)},0)", split.Tax), ($"E{first + 2}-E{first + 3}", split.Company) };
        for (int i = 0; i < formulas.Length; i++)
        {
            var r = first + i;
            merges.Add($"A{r}:D{r}");
            xml.Append($"<row r=\"{r}\" ht=\"20\" customHeight=\"1\">{XlsxReport.Text($"A{r}", SplitLabels[i], i == 4 ? 8 : 7)}<c r=\"E{r}\" s=\"{(i == 4 ? 8 : 4)}\"><f>{formulas[i].Formula}</f><v>{XlsxReport.Number(formulas[i].Value)}</v></c></row>");
        }
        if (!string.IsNullOrWhiteSpace(leaveNote))
        {
            var r = first + formulas.Length;
            xml.Append($"<row r=\"{r}\">{XlsxReport.Text($"E{r}", leaveNote, 10)}</row>");
        }
        var sheet = SpecialXlsx.Sheet(xml.ToString(), [5, 13, 15, 21, 62], merges.ToArray(), frozen: null, tab: null, autoFilter: null, bottomMargin: 2.5);
        return XlsxReport.Package([("الكشف", sheet)], Styles(leaveSize), null);
    }
    private static string Styles(int leaveSize) => "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"#,##0\"/></numFmts>" +
        $"<fonts count=\"4\"><font><sz val=\"12\"/><name val=\"Arial\"/></font><font><b/><sz val=\"13\"/><name val=\"Arial\"/></font><font><b/><sz val=\"12\"/><name val=\"Arial\"/></font><font><b/><sz val=\"{leaveSize}\"/><name val=\"Arial\"/></font></fonts>" +
        "<fills count=\"5\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFE4EEE9\"/><bgColor indexed=\"64\"/></patternFill></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFDFEAE4\"/><bgColor indexed=\"64\"/></patternFill></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFF2F2F2\"/><bgColor indexed=\"64\"/></patternFill></fill></fills>" +
        SpecialXlsx.BlackBorders + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"11\">" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>" +
        "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"2\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"164\" fontId=\"2\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"164\" fontId=\"2\" fillId=\"3\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"4\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"164\" fontId=\"2\" fillId=\"3\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" wrapText=\"1\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"3\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment horizontal=\"right\" vertical=\"center\" wrapText=\"1\" readingOrder=\"2\"/></xf>" +
        "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>";

    public static byte[] Pdf(IReadOnlyList<Row> rows, string header, string month, ReportAssets assets, DateTime stamp, string leaveNote = DefaultLeaveNote, int leaveSize = DefaultLeaveSize)
    {
        using var canvas = new ReportCanvas(assets, stamp);
        const float margin = 40, rowH = 21, pageH = 842; float width = 595 - margin * 2;
        float[] ratios = [4, 11, 13, 18, 54]; var widths = ratios.Select(r => r / ratios.Sum() * width).ToArray();
        var xs = new float[widths.Length]; var x = 595 - margin; for (int i = 0; i < widths.Length; i++) { x -= widths[i]; xs[i] = x; }
        SKColor gray = ReportTableStyle.Heading, accent = ReportTableStyle.Total, lineColor = ReportTableStyle.Border;
        using var bold = canvas.Paint(12, true); using var titlePaint = canvas.Paint(25, true); using var label = canvas.Paint(15, true);
        using var small = canvas.Paint(10.5f, true);
        var count = rows.Sum(r => r.Count); var total = rows.Sum(r => r.Total); var split = new Split(total);
        // Keep 55 mm of clear paper above the printed footer.
        const float limit = pageH - margin - 156, sectionTop = margin + 120;
        const float headerHeight = 30, top = sectionTop + rowH + headerHeight;
        using var notePaint = canvas.Paint(12, true);
        const float lineHeight = 17;
        var blocks = new List<(int Index, bool First, List<string> Lines, int Start, int Count, float Height, int Page)>();
        int pages = 1;
        float position = top;
        for (int i = 0; i < rows.Count; i++)
        {
            var lines = canvas.Lines(notePaint, rows[i].Notes.ReplaceLineEndings(" "), widths[4] - 8);
            int start = 0;
            do
            {
                if (position + rowH > limit) { pages++; position = top; }
                int length = Math.Min(lines.Count - start, (int)((limit - position - 4) / lineHeight));
                float height = Math.Max(rowH, length * lineHeight + 4);
                blocks.Add((i, start == 0, lines, start, length, height, pages));
                start += length;
                position += height;
            } while (start < lines.Count);
        }
        if (position + rowH > limit) { pages++; position = top; }
        var splitWidth = width;
        using var footerPaint = canvas.Paint(leaveSize, true);
        var footerHeight = MathF.Ceiling(footerPaint.FontSpacing);
        var footerLines = string.IsNullOrWhiteSpace(leaveNote) ? new List<string>() :
            leaveNote.Trim().ReplaceLineEndings("\n").Split('\n').SelectMany(line => canvas.Lines(footerPaint, line, splitWidth - 8)).ToList();
        float required = rowH * 7 + (footerLines.Count == 0 ? 0 : 8 + footerHeight);
        position += rowH + 15;
        if (position + required > limit) { pages++; position = sectionTop; }
        position += rowH * 7 + 8;
        foreach (var _ in footerLines)
        {
            if (position + footerHeight > limit) { pages++; position = sectionTop; }
            position += footerHeight;
        }
        var totalPages = pages;
        var y = margin; var pageNumber = 0;
        void Draw(SKPaint paint, string text, SKRect r, ReportCanvas.Align align = ReportCanvas.Align.Center) => canvas.Text(paint, text, r.Left, r.Right, r.MidY + paint.TextSize / 2.8f, align, align == ReportCanvas.Align.Center);
        void Rule(SKRect rect) => canvas.Fill(SKRect.Create(rect.Left, rect.Bottom - .6f, rect.Width, .6f), lineColor);
        SKRect Cell(int c, SKColor? fill = null, float height = rowH)
        {
            var r = SKRect.Create(xs[c], y, widths[c], height);
            if (fill is { } color) canvas.Fill(r, color);
            canvas.Stroke(r, lineColor, .65f);
            return r;
        }
        void NewPage(bool table = true)
        {
            if (pageNumber > 0) canvas.EndPage(pageNumber, totalPages);
            canvas.BeginPage(false); pageNumber++;
            canvas.Text(bold, header, 297, 595 - margin, margin + 15, ReportCanvas.Align.Right);
            canvas.Text(small, "قسم الحسابات", 297, 595 - margin, margin + 32, ReportCanvas.Align.Right);
            canvas.Text(small, "شهر الكشف", margin, 297, margin + 13, ReportCanvas.Align.Left);
            canvas.Text(bold, ReportSheet.Eastern(month), margin, 297, margin + 32, ReportCanvas.Align.Left);
            Rule(SKRect.Create(margin, margin + 42, width, 1));
            canvas.Text(titlePaint, "كشف عقد الإطعام", margin, 595 - margin, margin + 80, ReportCanvas.Align.Right);
            canvas.Text(bold, "شركة عراق الجوال", margin, 595 - margin, margin + 108, ReportCanvas.Align.Right);
            y = sectionTop;
            if (!table) return;
            Draw(label, "استقطاعات المشتركين", SKRect.Create(margin, y, width, rowH), ReportCanvas.Align.Right);
            y += rowH;
            for (int c = 0; c < Headers.Length; c++)
            {
                var rect = Cell(c, gray, headerHeight);
                if (c is 1 or 2)
                {
                    var words = Headers[c].Split(' ');
                    var half = SKRect.Create(rect.Left, rect.Top, rect.Width, rect.Height / 2);
                    Draw(small, words[0], half);
                    half.Offset(0, half.Height);
                    Draw(small, words[1], half);
                }
                else Draw(bold, Headers[c], rect, c == 4 ? ReportCanvas.Align.Right : ReportCanvas.Align.Center);
            }
            y = top;
        }
        NewPage();
        foreach (var block in blocks)
        {
            if (pageNumber < block.Page) NewPage();
            var row = rows[block.Index];
            decimal[] numbers = [block.Index + 1, row.Count, row.Amount, row.Total];
            for (int c = 0; c < numbers.Length; c++)
            {
                var rect = Cell(c, height: block.Height);
                if (block.First) Draw(bold, SpecialXlsx.EasternNumber(numbers[c]), rect);
            }
            var note = Cell(4, height: block.Height);
            for (int line = 0; line < block.Count; line++)
                canvas.Text(notePaint, block.Lines[block.Start + line], note.Left + 4, note.Right - 4,
                    note.Top + 15 + line * lineHeight, ReportCanvas.Align.Right);
            y += block.Height;
        }
        if (y + rowH > limit) NewPage();
        Cell(4, accent);
        var totalCaption = SKRect.Create(xs[1], y, widths[0] + widths[1], rowH);
        canvas.Fill(totalCaption, accent);
        canvas.Stroke(totalCaption, lineColor, .65f);
        Draw(small, "الإجمالي · " + SpecialXlsx.EasternNumber(count), totalCaption);
        Draw(small, "مجموع الاستقطاع", Cell(2, accent)); Draw(bold, SpecialXlsx.EasternNumber(total), Cell(3, accent));
        y += rowH + 15;
        if (y + required > limit) NewPage(false);
        var left = 595 - margin - splitWidth;
        Draw(label, "احتساب حصة الشركة", SKRect.Create(left, y, splitWidth, rowH), ReportCanvas.Align.Right);
        decimal[] figures = [split.Total, split.Fund, split.AfterFund, split.Tax, split.Company];
        void SplitRow(string caption, string value, SKColor? fill = null)
        {
            y += rowH;
            var amount = SKRect.Create(left, y, splitWidth * .38f, rowH);
            var description = SKRect.Create(amount.Right, y, splitWidth - amount.Width, rowH);
            if (fill is { } color) canvas.Fill(SKRect.Create(left, y, splitWidth, rowH), color);
            canvas.Stroke(description, lineColor, .65f);
            canvas.Stroke(amount, lineColor, .65f);
            Draw(bold, caption, description, ReportCanvas.Align.Right);
            Draw(bold, value, amount, ReportCanvas.Align.Left);
        }
        SplitRow("البيان", "المبلغ", gray);
        for (int i = 0; i < figures.Length; i++)
            SplitRow(SplitLabels[i], SpecialXlsx.EasternNumber(figures[i]), i == 4 ? accent : null);
        y += rowH + 8;
        foreach (var line in footerLines)
        {
            if (y + footerHeight > limit) NewPage(false);
            canvas.Text(footerPaint, line, left, 595 - margin, y - footerPaint.FontMetrics.Ascent, ReportCanvas.Align.Right);
            y += footerHeight;
        }
        canvas.EndPage(pageNumber, totalPages);
        return canvas.Finish();
    }
}

/// اشتراكات الرعاية الصحية: المشتركون مع عدد أفراد الأسرة (المبلغ ÷ ٣٥٠٠)، وغير المشتركين ممن لهم راتب.
/// المبلغ الذي لا يقبل القسمة يُنبَّه عليه ولا يُقرّب؛ العقود ورجال الأمن لا يدخلون قائمة غير المشتركين.
public static class HealthCareReport
{
    public const decimal PerMember = 3500;
    public sealed record Row(int Index, string Name, string Rank, decimal Amount);
    public sealed record Lists(IReadOnlyList<Row> Subscribers, IReadOnlyList<Row> Others) { public IReadOnlyList<Row> Irregular => Subscribers.Where(r => !IsExact(r.Amount)).ToArray(); }
    public static bool Applies(string title) => PayrollAnalysis.Normalize(title).Contains(PayrollAnalysis.Normalize("الرعاية"), StringComparison.Ordinal);
    public static bool NotCovered(string rank) { var key = PayrollAnalysis.Normalize(rank); return new[] { "عقد", "عقود", "رجل امن", "رجل الامن", "رجال الامن" }.Any(w => key.Contains(PayrollAnalysis.Normalize(w), StringComparison.Ordinal)); }
    public static bool IsExact(decimal amount) => amount % PerMember == 0;
    public static int Family(decimal amount) => Math.Max(1, (int)Math.Round(amount / PerMember, MidpointRounding.AwayFromZero));
    public static string FamilyText(decimal amount) => IsExact(amount) ? Family(amount).ToString(CultureInfo.InvariantCulture) : (amount / PerMember).ToString("0.00", CultureInfo.InvariantCulture);

    public static Lists Build(BackupSnapshot source, string month, string item)
    {
        var subscribers = new List<Row>(); var others = new List<Row>(); var index = 0;
        foreach (var employee in source.Employees.Where(e => e.Month == month))
        {
            if (StandardReports.Items(employee).TryGetValue(item, out var amount) && amount != 0) subscribers.Add(new(index, employee.Name, employee.Rank, amount));
            else if ((employee.Net ?? 0) > 0 && !NotCovered(employee.Rank)) others.Add(new(index, employee.Name, employee.Rank, 0));
            index++;
        }
        IReadOnlyList<Row> Sort(List<Row> rows) => rows.OrderBy(r => RankOrder.Rank(r.Rank)).ThenBy(r => r.Index).ToArray();
        return new Lists(Sort(subscribers), Sort(others));
    }
    public static string Title(BackupSnapshot source, string month, bool others) =>
        others ? $"غير المشتركين في الرعاية الصحية ل{ReportSheet.HeaderFor(source)} لشهر {ReportSheet.Eastern(month)}" : $"اشتراكات الرعاية الصحية ل{ReportSheet.HeaderFor(source)} لشهر {ReportSheet.Eastern(month)}";
    public static string FileName(string month) => ReportSheet.FileName($"اشتراكات الرعاية الصحية - {month}");

    public static byte[] Excel(Lists lists, string subscribersTitle, string othersTitle) =>
        XlsxReport.Package([("المشتركين", Sheet(lists.Subscribers, subscribersTitle, false)), ("الغير مشتركين", Sheet(lists.Others, othersTitle, true))], Styles, null);
    private static string Sheet(IReadOnlyList<Row> rows, string title, bool others)
    {
        string[] headers = others ? ["ت", "الرتبة", "الاسم", "المبلغ"] : ["ت", "الرتبة", "الاسم", "المبلغ", "عدد افراد الاسرة"];
        var last = XlsxReport.Letter(headers.Length - 1);
        var xml = new StringBuilder($"<row r=\"1\" ht=\"34\" customHeight=\"1\">{XlsxReport.Text("A1", title, 1)}");
        for (int c = 1; c < headers.Length; c++) xml.Append($"<c r=\"{XlsxReport.Letter(c)}1\" s=\"1\"/>");
        xml.Append("</row><row r=\"2\" ht=\"22\" customHeight=\"1\">");
        for (int c = 0; c < headers.Length; c++) xml.Append(XlsxReport.Text($"{XlsxReport.Letter(c)}2", headers[c], 2));
        xml.Append("</row>");
        for (int i = 0; i < rows.Count; i++)
        {
            var r = i + 3; var row = rows[i];
            xml.Append($"<row r=\"{r}\" ht=\"20\" customHeight=\"1\"><c r=\"A{r}\" s=\"3\"><v>{i + 1}</v></c>{XlsxReport.Text($"B{r}", row.Rank, 4)}{XlsxReport.Text($"C{r}", row.Name, 4)}<c r=\"D{r}\" s=\"3\"><v>{XlsxReport.Number(row.Amount)}</v></c>");
            if (!others) xml.Append(IsExact(row.Amount) ? $"<c r=\"E{r}\" s=\"3\"><v>{Family(row.Amount)}</v></c>" : $"<c r=\"E{r}\" s=\"5\"><v>{FamilyText(row.Amount)}</v></c>");
            xml.Append("</row>");
        }
        var end = Math.Max(2, rows.Count + 2);
        double[] widths = others ? [7, 13, 42, 14] : [7, 13, 42, 14, 17];
        return SpecialXlsx.Sheet(xml.ToString(), widths, [$"A1:{last}1"], frozen: 2, tab: others ? "FFFF0000" : "FF70AD47", autoFilter: $"A2:{last}{end}");
    }
    private const string Styles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
        "<fonts count=\"3\"><font><sz val=\"12\"/><name val=\"Arial\"/></font><font><b/><sz val=\"16\"/><name val=\"Arial\"/></font><font><b/><sz val=\"12\"/><name val=\"Arial\"/></font></fonts>" +
        "<fills count=\"5\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFFFFFFF\"/><bgColor indexed=\"64\"/></patternFill></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFE4EEE9\"/><bgColor indexed=\"64\"/></patternFill></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFFF7C80\"/><bgColor indexed=\"64\"/></patternFill></fill></fills>" +
        SpecialXlsx.BlackBorders + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"6\">" +
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>" +
        "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"2\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"3\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\" readingOrder=\"2\"/></xf>" +
        "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"4\" borderId=\"1\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\" vertical=\"center\"/></xf>" +
        "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>";

    /// A4 بالطول: المشتركون ثم غير المشتركين من صفحة جديدة. الأسماء بخط عريض 11.5 وتنزل إلى سطر ثانٍ بدل التصغير،
    /// والصف لا يقل عن 24 نقطة مع تظليل متناوب (طلب المالك لوضوح الأسماء)؛ تبقى ألوان النموذج والخلية الحمراء كما هي.
    public static byte[] Pdf(Lists lists, string subscribersTitle, string othersTitle, ReportAssets assets, DateTime stamp)
    {
        using var canvas = new ReportCanvas(assets, stamp);
        const float margin = 32, headH = 22, minRow = 24, pageH = 842; float width = 595 - margin * 2;
        SKColor gray = ReportTableStyle.Heading, red = new(255, 125, 128), zebra = ReportTableStyle.Alternate;
        using var bold = canvas.Paint(10.5f, true); using var titlePaint = canvas.Paint(13, true); using var name = canvas.Paint(11.5f, true);
        float tableTop = margin + 34 + headH, bottom = pageH - margin - 16;
        (float[] Widths, float[] Xs) Columns(bool others)
        {
            float[] ratios = others ? [7, 13, 42, 14] : [7, 13, 42, 14, 17];
            var widths = ratios.Select(r => r / ratios.Sum() * width).ToArray();
            var xs = new float[widths.Length]; var x = 595 - margin; for (int i = 0; i < widths.Length; i++) { x -= widths[i]; xs[i] = x; }
            return (widths, xs);
        }
        (List<string>[] Names, float[] Heights, List<(int First, int End)> Pages) Layout(IReadOnlyList<Row> rows, float nameWidth)
        {
            var names = rows.Select(r => canvas.Lines(name, r.Name, nameWidth - 8)).ToArray();
            var heights = names.Select(n => MathF.Ceiling(Math.Max(minRow, n.Count * name.FontSpacing + 8))).ToArray();
            var pages = new List<(int, int)>(); int first = 0; float used = 0;
            for (int i = 0; i < heights.Length; i++) { if (used + heights[i] > bottom - tableTop) { pages.Add((first, i)); first = i; used = 0; } used += heights[i]; }
            pages.Add((first, heights.Length));
            return (names, heights, pages);
        }
        var sub = Layout(lists.Subscribers, Columns(false).Widths[2]); var oth = Layout(lists.Others, Columns(true).Widths[2]);
        var total = sub.Pages.Count + oth.Pages.Count; var page = 0;
        foreach (var others in new[] { false, true })
        {
            var rows = others ? lists.Others : lists.Subscribers; var layout = others ? oth : sub; var (widths, xs) = Columns(others);
            string[] headers = others ? ["ت", "الرتبة", "الاسم", "المبلغ"] : ["ت", "الرتبة", "الاسم", "المبلغ", "عدد افراد الاسرة"];
            foreach (var (first, end) in layout.Pages)
            {
                canvas.BeginPage(false);
                var titleRect = SKRect.Create(margin, margin, width, 30); canvas.Fill(SKRect.Create(margin, margin, width, 1.5f), ReportTableStyle.Rule);
                canvas.Text(titlePaint, others ? othersTitle : subscribersTitle, titleRect.Left, titleRect.Right, titleRect.Top + 20, ReportCanvas.Align.Right);
                var y = titleRect.Bottom + 4;
                for (int c = 0; c < headers.Length; c++)
                {
                    var r = SKRect.Create(xs[c], y, widths[c], headH); canvas.Fill(r, gray); canvas.Stroke(r, ReportTableStyle.Border, ReportTableStyle.BorderWidth);
                    canvas.Text(bold, headers[c], r.Left, r.Right, r.Top + 15, ReportCanvas.Align.Center);
                }
                y += headH;
                for (int i = first; i < end; i++)
                {
                    var row = rows[i]; var h = layout.Heights[i];
                    var values = new List<string> { (i + 1).ToString(CultureInfo.InvariantCulture), row.Rank, row.Name, XlsxReport.Number(row.Amount) };
                    if (!others) values.Add(FamilyText(row.Amount));
                    if (i % 2 == 1) canvas.Fill(SKRect.Create(xs[^1], y, width, h), zebra);
                    for (int c = 0; c < values.Count; c++)
                    {
                        var r = SKRect.Create(xs[c], y, widths[c], h);
                        if (c == 4 && !IsExact(row.Amount)) canvas.Fill(r, red);
                        canvas.Stroke(r, ReportTableStyle.Border, ReportTableStyle.BorderWidth);
                        if (c == 2)
                        {
                            var lines = layout.Names[i]; var start = r.Top + (h - lines.Count * name.FontSpacing) / 2 - name.FontMetrics.Ascent;
                            for (int k = 0; k < lines.Count; k++) canvas.Text(name, lines[k], r.Left, r.Right, start + k * name.FontSpacing, ReportCanvas.Align.Center, true);
                        }
                        else canvas.Text(bold, values[c], r.Left, r.Right, r.MidY + 4, ReportCanvas.Align.Center, c is 0 or 3 or 4);
                    }
                    y += h;
                }
                canvas.EndPage(++page, total);
            }
        }
        return canvas.Finish();
    }
}

/// ترتيب الرتب من الأعلى إلى الأدنى، لترتيب الكشوف كما في النماذج.
public static class RankOrder
{
    private static string Key(string rank)
    {
        var latin = string.Concat(PayrollAnalysis.Normalize(rank).Select(c => c is >= '٠' and <= '٩' ? (char)('0' + c - '٠') : c is >= '۰' and <= '۹' ? (char)('0' + c - '۰') : c));
        return string.Join(' ', latin.Replace('.', ' ').Split(' ', StringSplitOptions.RemoveEmptyEntries));
    }
    private static readonly string[] Order = new[] {
        "فريق اول", "فريق", "لواء", "عميد", "عقيد", "مقدم", "رائد", "نقيب", "ملازم اول", "م اول", "ملازم",
        "موظف د1", "موظف د2", "موظف د3", "موظف د4", "موظف د5", "موظف د6", "موظف د7", "موظف د8", "موظف د9", "موظف د10",
        "مفوض1", "مفوض2", "مفوض3", "مفوض4", "مفوض5", "مفوض6", "مفوض7", "مفوض8",
        "ر ع", "ع م", "ن ع", "ش1 م", "ش م", "شرطي", "عقود", "عقد" }.Select(Key).ToArray();
    private static readonly Dictionary<string, int> Index = Order.Select((k, i) => (k, i)).GroupBy(p => p.k).ToDictionary(g => g.Key, g => g.First().i, StringComparer.Ordinal);
    private static readonly string[] CurrentPrefixes =
        new[] { "موظف", "مفوض", "شرطي", "رئيس عرفاء", "نائب عريف", "عريف", "وكيل" }.Select(Key).ToArray();

    public static bool? IsDeferredContract(string rank)
    {
        var key = Key(rank);
        var words = key.Split(' ');
        if (words.Contains("عقود")) return true;
        if (words.Contains("عقد") || Index.ContainsKey(key) || CurrentPrefixes.Any(prefix => key.StartsWith(prefix, StringComparison.Ordinal))) return false;
        return null;
    }

    public static int Rank(string rank) => Index.TryGetValue(Key(rank), out var i) ? i : Order.Length;
}

internal static class SpecialXlsx
{
    internal const string BlackBorders = "<borders count=\"2\"><border><left/><right/><top/><bottom/><diagonal/></border><border><left style=\"thin\"><color rgb=\"FF4A6259\"/></left><right style=\"thin\"><color rgb=\"FF4A6259\"/></right><top style=\"thin\"><color rgb=\"FF4A6259\"/></top><bottom style=\"thin\"><color rgb=\"FF4A6259\"/></bottom><diagonal/></border></borders>";
    /// أرقام هندية بفاصل الآلاف العربي، كما في الكشوف الخاصة.
    internal static string EasternNumber(decimal value) => ReportSheet.Eastern(value.ToString("#,0.##", CultureInfo.GetCultureInfo("en-US"))).Replace(',', '٬').Replace('.', '٫');
    internal static string EasternNumber(int value) => EasternNumber((decimal)value);
    internal static string Sheet(string rows, double[] widths, string[] merges, int? frozen, string? tab, string? autoFilter, double bottomMargin = .6)
    {
        var cols = string.Concat(widths.Select((w, i) => $"<col min=\"{i + 1}\" max=\"{i + 1}\" width=\"{w.ToString(CultureInfo.InvariantCulture)}\" customWidth=\"1\"/>"));
        var view = frozen is { } f ? $"<sheetView rightToLeft=\"true\" workbookViewId=\"0\"><pane ySplit=\"{f}\" topLeftCell=\"A{f + 1}\" activePane=\"bottomLeft\" state=\"frozen\"/><selection pane=\"bottomLeft\" activeCell=\"A{f + 1}\" sqref=\"A{f + 1}\"/></sheetView>" : "<sheetView rightToLeft=\"true\" workbookViewId=\"0\"/>";
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">" +
            $"<sheetPr>{(tab is null ? "" : $"<tabColor rgb=\"{tab}\"/>")}<pageSetUpPr fitToPage=\"1\"/></sheetPr><sheetViews>{view}</sheetViews><sheetFormatPr defaultRowHeight=\"20\"/><cols>{cols}</cols><sheetData>{rows}</sheetData>" +
            (autoFilter is null ? "" : $"<autoFilter ref=\"{autoFilter}\"/>") +
            $"<mergeCells count=\"{merges.Length}\">{string.Concat(merges.Select(m => $"<mergeCell ref=\"{m}\"/>"))}</mergeCells>" +
            $"<printOptions horizontalCentered=\"1\"/><pageMargins left=\"0.5\" right=\"0.5\" top=\"0.6\" bottom=\"{bottomMargin.ToString(CultureInfo.InvariantCulture)}\" header=\"0.3\" footer=\"0.3\"/><pageSetup paperSize=\"9\" orientation=\"portrait\" fitToWidth=\"1\" fitToHeight=\"0\"/></worksheet>";
    }
}
