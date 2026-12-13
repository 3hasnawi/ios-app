using AnbarPayroll;
using A=SalaryDesktop.Core;

static partial class MacLetters {
    sealed record Alert(string section,string title,int priority,int? count,string action,string note="",Review[]? agencies=null);
    static int Priority(string kind){
        if(A.SalaryReviewDiagnosis.Severe.Contains(kind))return 0;
        if(A.SalaryReviewDiagnosis.Staff.Contains(kind) || A.SalaryReviewDiagnosis.Review.Contains(kind) ||
           kind is "تغيّر الحساب" or "خارج من الرواتب" or "تغيّر الصافي")return 1;
        return 2;
    }
    static string Category(string rank)=>A.FundReport.CategoryOf(rank) switch{
        0=>"ضباط",1=>"موظفون",3=>"عقود",
        _=>A.PayrollAnalysis.Normalize(rank).StartsWith("مفوض",StringComparison.Ordinal)?"مفوضون":"مراتب"
    };
    static (MonthInfo current,MonthInfo? previous) Periods(Store store,string month){
        var months=store.Months();
        var current=months.FirstOrDefault(m=>m.Name==month && m.Key>0)
            ??throw new InvalidDataException("لا توجد بيانات رواتب أو استقطاعات لهذا الشهر.");
        return (current,months.FirstOrDefault(m=>m.Key>0 && m.Key<current.Key));
    }
    internal static Statement DeductionCases(Store store,string month,string title,string header){
        var (current,previous)=Periods(store,month);
        var cards=store.ReviewDeductionEntries(current,previous);
        if(!cards.Rows.TryGetValue(title,out var rows)||rows.Count==0)throw new InvalidDataException("لا توجد حالات مطابقة لهذا الشهر.");
        var period=previous==null || rows.All(r=>r.Before==null)?month:previous.Name+" ← "+month;
        return AuditStatements.Deductions(header,title+" · "+period,rows);
    }
    internal static object Dashboard(Store store,string month){
        var (current,previous)=Periods(store,month);
        var alerts=new List<Alert>();
        string? bank=null,priorPay=null;
        var ranks=new List<object>();
        if(store.HasPayroll(month)){
            var prior=store.Snapshot().Months.FirstOrDefault(m=>A.MonthNames.SortKey(m.Name)==A.MonthNames.Previous(month))?.Name??"";
            var source=store.Snapshot(month,prior);
            foreach(var group in source.Employees.Where(e=>e.Month==month).GroupBy(e=>e.Rank.Trim())
                    .OrderBy(g=>A.RankOrder.Rank(g.Key)).ThenBy(g=>g.Key,StringComparer.Ordinal))
                ranks.Add(new {category=Category(group.Key),title=group.Key==""?"رتبة غير مسجلة":group.Key,count=group.Count()});
            try{
                bank=Arabic.Money(A.BankStatementCalculator.Calculate(source,month).BankTotal);
            }catch(InvalidDataException){alerts.Add(new("salary","تعذّر حساب مجموع كشف البنك",1,null,"bank"));}
            var audit=A.SalaryReview.Prepare(source,month,Store.AuditStaff(source));
            priorPay=audit.PreviousMonth;
            if(audit.EmployeeCount==0 || priorPay==null)
                alerts.Add(new("salary","تدقيق الرواتب غير مكتمل",1,null,"audit",audit.ComparisonNote??"لا تتوفر رواتب الشهر السابق للمقارنة."));
            foreach(var group in audit.Rows.GroupBy(r=>LedgerDesk.ReviewTitle(r.Kind)))
                alerts.Add(new("salary",group.Key,group.Min(r=>Priority(r.Kind)),group.Count(),"audit"));
        }else alerts.Add(new("salary","لا توجد رواتب لهذا الشهر",1,null,"import","افتح إدارة البيانات لإضافة ملف الرواتب."));
        var deductions=store.ReviewDeductionEntries(current,previous);
        bool blocked=previous==null || deductions.Blocked;
        if(blocked)alerts.Add(new("deduction","مقارنة الاستقطاعات غير مكتملة",1,null,"deduction","تحتاج المقارنة إلى شهرين متحققين من الاستقطاعات."));
        foreach(var (title,rows) in deductions.Rows)
            alerts.Add(new("deduction",title,title=="تكرار محتمل في الاستقطاعات"?0:title=="الاستقطاعات الجديدة"?2:1,rows.Count,"report"));
        if(!blocked){
            foreach(var group in store.Reviews(current).GroupBy(r=>r.Title))
                alerts.Add(new("agency",group.Key,1,group.Count(),"agency",agencies:group.ToArray()));
        }
        return new {month,previous=previous?.Name,priorPay,bank,ranks,blocked,
            alerts=alerts.OrderBy(r=>r.priority).ThenByDescending(r=>r.count).ThenBy(r=>r.title,StringComparer.Ordinal).ToArray()};
    }
}
