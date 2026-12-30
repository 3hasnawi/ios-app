using System.Globalization;
using System.Text;

namespace SalaryDesktop.Core;

/// كشف أمانات الرواتب PDF وExcel (نقل لـ SalaryTrustReport.swift): نفس الأعمدة وسطر «المتبقي المؤكد»،
/// والكشف مبني على لقطة القيود المعروضة بعد المرشحات؛ يُرفض إن تغيّر الدفتر أو لم تتسع خلية في PDF.
public static class SalaryTrustReports
{
    private static string Amount(long n) => n.ToString("#,0", CultureInfo.GetCultureInfo("en-US"));
    private static string Clean(string text) => string.Join(' ', text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
    public static string FileName => "كشف أمانات الرواتب";

    public static ReportSheet Sheet(SalaryTrustLedger ledger, IReadOnlyList<SalaryTrustEntry> entries, string header, string month, string status, string query)
    {
        SalaryTrust.Validate(ledger);
        if (entries.Count == 0 || entries.Select(e => e.Id).Distinct(StringComparer.Ordinal).Count() != entries.Count)
            throw new InvalidDataException("لا توجد قيود صالحة للتصدير.");
        var byId = ledger.Entries.ToDictionary(e => e.Id, StringComparer.Ordinal);
        if (!entries.All(e => byId.TryGetValue(e.Id, out var stored) && Equals(stored, e))) throw new InvalidDataException("تغيّرت بيانات الأمانات؛ أعد فتح الكشف.");
        var filters = string.Join(" · ", new[] { month, status, query.Length == 0 ? "" : "بحث: " + query }.Where(f => f.Length > 0));
        ReportColumn Text(string title, double width) => new(title, width, ReportColumnKind.Text);
        ReportColumn[] columns = [Text("ت", 5), Text("الاسم", 30), Text("الشهر", 15), Text("الصرف", 17), Text("الحالة بالملف", 20), Text("الأمانة", 18), Text("المصروف", 18), Text("المتبقي", 18),Text("الملاحظات", 35),Text("تاريخ الصرف", 18)];
        var rows = entries.Select((e, i) => new[]
        {
            (i + 1).ToString(CultureInfo.InvariantCulture), Clean(e.Name), SalaryTrust.MonthLabel(e.Year, e.Month), SalaryTrust.PaymentStatus(e), Clean(e.ImportedStatus),
            Amount(e.Amount), e.ReviewPending ? "—" : Amount(SalaryTrust.Paid(e)), e.ReviewPending ? "—" : Amount(SalaryTrust.Remaining(e)),string.Join(" · ",new[]{e.CaseStatus,e.Note}.Where(x=>!string.IsNullOrWhiteSpace(x)).Distinct()),SalaryTrust.PaymentDates(e),
        }).ToList();
        var review = entries.Count(e => e.ReviewPending);
        rows.Add(["", "المتبقي المؤكد", "", review > 0 ? $"للمراجعة: {review.ToString("N0", CultureInfo.GetCultureInfo("en-US"))}" : "", "", "", "", Amount(SalaryTrust.Outstanding(entries)),"",""]);
        return new ReportSheet(header, "أمانات الرواتب · " + filters, columns, rows, [], ShowTotal: false);
    }

    public static ReportSheet MonthlySheet(SalaryTrustLedger ledger, int year, int month, string header, bool allowEmpty=false)
    {
        var entries = ledger.Entries.Where(e => e.Year == year && e.Month == month)
            .OrderBy(e => e.Name, StringComparer.Ordinal).ThenBy(e => e.Id, StringComparer.Ordinal).ToArray();
        if (!allowEmpty && entries.Length == 0) throw new InvalidDataException("لا توجد قيود أمانات لهذا الشهر.");
        ReportColumn[] columns = [new("ت", 9, ReportColumnKind.Serial), new("الرتبة", 19, ReportColumnKind.Text),
            new("الاسم الكامل", 41, ReportColumnKind.Text), new("المبلغ", 24, ReportColumnKind.Amount), new("محل العمل", 43, ReportColumnKind.Text)];
        var rows = entries.Select(e => new[] { "", Clean(e.Rank), Clean(e.Name), "", Clean(e.Workplace) }).ToArray();
        return new ReportSheet(header, "كشف أمانات الرواتب · " + SalaryTrust.MonthLabel(year, month), columns,
            rows, entries.Select(e => (decimal)e.Amount).ToArray(), ForcePortrait: true) { FitMonthlyTrustRows = true };
    }

    /// PDF متعدد الأسطر والصفحات دون اقتطاع (SalaryTrustPdf)، مثل الآيفون بعد إصلاح 575e5ce.
    public static byte[] Pdf(ReportSheet sheet, ReportAssets assets, DateTime stamp) => SalaryTrustPdf.Generate(sheet, assets, stamp);

    /// القيود بعد المرشحات المتقاطعة (الشهر وحالة الصرف والبحث بالاسم) بترتيب الآيفون: الأحدث شهراً ثم الاسم تنازلياً.
    public static IReadOnlyList<SalaryTrustEntry> Filtered(IEnumerable<SalaryTrustEntry> entries, int month, SalaryTrustFilter status, string search)
    {
        var query = PersonProfiles.Key(search.Trim());
        var scoped = entries.Where(e => month == 0 || e.Year * 100 + e.Month == month)
            .Select(e => (Entry: e, Key: PersonProfiles.Key(e.Name)))
            .Where(x => x.Key.Contains(query, StringComparison.Ordinal));
        // نختار الأسماء برصيد الفترة ثم نحتفظ بكل قيودها المؤكدة في الكشف.
        if (status != SalaryTrustFilter.All)
            scoped = scoped.Where(x => !x.Entry.ReviewPending && x.Entry.CashDetached!=true).GroupBy(x => x.Key)
                .Where(group => {
                    long paid = group.Sum(x => SalaryTrust.Paid(x.Entry));
                    return status == (paid == 0 ? SalaryTrustFilter.Unpaid :
                        paid == group.Sum(x => x.Entry.Amount) ? SalaryTrustFilter.Paid : SalaryTrustFilter.Partial);
                }).SelectMany(group => group);
        return scoped.Select(x => x.Entry)
            .OrderByDescending(e => e.Year).ThenByDescending(e => e.Month).ThenByDescending(e => e.Name, StringComparer.Ordinal).ToArray();
    }

    /// Excel: المبالغ أرقام حقيقية والنصوص كما هي، بنفس رأس الكشف وتجميد الصفوف الثلاثة الأولى.
    public static byte[] Excel(ReportSheet sheet, IReadOnlyList<SalaryTrustEntry> entries,bool fullExcel=false,IReadOnlyList<ArchiveBook>? books=null,IReadOnlyList<CancelledPayment>? cancelled=null)
    {
        sheet.Validate();
        var last = XlsxReport.Letter(sheet.Columns.Count - 1);
        var body = new StringBuilder();
        body.Append("<row r=\"1\">").Append(XlsxReport.Text("A1", sheet.Header, 1)).Append("</row>");
        body.Append("<row r=\"2\">").Append(XlsxReport.Text("A2", sheet.Title, 2)).Append("</row><row r=\"3\">");
        for (int c = 0; c < sheet.Columns.Count; c++) body.Append(XlsxReport.Text($"{XlsxReport.Letter(c)}3", sheet.Columns[c].Title, 3));
        body.Append("</row>");
        for (int i = 0; i < sheet.Rows.Count; i++)
        {
            var row = i + 4; body.Append($"<row r=\"{row}\">");
            for (int c = 0; c < sheet.Columns.Count; c++)
            {
                var reference = XlsxReport.Letter(c) + row.ToString(CultureInfo.InvariantCulture);
                long? value = null;
                if (i < entries.Count)
                {
                    var e = entries[i];
                    value = c switch { 0 => i + 1, 5 => e.Amount, 6 when !e.ReviewPending => SalaryTrust.Paid(e), 7 when !e.ReviewPending => SalaryTrust.Remaining(e), _ => null };
                }
                else if (c == 7) value = SalaryTrust.Outstanding(entries);
                body.Append(value is { } v ? $"<c r=\"{reference}\" s=\"6\"><v>{v.ToString(CultureInfo.InvariantCulture)}</v></c>" : XlsxReport.Text(reference, sheet.Rows[i][c], 4));
            }
            body.Append("</row>");
        }
        var widths = string.Concat(sheet.Columns.Select((c, i) => $"<col min=\"{i + 1}\" max=\"{i + 1}\" width=\"{c.Width.ToString(CultureInfo.InvariantCulture)}\" customWidth=\"1\"/>"));
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
            "<sheetPr><pageSetUpPr fitToPage=\"1\"/></sheetPr><sheetViews><sheetView rightToLeft=\"true\" workbookViewId=\"0\"><pane ySplit=\"3\" topLeftCell=\"A4\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>" +
            $"<cols>{widths}</cols><sheetData>{body}</sheetData><mergeCells count=\"2\"><mergeCell ref=\"A1:{last}1\"/><mergeCell ref=\"A2:{last}2\"/></mergeCells>" +
            "<pageMargins left=\"0.4\" right=\"0.4\" top=\"0.5\" bottom=\"0.5\" header=\"0.3\" footer=\"0.3\"/><pageSetup paperSize=\"9\" orientation=\"landscape\" fitToWidth=\"1\" fitToHeight=\"0\"/></worksheet>";
        var sheets = new List<(string,string)>{("الأمانات",xml)};
        if(fullExcel) sheets.Add(("تفاصيل القيود والصرف",DetailWorksheet(entries,books)));
        if(fullExcel)sheets.Add(("حركات الصرف",Movements(entries,cancelled)));
        return XlsxReport.Package(sheets, XlsxReport.Styles, "$1:$3");
    }

    static string Movements(IReadOnlyList<SalaryTrustEntry> entries,IReadOnlyList<CancelledPayment>? cancelled){
        var rows=new List<string[]>();
        void Add(string id,string name,int year,int month,SalaryTrustPayment p,string state,string? date="",string? reason="")=>
            rows.Add([name,SalaryTrust.MonthLabel(year,month),state,p.Amount.ToString(CultureInfo.InvariantCulture),p.BookNumber,p.BookDate,p.Note,date??"",reason??"",id,p.Id]);
        foreach(var entry in entries){
            foreach(var p in entry.Payments)Add(entry.Id,entry.Name,entry.Year,entry.Month,p,SalaryTrust.PaymentStatus(entry));
            if(entry.LegacyPaid)Add(entry.Id,entry.Name,entry.Year,entry.Month,new("",entry.Amount,"",entry.ImportedPaymentDate??"",""),"صرف سابق");
        }
        foreach(var c in cancelled??[])Add(c.EntryId,c.Name,c.Year,c.Month,c.Payment,"ملغى",c.CancelledOn,c.Reason);
        var labels=new[]{"الاسم","الشهر","الحالة","المبلغ","رقم الكتاب","تاريخه","الملاحظة","تاريخ الإلغاء","السبب","معرف القيد","معرف الحركة"};
        var xml=new StringBuilder("<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView rightToLeft=\"1\" workbookViewId=\"0\"/></sheetViews><cols><col min=\"1\" max=\"11\" width=\"25\" customWidth=\"1\"/></cols><sheetData>");
        int n=0;
        foreach(var row in rows.Prepend(labels)){
            if(++n>1048576)throw new InvalidDataException("تجاوز عدد الحركات سعة الورقة.");
            xml.Append($"<row r=\"{n}\">");
            for(int i=0;i<row.Length;i++){
                string cell=XlsxReport.Letter(i)+n;
                xml.Append(n>1 && i==3?$"<c r=\"{cell}\"><v>{row[i]}</v></c>":XlsxReport.Text(cell,row[i],n==1?3:4));
            }
            xml.Append("</row>");
        }
        return xml.Append("</sheetData></worksheet>").ToString();
    }

    static string DetailWorksheet(IReadOnlyList<SalaryTrustEntry> entries,IReadOnlyList<ArchiveBook>? books){
        var titles=(books??[]).ToDictionary(b=>b.Id,b=>b.Title);
        var xml=new StringBuilder("<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView rightToLeft=\"1\" workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" state=\"frozen\"/></sheetView></sheetViews><cols><col min=\"1\" max=\"13\" width=\"24\" customWidth=\"1\"/></cols><sheetData>");
        int row=0;
        void Write(string[] values,long? payment=null){
            if(++row>1048576)throw new InvalidDataException("تفاصيل الدفعات تتجاوز سعة ورقة Excel.");
            xml.Append($"<row r=\"{row}\">");
            for(int i=0;i<values.Length;i++){
                string cell=XlsxReport.Letter(i)+row.ToString(CultureInfo.InvariantCulture);
                xml.Append(i==9 && payment.HasValue ? $"<c r=\"{cell}\" s=\"6\"><v>{payment.Value.ToString(CultureInfo.InvariantCulture)}</v></c>" : XlsxReport.Text(cell,values[i],row==1?3:4));
            }
            xml.Append("</row>");
        }
        Write(["الاسم","الشهر","الرتبة","محل العمل","حالة القيد / ملاحظات الملف","ملاحظة القيد","حالة الصرف الأصلية","تاريخ الصرف المستورد","الكتب المرتبطة","مبلغ الدفعة","رقم الكتاب","تاريخ الكتاب","ملاحظة الصرف"]);
        foreach(var e in entries){
            string[] info=[e.Name,SalaryTrust.MonthLabel(e.Year,e.Month),e.Rank,e.Workplace,e.CaseStatus,e.Note,e.ImportedStatus,e.ImportedPaymentDate??"",string.Join("، ",(e.BookIds??[]).Select(id=>Guid.TryParse(id,out var guid) && titles.TryGetValue(guid,out var title)?title:id))];
            if(e.Payments.Count==0)Write([..info,"","","",""]);
            foreach(var p in e.Payments)Write([..info,"",p.BookNumber,p.BookDate,p.Note],p.Amount);
        }
        return xml.Append("</sheetData></worksheet>").ToString();
    }
}
