using SalaryDesktop.Core;

namespace AnbarPayroll;

public static class AuditStatements
{
    public sealed record SharedNumber(string Label,string Printed,string[] Names)
    {
        public string NameList => string.Join(Environment.NewLine, Names);
    }

    // Group on the detector's key before applying a name filter. Preserve the
    // original printed values, including leading zeros and Arabic digits.
    public static SharedNumber[] SharedNumbers(IEnumerable<SalaryReviewRow> entries,string search)
    {
        string term=PayrollAnalysis.Normalize(search);
        string number=SalaryReview.Identifier(search);
        return entries.Where(r=>r.DuplicateKey.HasValue)
            .GroupBy(r=>r.DuplicateKey!.Value)
            .Where(g=>term.Length==0 || (number.Length>0 && g.Key.Number.Contains(number)) ||
                g.Any(r=>PayrollAnalysis.Normalize(r.Name).Contains(term)))
            .OrderBy(g=>g.Key.Label,StringComparer.Ordinal).ThenBy(g=>g.Key.Number,StringComparer.Ordinal)
            .Select(g=>new SharedNumber(g.Key.Label,
                string.Join(" / ",g.Select(r=>r.ComparedField!.Value.Current.Trim()).Distinct()),
                g.Select(r=>r.Name.Trim()).Distinct().OrderBy(name=>name,StringComparer.Ordinal).ToArray()))
            .ToArray();
    }

    public static Statement SharedNumberReport(string header,string title,SharedNumber[] groups)
    {
        var rows=new List<object?[]>();
        for(int i=0;i<groups.Length;i++){
            var group=groups[i];
            // Bound cell height for large groups and repeat the key on continuation rows.
            foreach(var names in group.Names.Chunk(6))
                rows.Add([i+1,group.Label,group.Printed,group.Names.Length,string.Join("\n",names)]);
        }
        return Create(header,title,["ت","نوع الرقم","الرقم المكرّر","عدد الأسماء","الأسماء المشتركة"],[6,20,23,14,45],rows,sharedIdentifiers:true);
    }

    public static Statement Payroll(string header,string title,IReadOnlyList<SalaryReviewRow> entries,bool showStatus=true)
    {
        var kinds=entries.Select(r=>r.Kind).Distinct().ToArray();
        string? kind=kinds.Length==1?kinds[0]:null;
        // A combined report must retain the reason for each row.
        showStatus |= kind==null;
        var (previous,current)=kind switch {
            "رتبة مختلفة عن الملاك"=>("الملاك","الرواتب"),
            "حساب الصافي"=>("الصافي المتوقع","الصافي المسجّل"),
            "مجموع الاستقطاعات" or "مطابقة استقطاعات المنتسبين"=>("استقطاعات المصارف","مجموع الجهات"),
            _=>("السابق","الجديد")
        };
        var rows=new List<object?[]>();
        foreach(var r in entries){
            object? before=r.Before, after=r.After;
            string note=r.Detail;
            if(r.ComparedField is {} field){
                before=field.Previous.Length==0?"—":field.Previous;
                after=field.Current.Length==0?"—":field.Current;
                note=r.FieldNote??(r.Kind=="رتبة مختلفة عن الملاك" && kind==null?"الملاك / الرواتب":"");
            }else if(kind==null){
                if(r.Kind=="حساب الصافي")note+=" (المتوقع / المسجّل)";
                if(r.Kind is "مجموع الاستقطاعات" or "مطابقة استقطاعات المنتسبين")note+=" (المصارف / الجهات)";
            }
            if(r.ComparedField is {} numbers && (r.Kind=="عدد الاطفال" || r.Kind.StartsWith("مخصصات ",StringComparison.Ordinal))){
                before=(object?)PayrollSpreadsheet.ParseMoney(numbers.Previous)??before;
                after=(object?)PayrollSpreadsheet.ParseMoney(numbers.Current)??after;
            }
            decimal? difference=r.Kind is "تغيّر الصافي" or "حساب الصافي" or "مجموع الاستقطاعات" or "مطابقة استقطاعات المنتسبين"?r.After-r.Before:null;
            object?[] values=[before??"—",after??"—",(object?)difference??"—",note];
            rows.Add(showStatus ? [rows.Count+1,r.Name,r.Kind,..values] : [rows.Count+1,r.Name,..values]);
        }
        if(!showStatus)
            return Create(header,title,["ت","المنتسب",previous,current,"الفرق","ملاحظات"],
                kind=="تغيّر الحساب" ? [6,29,34,34,15,25] : [6,36,28,28,15,31],rows,bankChange:kind=="تغيّر الحساب");
        return Create(header,title,["ت","المنتسب","الحالة",previous,current,"الفرق","ملاحظات"],[6,29,19,22,22,15,31],rows);
    }

    public static Statement Deductions(string header,string title,IEnumerable<DeductionReviewLine> entries)
    {
        var rows=entries.Select((r,i)=>new object?[]{i+1,r.Name,r.Agency,r.Reference,(object?)r.Before??"—",r.After,
            r.Before is decimal previous?r.After-previous:"—",r.Copies>1?r.Copies:"—"}).ToList();
        return Create(header,title,["ت","المنتسب","جهة التنفيذ","رقم وتاريخ الإضبارة","السابق","الجديد","الفرق","عدد القيود"],[6,28,26,24,16,16,16,12],rows);
    }

    static Statement Create(string header,string title,string[] columns,double[] widths,List<object?[]> rows,bool bankChange=false,bool sharedIdentifiers=false)
    {
        // Omit empty supplementary columns while keeping both sides of every comparison.
        var keep=Enumerable.Range(0,columns.Length).Where(c=>
            columns[c] is not ("ملاحظات" or "عدد القيود" or "الفرق") ||
            rows.Any(row=>row[c] is not (null or "" or "—"))).ToArray();
        var sheet=new Sheet(title,title,keep.Select(c=>columns[c]).ToArray(),
            rows.Select(row=>keep.Select(c=>row[c]).ToArray()).ToList(),0,0,ShowTotal:false)
            {CompactWidths=keep.Select(c=>widths[c]).ToArray(),BankChange=bankChange,SharedIdentifiers=sharedIdentifiers};
        return new(header,[sheet]){WideTable=!bankChange && !sharedIdentifiers};
    }
}
