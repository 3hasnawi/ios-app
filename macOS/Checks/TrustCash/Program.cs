using AnbarPayroll;
using System.Text.Json;
using Microsoft.Data.Sqlite;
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
var dir=Directory.CreateTempSubdirectory();
try {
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
 Check(T.Encode(actual).SequenceEqual(T.Encode(original with{Entries=[protectedRow]})));
 var result=restored.CheckTrust(actual,reopened.Months);
 Check(result.Warnings.Count==1 && result.Excluded.Count==0 && result.Report.Entries.Count==0);
 if(Environment.GetEnvironmentVariable("TRUST_TEST_ZIP") is string output) File.Copy(restored.Archive,output);
 Console.WriteLine("PASS complete payroll reimport and ZIP reopen");
 var store=new Store(dir.FullName);
 var id=Guid.NewGuid().ToString("N");
 File.WriteAllText(Path.Combine(dir.FullName,"current"),id);
 var folder=dir.CreateSubdirectory(id);
 using var db=new SqliteConnection($"Data Source={folder.FullName}/lookup.db;Pooling=false");
 db.Open();
 using var cmd=db.CreateCommand();
 cmd.CommandText="CREATE TABLE payidentity(period INTEGER,personkey TEXT);CREATE TABLE trustcash(period INTEGER,name TEXT,rank TEXT,place TEXT,amount INTEGER);INSERT INTO payidentity VALUES(202612,'تجربه'),(202612,'بديل');INSERT INTO trustcash VALUES(202612,'بديل','رئيس عرفاء','قسم وهمي',1000)";
 cmd.ExecuteNonQuery();
 cmd.CommandText="INSERT INTO payidentity VALUES(202611,'first'),(202611,'second')";
 cmd.ExecuteNonQuery();
 var pair=T.AddPayrollCash(T.Empty,202611,[Pay(nov,"أول"),Pay(nov,"ثان")]);
 var keep=pair.Entries.First() with{CaseStatus="مراجعة"};
 pair=pair with{Entries=[keep,pair.Entries.Last()]};
 var cards=new[]{Pay(nov,"أول","بطاقة"),Pay(nov,"ثان","بطاقة")};
 var before=store.CheckTrust(pair,[new(nov,2,0)]);
 Check(before.Excluded.SetEquals([pair.Entries.Last().Id]) && keep.Note=="" && keep.AutomaticCash==true);
 var replayed=T.AddPayrollCash(T.Decode(T.Encode(pair)),202611,cards);
 Check(T.Encode(replayed).SequenceEqual(T.Encode(pair with{Entries=[keep]})));
 var diff=store.CheckTrust(replayed,[new(nov,2,0)]);
 Check(diff.Excluded.Count==0 && diff.Warnings.Single().Contains(keep.Name) && T.Outstanding(replayed.Entries)==1000);
 Check(A.SalaryTrustReports.MonthlySheet(diff.Report,2026,11,"اختبار",diff.Matched.Contains(202611)).Rows.Count==0);
 Check(T.CanReconcileCash(keep with{CaseStatus="  "}));
 Console.WriteLine("PASS November two cards: retained status and ID, one notice, balance 1000, statement 0");
 var old=both.Entries.Last();
 A.SalaryTrustPayment Payment(long n)=>new(Guid.NewGuid().ToString(),n,"QA","2027-01-12","");
 foreach(var e in new[]{old,old with{LegacyPaid=true},old with{Payments=[Payment(300)]},old with{Payments=[Payment(1000)]},old with{Note="ملاحظة"},old with{ReviewPending=true},old with{CaseStatus="مراجعة"},old with{AutomaticCash=false},old with{BookIds=[Guid.NewGuid().ToString()]}}){
    var saved=both with{Entries=[first.Entries.Single(),e]};
    var audit=store.CheckTrust(saved,[new(dec,2,0)]);
    Check(audit.Invalid.Count==0 && audit.Report.Entries.Count==2 && audit.Report.Entries.Last().Name=="بديل");
    Check(audit.Excluded.Contains(e.Id)==(e==old));
    var replay=T.AddPayrollCash(saved,202612,[Pay(dec,"تجربة","بطاقة")]);
    Check(replay.Entries.Contains(e)==(e!=old));
    Check(saved.Entries.Last()==e);
 }
 Check(store.CheckTrust(both,[new(dec,3,0)]).Invalid.Contains(202612));
 Console.WriteLine("PASS independent months, cash/card/cash, swap, replay, payment history, protected entries, ambiguous and incomplete payroll");
} finally {dir.Delete(true);}
