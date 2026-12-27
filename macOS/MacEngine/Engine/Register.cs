using AnbarPayroll;
using A=SalaryDesktop.Core;

static partial class MacLetters {
    internal record Change(string reference,string target,bool agency);
    internal record Selection(string reference,int start,int end,string? amount=null){
        public decimal? AmountValue {
            get {
                if(amount is null)return null;
                if(decimal.TryParse(amount,System.Globalization.NumberStyles.Number,System.Globalization.CultureInfo.InvariantCulture,out var value)
                    && Arabic.Money(value)==amount)return value;
                throw new InvalidDataException("راجع مبلغ الاستقطاع.");
            }
        }
    }
    internal static object PersonOptions(Store store,string name,string agency,Selection pick){
        var records=store.Find(new(Person:name)).ToList();
        var months=store.Months().Where(m=>m.Key>0).DistinctBy(m=>m.Key).OrderBy(m=>m.Key).ToList();
        var verified=months.Where(m=>m.Verified).Select(m=>m.Key).ToHashSet();
        var references=records.Where(r=>r.Agency==agency&&r.Reference.Length>0).Select(r=>r.Reference).DistinctBy(Arabic.CaseKey).Order().ToList();
        string reference=references.FirstOrDefault(r=>Arabic.CaseKey(r)==Arabic.CaseKey(pick.reference))??"";
        var candidates=Statement.EmployeeRows(records,name,agency,reference).ToList();
        var amounts=candidates.Where(r=>r.Amount.HasValue).Select(r=>r.Amount!.Value).Distinct().Order().Select(Arabic.Money).ToArray();
        var amount=pick.AmountValue;
        var rows=amount.HasValue?candidates.Where(r=>r.Amount==amount).ToList():candidates;
        var keys=rows.Select(r=>r.Period).ToHashSet();
        var periods=months.Where(m=>keys.Contains(m.Key)).Select(m=>new {key=m.Key,title=m.Name}).ToList();
        int start=pick.start==0?periods.FirstOrDefault()?.key??0:pick.start;
        int end=pick.end==0?periods.LastOrDefault()?.key??0:pick.end;
        var lines=rows.Where(r=>r.Period>=start&&r.Period<=end).ToList();
        var checkedRows=lines.Where(r=>verified.Contains(r.Period)).ToArray();
        return new {periods,amounts,references,reference,start,end,agencies=records.Select(r=>r.Agency).Distinct().Order().ToArray(),
            count=lines.Count,months=lines.DistinctBy(r=>r.Period).Count(),complete=checkedRows.Length==lines.Count,
            total=Arabic.Money(checkedRows.Sum(r=>r.Amount??0))};
    }
    internal static object Merge(Store store,string person,string agency,Change edit,bool save=false){
        string target=edit.target.Trim();
        var choices=store.Agencies();
        if(!choices.Contains(agency)||agency.Trim()=="")throw new InvalidDataException("راجع جهة التنفيذ.");
        var records=store.Find(new(Agency:agency,Person:edit.agency?"":person));
        if(edit.agency){
            var normalized=A.PayrollAnalysis.Normalize(target);
            var matches=choices.Where(n=>n!=agency&&A.PayrollAnalysis.Normalize(n)==normalized).ToArray();
            if(matches.Length==1)target=matches[0];
            if(matches.Length>1&&!matches.Contains(target))throw new InvalidDataException("اختر التسمية المطابقة من القائمة.");
            choices.Remove(agency);
        }else{
            if(person.Trim()==""||Arabic.CaseKey(edit.reference)=="")throw new InvalidDataException("راجع الاسم ورقم الإضبارة.");
            records=records.Where(r=>r.Name==person);
            choices=records.Select(r=>r.Reference).Where(v=>v.Length>0).Distinct().Order().ToList();
            records=records.Where(r=>Arabic.CaseKey(r.Reference)==Arabic.CaseKey(edit.reference));
        }
        var affected=records.Where(r=>(edit.agency?r.Agency:r.Reference)!=target);
        var stats=affected.GroupBy(r=>r.Month).Select(g=>g.Count()).ToArray();
        if(save){
            if(target.Length==0||stats.Length==0)throw new InvalidDataException("لا توجد قيود تحتاج إلى تغيير.");
            if(edit.agency)store.RenameAgency(store.Snapshot(),agency,target);
            else store.UnifyCaseReference(store.Active!,affected.First(),target);
        }
        return new {target,choices,count=stats.Sum(),months=stats.Length};
    }
}
