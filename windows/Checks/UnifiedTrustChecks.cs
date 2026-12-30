using AnbarPayroll;
using A=SalaryDesktop.Core;
using T=SalaryDesktop.Core.SalaryTrust;
using System.Text.Json;

static partial class UnifiedChecks
{
    static void Trust(string dir,Action<bool,string> check){
        const string month="تشرين الثاني 2026",name="محمد صالح كريم حسن";
        A.Employee Pay(long amount,string who=name,string method="كاش",string id="٠١٢٣")=>new(month,who,"رقيب","وحدة "+amount,amount,null,
            JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{"طريقة الدفع",method},{"الرقم الموحد",id}}),null);
        A.SalaryTrustLedger Update(A.SalaryTrustLedger s,A.Employee row)=>T.AddPayrollCash(s,202611,[row]);
        var first=Update(T.Empty,Pay(1000));
        var a=first.Entries.Single();
        A.SalaryTrustPayment Payment(long n)=>new(Guid.NewGuid().ToString(),n,"كتاب","2027-01-12","ملاحظة");
        var payment=Payment(600);
        var paid=first with{Entries=[a with{Payments=[payment]}]};
        var raised=Update(paid,Pay(1200));
        var lower=Update(raised,Pay(500));
        var card=Update(lower,Pay(500,name,"بطاقة"));
        var returned=Update(card,Pay(1000));
        check(T.Outstanding(raised.Entries)==600 && raised.Entries.Single().Workplace=="وحدة 1200" &&
            lower.Entries.Single().CashDetached==true && T.Outstanding(lower.Entries)==0 && T.StatementRows(lower,202611).Single().Amount==500 &&
            card.CashMonths!.Single().Rows.Length==0 && returned.Entries.Single().Payments.Single()==payment &&
            T.Outstanding(returned.Entries)==400,"cash 1000 -> 1200 -> 500 -> card -> cash, no negative or duplicate payment");
        var cancelled=T.CancelPayment(lower,a.Id,payment.Id,"تصحيح");
        check(T.Outstanding(cancelled.Entries)==500 && T.CancelPayment(card,a.Id,payment.Id,"تصحيح").Entries.Single().CashDetached==true,
            "cancellation reconnects only matching saved list");
        A.BackupSnapshot Ledger(A.SalaryTrustLedger ledger)=>new("","",16,[],[],[],0,[],[],new Dictionary<string,byte[]>{{T.SettingsKey,T.Plist(ledger)}});
        check(Store.CompareInventory(Ledger(paid),Ledger(first)).Any(x=>x.Section=="حركات الصرف") &&
            Store.CompareInventory(Ledger(first),Ledger(paid)).Count==0 &&
            Store.CompareInventory(Ledger(cancelled),Ledger(lower)).Any(x=>x.Detail.Contains("سيعود")),"payment loss, addition only, cancelled payment resurrection");
        var link=Guid.NewGuid().ToString();
        var p=Payment(300);var q=Payment(700);
        var both=first with{Entries=[a with{BookIds=[link],Payments=[p,q]}]};
        var less=T.CancelPayment(both,a.Id,p.Id,"سبب");
        var none=T.CancelPayment(less,a.Id,q.Id,"سبب");
        check(T.Outstanding(less.Entries)==300 && T.Paid(less.Entries.Single())==700 && !T.CanDelete(none.Entries.Single()) &&
            Reject(()=>T.CancelPayment(less,a.Id,p.Id,"مرة أخرى")) && Reject(()=>T.CancelPayment(less,a.Id,q.Id," ")) &&
            T.Decode(T.Encode(none)).CancelledPayments!.Length==2,"specific payment cancellation, reason, duplicate and linked deletion");
        var old=Update(T.Empty,Pay(1000000));
        var original=old.Entries.Single() with{Payments=[Payment(600000)],BookIds=[link]};
        old=old with{Entries=[original]};
        var repriced=Update(old,Pay(800000));
        var insufficient=Update(repriced,Pay(500000));
        check(T.StatementRows(repriced,202611).Single().Amount==800000 && T.Outstanding(repriced.Entries)==200000 &&
            T.StatementRows(insufficient,202611).Single().Amount==500000 && T.Outstanding(insufficient.Entries)==0 &&
            insufficient.Entries.Single().CashDetached==true && insufficient.Entries.Single().Payments.Single()==original.Payments.Single() &&
            insufficient.Entries.Single().BookIds!.Single()==link,"1000000 cash, paid 600000, reprice 800000 then 500000 without changing payment or book");
        var renamed=Pay(1000000,"محمد صالح كريم حسين");
        var pending=Update(old,renamed);
        var fresh=pending.Entries.Single(T.PendingName);
        pending=Update(T.Decode(T.Encode(pending)),Pay(1000000,renamed.Name,"كاش",""));
        check(T.Outstanding(pending.Entries)==0 && pending.Entries.Any(T.PendingName),"name review survives missing ID, restart, deferred decision");
        var same=T.ResolveName(pending,fresh.Id,original.Id);
        var different=T.ResolveName(pending,fresh.Id,null);
        check(T.Outstanding(same.Entries)==400000 && same.Entries.Single().Id==original.Id &&
            same.Entries.Single().BookIds!.Single()==link && T.StatementRows(same,202611).Single().Id==original.Id &&
            T.Outstanding(different.Entries)==1000000 && Update(different,renamed).Entries.Count==2,"paid name review merge and separate");
        check(Update(old,Pay(1000000,"محمد صالح كريم محمود","كاش","")).Entries.Any(T.PendingName) &&
            Update(old,Pay(1000000,"محمد صالح كريم حسن جابر","كاش","")).Entries.Any(T.PendingName),"changed or added name segment prompts review without unified ID");
        var payroll=Pay(1000);
        check(Store.CashWarning(Ledger(paid) with{Employees=[payroll]},month)==null &&
            Store.CashWarning(Ledger(card) with{Employees=[payroll]},month)!=null &&
            Store.CashWarning(Ledger(paid) with{Employees=[Pay(1200)]},month)!=null,"cash warning compares original entitlement, including saved empty month");
        check(!Update(pending,Pay(1000000)).Entries.Any(T.PendingName),"original payroll name returns without orphan review");
        var review=new Store(Path.Combine(dir,"held-name"),true);
        review.ApplyExcel(new(month,[Pay(1000000)],[],[]),null);
        var owner=T.ReadFromBackup(review.Snapshot()).Entries.Single();
        review.EditTrust(review.Snapshot(),owner with{Payments=original.Payments});
        review.ApplyExcel(new(month,[renamed],[],[]),review.Active);
        var receiver=new Store(Path.Combine(dir,"received-held-name"),true);
        receiver.Import(review.Archive);
        var reviewSnapshot=receiver.Snapshot();
        var held=T.ReadFromBackup(reviewSnapshot).Entries.Single(T.PendingName);
        check(Reject(()=>receiver.EditTrust(reviewSnapshot,held with{ReviewPending=false,NameReviewIds=null})) &&
            held.NameReviewIds!.Single()==owner.Id && held.AutomaticCash==true,"pending name metadata survives ZIP and cannot be edited around");
        receiver.AppendLocalTrust(receiver.Snapshot(),new(Guid.NewGuid().ToString(),"آخر","","",2025,1,10,"","","",false,false,[]));
        var back=new Store(Path.Combine(dir,"reopened-held-name"));back.Import(receiver.Archive);
        var pendingCopy=T.ReadFromBackup(back.Snapshot());
        var annual=back.TrustStatement(back.Snapshot(),2026);
        using(var excel=new ClosedXML.Excel.XLWorkbook(new MemoryStream(annual.Excel()))){
            check(pendingCopy.Entries.Single(T.PendingName).NameReviewIds!.Single()==owner.Id &&
                excel.Worksheet(11).Cell(4,4).GetDouble()==1000000 &&
                back.TrustStatement(back.Snapshot(),2026,11).Sheets.Single().Sheet.Amounts.Sum()==1000000 &&
                T.Outstanding(pendingCopy.Entries.Where(x=>x.Year==2026))==0,
                "pending name survives unrelated edit and second ZIP with matching annual and monthly original");
        }
        var work=new Store(Path.Combine(dir,"trust"),true);
        work.ApplyExcel(new(month,[Pay(1000)],[],[]),null);
        var item=T.ReadFromBackup(work.Snapshot()).Entries.Single();
        work.EditTrust(work.Snapshot(),item with{Payments=[p,q]});
        check(Reject(()=>work.DeleteTrustEntry(work.Snapshot(),item.Id)) &&
            T.ReadFromBackup(new Store(work.Root,true).Snapshot()).Entries.Single().Payments.SequenceEqual(new[]{p,q}),
            "direct deletion rejected, both original payments retained after reopen");
        work.CancelTrustPayment(work.Snapshot(),item.Id,p.Id,"عكس");
        work.ApplyExcel(new(month,[Pay(1000,name,"بطاقة")],[],[]),work.Active);
        var backup=Path.Combine(dir,"transfer.zip");work.ExportBackup(backup);
        var copy=new Store(Path.Combine(dir,"copy"),true);copy.Import(backup);
        var before=T.ReadFromBackup(copy.Snapshot());
        copy.AppendLocalTrust(copy.Snapshot(),new(Guid.NewGuid().ToString(),"قيد آخر","","",2025,2,3,"","","",false,false,[]));
        var again=new Store(copy.Root,true);
        again.ExportBackup(Path.Combine(dir,"again.zip"));
        var final=new Store(Path.Combine(dir,"final"));final.Import(Path.Combine(dir,"again.zip"));
        var after=T.ReadFromBackup(final.Snapshot());
        var sheet=A.SalaryTrustReports.Sheet(after,after.Entries,"اختبار","كل الأشهر","كل الحالات","");
        using(var excel=new ClosedXML.Excel.XLWorkbook(new MemoryStream(A.SalaryTrustReports.Excel(sheet,after.Entries,true,[],after.CancelledPayments)))){
            var moves=excel.Worksheet("حركات الصرف");
            check(moves.CellsUsed().Any(c=>c.GetString()==p.Id) && moves.CellsUsed().Any(c=>c.GetString()==q.Id),"Excel includes both detached payment and cancellation after return");
        }
        check(T.Encode(before).SequenceEqual(T.Encode(after with{Entries=after.Entries.Take(1).ToArray()})) &&
            after.CashMonths!.Single().Rows.Length==0 && after.Entries.First().CashDetached==true &&
            after.Entries.First().CashUnifiedId=="0123" && after.CancelledPayments!.Single().Payment==p &&
            final.TrustStatement(final.Snapshot(),2026).Sheets[10].Sheet.Rows.Count==0,"optional cash fields, empty list and cancellation survive unrelated edit and two restores");
    }
}