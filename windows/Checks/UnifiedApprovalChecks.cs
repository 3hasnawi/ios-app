using AnbarPayroll;
using A=SalaryDesktop.Core;
using System.Text.Json;
static partial class UnifiedChecks
{
    static void Approval(string root,Action<bool,string> check){
        const string m="كانون الأول 2026";
        var store=new Store(Path.Combine(root,"approve"),true);
        A.ExecutionAccount account=new("مصرف الرشيد",AccountingTests.Iban("RDBA",73),"مصرف الرشيد","RDBAIQBA111",null);
        A.Employee pay=new(m,"اسم تجريبي","شرطي","مركز",1000,JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,decimal>{{"شركة عراق الجوال",0}}),JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{
            {"مجموع استقطاعات المصارف","100"},{"طريقة الدفع","بطاقة"},{"صندوق الشهداء","0"},{"الرعاية الصحية","0"},
            {"نشاط رياضي","0"},{"ضريبة","0"},{"الحماية الاجتماعية","0"},{"شركة عراق الجوال","0"}}),null);
        A.Deduction cut=new(m,pay.Name,account.Entity,100,"","شرطي");
        A.PayrollImportPreview import=new(m,[pay],[cut],[]);
        store.ApplyExcel(import,null);
        store.SaveAccounts(store.Snapshot(m),"الدافع",AccountingTests.Iban("RAFB",33),[account]);
        var s=store.Snapshot(m);
        var plan=A.TransferPreparation.Prepare(s,m);
        var date=DateTimeOffset.UtcNow;
        var csv=A.TransferPreparation.MakeCsv(plan,A.TransferGroup.OtherBanks,A.BankReconciliation.BaghdadDay(date));
        var builder=new UglyToad.PdfPig.Writer.PdfDocumentBuilder();
        builder.AddPage(300,300);
        string title="مجموعة الرشيد والمصارف الأخرى";
        var e=plan.Entries.Single();
        var record=new MonthlyApproval(Guid.NewGuid(),202612,m,date.ToUnixTimeSeconds(),null,100,
            [new(e.Id,e.Title,100,100,0,[title],[])],[],plan.Payer,plan.PayerAccount,
            [new(e.Title,e.Beneficiary,e.Account,e.Amount,"otherBanks")],A.MobileTaxLedger.FromFood(202612,0),
            [new(title,"pdf",builder.Build()),new(title,"csv",csv)]);
        var revision=store.Active;
        check(Reject(()=>store.ChangeApproval(s,record with{Files=[record.Files[0]]},false)) &&
            Reject(()=>store.ChangeApproval(s,record with{Files=[record.Files[0],new(title,"csv",[1,2])]},false)) &&
            Reject(()=>store.ChangeApproval(s,record with{Rows=[record.Rows[0] with{Current=99}]},false)) &&
            store.Active==revision,"approval rejects missing and mismatched CSV or wrong allocation before write");
        var mismatch=A.SalaryTrust.AddPayrollCash(A.SalaryTrust.Empty,202612,[pay with{
            Details=JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{"طريقة الدفع","كاش"}})}]);
        store.Rewrite(store.Active,null,new Dictionary<string,byte[]>{{A.SalaryTrust.SettingsKey,A.SalaryTrust.Plist(mismatch)}});
        s=store.Snapshot(m);
        var cash=Store.CashWarning(s,m)??throw new Exception("expected cash advisory");
        check(Reject(()=>store.ChangeApproval(s,record,false)),"cash warning requires explicit review");
        var reviewed=record with{Warnings=[cash]};
        store.ChangeApproval(s,reviewed,false);
        check(MonthlyApproval.Read(store.Snapshot()).Single(x=>x.CancelledAt==null).Warnings.Single()==cash &&
            A.SalaryTrust.StatementRows(A.SalaryTrust.ReadFromBackup(store.Snapshot()),202612).Single().Amount==1000,
            "cash-only advisory allowed, unchanged underlying ledger");
        store.ChangeApproval(store.Snapshot(),reviewed,true);
        store.ApplyExcel(import,store.Active);
        foreach(var preview in new[]{import with{Deductions=[]},import,import with{Employees=[]}}){
            s=store.Snapshot(m);
            record=record with{Id=Guid.NewGuid()};
            store.ChangeApproval(s,record,false);
            check(MonthlyApproval.Read(store.Snapshot()).Single(x=>x.CancelledAt==null).Files.Length==2 &&
                Reject(()=>store.ChangeApproval(s,record,false)),"complete approval and stale rejection");
            store.ApplyExcel(preview,store.Active);
            check(MonthlyApproval.Read(store.Snapshot()).All(x=>x.CancelledAt!=null&&x.Files.Length==0),"successful reimport revokes approval and files");
        }
    }
}