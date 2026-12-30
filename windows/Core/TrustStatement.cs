using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record TrustReport(IReadOnlyList<(string Name,A.ReportSheet Sheet)> Sheets, IReadOnlyList<string> Notices)
{
    public byte[] Excel()=>A.XlsxReport.Generate(Sheets);
}

public sealed partial class Store
{
    public TrustReport TrustStatement(A.BackupSnapshot source,int year,int? month=null,CancellationToken token=default)
    {
        if(source.SourcePath!=DataPath)throw new IOException("تغيّرت النسخة. أعد فتح الأمانات.");
        var ledger=A.SalaryTrust.ReadFromBackup(source);
        if(!ledger.Entries.Any(e=>e.Year==year) || month is <1 or >12)
            throw new InvalidDataException("اختر سنة من دفتر الأمانات.");
        var selected=source.Months.Where(m=>m.EmployeeCount>0)
            .Select(m=>(Month:m,Period:Arabic.Period(m.Name)))
            .Where(x=>x.Period>=A.SalaryTrust.FirstCashMonth && x.Period/100==year && (month==null||x.Period%100==month))
            .ToArray();
        PreparePersonIndex(Path.GetDirectoryName(source.SourcePath)!);
        var audit=CheckTrust(ledger,selected.Select(x=>x.Month).ToArray());
        if(audit.Invalid.Count>0)throw new InvalidDataException(string.Join(Environment.NewLine,audit.Warnings.Take(6)));
        var header=A.ReportSheet.HeaderFor(source);
        var sheets=new List<(string,A.ReportSheet)>();
        for(int i=month??1;i<=(month??12);i++){
            token.ThrowIfCancellationRequested();
            var sheet=A.SalaryTrustReports.MonthlySheet(audit.Report,year,i,header,
                allowEmpty:month==null || selected.Any(x=>x.Period==year*100+i));
            sheets.Add((A.EmployeeDeductions.MonthTitles[i-1],sheet));
        }
        if(source.SourcePath!=DataPath)throw new IOException("تغيّرت النسخة أثناء إعداد الكشف. أعد المحاولة.");
        return new(sheets,audit.Warnings);
    }
}
