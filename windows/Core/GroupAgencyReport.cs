using System.Globalization;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record AgencyBookRow(string Rank,string Name,decimal? Amount,string Reference);
public sealed record AgencyBookSection(string Title,string Month,AgencyBookRow[] Rows,A.TransferEntry? Entry=null)
{
    public AgencyBookSection(A.TransferEntry entry,AgencyBookRow[] rows):this(entry.Title,entry.Month,rows,entry){}
    public decimal Amount=>Entry?.Amount??DetailTotal;
    public decimal DetailTotal { get; }=Rows.Sum(r=>r.Amount??0);
    public bool CanExport=>Rows.Length>0 && Rows.All(r=>r.Amount.HasValue)
        && (Entry==null || (Entry.MissingAmounts==0 && DetailTotal==Entry.Amount));
}

public static class GroupAgencyReport
{
    static readonly StringComparer NameOrder=StringComparer.Create(CultureInfo.GetCultureInfo("ar-IQ"),false);
    // The monthly ledger is independent of bank links, transfer books and frozen portions.
    public static AgencyBookSection[] AllDirectorates(Store store,string month)
    {
        var period=Arabic.Period(month);
        if(period<=0)throw new InvalidDataException("اختر شهر الاستقطاعات أولاً.");
        var filter=new Filters(Year:period/100,Month:period%100,Category:"مديريات التنفيذ");
        return store.Find(filter)
            .Where(row=>row.Month==month && row.Status.Length==0)
            .GroupBy(row=>row.Agency,StringComparer.Ordinal)
            .OrderBy(group=>group.Key,NameOrder)
            .Select(group=>new AgencyBookSection(group.Key,month,
                group.Select(row=>new AgencyBookRow(row.Rank,row.Name,row.Amount,row.Reference)).ToArray()))
            .ToArray();
    }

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
            if(!section.CanExport)throw new InvalidDataException(section.Entry==null
                ?"راجع مبالغ الاستقطاعات في "+section.Title:"راجع مطابقة "+section.Title);
            var rows=section.Rows.Select((r,i)=>new object?[]{i+1,r.Rank,r.Name,r.Amount,r.Reference}).ToList();
            sheets.Add(Sheet.AgencyList(section.Title,section.Title,section.Month,rows,section.DetailTotal));
        }
        return new Statement(header,sheets){GroupBookTitle=title,FitDeductionRows=true};
    }
}
