using System.Globalization;
using System.Text;
using System.Text.Json;
using Claunia.PropertyList;

namespace SalaryDesktop.Core;

public sealed class ApprovalChecks
{
    public List<string> Errors { get; } = [];
    public List<string> Notices { get; } = [];

    public const string ReviewKey="deductionNameReviewsV1";
    public sealed record NameReview(string Name, string Detail, decimal Total, string Token, bool Confirmed);
    public List<NameReview> Reviews { get; } = [];
    public static Dictionary<string,HashSet<string>> Decisions(byte[]? plist) {
        if(plist==null)return [];
        if(AccountingPlist.Parse(plist) is NSData data){
            try {
                var values=JsonSerializer.Deserialize<Dictionary<string,HashSet<string>>>(data.Bytes);
                if(values!=null && values.Values.All(v=>v!=null))return values;
            } catch(JsonException) { }
        }
        // Damaged decisions cannot authorize a transfer. Require a fresh review.
        return [];
    }
    static string Field(string text)=>Convert.ToBase64String(Encoding.UTF8.GetBytes(text.Normalize()));
    static string Amount(decimal amount)=>amount.ToString("0.############################",CultureInfo.InvariantCulture);
    static string Token(int period,string key,List<string> lines){
        lines.Sort(StringComparer.Ordinal);
        var text=period.ToString(CultureInfo.InvariantCulture)+"|"+Field(key)+"\n"+string.Join("\n",lines);
        return Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(Encoding.UTF8.GetBytes(text)));
    }

    public void CheckPayer(string name, string iban)
    {
        if (!TransferPreparation.SafeField(name.Trim()) || !TransferPreparation.ValidIban(iban))
            Errors.Add("صحّح اسم الجهة الدافعة وآيبانها في إعدادات كشف البنك ثم أعد الفحص.");
    }

    public static ApprovalChecks Inspect(BackupSnapshot source, string month)
    {
        var result = new ApprovalChecks();
        var period = MonthNames.SortKey(month);
        var salaries = source.Employees.Where(e => e.Month == month).ToLookup(e => PersonProfiles.Key(e.Name));
        var active = source.Deductions.Where(d => d.Month == month && !PayrollAnalysis.IsInactive(d)
            && !TreasuryGuarantee.IsTitle(d.Title)).ToLookup(d => PersonProfiles.Key(d.Name));
        var cash = new List<(string Name, decimal Amount)>();
        var confirmed=Decisions(source.SettingsPlists.GetValueOrDefault(ReviewKey)).GetValueOrDefault(period.ToString(CultureInfo.InvariantCulture));
        bool fixSource=false;
        decimal banks = 0, agencies = 0;
        foreach (var key in salaries.Select(g=>g.Key).Union(active.Select(g=>g.Key)).Order()) {
            var pay = salaries[key].ToArray();
            var cuts = active[key].ToArray();
            decimal bank = 0;
            bool missing = false;
            var repeated=pay.Length>1 ? new List<(Employee Salary,string Number,decimal Bank)>() : null;
            foreach (var person in pay) {
                var data = SalaryReview.Details(person);
                var amount = SalaryReview.Value(data, SalaryReview.Items(person), "مجموع استقطاعات المصارف");
                missing |= amount == null;
                bank += amount ?? 0;
                repeated?.Add((person,SalaryReview.Identifier(data.GetValueOrDefault("الرقم الموحد")??""),amount??0));
                if (period < SalaryTrust.FirstCashMonth) continue;
                try {
                    if (SalaryTrust.CashMethod(data.GetValueOrDefault("طريقة الدفع") ?? "", person.Net))
                        cash.Add((person.Name, person.Net!.Value));
                } catch (InvalidDataException ex) { result.Errors.Add(person.Name + " · " + ex.Message); }
            }
            var total = cuts.Sum(d=>d.Amount ?? 0);
            banks += bank;
            agencies += total;
            if (cuts.Length == 0 && bank == 0) continue;
            var reason = key.Length == 0 ? "اسم فارغ" : pay.Length == 0 ? "استقطاع بلا راتب" :
                missing || cuts.Any(d=>d.Amount==null) ? "مبلغ ناقص" :
                bank != total ? "فرق استقطاعات" : null;
            if(reason==null && repeated!=null){
                if(repeated.Any(x=>x.Number.Length==0))reason="اسم مكرر ورقم موحّد مفقود أو غير صالح";
                else if(repeated.DistinctBy(x=>x.Number.TrimStart('0')).Count()!=pay.Length)reason="اسم ورقم موحّد مكرران";
                else {
                    var lines=repeated.Select(x=>$"S|{x.Number}|{Amount(x.Bank)}|{Field(x.Salary.Name)}|{Field(x.Salary.Rank)}|{Field(x.Salary.Workplace)}").ToList();
                    lines.AddRange(cuts.Select(d=>$"D|{Field(d.Title)}|{Amount(d.Amount!.Value)}|{Field(d.Name)}"));
                    var token=Token(period,key,lines);
                    bool accepted=confirmed?.Contains(token)==true;
                    var details=repeated.Select(x=>$"{x.Salary.Name} · {x.Salary.Rank} · {x.Salary.Workplace} · الموحّد {x.Number} · المصارف {x.Bank:N0}")
                        .Concat(cuts.Select(d=>$"{d.Title} · {d.Amount:N0}"));
                    result.Reviews.Add(new(pay[0].Name,string.Join("\n",details)+$"\nالمصارف {bank:N0} · الجهات {total:N0} · تأكيد المجموع فقط دون توزيع فردي",total,token,accepted));
                    if(!accepted)result.Errors.Add($"{pay[0].Name} · راجع تفاصيل الاسم المكرر وأكّد مطابقة المجموع لهذا الشهر.");
                }
            }
            if(reason!=null)fixSource=true;
            if (reason != null) result.Errors.Add($"{pay.FirstOrDefault()?.Name ?? cuts.First().Name} · {reason} · المصارف {bank:N0} · الجهات {total:N0}");
        }
        if (banks != agencies) result.Errors.Insert(0,$"مجموع المصارف {banks:N0} · الجهات دون التضمين {agencies:N0}");
        if (fixSource || banks != agencies) result.Errors.Insert(0,"صحّح الاسم أو المبلغ في ملف المصدر وأعد استيراد الملف الصحيح لنفس الشهر ثم أعد الفحص.");
        if (period >= SalaryTrust.FirstCashMonth) {
            try {
                var ledger = SalaryTrust.ReadFromBackup(source);
                var rows = ledger.CashMonths?.FirstOrDefault(m=>m.Period==period)?.Rows ??
                    ledger.Entries.Where(e=>e.Year*100+e.Month==period && e.CashDetached!=true).ToArray();
                var saved = rows.Select(e=>(e.Name,Amount:(decimal)e.Amount)).ToArray();
                static string Key((string Name,decimal Amount) row)=>PersonProfiles.Key(row.Name);
                var a=cash.ToLookup(Key);
                var b=saved.ToLookup(Key);
                foreach(var key in a.Select(g=>g.Key).Union(b.Select(g=>g.Key)).Order()){
                    var x=a[key].Select(e=>e.Amount).Order().ToArray();
                    var y=b[key].Select(e=>e.Amount).Order().ToArray();
                    if(!x.SequenceEqual(y)) result.Notices.Add($"{a[key].Concat(b[key]).First().Name} · كاش {x.Sum():N0} ({x.Length}) · أصل الأمانات {y.Sum():N0} ({y.Length})");
                }
            } catch (InvalidDataException ex) { result.Notices.Add(ex.Message); }
        }
        return result;
    }
}
