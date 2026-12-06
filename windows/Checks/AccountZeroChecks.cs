using AnbarPayroll;

internal static class AccountZeroChecks
{
    public static void Run(string dir,Action<bool,string> check)
    {
        var doc=AccountZeroForm.Open(null,"آذار 2027");
        check(doc.Month=="آذار 2027" && doc.Accounts.Count==1 && doc.Accounts[0].Length==16 &&
            doc.Accounts[0][3]=="الرافدين" && doc.Accounts[0][10]=="صفر" && doc.Accounts[0][14]=="" && doc.Accounts[0][15]=="",
            "first open previews the bundled form before any import or save");
        doc.Accounts[0][4]="001000";
        var store=new Store(Path.Combine(dir,"form-device"));
        var initial=store.SaveAccountZero(null,doc);
        var edited=doc with {Month="نيسان 2027",Accounts=[doc.Accounts[0].ToArray()]};
        edited.Accounts[0][10]="1,250";edited.Accounts[0][14]="2027/04/22";edited.Accounts[0][15]="2027/04/30";
        var updated=store.SaveAccountZero(initial,edited);
        var receiver=new Store(Path.Combine(dir,"form-receiver"));receiver.Import(updated.SourcePath);
        var restored=AccountZeroForm.Open(receiver.Snapshot(),"أيار 2027");
        check(restored.Month==edited.Month && restored.Accounts.Single().SequenceEqual(edited.Accounts.Single()),
            "all four account zeroing edits survive a standalone backup and restore");
        var report=restored.Report();
        check(report.Sheets.Count==1 && report.Sheets[0].Columns.Length==16 && report.Html().Contains("1,250"),"preview uses only the account sheet");
    }
}
