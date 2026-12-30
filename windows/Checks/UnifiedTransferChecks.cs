using AnbarPayroll;
using A=SalaryDesktop.Core;
using System.Text.Json;
static partial class UnifiedChecks
{
    static void Transfers(string root,Action<bool,string> check){
        const string m="كانون الأول 2026",n="كانون الثاني 2027";
        A.Employee Person(string name,int amount,string number)=>new(m,name,"شرطي","المركز",1000,null,
            JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{"مجموع استقطاعات المصارف",amount.ToString()},{"الرقم الموحد",number},{"طريقة الدفع","بطاقة"}}),null);
        A.Deduction D(string name,int value)=>new(m,name,"جهة",value,"","");
        var store=new Store(Path.Combine(root,"audit"),true);
        var a=Person("اسم أول",100,"01");var b=Person("اسم ثان",200,"٢");
        store.ApplyExcel(new(m,[a,b],[D(a.Name,200),D(b.Name,100)],[]),null);
        var s=store.Snapshot(m);
        check(Store.PendingNames(s,m).Select(x=>x.Agencies-x.Banks).Order().SequenceEqual(new decimal?[]{-100,100}),"offset differences");
        check(Store.PendingNames(s with{Deductions=[D(a.Name,30),D(a.Name,70),D(b.Name,200),D(a.Name,40) with{Title="تضمين"}]},m).Length==0,"multiple sources without guarantee");
        b=b with{Name=a.Name};
        A.PayrollImportPreview data=new(m,[a,b],[D(a.Name,300)],[]);
        store.ApplyExcel(data,store.Active);
        s=store.Snapshot(m);
        var hash=Store.PendingNames(s,m).Single().Fingerprint!;
        check(hash?.Length==64 && Store.PendingNames(s with{Employees=[a,Person(a.Name,200,"١")]},m).Single().Fingerprint==null &&
            Store.PendingNames(s with{Employees=[b,a]},m).Single().Fingerprint==hash,"duplicate payroll-only normalized identity and stable digest");
        var sample=s with{Employees=[Person(a.Name,100000,"123"),Person(a.Name,150000,"124")],Deductions=[D(a.Name,250000)]};
        check(Store.PendingNames(sample,m).Single().Fingerprint?.Length==64 &&
            Store.PendingNames(sample with{Deductions=[D(a.Name,249999)]},m).Single().Fingerprint==null &&
            Store.PendingNames(sample with{Employees=[Person(a.Name,100000,"123"),Person(a.Name,150000,"0000")]},m).Single().Fingerprint==null &&
            Store.PendingNames(sample with{Employees=[Person(a.Name,100000,"123"),Person(a.Name+"ر",150000,"124")]},m).Length==2,"100000 + 150000 vs 250000, one dinar, missing id and different names");
        var sharedName="منتسب تجريبي";
        var first=Person(sharedName,100000,"1234") with{Rank="رتبة",Workplace="قسم"};
        var second=Person(sharedName,150000,"٥٦٧٨") with{Rank="رتبة",Workplace="قسم"};
        var apple=s with{Employees=[first,second],Deductions=[D(sharedName,250000)]};
        const string shared="64D6AC32EE3D79CC8558D90579CDA485B4E3E4BC266786979C60045F2C05268E";
        var actual=Store.PendingNames(apple,m).Single().Fingerprint;
        check(actual==shared && Store.PendingNames(apple with{Employees=[second,first]},m).Single().Fingerprint==shared &&
            Store.PendingNames(apple with{Employees=[first with{Details=Person(sharedName,150000,"1234").Details},second with{Details=Person(sharedName,100000,"٥٦٧٨").Details}]},m).Single().Fingerprint!=shared,
            "Mac and iPhone December digest, reversed rows and swapped amounts "+actual);
        store.ConfirmDeductionName(s,m,hash!);
        s=store.Snapshot(m);
        check(Store.PendingNames(s,m).Length==0 && Store.PendingNames(s with{Employees=[a,b with{Rank="مفوض"}]},m).Length==1,"approval review invalidated by source change");
        MonthlyApproval Record(int period,string month)=>new(Guid.NewGuid(),period,month,1,null,300,[],[],"دافع","",[],A.MobileTaxLedger.FromFood(period,10000),[new("ملف","pdf",[1])]);
        var reviews=new Store(Path.Combine(root,"review-exchange"));
        reviews.Import(store.Archive);
        check(Store.PendingNames(reviews.Snapshot(m),m).Length==0,"duplicate review persists in ZIP after reopening");
        store.PersistApproval(store.Snapshot(),Record(202612,m),false);
        store.PersistApproval(store.Snapshot(),Record(202701,n),false);
        check(Reject(()=>store.ApplyImportBatch(store.Active,[x=>x.ApplyExcel(data,x.Active),x=>throw new InvalidDataException()])) &&
              Store.PendingNames(store.Snapshot(m),m).Length==0 && MonthlyApproval.Read(store.Snapshot()).All(r=>r.CancelledAt==null),"failed import preserves both approvals and decisions");
        store.ApplyExcel(data with{Employees=[]},store.Active);
        var read=store.Snapshot(m);
        check(Store.PendingNames(read,m).Length==1 && MonthlyApproval.Read(read).Single(x=>x.Month==m) is {CancelledAt:not null,Files.Length:0} &&
              MonthlyApproval.Read(read).Single(x=>x.Month==n).CancelledAt==null &&
              A.MobileTaxLedger.Read(read.SettingsPlists[A.BankReconciliation.SettingsKey]).Keys.SequenceEqual([202701]),"reimport revokes only one month, files and derived tax");
        string path=Path.Combine(root,"rollback.zip");
        string stamp=store.WorkspaceStamp;
        store.SaveRestoreCopy(path,stamp);
        using(var test=store.PrepareWorkspace(path,true)!){
            check(Reject(()=>store.SaveRestoreCopy(path,stamp)) && store.ReviewRestore(test,stamp).Count==0,"re-open verified rollback without overwriting destination");
            store.ApplyExcel(data with{Deductions=[D(a.Name,301)]},store.Active);
            var losses=store.ReviewRestore(test,store.WorkspaceStamp);
            check(losses.Count==1 && losses.Single().Section=="الاستقطاعات" && Reject(()=>store.ApplyWorkspace(path,stamp,test)) &&
                store.Snapshot(m).Deductions.Single().Amount==301,"detect changed row, cancellation and stale restore preserve data");
        }
        A.ExecutionAccount account=new("صندوق شهداء الشرطة",AccountingTests.Iban("RDBA",5),"مصرف الرشيد","RDBAIQBA111",null);
        A.TransferEntry Entry(string title,int amount)=>new("deduction|"+title,m,title,amount,1,0,account,A.TransferGroup.OtherBanks,account.Entity,false);
        var pending=Entry("معلق",5) with{Group=A.TransferGroup.Unresolved,Account=null};
        var group=A.TransferGroup.OtherBanks;
        A.TransferSnapshot plan=new(m,"دافع",AccountingTests.Iban("RAFB",88),
            [Entry(account.Entity+" (عقد إطعام)",300),Entry(account.Entity+" (تبرعات)",200),Entry(account.Entity+" (تسليف)",100),pending],[]);
        var book=A.GroupLetterPreparation.Prepare(plan,group,new(2026,12,1));
        var invalid=plan with{Entries=[plan.Entries[0] with{MissingAmounts=1},..plan.Entries.Skip(1)]};
        check(Reject(()=>A.GroupLetterPreparation.Prepare(invalid,group,new(2026,12,1))) &&
            Reject(()=>A.TransferPreparation.VerifyCsv(book.Csv,invalid,group,new(2026,12,1))),"invalid member blocks group letter, CSV generation and verification");
        check(book.Total==600 && book.Lines.DistinctBy(x=>x.Title).Count()==3 && Reject(()=>A.TransferPreparation.RequireGroup(plan)),"independent group, three lines, approval blocked");
        check(Reject(()=>A.TransferPreparation.MakeCsv(plan with{Entries=[..plan.Entries,pending with{Account=account with{Entity="آخر"},Id="x"}]},group,new(2026,12,1))),"conflicting owner outside group blocks export");
    }
}