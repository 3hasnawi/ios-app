using ClosedXML.Excel;
using UglyToad.PdfPig;
using A=SalaryDesktop.Core;

static class TrustReportChecks
{
    internal static void Run(A.ReportAssets assets,Action<bool,string> check){
        var entries=Enumerable.Range(1,125).Select(i=>new A.SalaryTrustEntry(Guid.NewGuid().ToString(),
            "منتسب تجريبي "+i,"رقيب","قسم تجريبي",2026,i<=110?12:11,i==101?1_234_567_890_123_456:231000+i,
            "",i==100?string.Join(" ",Enumerable.Repeat("ملاحظة طويلة",20)):"","",i%4==0,i%4==1,
            i%4==2?[new(Guid.NewGuid().ToString(),2000,"","2026-12-20","")]:[],LocallyManaged:true)).ToArray();
        var ledger=new A.SalaryTrustLedger(2,entries,true);
        void Report(string label,IReadOnlyList<A.SalaryTrustEntry> rows){
            var sheet=A.SalaryTrustReports.Sheet(ledger,rows,"اختبار",label,"","");
            var pdf=A.SalaryTrustReports.Pdf(sheet,assets,DateTime.UtcNow);
            using var doc=PdfDocument.Open(pdf);
            using var excel=new XLWorkbook(new MemoryStream(A.SalaryTrustReports.Excel(sheet,rows)));
            var tab=excel.Worksheet(1);
            check(doc.NumberOfPages>0 && sheet.Rows.Count==rows.Count+1 &&
                rows.Select((e,i)=>tab.Cell(i+4,1).GetValue<int>()==i+1 && tab.Cell(i+4,2).GetString()==e.Name &&
                tab.Cell(i+4,6).GetValue<long>()==e.Amount && (e.ReviewPending?
                    tab.Cell(i+4,8).GetString()=="—":tab.Cell(i+4,8).GetValue<long>()==A.SalaryTrust.Remaining(e))).All(ok=>ok)
                && tab.Cell(rows.Count+4,8).GetValue<long>()==A.SalaryTrust.Outstanding(rows),"trust PDF and Excel "+label);
        }
        Report("results",entries);
        Report("selected-101",entries.Take(101).Reverse().ToArray());
        Report("person",entries.Take(1).ToArray());
        foreach(var filter in A.SalaryTrust.Filters)
            Report(filter.Filter.ToString(),A.SalaryTrustReports.Filtered(entries,202612,filter.Filter,"تجريبي"));
        var month=A.SalaryTrustReports.MonthlySheet(ledger,2026,12,"اختبار");
        using var monthly=PdfDocument.Open(A.ReportPdf.Generate([month],assets,DateTime.UtcNow));
        check(month.Rows.Count==110 && monthly.NumberOfPages>1 && month.Total==entries.Take(110).Sum(e=>e.Amount),
            "monthly PDF past 101 independent of filters");
        bool rejected=false;
        try{Report("empty",[]);}catch(InvalidDataException){rejected=true;}
        check(rejected,"empty trust selection is rejected");
    }
}
