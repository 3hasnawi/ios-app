namespace SalaryDesktop.Core;

// The deductions list supplies the letter. The separate payroll column verifies each person's share.
public sealed record TreasuryGuarantee(IReadOnlyList<Deduction> Rows,decimal Total,string? Error)
{
    public static readonly TreasuryGuarantee Empty=new([],0,null);
    public static bool IsTitle(string title) => PayrollAnalysis.Normalize(title) is "تضمين" or "التضمين";
    public string? Title => Rows.Count==0?null:Rows[0].Title;
    internal static TreasuryGuarantee Match(Deduction[] rows,List<(string Name,decimal Amount,decimal Bank)> payroll,
        bool invalid,BackupSnapshot source,string month)
    {
        if(rows.Length==0)return Empty;
        TreasuryGuarantee Reject(string message)=>new(rows,0,message);
        if(rows.Any(r=>r.Title!=rows[0].Title))
            return Reject("توجد أكثر من جهة للتضمين. راجع تسميات الاستقطاعات.");
        if(invalid || rows.Any(r=>r.Amount is not decimal n || n<=0 || n!=decimal.Truncate(n) || string.IsNullOrWhiteSpace(r.Name)))
            return Reject("راجع مبالغ التضمين وأسماء المنتسبين في الرواتب والاستقطاعات.");
        var expected=new Dictionary<string,(decimal Amount,decimal Bank)>(StringComparer.Ordinal);
        foreach(var (name,amount,bank) in payroll){
            if(amount<=0 || !expected.TryAdd(StandardReports.Key(name),(amount,bank)))
                return Reject("راجع مبالغ التضمين والأسماء المكررة في الرواتب.");
        }
        var other=new Dictionary<string,decimal>(StringComparer.Ordinal);
        foreach(var row in source.Deductions){
            if(row.Month!=month || row.Amount==null || IsTitle(row.Title))continue;
            var key=StandardReports.Key(row.Name);
            if(expected.ContainsKey(key))other[key]=other.GetValueOrDefault(key)+row.Amount.Value;
        }
        foreach(var person in rows.GroupBy(r=>StandardReports.Key(r.Name))){
            if(!expected.Remove(person.Key,out var pay) || pay.Amount!=person.Sum(r=>r.Amount!.Value))
                return Reject("استقطاعات التضمين لا تطابق عمود التضمين في الرواتب لكل منتسب.");
            if(pay.Bank!=other.GetValueOrDefault(person.Key))
                return Reject("راجع استقطاعات المصارف لمنتسب التضمين. يجب أن تطابق بقية استقطاعاته دون التضمين.");
        }
        if(expected.Count!=0)return Reject("توجد مبالغ تضمين في الرواتب بلا قيد مقابل في الاستقطاعات.");
        return new(rows,rows.Sum(r=>r.Amount!.Value),null);
    }
}
