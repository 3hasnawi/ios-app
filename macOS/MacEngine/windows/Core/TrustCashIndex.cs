using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed partial class Store
{
    // Only the disposable, verified payroll index. Never write a report projection to the ledger.
    public sealed record CashCheck(A.SalaryTrustLedger Report, HashSet<string> Excluded, List<string> Warnings, HashSet<int> Invalid, HashSet<int> Matched);
    public CashCheck CheckTrust(A.SalaryTrustLedger ledger, IReadOnlyList<A.PayrollMonth> months)
    {
        var report=ledger.Entries.ToList();
        var hidden=new HashSet<string>();
        var warnings=new List<string>();
        var invalid=new HashSet<int>();
        var matched=new HashSet<int>();
        var groups=months.GroupBy(m=>Arabic.Period(m.Name)).Where(g=>g.Key>=A.SalaryTrust.FirstCashMonth && g.Any(m=>m.EmployeeCount>0)).ToArray();
        if(groups.Length==0)return new(ledger,hidden,warnings,invalid,matched);
        using var db=Open();
        foreach(var group in groups){
            var period=group.Key;
            var label=A.SalaryTrust.MonthLabel(period/100,period%100);
            using var cmd=db.CreateCommand();
            cmd.Parameters.AddWithValue("$p",period);
            cmd.CommandText="SELECT count(*) FROM payidentity WHERE period=$p";
            var valid=group.Count()==1 && Convert.ToInt32(cmd.ExecuteScalar())==group.First().EmployeeCount;
            cmd.CommandText="SELECT name,rank,place,amount FROM trustcash WHERE period=$p";
            var cash=new Dictionary<string,A.SalaryTrustEntry>();
            using(var r=cmd.ExecuteReader()){
                while(r.Read()){
                    var e=new A.SalaryTrustEntry(Guid.NewGuid().ToString(),r.GetString(0),r.GetString(1),r.GetString(2),
                        period/100,period%100,r.GetInt64(3),"","","",false,false,[]);
                    if(e.Amount<=0 || string.IsNullOrWhiteSpace(e.Name) || !cash.TryAdd(A.SalaryTrust.Key(e),e))valid=false;
                }
            }
            cmd.CommandText="SELECT personkey FROM payidentity WHERE period=$p GROUP BY personkey HAVING count(*)>1";
            var keys=cash.Values.Select(e=>Arabic.Match(e.Name)).ToHashSet();
            using(var duplicates=cmd.ExecuteReader())
                while(duplicates.Read())if(keys.Contains(duplicates.GetString(0)))valid=false;
            if(!valid){
                invalid.Add(period);
                warnings.Add(label+" · راجع اكتمال الرواتب وطريقة الدفع وتكرار أسماء الكاش قبل التصدير.");
                continue;
            }
            var saved=ledger.Entries.Where(e=>e.Year*100+e.Month==period).ToDictionary(A.SalaryTrust.Key);
            foreach(var (key,e) in saved){
                if(cash.TryGetValue(key,out var row) && e.Amount==row.Amount)continue;
                if(!cash.ContainsKey(key) && A.SalaryTrust.CanReconcileCash(e)) hidden.Add(e.Id);
                warnings.Add(label+" · "+e.Name+" · "+(cash.ContainsKey(key)?"اختلاف المبلغ":"غير وارد في الكاش")+
                    (A.SalaryTrust.Paid(e)>0?" · الصرف محفوظ":hidden.Contains(e.Id)?" · مستبعد من الرصيد":" · راجع القيد المحفوظ"));
            }
            int missing=cash.Keys.Count(k=>!saved.ContainsKey(k));
            if(missing>0)warnings.Add(label+" · قيود كاش غير مسجلة بالدفتر: "+missing+"، راجع استيراد الشهر.");
            report.RemoveAll(e=>e.Year*100+e.Month==period);
            report.AddRange(cash.Values);
            matched.Add(period);
        }
        return new(ledger with {Entries=report},hidden,warnings,invalid,matched);
    }
}
