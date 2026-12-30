using AnbarPayroll;
using System.Text.Json;
using System.IO.Compression;
using A=SalaryDesktop.Core;
using T=SalaryDesktop.Core.SalaryTrust;
const string nov="تشرين الثاني 2026",dec="كانون الأول 2026",jan="كانون الثاني 2027";
A.Employee Pay(string month,string name,string method="كاش",int amount=1000)=>
    new(month,name,"رئيس عرفاء","قسم وهمي",amount,null,JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{"طريقة الدفع",method}}),null);
void Check(bool ok){if(!ok)throw new Exception("Cash reconciliation failed");}
void Reject(Action f){try{f();}catch(InvalidDataException){return;}throw new Exception("Ambiguous payroll accepted");}
var first=T.AddPayrollCash(T.Empty,202611,[Pay(nov,"تجربة")]);
var both=T.AddPayrollCash(first,202612,[Pay(dec,"تجربة"),Pay(dec,"صفر","كاش",0)]);
var corrected=T.AddPayrollCash(both,202612,[Pay(dec,"تجربة","بطاقة"),Pay(dec,"بديل")]);
Check(corrected.Entries.Count==2 && corrected.Entries[0]==first.Entries.Single() && corrected.Entries.Last().Name=="بديل");
var later=T.AddPayrollCash(corrected,202701,[Pay(jan,"تجربة")]);
Check(later.Entries.Count==3 && T.AddPayrollCash(later,202701,[Pay(jan,"تجربة")])==later);
Check(T.AddPayrollCash(later,202610,[Pay("تشرين الأول 2026","قديم")])==later);
Reject(()=>T.AddPayrollCash(first,202612,[Pay(dec,"تجربة"),Pay(dec,"تجربة","بطاقة")]));
Reject(()=>T.AddPayrollCash(first,202612,[Pay(dec,"تجربة","كاش بطاقة")]));
Reject(()=>T.AddPayrollCash(first,202612,[Pay(dec,"تجربة","")]));
{
 var orig=T.AddPayrollCash(first,202612,[Pay(dec,"أحمد محمد خليل العسافي","كاش",1000000)]);
 var original=orig.Entries.Last();
 var movement=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),600000,"كتاب 21","2026-12-24","تجريبي");
 var doc=Guid.NewGuid().ToString();
 var paidRow=original with {Payments=[movement],BookIds=[doc],Note="يبقى"};
 var prior=orig with {Entries=[first.Entries.Single(),paidRow]};
 var numbered=prior with {Entries=[first.Entries.Single(),paidRow with {CashUnifiedId="71028"}]};
 var renamed=Pay(dec,"اسم مختلف تماما","كاش",1000000);
 var matched=T.AddPayrollCash(numbered,202612,[renamed with {Details=JsonSerializer.SerializeToUtf8Bytes(
     new Dictionary<string,string>{{"طريقة الدفع","كاش"},{"الرقم الموحد","٧١٠٢٨"}})}]);
 Check(matched.Entries.Last().NameReviewIds.Single()==original.Id);
 Check(T.AddPayrollCash(matched,202612,[renamed]).Entries.Last().NameReviewIds.Single()==original.Id);
 var correctedRow=Pay(dec,"أحمد محمد خليل حسن العسافي","كاش",1000000);
 var reloaded=T.Decode(T.Encode(T.AddPayrollCash(prior,202612,[correctedRow])));
 var heldRow=reloaded.Entries.Last();
 Check(heldRow.NameReviewIds.Single()==original.Id && heldRow.ReviewPending && T.Remaining(heldRow)==0 && !T.CanDelete(heldRow));
 Check(T.AddPayrollCash(reloaded,202612,[correctedRow]).Entries.Last().NameReviewIds.Single()==original.Id);
 Reject(()=>T.ResolveName(reloaded,heldRow.Id,first.Entries.Single().Id));
 var decision=T.ResolveName(reloaded,heldRow.Id,original.Id);
 var persisted=T.Decode(T.Encode(T.AddPayrollCash(decision,202612,[correctedRow])));
 var joined=persisted.Entries.Last();
 Check(persisted.Entries.Count==2 && joined.Id==original.Id && joined.Name==correctedRow.Name && T.Remaining(joined)==400000);
 Check(joined.Payments.Single()==movement && joined.BookIds.Single()==doc && joined.Note==paidRow.Note);
 Check(persisted.CashMonths.Last().Rows.Single().Id==joined.Id && persisted.Entries.First().Id==first.Entries.Single().Id);
 Reject(()=>T.ResolveName(decision,heldRow.Id,original.Id));
 var other=T.AddPayrollCash(T.ResolveName(reloaded,heldRow.Id,null),202612,[correctedRow]);
 Check(other.Entries.Count==3 && T.Remaining(other.Entries.Last())==1000000 && other.Entries[1].Payments.Single()==movement);
 var cancel=T.CancelPayment(reloaded,original.Id,movement.Id,"اختبار");
 Check(cancel.Entries.Last().NameReviewIds==null && cancel.CancelledPayments.Single().Payment==movement);
 var smaller=T.AddPayrollCash(reloaded,202612,[Pay(dec,correctedRow.Name,"كاش",450000)]);
 var detached=T.ResolveName(smaller,heldRow.Id,original.Id).Entries.Last();
 Check(detached.CashDetached==true && T.Remaining(detached)==0 && T.Paid(detached)==movement.Amount);
 Console.WriteLine("PASS trust name review, suspension, partial amount, history, book, stable ID, replay, different person, cancellation and lower amount");
}
var dir=Directory.CreateTempSubdirectory();
try {
 if(Environment.GetEnvironmentVariable("TRUST_HISTORY_RETURN") is string file){
    var returned=new Store(dir.CreateSubdirectory("swift-return").FullName);
    returned.Import(file);
    var r=T.ReadFromBackup(returned.Snapshot());
    Check(r.Entries.Count==3 && r.Entries[1].CashDetached==true && T.Paid(r.Entries[1])==600 &&
          r.CashMonths.Count==2 && r.CashMonths.First().Rows.Count==0 && r.CashMonths.Last().Rows.Single().Amount==1000);
    Console.WriteLine("PASS Swift ZIP reimport");
 }
 var payroll=new Store(dir.CreateSubdirectory("payroll").FullName);
 var status=Pay(nov,"تجريبي أول") with{RawColumns=JsonSerializer.SerializeToUtf8Bytes(new{headers=new[]{"صافي الراتب","ملاحظات"},values=new[]{"1000","مراجعة"}})};
 var plain=Pay(nov,"تجريبي ثان");
 payroll.ApplyExcel(new(nov,[status,plain],[],[]),payroll.Active);
 var original=T.ReadFromBackup(payroll.Snapshot());
 var protectedRow=original.Entries.Single(e=>e.Name==status.Name);
 Check(original.Entries.Count==2 && protectedRow.AutomaticCash==true && protectedRow.CaseStatus=="مراجعة" && protectedRow.Note=="");
 payroll.ApplyExcel(new(nov,[Pay(nov,status.Name,"بطاقة"),Pay(nov,plain.Name,"بطاقة")],[],[]),payroll.Active);
 var restored=new Store(dir.CreateSubdirectory("reopened").FullName);
 restored.Import(payroll.Archive);
 var reopened=restored.Snapshot();
 var actual=T.ReadFromBackup(reopened);
 Check(actual.Entries.Single().Id==protectedRow.Id && actual.Entries.Single().CashDetached==true && actual.CashMonths.Single().Rows.Count==0);
 var result=restored.CheckTrust(actual,reopened.Months);
 Check(result.Warnings.Count==1 && result.Excluded.SetEquals([protectedRow.Id]) && result.Report.Entries.Count==0);
 if(Environment.GetEnvironmentVariable("TRUST_TEST_ZIP") is string output) File.Copy(restored.Archive,output);
 Console.WriteLine("PASS complete payroll reimport and ZIP reopen");
 var store=new Store(dir.CreateSubdirectory("history").FullName);
 var earlier=first.Entries.Single() with {Year=2026, Month=10, AutomaticCash=null, LocallyManaged=null, Note="تاريخي"};
 var opening=new A.SalaryTrustLedger(2,[earlier],true);
 store.ImportTrust(opening,null);
 store.ApplyExcel(new(nov,[status,plain],[],[]),store.Active);
 var paidSource=store.Snapshot();
 var originalId=T.ReadFromBackup(paidSource).Entries.Single(e=>e.Name==status.Name).Id;
 store.PayTrustMonths(paidSource,A.PersonProfiles.Key(status.Name),new Dictionary<string,long>{{originalId,600}});
 var paid=T.ReadFromBackup(store.Snapshot()).Entries.Single(e=>e.Id==originalId);
 var payment=paid.Payments.Single();
 var updated=Pay(nov,status.Name,"كاش",1200) with {Rank="تعديل",Workplace="مكان جديد",RawColumns=JsonSerializer.SerializeToUtf8Bytes(new{headers=new[]{"صافي الراتب","ملاحظات"},values=new[]{"1200","جديد"}})};
 store.ApplyExcel(new(nov,[updated],[],[]),store.Active);
 var current=T.ReadFromBackup(store.Snapshot());
 var active=current.Entries.Single(e=>e.Id==originalId);
 Check(active.Amount==1200 && active.Payments.Single()==payment && T.Remaining(active)==600 && active.Rank==updated.Rank && active.Workplace==updated.Workplace && active.CaseStatus=="جديد");
 store.ApplyExcel(new(nov,[Pay(nov,status.Name,"كاش",500)],[],[]),store.Active);
 var changed=T.ReadFromBackup(store.Snapshot());
 var lower=store.CheckTrust(changed,[]);
 Check(lower.Report.Entries.Last().Amount==500 && lower.Warnings.Single().Contains("100") && lower.Excluded.Contains(originalId));
 Check(T.Remaining(changed.Entries.Last())==0 && changed.Entries.Last().Payments.Single()==payment);
 store.ApplyExcel(new(nov,[Pay(nov,status.Name,"بطاقة"),Pay(nov,"صفر","كاش",0)],[],[]),store.Active);
 store.ApplyExcel(new(dec,[Pay(dec,status.Name)],[],[]),store.Active);
 store.DeletePeriod(nov);
 var copy=new Store(dir.CreateSubdirectory("after-delete").FullName);
 copy.Import(store.Archive);
 if(Environment.GetEnvironmentVariable("TRUST_HISTORY_OUTPUT") is string outPath) File.Copy(copy.Archive,outPath,true);
 var snap=copy.Snapshot();
 var after=T.ReadFromBackup(snap);
 var auditAfter=copy.CheckTrust(after,snap.Months);
 Check(after.Entries.Single(e=>e.Id==originalId).Payments.Single()==payment);
 Check(JsonSerializer.Serialize(after.Entries.First())==JsonSerializer.Serialize(earlier) && auditAfter.Report.Entries.Count==2 && auditAfter.Report.Entries.Last().Month==12);
 Check(auditAfter.Matched.Contains(202611) && auditAfter.Excluded.Contains(originalId));
 Check(A.SalaryTrustReports.MonthlySheet(after,2026,11,"وهمي").Rows.Count==0);
 var sheet=A.SalaryTrustReports.Sheet(after,after.Entries,"وهمي","كل الأشهر","الكل","");
 using(var zip=new ZipArchive(new MemoryStream(A.SalaryTrustReports.Excel(sheet,after.Entries,true)))){
    using var reader=new StreamReader(zip.GetEntry("xl/worksheets/sheet3.xml").Open());
    string xml=reader.ReadToEnd();
    Check(xml.Contains(payment.Id) && xml.Contains("<v>600</v>") && xml.Contains("خارج الرصيد"));
 }
 Reject(()=>copy.PayTrustMonths(snap,A.PersonProfiles.Key(status.Name),new Dictionary<string,long>{{originalId,1}}));
 copy.ApplyExcel(new(nov,[updated],[],[]),copy.Active);
 var back=T.ReadFromBackup(copy.Snapshot()).Entries.Single(e=>e.Id==originalId);
 Check(back.CashDetached!=true && back.Payments.Single()==payment && T.Remaining(back)==600);
 Console.WriteLine("PASS old ledger, changed details and amount, overpayment, no cash, deletion, backup restore, payment sheet, return");
 for(int n=1;n<=12;n++){
    var period=T.MonthLabel(2027,n);
    copy.ApplyExcel(new(period,[Pay(period,"وهمي","بطاقة")],[],[]),copy.Active);
 }
 var rolled=copy.Snapshot();
 Check(rolled.Months.All(m=>m.Name!=nov || m.EmployeeCount==0));
 var reported=copy.CheckTrust(T.ReadFromBackup(rolled),rolled.Months).Report;
 Check(reported.Entries.Single(e=>e.Month==11 && e.Year==2026).Amount==1200);
 Console.WriteLine("PASS retained transfer after payroll rollover");
 var old=both.Entries.Last();
 A.SalaryTrustPayment Payment(long n)=>new(Guid.NewGuid().ToString(),n,"QA","2027-01-12","");
 foreach(var e in new[]{old,old with{LegacyPaid=true},old with{Payments=[Payment(300)]},old with{Payments=[Payment(1000)]},old with{Note="ملاحظة"},old with{ReviewPending=true},old with{CaseStatus="مراجعة"},old with{AutomaticCash=false},old with{BookIds=[Guid.NewGuid().ToString()]}}){
    var saved=both with{Entries=[first.Entries.Single(),e]};
    var audit=store.CheckTrust(saved,[new(dec,2,0)]);
    Check(audit.Invalid.Count==0 && audit.Report.Entries.Count==2 && audit.Report.Entries.Last().Name=="تجربة");
    Check(audit.Excluded.Count==0);
    var replay=T.AddPayrollCash(saved,202612,[Pay(dec,"تجربة","بطاقة")]);
    Check(replay.Entries.Contains(e with{CashDetached=true})==(e!=old));
    Check(saved.Entries.Last()==e);
 }
 Check(store.CheckTrust(both,[]).Report.Entries.Count==2);
 var one=Payment(300); var two=Payment(700);
 var full=old with {Payments=[one,two],BookIds=[Guid.NewGuid().ToString()]};
 var test=both with {Entries=[both.Entries.First(),full]};
 Check(!T.CanDelete(full) && !T.CanDelete(old with{Payments=[one]}) && !T.CanDelete(old with{BookIds=full.BookIds}));
 Reject(()=>T.CancelPayment(test,full.Id,one.Id,"  "));
 var partial=T.CancelPayment(test,full.Id,one.Id,"  تصحيح  ");
 var cancelReopened=T.Decode(T.Encode(partial));
 Check(cancelReopened.CancelledPayments.Single().Reason=="تصحيح" && cancelReopened.CancelledPayments.Single().Payment==one &&
       cancelReopened.CancelledPayments.Single().CancelledOn.Length==10 && cancelReopened.Entries.Last().Payments.Single()==two &&
       T.Remaining(cancelReopened.Entries.Last())==300 && cancelReopened.Entries.Last().BookIds.Single()==full.BookIds.Single());
 Reject(()=>T.CancelPayment(cancelReopened,full.Id,one.Id,"تكرار"));
 Reject(()=>T.Validate(test with{CancelledPayments=cancelReopened.CancelledPayments}));
 var linked=T.CancelPayment(cancelReopened,full.Id,two.Id,"خطأ");
 Check(!T.CanDelete(linked.Entries.Last()) && T.Remaining(linked.Entries.Last())==1000);
 var legacyPaid=old with{LegacyPaid=true,ImportedPaymentDate="2026-12-23"};
 Check(!T.CanDelete(legacyPaid));
 var undone=T.CancelPayment(both with{Entries=[legacyPaid]},old.Id,"legacy","تصحيح");
 Check(undone.CancelledPayments.Single().ImportedPaymentDate=="2026-12-23" && T.Remaining(undone.Entries.Single())==1000);
 Check(T.Remaining(T.CancelPayment(changed,originalId,payment.Id,"تصحيح").Entries.Last())==500);
 Check(T.Remaining(T.CancelPayment(after,originalId,payment.Id,"تصحيح").Entries.Single(x=>x.Id==originalId))==0);
 Reject(()=>copy.DeleteTrustEntry(rolled,originalId));
 Reject(()=>copy.EditTrust(rolled,back with{Payments=[]}));
 copy.CancelTrustPayment(rolled,originalId,payment.Id,"سبب تجريبي");
 var actualCancel=T.ReadFromBackup(copy.Snapshot());
 Check(actualCancel.CancelledPayments.Single().Payment==payment && T.Remaining(actualCancel.Entries.Single(e=>e.Id==originalId))==1200);
 var restoredCancel=new Store(dir.CreateSubdirectory("cancel-zip").FullName);
 restoredCancel.Import(copy.Archive);
 Check(T.ReadFromBackup(restoredCancel.Snapshot()).CancelledPayments.Single()==actualCancel.CancelledPayments.Single());
 copy.DeleteTrustEntry(copy.Snapshot(),originalId);
 Check(T.ReadFromBackup(copy.Snapshot()).CancelledPayments.Single().Payment==payment);
 Console.WriteLine("PASS protected deletion, partial/full, legacy, repeat, detached, restore, persistent cancellation after allowed deletion");
 Console.WriteLine("PASS independent months, cash/card/cash, swap, replay, payment history, protected entries, ambiguous method and absent payroll");
} finally {dir.Delete(true);}
