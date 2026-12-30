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
        if(!A.SalaryTrust.Periods(ledger).Any(p=>p/100==year) || month is <1 or >12)
            throw new InvalidDataException("اختر سنة من دفتر الأمانات.");
        var scoped=ledger with{Entries=ledger.Entries.Where(e=>e.Year==year&&(month==null||e.Month==month)).ToArray(),
            CashMonths=ledger.CashMonths?.Where(x=>x.Period/100==year&&(month==null||x.Period%100==month)).ToArray()};
        var audit=CheckTrust(scoped,source.Months);
        var header=A.ReportSheet.HeaderFor(source);
        var sheets=new List<(string,A.ReportSheet)>();
        for(int i=month??1;i<=(month??12);i++){
            token.ThrowIfCancellationRequested();
            var sheet=A.SalaryTrustReports.MonthlySheet(audit.Report,year,i,header,
                allowEmpty:month==null || A.SalaryTrust.Periods(scoped).Contains(year*100+i));
            sheets.Add((A.EmployeeDeductions.MonthTitles[i-1],sheet));
        }
        if(source.SourcePath!=DataPath)throw new IOException("تغيّرت النسخة أثناء إعداد الكشف. أعد المحاولة.");
        return new(sheets,audit.Warnings);
    }
}
