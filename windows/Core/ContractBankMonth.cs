using A=SalaryDesktop.Core;
using Person=SalaryDesktop.Core.BankStatementCalculator.ContributionRow;

namespace AnbarPayroll;

public sealed record ContractBankMonth(bool Linked, decimal? Transferred, ContractSettlement? Record, string Status)
{
    public static bool UsesBank(string month)=>A.MonthNames.SortKey(month)>=202611;

    public static ContractBankMonth Read(A.BackupSnapshot source,string month)
    {
        var previous=ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key)).GetValueOrDefault(month);
        if(!UsesBank(month))return new(false,null,previous,"");
        if(previous?.ApprovedRows!=null && !source.Employees.Any(p=>p.Month==month) && !source.Months.Any(m=>m.Name==month && m.EmployeeCount>0))
            return new(true,previous.Actual,previous,"قائمة معتمدة محفوظة");
        var people=ContractArchive.List(source,month).People;
        return Resolve(month,people,MonthlyApproval.Read(source),previous);
    }

    public static ContractBankMonth Resolve(string month,IReadOnlyList<Person> people,
        IReadOnlyList<MonthlyApproval> approvals,ContractSettlement? previous)
    {
        if(!UsesBank(month))return new(false,null,previous,"");
        int period=A.MonthNames.SortKey(month);
        var approval=approvals.SingleOrDefault(r=>r.Period==period && r.CancelledAt==null);
        if(approval==null)return new(true,null,null,"بانتظار اعتماد كتب التحويل لهذا الشهر");
        var lines=approval.Rows.Where(r=>r.Id=="contracts").ToArray();
        if(lines.Length!=1 || lines[0].Books.Length!=1 || lines[0].Current<0 || lines[0].Deferred<0)
            return new(true,null,null,"راجع بند ضمان العقود في كتب التحويل المعتمدة");
        var actual=lines[0].Current+lines[0].Deferred;
        if(actual<=0 || !ContractSettlement.Money(actual))
            return new(true,null,null,"راجع مبلغ ضمان العقود في كتاب التحويل المعتمد");
        if(people.Count==0 || people.Any(p=>p.Nominal is null or <0 || p.Retirement is null or <0))
            return new(true,actual,null,"بيانات أسماء العقود غير مكتملة");
        var draft=previous is null ? null : previous with {ApprovedRows=null,BankManaged=true};
        if(draft!=null && !draft.Current(people)){
            if(draft.Entries.Count>0)return new(true,actual,draft with {Actual=actual},"تغيّر أساس تسويات الأسماء؛ راجعها قبل الاعتماد");
            draft=null;
        }
        draft=ContractSettlement.Edit(people,draft,actual,null,null) with {BankManaged=true};
        return draft.CanApprove ? new(true,actual,draft.Approve(people),"معتمد من كتاب التحويل") :
            new(true,actual,draft,"وزّع الفرق على الأسماء لإكمال المطابقة");
    }
}
