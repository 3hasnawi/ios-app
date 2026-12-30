using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed partial class Store
{
    // The ledger travels with the backup. Payroll retention must not affect historical transfers.
    public sealed record CashCheck(A.SalaryTrustLedger Report, HashSet<string> Excluded, List<string> Warnings, HashSet<int> Invalid, HashSet<int> Matched);
    public CashCheck CheckTrust(A.SalaryTrustLedger ledger, IReadOnlyList<A.PayrollMonth> months)
    {
        var lists=ledger.CashMonths??[];
        var matched=lists.Select(m=>m.Period).ToHashSet();
        var report=ledger.Entries.Where(e=>!matched.Contains(e.Year*100+e.Month) && e.CashDetached!=true)
            .Concat(lists.SelectMany(m=>m.Rows)).ToArray();
        var hidden=new HashSet<string>();
        var warnings=new List<string>();
        var byId=lists.SelectMany(m=>m.Rows).ToDictionary(e=>e.Id);
        foreach(var e in ledger.Entries.Where(e=>e.CashDetached==true)){
            hidden.Add(e.Id);
            var reason=byId.TryGetValue(e.Id,out var current) ? $"الاستحقاق الجديد {current.Amount:N0} · فرق الصرف {Math.Abs(A.SalaryTrust.Paid(e)-current.Amount):N0}" : "غير وارد في الكاش الجديد";
            warnings.Add($"{A.SalaryTrust.MonthLabel(e.Year,e.Month)} · {e.Name} · {reason} · المصروف المحفوظ {A.SalaryTrust.Paid(e):N0} · خارج الرصيد للمراجعة");
        }
        return new(ledger with {Entries=report,CashMonths=null},hidden,warnings,[],matched);
    }
}
