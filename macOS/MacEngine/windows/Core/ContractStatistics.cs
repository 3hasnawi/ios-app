using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed partial class Store
{
    sealed record ContractFigures(int Count,decimal Paid,decimal? Withheld)
    {
        public static ContractFigures Sum(IEnumerable<ContractFigures> months) =>
            months.Aggregate(new ContractFigures(0,0,0),(sum,m)=>
                new(sum.Count+m.Count,sum.Paid+m.Paid,sum.Withheld+m.Withheld));
    }

    public Statement ContractStatistics(A.BackupSnapshot snapshot,int? year)
    {
        var figures=new SortedDictionary<int,ContractFigures>();
        foreach(var (period,name,record) in ApprovedContractMonths(snapshot,year)){
            decimal? withheld=null;
            if(year.HasValue){
                var people=WorkReports.ApprovedContractPeople(snapshot,name,record);
                if(people.All(p=>p.ReportedWithholding.HasValue))withheld=people.Sum(p=>p.ReportedWithholding!.Value);
            }
            figures.Add(period,new(record.Count,record.Actual,withheld));
        }
        if(figures.Count==0)throw new InvalidDataException("لا توجد قوائم عقود معتمدة للفترة المختارة.");
        int[] years=figures.Keys.Select(k=>k/100).Distinct().ToArray();
        var columns=new List<string>{"الشهر"};
        var widths=new List<double>{20};
        if(year.HasValue){
            columns.AddRange(["عدد العقود","حصة ١٢٪","المسدّد ٥٪","المسدّد ١٧٪"]);
            widths.AddRange([15,24,26,25]);
        }else foreach(var y in years){
            columns.AddRange([$"{y} · العدد",$"{y} · المسدّد ١٧٪"]);
            widths.AddRange([14,23]);
        }
        var rows=new List<object?[]>();
        for(int m=1;m<=13;m++){
            bool totals=m==13;
            var row=new List<object?>{totals?"مجموع الاشتراكات الشهرية":Arabic.Months[m-1]};
            foreach(int y in years){
                var value=totals?ContractFigures.Sum(figures.Where(p=>p.Key/100==y).Select(p=>p.Value)):figures.GetValueOrDefault(y*100+m);
                row.Add((object?)value?.Count??"—");
                if(year.HasValue){
                    row.Add((object?)(value?.Paid-value?.Withheld)??"—");
                    row.Add((object?)value?.Withheld??"—");
                }
                row.Add((object?)value?.Paid??"—");
            }
            rows.Add(row.ToArray());
        }
        var title="إحصائية تسديد ضمان العقود · "+(year?.ToString()??"مقارنة السنوات");
        var total=figures.Values.Sum(r=>r.Paid);
        if(year==null)title+=" · مجموع المسدّد "+Arabic.Money(total);
        var sheet=new Sheet("إحصائية العقود",title,columns.ToArray(),rows,columns.Count-1,total,ShowTotal:false){
            CompactWidths=widths.ToArray(),HighlightLastRow=true,ContractStatistics=true,ComparisonYears=year.HasValue?[]:years
        };
        return new(A.ReportSheet.HeaderFor(snapshot),[sheet]){WideTable=true};
    }
}
