using System.Text.Json;
using AnbarPayroll;
using ClosedXML.Excel;
using Microsoft.Data.Sqlite;
using A=SalaryDesktop.Core;

static class IdentityTrustChecks
{
    const string Dec="كانون الأول 2026", Jan="كانون الثاني 2027";
    static A.Employee Pay(string month,string name,string id,int net,string job="7") =>
        new(month,name,"موظف","اختبار",net,null,JsonSerializer.SerializeToUtf8Bytes(
            new Dictionary<string,string>{{"الرقم الموحد",id},{"الرقم الوظيفي",job}}),null);
    static bool Blocked(Action action){
        try{action();return false;}catch(InvalidDataException){return true;}
    }
    public static void Run(string fixtures,Action<bool,string> check){
        var root=Directory.CreateTempSubdirectory("identity-trust-");
        try{
            Audit(root.FullName,check);
            Profile(check);
            Periods(root.FullName,Path.Combine(fixtures,"valid.zip"),check);
            Balances(root.FullName,check);
        }finally{root.Delete(true);}
    }

    static void Audit(string dir,Action<bool,string> check){
        A.Employee[] pay=[
            Pay(Dec,"اسم متكرر","101",100),Pay(Dec,"اسم متكرر","202",200),
            Pay(Jan,"اسم متكرر","٢٠٢",205),Pay(Jan,"اسم متكرر","101",105),
            Pay(Dec,"اسم منفرد","١١",300),Pay(Jan,"اسم منفرد","۱۲",305),
            Pay(Dec,"تعارض","33",400),Pay(Dec,"تعارض","33",500),Pay(Jan,"تعارض","33",405),
            Pay(Dec,"غير صالح","0",600),Pay(Dec,"غير صالح","12A",700),
            Pay(Jan,"غير صالح","0",605),Pay(Jan,"غير صالح","12A",705),
            Pay(Jan,"اسم آخر","٠١٢",800),Pay(Jan,"مشترك","١٢",900)
        ];
        A.StaffMember[] staff=[new("اسم منفرد","","","333","موظف","مستمر بالخدمة","",null),
            new("اسم مستقل","","","12","ضابط","مستمر بالخدمة","",null)];
        A.SalaryReviewResult Review(A.Employee[] rows){
            var snapshot=new A.BackupSnapshot("","",12,[new(Dec,rows.Count(e=>e.Month==Dec),0),new(Jan,rows.Count(e=>e.Month==Jan),0)],
                rows,[],staff.Length,[],[],new Dictionary<string,byte[]>());
            return A.SalaryReview.Prepare(snapshot,Jan,staff);
        }
        foreach(var input in new[]{pay,pay.Reverse().ToArray()}){
            var audit=Review(input);
            var pairs=audit.Rows.Where(r=>r.Kind=="تغيّر الصافي").OrderBy(r=>r.Before).Select(r=>(r.Before,r.After));
            check(pairs.SequenceEqual(new (decimal?,decimal?)[]{(100,105),(200,205),(300,305)}) &&
                audit.ExcludedAmbiguous==2 && !audit.Rows.Any(r=>r.Kind=="رتبة مختلفة عن الملاك"),
                "salary pairs are unique in both months, independent of order, staff and job numbers");
            check(audit.Rows.Count(r=>r.Kind=="رقم مكرر")==2 && audit.Issues.Single(i=>i.Kind=="رقم مكرر").People.ToHashSet().SetEquals(["اسم منفرد","مشترك"]),
                "same shared IDs on dashboard and detail");
        }
        var phone=Review([Pay(Dec,"متكرر","101",100),Pay(Dec,"متكرر","102",200),Pay(Jan,"متكرر","١٠٢",200),
            Pay(Jan,"متكرر","101",150),Pay(Jan,"أول","٣٤٥",70),Pay(Jan,"ثان","345",60),
            Pay(Dec,"بدون","",15),Pay(Dec,"بدون","",35),Pay(Jan,"بدون","",18),Pay(Jan,"بدون","0",37)]);
        var change=phone.Rows.Single(r=>r.Kind=="تغيّر الصافي");
        check(change.After-change.Before==50 && AuditStatements.SharedNumbers(phone.Rows,"345").Single().Names.Length==2,
            "phone audit fixture: net +50, one shared number, no invalid pairing");
        var shared=Review([Pay(Dec,"سابق","",30),Pay(Jan,"علي تجريبي","00123",1,"950"),Pay(Jan,"زيد تجريبي","٠٠١٢٣",2,"951"),
            Pay(Jan,"باسم تجريبي","123",3,"123"),Pay(Jan,"وسام تجريبي","436",4,"123")]);
        var groups=AuditStatements.SharedNumbers(shared.Rows,"١٢٣");
        check(groups.Length==1 && groups.Single().Names.Length==2 && AuditStatements.SharedNumbers(shared.Rows,"علي").Single().Names.Length==2 &&
            AuditStatements.SharedNumbers(shared.Rows,"باسم").Length==0,"shared number search keeps leading zeros and excludes job numbers");
        var report=AuditStatements.SharedNumberReport("اختبار","الرقم الموحد",groups);
        var path=Path.Combine(dir,"shared.xlsx");
        report.Excel(path);
        using var excel=new XLWorkbook(path);
        check(!report.Landscape && report.Html().Contains("<br>"),"portrait shared ID report separates names");
        foreach(string text in new[]{report.Html(),string.Join(" ",excel.Worksheet(1).CellsUsed().Select(c=>c.GetString()))})
            check(text.Contains("00123")&&text.Contains("٠٠١٢٣")&&text.Contains("علي تجريبي")&&text.Contains("زيد تجريبي")&&
                !text.Contains("باسم تجريبي")&&!text.Contains("وسام تجريبي"),"shared ID preview and Excel include only the matching names");
    }

    static void Profile(Action<bool,string> check){
        const string name="منتسب اختبار";
        A.ProfileMonth[] Months(params string[] ids)=>A.PersonProfiles.GroupMonths(ids.Select((id,i)=>
            Pay(new[]{"تشرين الثاني 2026",Dec,Jan,"شباط 2027"}[i],name,id,100)),[]);
        var pay=Months("123","٠٠٤٥٦","00456","987");
        check(A.PersonProfiles.Identity(pay.TakeLast(1)).Number==null &&
            A.PersonProfiles.Identity(pay.Skip(1)) is {Number:"00456",NumberMonth:Jan} &&
            A.PersonProfiles.Identity(pay) is {Number:null,Changes.Count:3} &&
            A.PersonProfiles.Identity(Months("123","٠٠","12A")).Number==null,"profile cutoff, changed and invalid numbers");
        check(!A.PersonProfiles.Payslip(pay[^1]).Info.Any(i=>i.Title=="الرقم الموحد") &&
            A.SalaryReports.Make(pay[^2],true,false).Info.Any(i=>i.Label=="الرقم الموحد" && i.Value=="00456"),
            "payslip and report preserve trusted number, omit old number");
        var duplicate=A.PersonProfiles.GroupMonths([Pay(Dec,name,"22",100),Pay(Jan,name,"33",200),Pay(Jan,name,"44",300)],
            [new(Jan,name,"جهة",50,"","")]);
        check(A.PersonProfiles.Identity(duplicate).Number=="22" && duplicate[0].Employees.Count==2 &&
            Blocked(()=>A.PersonProfiles.Payslip(duplicate[0])) && Blocked(()=>A.SalaryReports.Make(duplicate[0],true,false)) &&
            A.PersonProfiles.History(new(A.PersonProfiles.Key(name),name,duplicate,null)).Count==0,
            "duplicate month cannot supply ID, salary, payslip or attributed deductions");
    }

    static void Periods(string dir,string fixture,Action<bool,string> check){
        var store=new Store(Path.Combine(dir,"periods"));
        store.Import(fixture);
        const string person="منتسب اختبار";
        foreach(bool extended in new[]{false,true}){
            using(var db=new SqliteConnection($"Data Source={store.Active}/lookup.db;Pooling=false")){
                db.Open();
                db.CreateFunction<string,string>("person_key",Arabic.Match,isDeterministic:true);
                void Exec(string sql){using var cmd=db.CreateCommand();cmd.CommandText=sql;cmd.ExecuteNonQuery();}
                Exec("DELETE FROM deductions;DELETE FROM months;DELETE FROM payidentity;");
                if(extended)Exec("ALTER TABLE payidentity ADD COLUMN unified TEXT");
                foreach(var (month,number) in new[]{("كانون الثاني 2026","123"),("شباط 2026","123"),("آذار 2026","456"),("نيسان 2026","456")}){
                    int period=Arabic.Period(month);
                    Exec($"INSERT INTO months VALUES('{month}',{period},1,1)");
                    Exec($"INSERT INTO deductions VALUES(NULL,'{month}',{period},'{person}','','اختبار','','','50','','')");
                    var tail=extended?$",'{number}'":"";
                    var insert=$"INSERT INTO payidentity VALUES({period},'{Arabic.Match(person)}','موظف'{tail})";
                    Exec(insert);
                    if(period==202604)Exec(insert);
                }
            }
            Statement Range(int first,int last)=>store.PersonStatement(person,"اختبار","",202600+first,202600+last,"");
            check(store.ConflictingPayrollMonths(person).SequenceEqual([202604]) && Range(1,2).Sheets.Single().Total==100 && Range(3,3).Sheets.Single().Total==50 &&
                Range(1,3).Sheets.Single().Total==150 && Blocked(()=>Range(1,4)) && Blocked(()=>Range(4,4)),
                "statement rejects only ranges containing the duplicate month, extended index="+extended);
        }
    }

    static void Balances(string dir,Action<bool,string> check){
        const string name="منتسب تجريبي";
        A.SalaryTrustEntry Entry(int month,long amount,bool review=false,string person=name)=>
            new(Guid.NewGuid().ToString(),person,"","",2026,month,amount,"","","",false,review,[],LocallyManaged:true);
        var rows=new[]{Entry(1,1000),Entry(2,2000),Entry(3,3000),Entry(4,4000),Entry(5,950,true),Entry(1,900,false,"اسم آخر"),Entry(1,50,true,"مراجعة فقط")};
        var store=new Store(Path.Combine(dir,"balances"),true);
        store.ImportTrust(new(2,rows,true),null);
        var key=A.PersonProfiles.Key(name);
        void Pay(int index,long amount)=>store.PayTrustMonths(store.Snapshot(),key,new Dictionary<string,long>{{rows[index].Id,amount}});
        Pay(3,500);
        var part=A.SalaryTrust.ReadFromBackup(store.Snapshot()).Entries.Single(e=>e.Id==rows[3].Id);
        check(Blocked(()=>store.EditTrust(store.Snapshot(),part with{Amount=400})),"cannot reduce below paid amount");
        store.EditTrust(store.Snapshot(),part with{Amount=4200,Note="تعديل تجريبي"});
        Pay(3,3700);Pay(1,2000);
        var ledger=A.SalaryTrust.ReadFromBackup(store.Snapshot());
        IReadOnlyList<A.SalaryTrustEntry> Filter(A.SalaryTrustFilter filter,int month=0,string query="تجريبي")=>
            A.SalaryTrustReports.Filtered(ledger.Entries,month,filter,query);
        var mixed=Filter(A.SalaryTrustFilter.Partial);
        check(mixed.Count==4 && mixed.Sum(e=>e.Amount)==10200 && mixed.Sum(A.SalaryTrust.Paid)==6200 &&
            mixed.First().Payments.Count==2 && A.SalaryTrust.Outstanding(mixed)==4000 &&
            Filter(A.SalaryTrustFilter.Unpaid).Count==0 && Filter(A.SalaryTrustFilter.Paid).Count==0,
            "mixed balance 6200/10200 includes fully paid and unpaid months once");
        check(Filter(A.SalaryTrustFilter.Paid,202604).Single().Amount==4200 &&
            Filter(A.SalaryTrustFilter.Unpaid,202603).Single().Amount==3000 &&
            Filter(A.SalaryTrustFilter.Partial,202603).Count==0 && Filter(A.SalaryTrustFilter.All,0,"").Count==7 &&
            A.SalaryTrust.Filters.All(f=>Filter(f.Filter,0,"مراجعة").Count==0),"scope before status, review visible only when unfiltered");
        var sheet=A.SalaryTrustReports.Sheet(ledger,mixed,"اختبار","كل الأشهر","مصروف جزئياً",name);
        using var book=new XLWorkbook(new MemoryStream(A.SalaryTrustReports.Excel(sheet,mixed)));
        check(book.Worksheet(1).Cell("H8").GetValue<long>()==4000 && sheet.Rows.Count==5 &&
            mixed.Select((entry,i)=>sheet.Rows[i][3]==A.SalaryTrust.PaymentStatus(entry)).All(v=>v),
            "selected and result report keep monthly statuses and H8 balance");
        Pay(0,1000);Pay(2,2999);
        check(Blocked(()=>Pay(2,2)) && Blocked(()=>Pay(4,1)),"reject overpayment and review payment");
        Pay(2,1);
        var path=Path.Combine(dir,"paid.zip");store.ExportBackup(path);
        var restored=new Store(Path.Combine(dir,"restored"),true);restored.Import(path);
        var after=A.SalaryTrust.ReadFromBackup(restored.Snapshot());
        check(A.SalaryTrustReports.Filtered(after.Entries,0,A.SalaryTrustFilter.Paid,name).Count==4 &&
            after.Entries.Single(e=>e.Id==part.Id).Note=="تعديل تجريبي" && after.Entries.Count==7 &&
            JsonSerializer.Serialize(after)==JsonSerializer.Serialize(A.SalaryTrust.ReadFromBackup(store.Snapshot())),
            "last dinar settles and all payments, notes and review rows round-trip");
    }
}
