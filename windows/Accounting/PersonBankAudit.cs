using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Security.Cryptography;

namespace SalaryDesktop.Core;

public sealed record PersonBankAudit(string Name,decimal? Banks,decimal? Agencies,string Reason,string? Fingerprint=null,string? Details=null)
{
    public const string Kind="مطابقة استقطاعات المنتسبين";
    const string Bank="مجموع استقطاعات المصارف";
    record Salary(Employee Person,decimal? Value,string Number);
    static Salary Read(Employee e){
        var details=e.Details==null?new():JsonSerializer.Deserialize<Dictionary<string,string>>(e.Details)??throw new InvalidDataException();
        var items=e.Items==null?new():JsonSerializer.Deserialize<Dictionary<string,decimal>>(e.Items)??throw new InvalidDataException();
        if(e.RawColumns!=null){
            using var doc=JsonDocument.Parse(e.RawColumns);
            foreach(var (k,v) in doc.RootElement.GetProperty("headers").EnumerateArray().Zip(doc.RootElement.GetProperty("values").EnumerateArray())){
                string name=k.GetString()!;
                if(name.Contains("مصارف")||name.Contains("موحد"))details.TryAdd(name,v.GetString()!);
            }
        }
        var numbers=details.Where(x=>SalaryReview.Key(x.Key)==SalaryReview.Key("الرقم الموحد")).Select(x=>SalaryReview.Identifier(x.Value)).Distinct().ToArray();
        return new(e,BankStatementCalculator.FindAmount(details,items,[Bank]),numbers.Length==1?numbers[0]:"");
    }
    static string B(string v)=>Convert.ToBase64String(Encoding.UTF8.GetBytes(v.Normalize()));
    static string M(decimal? v)=>v?.ToString("0.############################",CultureInfo.InvariantCulture)??"—";
    public static IEnumerable<PersonBankAudit> Check(BackupSnapshot data,string month){
        var salaries=data.Employees.Where(e=>e.Month==month).ToArray();
        var deductions=data.Deductions.Where(d=>d.Month==month).ToArray();
        if(salaries.Length==0||deductions.Length==0){
            yield return new(month,null,null,salaries.Length==0?"ملف الرواتب غير متوفر":"ملف الاستقطاعات غير متوفر");
            yield break;
        }
        var cuts=deductions.Where(d=>!PayrollAnalysis.IsInactive(d)&&!TreasuryGuarantee.IsTitle(d.Title)).ToLookup(d=>SalaryReview.Key(d.Name));
        foreach(var group in salaries.GroupBy(e=>SalaryReview.Key(e.Name))){
            var rows=group.Select(Read).ToArray();
            string name=group.First().Name;
            var lines=cuts[group.Key].ToArray();
            decimal? banks=rows.Any(x=>x.Value is null or <0)?null:rows.Sum(x=>x.Value);
            decimal? agencies=lines.Any(x=>x.Amount is null or <0)?null:lines.Sum(x=>x.Amount);
            if(group.Key.Length==0||banks==null||agencies==null){
                yield return new(name,banks,agencies,group.Key.Length==0?"اسم غير متوفر":banks==null?"مبلغ المصارف ناقص":"مبلغ جهة ناقص");
            }else if(Math.Abs(agencies.Value-banks.Value)>=1 || rows.Length>1 && agencies!=banks){
                yield return new(name,banks,agencies,lines.Length==0?"لا يوجد قيد لهذا الاسم في ملف الجهات":"فرق الجهات عن المصارف "+M(agencies-banks));
            }else if(rows.Length>1 && lines.Length>0){
                if(rows.Any(r=>r.Number=="")||rows.DistinctBy(r=>r.Number.TrimStart('0')).Count()!=rows.Length){
                    yield return new(name,banks,agencies,"اسم مكرر برقم موحّد ناقص أو مكرر في الرواتب");
                    continue;
                }
                var body=rows.Select(r=>$"S|{r.Number}|{M(r.Value)}|{B(r.Person.Name)}|{B(r.Person.Rank)}|{B(r.Person.Workplace)}")
                    .Concat(lines.Select(d=>$"D|{B(d.Title)}|{M(d.Amount)}|{B(d.Name)}")).Order(StringComparer.Ordinal);
                var text=MonthNames.SortKey(month).ToString("D6",CultureInfo.InvariantCulture)+"|"+B(group.Key)+"\n"+string.Join("\n",body);
                var detail=rows.Select(r=>$"{r.Person.Name} · {r.Person.Rank} · {r.Person.Workplace} · {r.Number} · {M(r.Value)}")
                    .Concat(lines.Select(d=>$"{d.Title} · {d.Name} · {M(d.Amount)}")).Append($"المصارف {M(banks)} · الجهات {M(agencies)}");
                yield return new(name,banks,agencies,"اسم مكرر يتطلب تأكيد المجموع فقط",Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(text))),string.Join("\n",detail));
            }
        }
        var known=salaries.Select(e=>SalaryReview.Key(e.Name)).ToHashSet();
        foreach(var g in cuts.Where(g=>!known.Contains(g.Key)))
            yield return new(g.First().Name,null,g.Sum(d=>d.Amount),"استقطاع بلا راتب");
    }
}
