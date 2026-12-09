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
        var periods=A.BankReconciliation.ReadFromBackup(source);
        if(!source.Months.Any(m=>m.Name==month))
            return Resolve(month,null,A.ContractOverrides.Read(source,month)?.Total,[],periods,previous);
        var (bank,people)=A.BankStatementCalculator.ContractList(source,month);
        return Resolve(bank,people,periods,previous);
    }

    public static ContractBankMonth Resolve(A.BankSummary bank,IReadOnlyList<Person> people,
        IReadOnlyList<A.BankPeriod> periods,ContractSettlement? previous)
    {
        return Resolve(bank.Month,bank.ApprovedContractTotal,bank.ManualContractOverride?.Total,people,periods,previous);
    }

    static ContractBankMonth Resolve(string month,decimal? approved,decimal? archivedApproval,
        IReadOnlyList<Person> people,IReadOnlyList<A.BankPeriod> periods,ContractSettlement? previous)
    {
        if(!UsesBank(month))return new(false,null,previous,"");
        var id=month+"|contracts";
        var keys=new[]{id,id+"|current",id+"|deferred"};
        var movements=periods.SelectMany(p=>p.Movements).Where(m=>keys.Contains(m.SourceId)).ToArray();
        if(movements.Length==0 || movements.Any(m=>!m.Matched || m.Direction!=A.MovementDirection.Debit))
            return new(true,null,null,"بانتظار مطابقة حركة ضمان العقود في كشف المصرف");
        if(movements.Select(m=>m.SourceId).Distinct().Count()!=movements.Length ||
            movements.Length>1 && movements.Any(m=>m.SourceId==id))
            return new(true,null,null,"راجع تكرار حركة ضمان العقود في كشف المصرف");
        var actual=movements.Sum(m=>(decimal)m.Amount);
        if(previous is {BankManaged:true,ApprovedRows:not null} && previous.Actual==actual &&
            (people.Count==0 ? archivedApproval==actual : approved==actual && previous.Current(people)))
            return new(true,actual,previous,"معتمد من كشف البنك");
        if(people.Count==0 || people.Any(p=>p.Nominal is null or <0 || p.Retirement is null or <0))
            return new(true,actual,null,"بيانات أسماء العقود غير مكتملة");
        var draft=previous is null ? null : previous with {ApprovedRows=null,BankManaged=true};
        if(draft!=null && !draft.Current(people)){
            if(draft.Entries.Count>0)return new(true,actual,draft with {Actual=actual},"تغيّر أساس تسويات الأسماء؛ راجعها قبل الاعتماد");
            draft=null;
        }
        draft=ContractSettlement.Edit(people,draft,actual,null,null) with {BankManaged=true};
        if(approved!=actual){
            string message=approved==null?"بانتظار اعتماد مبلغ العقود في كشف البنك":"المحوّل في كشف المصرف يختلف عن المبلغ المعتمد في كشف البنك";
            return new(true,actual,draft,message);
        }
        return draft.CanApprove ? new(true,actual,draft.Approve(people),"معتمد من كشف البنك") :
            new(true,actual,draft,"وزّع الفرق على الأسماء لإكمال المطابقة");
    }
}
