using System.Globalization;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record AgencyBookRow(string Rank,string Name,decimal? Amount,string Reference);
public sealed record AgencyBookSection(A.TransferEntry Entry,AgencyBookRow[] Rows)
{
    public decimal DetailTotal { get; }=Rows.Sum(r=>r.Amount??0);
    public bool MatchesBook=>Rows.Length>0 && Entry.MissingAmounts==0 && Rows.All(r=>r.Amount.HasValue)
        && DetailTotal==Entry.Amount;
}

public static class GroupAgencyReport
{
    static readonly StringComparer NameOrder=StringComparer.Create(CultureInfo.GetCultureInfo("ar-IQ"),false);
    public static AgencyBookSection[] Sections(A.BackupSnapshot source,A.TransferSnapshot plan,
        A.TransferGroup group,ContractBatch? batch,bool deferred)
    {
        if(group is not (A.TransferGroup.Rafidain or A.TransferGroup.OtherBanks) ||
            (deferred && batch==null) || (batch!=null && batch.Month!=plan.Month))
            throw new InvalidDataException("الكتاب غير متاح لهذه الدفعة.");
        var entries=plan.Entries.Where(e=>e.Group==group && e.Id.StartsWith("deduction|",StringComparison.Ordinal)).ToArray();
        if(entries.Any(e=>e.Month!=plan.Month) || entries.DistinctBy(e=>e.Id).Count()!=entries.Length)
            throw new InvalidDataException("جهات الكتاب مكررة أو تخص شهراً آخر.");
        var cuts=batch==null?source.Deductions.Where(d=>d.Month==plan.Month && !A.PayrollAnalysis.IsInactive(d)).ToLookup(d=>d.Title):null;
        var parts=batch?.Parts.Where(p=>p.Entity.PayrollRecipient==null).ToDictionary(p=>"deduction|"+p.Entity.Group.Title);
        return entries.Select(entry=>{
            IEnumerable<AgencyBookRow> rows;
            if(parts==null)rows=cuts![entry.Title].Select(d=>new AgencyBookRow(d.Rank,d.Name,d.Amount,d.Note));
            else if(parts.TryGetValue(entry.Id,out var part))
                rows=(deferred?part.Deferred:part.Current).Select(r=>new AgencyBookRow(r.Rank,r.Name,r.Amount,r.Note));
            else rows=[];
            return new AgencyBookSection(entry,rows.OrderBy(r=>r.Name,NameOrder).ToArray());
        }).ToArray();
    }

    public static Statement StatementFor(string header,string title,IReadOnlyList<AgencyBookSection> selected)
    {
        if(selected.Count==0)throw new InvalidOperationException("اختر جهة واحدة على الأقل.");
        var sheets=new List<Sheet>();
        foreach(var section in selected){
            if(!section.MatchesBook)throw new InvalidDataException("راجع مطابقة "+section.Entry.Title);
            var rows=section.Rows.Select((r,i)=>new object?[]{i+1,r.Rank,r.Name,r.Amount,r.Reference}).ToList();
            sheets.Add(new(section.Entry.Title,section.Entry.Title,["ت","الرتبة","الاسم الكامل","المبلغ","رقم وتاريخ الإضبارة"],rows,3,section.DetailTotal){ExecutionMonth=Arabic.Eastern(section.Entry.Month)});
        }
        return new Statement(header,sheets){GroupBookTitle=title,FitDeductionRows=true};
    }
}
