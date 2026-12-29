using System.IO.Compression;
using System.Text.Json;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed partial class Store {
    internal static string ProfileNumber(string? value) {
        var n=string.Concat(Arabic.Digits(value??"").Where(c=>!char.IsWhiteSpace(c)));
        return n.All(c=>c=='0') ? "" : n;
    }
    internal static string ProfileId(A.Employee employee) =>
        ProfileNumber(A.PersonProfiles.Details(employee).GetValueOrDefault("الرقم الموحد"));

    public static object Profile(string file,string name){
        var key=A.PersonProfiles.Key(name);
        if(key.Length==0)throw new InvalidDataException("اختر اسماً صالحاً.");
        using var zip=ZipFile.OpenRead(file);
        var schemas=ReadJson<byte[][]>(zip,"payroll-headers.json")??[];
        var months=new List<A.PayrollMonth>();
        var pay=new List<A.Employee>();
        var cuts=new List<A.Deduction>();
        var staff=new List<A.StaffMember>();
        var counts=new Dictionary<string,int>();
        bool Same(JsonElement r)=>A.PersonProfiles.Key(r.GetProperty("name").GetString()!)==key;
        Records(zip,"months.jsonl",r=>months.Add(r.Deserialize<A.PayrollMonth>(IosJson)!));
        Records(zip,"employees.jsonl",r=>{if(Same(r))pay.Add(Expanded(r,schemas));});
        Records(zip,"deductions.jsonl",r=>{
            var month=r.GetProperty("month").GetString()!;
            counts[month]=counts.GetValueOrDefault(month)+1;
            if(Same(r))cuts.Add(r.Deserialize<A.Deduction>(IosJson)!);
        });
        Records(zip,"staff.jsonl",r=>{if(Same(r))staff.Add(r.Deserialize<A.StaffMember>(IosJson)!);});
        var source=new A.BackupSnapshot(file,"",12,months,pay,cuts,staff.Count,[],[],new Dictionary<string,byte[]>());
        var profile=A.PersonProfiles.Build(source,name,null);
        var numbered=pay.Select(e=>(row:e,id:ProfileId(e))).ToArray();
        var ids=numbered.Select(x=>x.id).Concat(staff.Select(m=>ProfileNumber(m.Unified)))
            .Where(x=>x!="").Distinct().Order().ToArray();
        var notes=new List<string>();
        var warnings=new List<string>();
        // Alternate spellings of one calendar month must not bypass duplicate detection.
        var duplicateMonths=pay.GroupBy(e=>A.MonthNames.SortKey(e.Month) is >0 and var k ? k.ToString() : e.Month)
            .Where(g=>g.Count()>1).SelectMany(g=>g.Select(e=>e.Month)).ToHashSet();
        foreach(var month in duplicateMonths) {
            warnings.Add("تكرّر الاسم في سجلات رواتب "+month);
            foreach(var item in numbered.Where(x=>x.row.Month==month))
                warnings.Add(string.Join(" · ",new[]{item.row.Name,item.row.Rank,item.row.Workplace,item.id,item.row.Net?.ToString("N0")}.Where(v=>!string.IsNullOrWhiteSpace(v))));
        }
        if(staff.Count>1)notes.Add("أكثر من سجل في الملاك بالاسم نفسه");
        if(ids.Length>1){
            foreach(var id in ids){
                var labels=numbered.Where(x=>x.id==id).Select(x=>x.row.Month).Distinct().OrderByDescending(A.MonthNames.SortKey).ToList();
                if(staff.Any(m=>ProfileNumber(m.Unified)==id))labels.Add("الملاك");
                notes.Add(id+" — "+string.Join("، ",labels));
            }
        }
        var conflict=warnings.Count>0;
        var manifest=ReadJson<JsonElement>(zip,"manifest.json");
        var settings=ReadLedgerSettings(zip,manifest.GetProperty("version").GetInt32(),booksOnly:true);
        var ledger=settings.TryGetValue(A.SalaryTrust.SettingsKey,out var wrapped)
            ? A.SalaryTrust.Decode(PlistData.Unwrap(wrapped)) : A.SalaryTrust.Empty;
        var trusts=ledger.Entries.Where(e=>A.PersonProfiles.Key(e.Name)==key)
            .OrderByDescending(e=>e.Year).ThenByDescending(e=>e.Month)
            .Select(e=>new {
                month=A.SalaryTrust.MonthLabel(e.Year,e.Month), e.Rank, e.Workplace, e.Amount,
                paid=e.ReviewPending ? (long?)null : A.SalaryTrust.Paid(e),
                remaining=e.ReviewPending ? (long?)null : A.SalaryTrust.Remaining(e),
                status=A.SalaryTrust.PaymentStatus(e), e.CaseStatus, e.Note, e.ImportedStatus,
                e.ImportedPaymentDate, e.LegacyPaid, e.Payments
            }).ToArray();
        if(pay.Count+cuts.Count+staff.Count+trusts.Length==0)throw new InvalidDataException("لم يُعثر على السجل في هذه النسخة.");
        var member=staff.Count==1?staff[0]:null;
        var matched=member!=null && ids.Length==1 && ProfileNumber(member.Unified)==ids[0] && pay.Count>0 && !conflict && numbered.All(x=>x.id==ids[0]);
        var rosters=staff.Select(m=>new {m.Name,m.Rank,m.Workplace,m.Stat,m.Unified,m.Mother,m.Status,sections=A.StaffRecords.Sections(m)}).ToArray();
        var roster=!conflict && rosters.Length==1 ? rosters[0] : null;
        var person=new A.DeductionPerson(key,profile.Name,"");
        var annual=new List<object>();
        foreach(var entity in A.EmployeeDeductions.Entities(source,key)){
            var available=A.EmployeeDeductions.AvailableMonths(source,key,entity);
            foreach(int year in available.Keys.Select(k=>k/100).Distinct().OrderDescending()){
                try{
                    var withinYear=numbered.Where(x=>A.MonthNames.SortKey(x.row.Month)/100==year).ToArray();
                    var separate=withinYear.Select(x=>x.id).Where(id=>id!="").Distinct().Count()>1;
                    var s=A.EmployeeDeductions.Statement(source,person,entity,year*100+1,year*100+12,counts);
                    // Show individual periods without attributing a combined total to different IDs.
                    if(separate) annual.Add(new {year,entity,periods=s.Rows});
                    else annual.Add(new {year,entity,statement=s});
                }catch(InvalidDataException e){annual.Add(new {year,entity,error=e.Message});}
            }
        }
        var salaries=profile.Months.Where(m=>m.Employee!=null && !duplicateMonths.Contains(m.Month)).Take(12).Select(m=>new {m.Month,unified=ProfileId(m.Employee!),m.Employee!.Rank,m.Employee.Workplace,slip=A.PersonProfiles.Payslip(m),active=m.Deductions.Where(d=>!A.PayrollAnalysis.IsInactive(d)).OrderBy(d=>d.Title,StringComparer.Create(new("ar-IQ"),false)).Select(d=>new {d.Title,d.Amount,d.Note})}).ToArray();
        var comparisons=new List<object>();
        foreach(var a in salaries)foreach(var b in salaries.Where(x=>A.MonthNames.SortKey(x.Month)<A.MonthNames.SortKey(a.Month))){
            var pair=profile with { Months=profile.Months.Where(m=>m.Month==a.Month||m.Month==b.Month).ToArray() };
            comparisons.Add(new {after=a.Month,before=b.Month,lines=A.PersonProfiles.Changes(pair,a.Month)});
        }
        var history=profile.Months.Where(m=>!duplicateMonths.Contains(m.Month)).SelectMany(m=>{
            var unified=m.Employee is {} row ? ProfileId(row) : "";
            return A.PersonProfiles.Payslip(m).EntityDeductions.Select(d=>new {m.Month,unified,d.Title,d.Value,d.Note,d.Amount});
        }).ToArray();
        return new {profile.Name,matched,warnings,notes,numberChanged=ids.Length>1,rosters,roster,salaries,comparisons,history,annual,trusts,unknown=cuts.Any(d=>A.MonthNames.SortKey(d.Month)==0)};
    }
}
