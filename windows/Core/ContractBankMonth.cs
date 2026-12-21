using A=SalaryDesktop.Core;
using Person=SalaryDesktop.Core.BankStatementCalculator.ContributionRow;

namespace AnbarPayroll;

public sealed record ContractBankMonth(bool Linked, decimal? Transferred, ContractSettlement? Record, string Status)
{
    public decimal? AvailableLetter {get;init;}
    public static bool UsesBank(string month)=>A.MonthNames.SortKey(month)>=202610;

    public static ContractBankMonth Read(A.BackupSnapshot source,string month)
        =>Read(source,month,null);

    internal static ContractBankMonth Read(A.BackupSnapshot source,string month,ContractPaymentBook? book)
    {
        var previous=(book?.Ledger??ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key))).GetValueOrDefault(month);
        if(!UsesBank(month) || previous is {BankManaged:false}){
            if(previous is {ApprovedRows:null})previous=previous.AtCurrencyPrecision(ContractArchive.List(source,month).People);
            return new(false,null,previous,"");
        }
        if(previous?.ApprovedRows!=null && !source.Employees.Any(p=>p.Month==month) && !source.Months.Any(m=>m.Name==month && m.EmployeeCount>0))
            return new(true,previous.Actual,previous,"قائمة معتمدة محفوظة");
        var people=ContractArchive.List(source,month,book?.Archive).People;
        return Resolve(month,people,book?.Approvals??MonthlyApproval.Read(source),previous);
    }

    public static ContractBankMonth Resolve(string month,IReadOnlyList<Person> people,
        IReadOnlyList<MonthlyApproval> approvals,ContractSettlement? previous)
    {
        previous=previous?.AtCurrencyPrecision(people);
        if(!UsesBank(month))return new(false,null,previous,"");
        var letter=LetterAmount(month,approvals);
        if(previous is {BankManaged:false})return new(false,null,previous,""){AvailableLetter=letter};
        if(letter is not {} actual)
            return new(true,null,null,"بانتظار كتاب تحويل معتمد يتضمن مبلغ ضمان العقود لهذا الشهر");
        if(people.Count==0)return new(true,actual,null,"لا توجد مبالغ عقود لهذا الشهر");
        if(people.Any(p=>p.Total==null))
            return new(true,actual,null,"بيانات أسماء العقود غير مكتملة");
        if(previous?.ApprovedRows!=null && previous.Actual==actual && previous.MatchesLegacyApproval(people))return new(true,actual,previous,"معتمد من كتاب التحويل");
        var draft=previous is null ? null : previous with {ApprovedRows=null,BankManaged=true};
        draft=draft?.AtCurrencyPrecision(people);
        if(draft!=null && !draft.Current(people)){
            if(draft.Entries.Count>0)return new(true,actual,draft with {Actual=actual},"تغيّر أساس تسويات الأسماء؛ راجعها قبل الاعتماد");
            draft=null;
        }
        draft=ContractSettlement.Edit(people,draft,actual,null,null) with {BankManaged=true};
        return draft.CanApprove ? new(true,actual,draft.Approve(people),"معتمد من كتاب التحويل") :
            new(true,actual,draft,"وزّع الفرق على الأسماء لإكمال المطابقة");
    }

    public static decimal? LetterAmount(string month,IReadOnlyList<MonthlyApproval> approvals)
    {
        var approval=approvals.SingleOrDefault(r=>r.Period==A.MonthNames.SortKey(month) && r.CancelledAt==null);
        if(approval==null)return null;
        var lines=approval.Rows.Where(r=>r.Id=="contracts").ToArray();
        if(lines.Length!=1 || lines[0].Books.Length!=1 || lines[0].Current<0 || lines[0].Deferred<0)return null;
        var amount=lines[0].Current+lines[0].Deferred;
        return amount>0 && ContractSettlement.Money(amount)?amount:null;
    }
}
