using System.IO.Compression;
using System.Text.Json;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed partial class Store {
    internal static string ProfileNumber(string? value) => A.SalaryReview.Identifier(value ?? "");
    internal static string ProfileId(A.Employee employee) =>
        A.MonthNames.SortKey(employee.Month)<202612 ? "" : ProfileNumber(A.PersonProfiles.Details(employee).GetValueOrDefault("الرقم الموحد"));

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
        // Only unambiguous payroll months can supply the displayed identifier.
        var trusted=numbered.Where(x=>x.id!="" && !duplicateMonths.Contains(x.row.Month)).OrderByDescending(x=>A.MonthNames.SortKey(x.row.Month)).ToArray();
        var changed=trusted.Select(x=>x.id).Distinct().Skip(1).Any();
        if(changed) foreach(var item in trusted) notes.Add(item.row.Month+" — "+item.id);
        var number=changed || trusted.Length==0 ? null : trusted[0].id;
        var numberMonth=number==null ? null : trusted[0].row.Month;
        var conflict=warnings.Count>0;
        var manifest=ReadJson<JsonElement>(zip,"manifest.json");
        var settings=ReadLedgerSettings(zip,manifest.GetProperty("version").GetInt32(),booksOnly:true);
        var ledger=settings.TryGetValue(A.SalaryTrust.SettingsKey,out var wrapped)
            ? A.SalaryTrust.Decode(PlistData.Unwrap(wrapped)) : A.SalaryTrust.Empty;
        var trusts=ledger.Entries.Where(e=>e.CashDetached!=true && A.PersonProfiles.Key(e.Name)==key)
            .OrderByDescending(e=>e.Year).ThenByDescending(e=>e.Month)
            .Select(e=>new {
                month=A.SalaryTrust.MonthLabel(e.Year,e.Month), e.Rank, e.Workplace, e.Amount,
                paid=e.ReviewPending ? (long?)null : A.SalaryTrust.Paid(e),
                remaining=e.ReviewPending ? (long?)null : A.SalaryTrust.Remaining(e),
                status=A.SalaryTrust.PaymentStatus(e), e.CaseStatus, e.Note, e.ImportedStatus,
                e.ImportedPaymentDate, e.LegacyPaid, e.Payments
            }).ToArray();
        if(pay.Count+cuts.Count+staff.Count+trusts.Length==0)throw new InvalidDataException("لم يُعثر على السجل في هذه النسخة.");
        var rosters=staff.Select(m=>new {m.Name,m.Rank,m.Workplace,m.Stat,m.Unified,m.Mother,m.Status,sections=A.StaffRecords.Sections(m)}).ToArray();
        var roster=!conflict && rosters.Length==1 ? rosters[0] : null;
        var person=new A.DeductionPerson(key,profile.Name,"");
        var annual=new List<object>();
        foreach(var entity in A.EmployeeDeductions.Entities(source,key)){
            var available=A.EmployeeDeductions.AvailableMonths(source,key,entity);
            foreach(int year in available.Keys.Select(k=>k/100).Distinct().OrderDescending()){
                try{
                    if(duplicateMonths.Any(m=>A.MonthNames.SortKey(m)/100==year))
                        throw new InvalidDataException("تكرّر الاسم في هذه السنة. اختر فترة لا تشمل شهر التكرار.");
                    var statement=A.EmployeeDeductions.Statement(source,person,entity,year*100+1,year*100+12,counts);
                    annual.Add(new {year,entity,statement});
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
        return new {profile.Name,number,numberMonth,warnings,notes,numberChanged=changed,rosters,roster,salaries,comparisons,history,annual,trusts,unknown=cuts.Any(d=>A.MonthNames.SortKey(d.Month)==0)};
    }
}
