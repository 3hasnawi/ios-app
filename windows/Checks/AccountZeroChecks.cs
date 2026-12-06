using AnbarPayroll;
using ClosedXML.Excel;

internal static class AccountZeroChecks
{
    public static void Run(string dir,Action<bool,string> check)
    {
        string file=Path.Combine(dir,"account-zero.xlsx");
        using(var book=new XLWorkbook()){
            var first=book.Worksheets.Add("بيانات");first.Cell(1,1).Value="دائرة تجريبية / آذار 2027";
            for(int i=0;i<AccountZeroForm.Fields.Length;i++)first.Cell(3,i+1).Value=AccountZeroForm.Fields[i];
            first.Cell(4,1).Value=1;first.Cell(4,5).Value="001000";
            first.Cell(4,11).Value="صفر";first.Cell(4,15).Value=new DateTime(2027,3,23);
            first.Cell(4,16).Value=new DateTime(2027,3,30);
            book.Worksheets.Add("سجل إضافي").Cell(1,1).Value="خارج الكشف";book.SaveAs(file);
        }
        var doc=AccountZeroForm.Import(file);
        check(doc is {Title:"دائرة تجريبية",Month:"آذار 2027"} && doc.Accounts.Count==1 &&
            doc.Accounts[0][4]=="001000" && doc.Accounts[0][10]=="صفر" && doc.Accounts[0][14]=="2027/03/23" &&
            doc.Accounts[0][15]=="2027/03/30","first worksheet preserves account identifiers, literal balance and dates");
        var store=new Store(Path.Combine(dir,"form-device"));
        var initial=store.SaveAccountZero(null,doc);
        var edited=doc with {Month="نيسان 2027",Accounts=[doc.Accounts[0].ToArray()]};
        edited.Accounts[0][10]="1,250";edited.Accounts[0][14]="2027/04/22";edited.Accounts[0][15]="2027/04/30";
        var updated=store.SaveAccountZero(initial,edited);
        var receiver=new Store(Path.Combine(dir,"form-receiver"));receiver.Import(updated.SourcePath);
        var restored=AccountZeroForm.Open(receiver.Snapshot(),"");
        check(restored.Month==edited.Month && restored.Accounts.Single().SequenceEqual(edited.Accounts.Single()),
            "all four account zeroing edits survive a standalone backup and restore");
        var report=restored.Report();
        check(report.Sheets.Count==1 && report.Sheets[0].Columns.Length==16 && report.Html().Contains("1,250"),"preview uses only the account sheet");
    }
}
