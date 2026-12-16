using System.IO.Compression;
using System.Text.Json;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed partial class Store {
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
        string Number(string? value)=>Arabic.Digits(value??"").Replace(" ","").Trim();
        string Id(A.Employee e)=>Number(A.PersonProfiles.Details(e).FirstOrDefault(x=>Arabic.Key(x.Key)==Arabic.Key("الرقم الموحد")).Value);
        var ids=pay.Select(Id).Concat(staff.Select(m=>Number(m.Unified))).Where(x=>x!="" && x!="0").Distinct().ToArray();
        var conflict=ids.Length>1 || staff.Count>1 || profile.Months.Any(m=>m.Ambiguous);
        if(conflict)throw new InvalidDataException("توجد سجلات متشابهة بالاسم أو أرقام موحّدة متعارضة. أُوقف الجمع وإصدار القسيمة والكشف. راجع سجلات الرواتب والملاك أولاً.");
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
        var member=staff.SingleOrDefault();
        var matched=member!=null && ids.Length==1 && Number(member.Unified)==ids[0] && pay.Count>0 && pay.All(x=>Id(x)==ids[0]);
        var roster=member==null?null:new {member.Name,member.Rank,member.Workplace,member.Stat,member.Unified,member.Mother,member.Status,sections=A.StaffRecords.Sections(member)};
        var person=new A.DeductionPerson(key,profile.Name,"");
        var annual=new List<object>();
        foreach(var entity in A.EmployeeDeductions.Entities(source,key)){
            var available=A.EmployeeDeductions.AvailableMonths(source,key,entity);
            foreach(int year in available.Keys.Select(k=>k/100).Distinct().OrderDescending()){
                try{
                    var s=A.EmployeeDeductions.Statement(source,person,entity,year*100+1,year*100+12,counts);
                    annual.Add(new {year,entity,statement=s});
                }catch(InvalidDataException e){annual.Add(new {year,entity,error=e.Message});}
            }
        }
        var salaries=profile.Months.Where(m=>m.Employee!=null).Take(12).Select(m=>new {m.Month,m.Employee!.Rank,m.Employee.Workplace,slip=A.PersonProfiles.Payslip(m),active=m.Deductions.Where(d=>!A.PayrollAnalysis.IsInactive(d)).OrderBy(d=>d.Title,StringComparer.Create(new("ar-IQ"),false)).Select(d=>new {d.Title,d.Amount,d.Note})}).ToArray();
        var comparisons=new List<object>();
        foreach(var a in salaries)foreach(var b in salaries.Where(x=>A.MonthNames.SortKey(x.Month)<A.MonthNames.SortKey(a.Month))){
            var pair=profile with { Months=profile.Months.Where(m=>m.Month==a.Month||m.Month==b.Month).ToArray() };
            comparisons.Add(new {after=a.Month,before=b.Month,lines=A.PersonProfiles.Changes(pair,a.Month)});
        }
        var history=profile.Months.SelectMany(m=>A.PersonProfiles.Payslip(m).EntityDeductions.Select(d=>new {m.Month,d.Title,d.Value,d.Note,d.Amount})).ToArray();
        return new {profile.Name,matched,roster,salaries,comparisons,history,annual,trusts,unknown=cuts.Any(d=>A.MonthNames.SortKey(d.Month)==0)};
    }
}
