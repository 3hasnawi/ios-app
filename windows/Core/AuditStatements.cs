using SalaryDesktop.Core;

namespace AnbarPayroll;

public static class AuditStatements
{
    public static Statement Payroll(string header,string title,IReadOnlyList<SalaryReviewRow> entries)
    {
        var kinds=entries.Select(r=>r.Kind).Distinct().ToArray();
        string? kind=kinds.Length==1?kinds[0]:null;
        var (previous,current)=kind switch {
            "رتبة مختلفة عن الملاك"=>("الملاك","الرواتب"),
            "حساب الصافي"=>("الصافي المتوقع","الصافي المسجّل"),
            "مجموع الاستقطاعات"=>("استقطاعات المصارف","مجموع الجهات"),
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
                if(r.Kind=="مجموع الاستقطاعات")note+=" (المصارف / الجهات)";
            }
            if(r.ComparedField is {} numbers && (r.Kind=="عدد الاطفال" || r.Kind.StartsWith("مخصصات ",StringComparison.Ordinal))){
                before=(object?)PayrollSpreadsheet.ParseMoney(numbers.Previous)??before;
                after=(object?)PayrollSpreadsheet.ParseMoney(numbers.Current)??after;
            }
            decimal? difference=r.Kind is "تغيّر الصافي" or "حساب الصافي" or "مجموع الاستقطاعات"?r.After-r.Before:null;
            rows.Add([rows.Count+1,r.Name,r.Kind,before??"—",after??"—",(object?)difference??"—",note]);
        }
        return Create(header,title,["ت","المنتسب","الحالة",previous,current,"الفرق (د.ع)","ملاحظات"],[6,29,19,22,22,15,31],rows);
    }

    public static Statement Deductions(string header,string title,IEnumerable<DeductionReviewLine> entries)
    {
        var rows=entries.Select((r,i)=>new object?[]{i+1,r.Name,r.Agency,r.Reference,(object?)r.Before??"—",r.After,
            r.Before is decimal previous?r.After-previous:"—",r.Copies>1?r.Copies:"—"}).ToList();
        return Create(header,title,["ت","المنتسب","جهة التنفيذ","رقم وتاريخ الإضبارة","السابق","الجديد","الفرق (د.ع)","عدد القيود"],[6,28,26,24,16,16,16,12],rows);
    }

    static Statement Create(string header,string title,string[] columns,double[] widths,List<object?[]> rows)
    {
        // Omit empty supplementary columns while keeping both sides of every comparison.
        var keep=Enumerable.Range(0,columns.Length).Where(c=>
            columns[c] is not ("ملاحظات" or "عدد القيود" or "الفرق (د.ع)") ||
            rows.Any(row=>row[c] is not (null or "" or "—"))).ToArray();
        var sheet=new Sheet(title,title,keep.Select(c=>columns[c]).ToArray(),
            rows.Select(row=>keep.Select(c=>row[c]).ToArray()).ToList(),0,0,ShowTotal:false)
            {CompactWidths=keep.Select(c=>widths[c]).ToArray()};
        return new(header,[sheet]){WideTable=true};
    }
}
