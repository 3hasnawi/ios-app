using System.Globalization;
using System.Net;
using System.Text;
using ClosedXML.Excel;
using SixLabors.Fonts;

namespace AnbarPayroll;

public record Sheet(string Name,string Title,string[] Columns,List<object?[]> Rows,int AmountColumn,decimal Total,bool Annual=false,bool ShowTotal=true,bool Command=false)
{
    public double[]? CompactWidths {get;init;}
    public bool BankChange {get;init;}
    public bool SharedIdentifiers {get;init;}
    public bool ContractRoster {get;init;}
    public bool ContractStatistics {get;init;}
    public int[] ComparisonYears {get;init;}=[];
    public bool HighlightLastRow {get;init;}
    public string? ExecutionMonth { get; init; }
    public bool ExecutionSummary { get; init; }

    public static Sheet AgencyList(string name,string title,string month,List<object?[]> rows,decimal total)
    {
        bool showReference=SalaryDesktop.Core.StandardReports.IsExecutionDirectorate(name);
        string[] columns=showReference ? ["ت","الرتبة","الاسم الكامل","المبلغ","رقم وتاريخ الإضبارة"]
                                       : ["ت","الرتبة","الاسم الكامل","المبلغ"];
        if(!showReference)
            for(int i=0;i<rows.Count;i++)rows[i]=rows[i][..4];
        return new(name,title,columns,rows,3,total){ExecutionMonth=Arabic.Eastern(month)};
    }
}
public record Statement(string Header,List<Sheet> Sheets,string Person="",string Rank="",string Agency="",string Reference="",int PaidMonths=0,bool Partial=false)
{
    private static readonly StringComparer ArabicOrder=StringComparer.Create(CultureInfo.GetCultureInfo("ar-IQ"),false);
    public static Statement Entities(IEnumerable<Deduction> input,string header,bool summary)
    {
        var sheets=new List<Sheet>();
        foreach(var group in input.Where(r=>r.Amount.HasValue).GroupBy(r=>(r.Period,r.Month,r.Agency)).OrderBy(g=>g.Key.Period).ThenBy(g=>g.Key.Agency,ArabicOrder)){
            var rows=group.OrderBy(r=>r.Name,ArabicOrder).Select((r,i)=>new object?[]{i+1,r.Rank,r.Name,r.Amount,r.Reference}).ToList();
            sheets.Add(Sheet.AgencyList(group.Key.Agency,"قائمة الاستقطاعات لـ شهر "+Arabic.Eastern(group.Key.Month)+" - "+group.Key.Agency,
                group.Key.Month,rows,group.Sum(r=>r.Amount!.Value)));
        }
        if(sheets.Count==0)throw new InvalidOperationException("لا توجد مبالغ ضمن الاختيار.");
        if(summary&&sheets.Count>1){
            var months=sheets.Select(s=>s.ExecutionMonth!).Distinct().ToArray();
            var rows=sheets.Select((s,i)=>new object?[]{i+1,months.Length==1?s.Name:s.Name+" · "+s.ExecutionMonth,s.Rows.Count,s.Total}).ToList();
            sheets.Insert(0,new("الخلاصة","خلاصة استقطاعات الجهات",["ت",months.Length==1?"جهة التنفيذ":"جهة التنفيذ والفترة","عدد الاستقطاعات","المجموع"],rows,3,sheets.Sum(s=>s.Total)){ExecutionSummary=true,ExecutionMonth=months.Length==1?months[0]:months[0]+" – "+months[^1]});
        }
        return new(header,sheets){FitDeductionRows=true};
    }
    public static IEnumerable<Deduction> EmployeeRows(IEnumerable<Deduction> input,string person,string agency,string reference,decimal? amount=null)
    {
        var name=Arabic.Match(person);
        var file=Arabic.CaseKey(reference);
        return input.Where(r=>r.Agency==agency && Arabic.Match(r.Name)==name && (file==""||Arabic.CaseKey(r.Reference)==file) && (!amount.HasValue || r.Amount==amount));
    }
    public static Statement Employee(IEnumerable<Deduction> input,IReadOnlyList<MonthInfo> months,string person,string agency,string reference,int start,int end,string header,decimal? amount=null)
    {
        if(start<=0||end<start||end/100-start/100>=100)throw new InvalidOperationException("راجع بداية الفترة ونهايتها.");
        var matching=EmployeeRows(input,person,agency,reference,amount).ToList();
        var rows=matching.Where(r=>r.Period>=start&&r.Period<=end).ToList();
        var periods=months.Where(m=>m.Key>=start&&m.Key<=end).GroupBy(m=>m.Key).ToList();
        if(periods.Any(g=>g.Count()>1))throw new InvalidDataException("يوجد أكثر من ملف محفوظ للشهر نفسه. راجع الأشهر قبل إصدار الكشف.");
        var sources=periods.ToDictionary(g=>g.Key,g=>g.Single().Verified);
        var sums=new List<Sheet>();bool partial=matching.Any(r=>r.Period==0);int paid=0;
        for(int y=start/100;y<=end/100;y++){
            decimal total=0;var annual=new List<object?[]>();
            for(int m=1;m<=12;m++){
                int period=y*100+m;object? value=null;
                if(period>=start&&period<=end){
                    if(!sources.GetValueOrDefault(period)){value="غير متحقق";partial=true;}
                    else {
                        var matched=rows.Where(r=>r.Period==period).ToList();
                        var amounts=matched.Where(r=>r.Amount.HasValue).ToList();
                        var statuses=matched.Select(r=>r.Status).Where(s=>s!="").Distinct().ToList();
                        if(matched.Any(r=>r.Amount==null&&r.Status==""))throw new InvalidDataException("يوجد استقطاع بلا مبلغ أو حالة معروفة.");
                        if(amounts.Count>0){decimal sum=amounts.Sum(r=>r.Amount!.Value);paid++;total+=sum;value=sum;if(statuses.Count>0)value=Arabic.Money(sum)+" / "+string.Join(" / ",statuses);}
                        else value=statuses.Count>0?string.Join(" / ",statuses):"—";
                    }
                }
                annual.Add([Arabic.Months[m-1],value]);
            }
            sums.Add(new(y.ToString(),"كشف استقطاعات",["الشهر",y.ToString()],annual,1,total,true));
        }
        return new(header,sums,person,rows.OrderByDescending(r=>r.Period).Select(r=>r.Rank).FirstOrDefault()??"",agency,
            reference!=""?reference:string.Join(" | ",rows.Select(r=>r.Reference).Where(s=>s!="").Distinct()),paid,partial){EmployeeAmount=amount};
    }
    public decimal? EmployeeAmount {get;init;}
    string EmployeeDetailLabel=>EmployeeAmount.HasValue && Reference.Length==0?"مبلغ الاستقطاع":"رقم وتاريخ الإضبارة";
    string EmployeeDetail=>EmployeeAmount is decimal amount
        ? (Reference.Length==0?"":Reference+" · مبلغ الاستقطاع ")+Arabic.Money(amount) : Reference;
    public ContractPaymentInfo? ContractInfo {get;init;}
    public Statement SeparateContractShares() => ContractInfo is {Detailed:false} info
        ? this with {ContractInfo=info with {Detailed=true},Sheets=Sheets.Select(info.Separate).ToList()}
        : this;
    public bool WholeDinarAmounts {get;init;}
    string Display(object? v)=>WebUtility.HtmlEncode(v switch{decimal d=>WholeDinarAmounts?Arabic.WholeDinars(d):Arabic.Money(d),_=>v?.ToString()??""});
    public string? GroupBookTitle { get; init; }
    public bool FitDeductionRows { get; init; }
    public bool WideTable {get;init;}
    public bool Landscape=>WideTable||Person!=""||Sheets.Count==1&&Sheets[0].Command;
    public string Html()
    {
        var b=new StringBuilder("<!doctype html><html dir='rtl' lang='ar'><meta charset='utf-8'><style>");
        b.Append("body{background:#e9eeec;margin:0;color:#172b26;font:12pt Arial}section{box-sizing:border-box;background:white;max-width:900px;margin:18px auto;padding:25px;break-after:page}section:last-child{break-after:auto}table{border-collapse:collapse;width:100%}th,td{box-sizing:border-box;border:1pt solid #4a6259;text-align:center;padding:2pt 4pt;font:bold 11.5pt Arial;height:20pt}th{background:#e4eee9;color:#18382d}tbody tr.sum td{background:#dfeae4;color:#173c2f}tbody tr:nth-child(even){background:#f6f8f7}.agency{color:#000;table-layout:fixed}.agency th{height:24pt;font-size:11pt}.agency th.org{height:24pt}.agency th.title{height:30pt}.agency tr:not(.sum) td:nth-child(2),.agency tr:not(.sum) td:nth-child(3),.agency tr:not(.sum) td:nth-child(5){text-align:right}.agency td{line-height:14pt}.agency tbody tr.sum{height:24pt;background:#dfeae4}th.org{background:white;border:0;border-bottom:1.5pt solid #264b40;font-size:10pt;text-align:right}th.title{border:0;background:white;color:#193c32;text-align:right;font-size:18pt;padding:6pt 0}p{margin:5pt}thead{display:table-header-group}tr{break-inside:avoid}td{overflow-wrap:anywhere}td.num{white-space:nowrap;direction:ltr;overflow-wrap:normal;font-variant-numeric:tabular-nums}@page{size:A4 ");
        b.Append(!Landscape?"portrait;margin:28pt 28pt 32pt":"landscape;margin:18pt 22pt 32pt");
        string footer=ContractInfo!=null?"ضمان العقود":Person==""?"( قيادة شرطة محافظة الانبار - قسم الحسابات )":"كشف الاستقطاعات";
        var stamp=Arabic.Eastern(DateTime.Now.ToString("yyyy/MM/dd HH:mm",CultureInfo.InvariantCulture));
        b.Append("; @bottom-right{content:'"+footer+"';font:bold 8.5pt Arial;color:#444}@bottom-center{content:'صفحة ' counter(page,arabic-indic) ' من ' counter(pages,arabic-indic);font:8.5pt Arial;color:#444}@bottom-left{content:'"+stamp+"';font:8.5pt Arial;color:#444}");
        b.Append("}@media print{*{-webkit-print-color-adjust:exact;print-color-adjust:exact}body,section{background:white;margin:0;padding:0;max-width:none}}");
        if(Person!="")b.Append("""
            .employee{color:#171d1c;font:bold 12pt Arial}
            .employee header{display:flex;align-items:center;justify-content:space-between;gap:12pt;padding:0 0 7pt;border-bottom:1.3pt solid #315450}
            .employee h1{font-size:17pt;margin:0}
            .employee table{break-inside:avoid;page-break-inside:avoid;table-layout:fixed;border-collapse:collapse}
            .employee td,.employee th{border:.65pt solid #526764;padding:1pt 4pt;color:#121212;height:19pt;line-height:15pt}
            .employee th{background:#e7eeec}
            .employee tbody tr:nth-child(even){background:white}
            .employee .identity{margin:7pt 0}
            .employee .identity td{text-align:right}
            .employee .ledger tfoot td,.employee .grand td{background:#e2ece7;border-top:1.2pt solid #315450}
            .employee .grand{margin:6pt 0 0}
            .employee .warn{color:#77460d;font-size:10pt}
            .employee .audit{margin:10pt 0 0}
            """);
        if(GroupBookTitle==null && Sheets.Any(sheet=>sheet.ExecutionMonth!=null || sheet.CompactWidths!=null))b.Append("""
            @page{margin:12mm 13mm 17mm}
            .execution{table-layout:fixed;color:#182923}
            .execution td,.execution th{border:1pt solid #4a6259}
            .execution thead th{background:#e4eee9;color:#18382d}
            .execution thead th.org{border:0;border-bottom:1.5pt solid #264b40;background:white;text-align:right;font-size:10pt}
            .execution thead th.title{border:0;background:white;color:#193c32;text-align:right;padding:6pt 0}
            .execution .heading{display:flex;align-items:baseline;justify-content:space-between;gap:8pt;font-size:18pt}
            .execution .period{font-size:10pt;flex:0 0 auto;max-width:38%;color:#43584f}
            .execution tbody tr:nth-child(even){background:#f6f8f7}
            .execution tbody tr.sum,.execution tbody tr.sum td{background:#dfeae4;color:#173c2f}
            .execution tbody tr:nth-last-child(2){break-after:avoid}
            .execution tbody td:nth-child(2),.execution tbody td:nth-child(3):not(.num){text-align:right}
            """);
        if(Sheets.Any(s=>s.ContractRoster))b.Append("""
            .contract-roster{table-layout:auto}
            .contract-roster tbody td{font-size:10.5pt;padding:1pt 2pt}
            .contract-roster tbody td:first-child{white-space:nowrap;direction:ltr}
            """);
        if(GroupBookTitle!=null)b.Append("section{break-after:auto;margin-bottom:8pt}.agency tbody tr:nth-last-child(2){break-after:avoid}");
        if(FitDeductionRows)b.Append("@media print{.compact-deductions .agency tbody tr:not(.sum) td{height:18pt;padding-block:1pt}}");
        if(Sheets.Count==1 && Sheets[0].ContractStatistics){
            double scale=Math.Min(1,7d/Sheets[0].Columns.Length);
            b.Append(".execution th,.execution td{height:19pt;line-height:14pt;padding:1pt 3pt;font-size:10.5pt}.execution thead th.title{height:29pt;line-height:19pt;font-size:15pt}.execution .num{text-align:center}section p{font:10pt/14pt Arial;margin:5pt 0 0}");
            b.Append(FormattableString.Invariant($"@media print{{section{{zoom:{scale:0.######}}}}}"));
        }
        if(Sheets.Any(s=>s.Name==AccountZeroForm.Name))
            b.Append(".account-zero{table-layout:fixed}.account-zero td,.account-zero th:not(.title):not(.org){font-size:8.5pt;padding:2pt 1pt}.account-zero td{font-weight:normal}.account-zero td:is(:nth-child(5),:nth-child(7),:nth-child(8),:nth-child(n+14)){direction:ltr}");
        b.Append("""
            .record-block{break-inside:avoid;page-break-inside:avoid}
            .record-block+.record-block{margin-top:-1pt}
            .record-block table{table-layout:fixed}
            .record-block th{overflow-wrap:anywhere}
            .record-block table:not(.agency) td.num{white-space:normal;overflow-wrap:anywhere}
            .record-block tbody tr.alternate:not(.sum){background:#f6f8f7}
            .record-block .execution tbody tr.alternate:not(.sum),.record-block .agency tbody tr.alternate:not(.sum){background:#f6f8f7}
            """);
        b.Append("td.sequence{white-space:nowrap;overflow-wrap:normal;direction:ltr;font-variant-numeric:tabular-nums;text-align:center}");
        b.Append("</style>");
        void Table(Sheet s,bool entity){
            bool variance=s.Name=="فروقات المصروفات" && s.Columns.Length==5 && s.Columns[0]=="الجهة أو البند";
            bool agency=entity && s.CompactWidths==null && !variance && s.Columns.Length==5 && s.AmountColumn==3;
            bool execution=s.ExecutionMonth!=null && GroupBookTitle==null;
            bool summary=s.ExecutionSummary;
            bool shortList=s.ExecutionMonth!=null && !summary && s.Columns.Length==4;
            bool numbered=s.Columns.Length>1 && s.Columns[0]=="ت";
            // Reserve the longest serial plus cell padding and both rules. Widths
            // are percentages of the printable area, never of the physical paper.
            void Columns(double[] weights){
                double sum=weights.Sum();
                var widths=weights.Select(w=>w*100/sum).ToArray();
                if(numbered){
                    int digits=s.Rows.Where(r=>r.Length>0 && r[0] is int or long or string)
                        .Select(r=>r[0]?.ToString()?.Trim()).Where(t=>!string.IsNullOrEmpty(t) && t.All(char.IsDigit))
                        .Select(t=>t!.Length).DefaultIfEmpty(1).Max();
                    double required=(digits*7.2+11)*100/(Landscape?750:510);
                    int donor=Enumerable.Range(1,widths.Length-1).Where(i=>i!=s.AmountColumn)
                        .OrderByDescending(i=>widths[i]).FirstOrDefault();
                    if(donor>0){
                        double delta=Math.Clamp(required-widths[0],0,widths[donor]*0.5);
                        widths[0]+=delta;
                        widths[donor]-=delta;
                    }
                }
                foreach(var width in widths)b.Append(FormattableString.Invariant($"<col style='width:{width:0.###}%'>"));
            }
            // WebKit can fragment a row's painted grid separately from its text.
            // Reuse the same column definitions in each indivisible block.
            bool blocks=s.Rows.Count>1;
            bool finalSummary=variance || s.HighlightLastRow || (numbered && blocks && s.Rows[^1][0] is null);
            if(blocks)b.Append("<div class='record-block'>");
            int tableStart=b.Length;
            if(execution || shortList){
                b.Append(execution?"<table class='agency execution'><colgroup>":"<table class='agency'><colgroup>");
                double[] widths=summary?[6,48,21,25]:shortList?[6,20,50,24]:[5,14,33,17,31];
                var digits=s.Rows.Select(row=>Arabic.Money((decimal)row[s.AmountColumn]!).Length).Append(Arabic.Money(s.Total).Length).Max();
                var extra=Math.Max(0,(digits*6.4+10)/522*100-widths[s.AmountColumn]);
                widths[s.AmountColumn]+=extra;widths[summary?1:2]-=extra;
                Columns(widths);
                b.Append("</colgroup>");
            }else if(s.CompactWidths is {} compactWidths){
                b.Append(s.ContractRoster?"<table class='execution contract-roster'><colgroup>":"<table class='execution'><colgroup>");
                Columns(compactWidths);
                b.Append("</colgroup>");
            }else if(s.Name==AccountZeroForm.Name && s.Columns.SequenceEqual(AccountZeroForm.Fields)){
                b.Append("<table class='account-zero'><colgroup>");
                Columns(AccountZeroForm.ColumnWidths.Select(w=>(double)w).ToArray());
                b.Append("</colgroup>");
            }else if(blocks && !agency && !variance){
                b.Append("<table><colgroup>");
                if(s.Columns.Length==3)Columns(numbered?[7,65,28]:[48,24,28]);
                else if(WideTable && numbered && s.Columns.Length==9){
                    // Size the seven amount columns from the entire period, including totals.
                    var weights=new double[]{6,16,0,0,0,0,0,0,0};
                    for(int c=2;c<weights.Length;c++)
                        weights[c]=Math.Max(9,s.Rows.Max(r=>Display(r[c]).Length)+1);
                    Columns(weights);
                }else Columns(Enumerable.Repeat(1d,s.Columns.Length).ToArray());
                b.Append("</colgroup>");
            }else b.Append(agency?"<table class='agency'>":variance?"<table><colgroup><col style='width:34%'><col style='width:18%'><col style='width:18%'><col style='width:18%'><col style='width:12%'></colgroup>":"<table>");
            if(agency && !execution){
                const double available=539;
                var widths=new double[5];int digits=Arabic.Money(s.Total).Length;
                for(int c=0;c<widths.Length;c++){
                    bool numeric=c==0||c==3;
                    int longest=c==0?s.Rows.Count.ToString().Length:c==3?digits:s.Rows.Max(row=>new StringInfo(row[c]?.ToString()??"").LengthInTextElements);
                    widths[c]=Math.Ceiling(Math.Clamp(Math.Max(s.Columns[c].Length+2,longest*(numeric?1.3:1.15)+(numeric?3:5)),c==0?5:8,48));
                }
                double sum=widths.Sum();
                for(int c=0;c<widths.Length;c++)widths[c]*=available/sum;
                double need=Math.Max(0,digits*6.4+16-widths[3]);
                if(need>0){double texts=widths[1]+widths[2]+widths[4];foreach(int c in new[]{1,2,4})widths[c]-=need*widths[c]/texts;widths[3]+=need;}
                b.Append("<colgroup>");
                Columns(widths);
                b.Append("</colgroup>");
            }
            string? rowTable=blocks?b.ToString(tableStart,b.Length-tableStart):null;
            b.Append("<thead>");
            if(execution){
                string title=summary?"خلاصة استقطاعات جهات التنفيذ":"قائمة استقطاعات "+s.Name;
                b.Append($"<tr><th class='org' colspan='{s.Columns.Length}'>{Display(Header)}</th></tr><tr><th class='title' colspan='{s.Columns.Length}'><div class='heading'><span>{Display(title)}</span><span class='period'>{Display(s.ExecutionMonth)}</span></div></th></tr>");
            }else if(entity)b.Append($"<tr><th class='org' colspan='{s.Columns.Length}'>{Display(Header)}{(GroupBookTitle==null?"":" · "+Display(GroupBookTitle))}</th></tr><tr><th class='title' colspan='{s.Columns.Length}'>{Display(s.Title)}</th></tr>");
            if(s.ComparisonYears.Length>0){
                b.Append("<tr><th rowspan='2'>الشهر</th>");
                foreach(var year in s.ComparisonYears)b.Append($"<th colspan='2'>{year}</th>");
                b.Append("</tr><tr>");
                foreach(var year in s.ComparisonYears)b.Append("<th>عدد العقود</th><th>المسدّد ١٧٪</th>");
                b.Append("</tr></thead><tbody>");
            }else{
                b.Append("<tr>");foreach(var c in s.Columns)b.Append("<th>"+Display(c)+"</th>");b.Append("</tr></thead><tbody>");
            }
            for(int index=0;index<s.Rows.Count;index++){
                var row=s.Rows[index];
                if(blocks && index>0 && !(finalSummary && index==s.Rows.Count-1)){
                    b.Append("</tbody></table></div><div class='record-block'>").Append(rowTable).Append("<tbody>");
                }
                bool totalRow=(variance || s.HighlightLastRow) && ReferenceEquals(row,s.Rows[^1]);
                b.Append(totalRow ? "<tr class='sum'>" : blocks && index%2==1 ? "<tr class='alternate'>" : "<tr>");
                for(int column=0;column<row.Length;column++){
                    var value=row[column];
                    if(s.Command && column==2 && value is string note){
                        b.Append("<td colspan='4'>"+Display(note)+"</td>");
                        column+=3;
                        continue;
                    }
                    if(s.BankChange && column is 2 or 3 && value is string account){
                        var split=account.LastIndexOf('\n');
                        b.Append("<td style='text-align:center;padding:2pt 1pt;font-size:10.5pt'>");
                        if(split>=0)b.Append(Display(account[..split]));
                        var line=account[(split+1)..];
                        if(split>=0 || line.StartsWith("IQ",StringComparison.OrdinalIgnoreCase))
                            b.Append("<bdi dir='ltr' style='display:block;font-size:9.5pt;overflow-wrap:anywhere'>"+Display(line)+"</bdi>");
                        else b.Append(Display(line));
                        b.Append("</td>");
                        continue;
                    }
                    var text=Display(value);
                    if(s.SharedIdentifiers && column==4)
                        text=text.Replace("\n","<br>");
                    if(s.Command && value is (int or decimal))text=Arabic.Eastern(text);
                    bool numeric=value is decimal || (s.Command && column>=2 && value is int);
                    b.Append((numbered && column==0 && !totalRow ? "<td class=sequence>" : numeric ? "<td class=num>" : "<td>")+text+"</td>");
                }
                b.Append("</tr>");
            }
            if(!s.ShowTotal){
                b.Append("</tbody></table>");
                if(blocks)b.Append("</div>");
                if(s.ContractStatistics)b.Append("<p>من القوائم المعتمدة بعد التسوية · العدد مجموع الاشتراكات الشهرية · الشرطة تعني أن البيانات غير متاحة</p>");
                return;
            }
            // Keep the total with the final record.
            if(summary){
                var count=s.Rows.Sum(row=>(int)row[2]!);
                b.Append($"<tr class='sum'><td colspan='2'>المجموع الكلي</td><td>{count}</td><td class='num'>{Display(s.Total)}</td></tr></tbody></table>");
                if(blocks)b.Append("</div>");
                return;
            }
            b.Append($"<tr class='sum'><td colspan='{s.AmountColumn}'>{(execution?"مجموع الاستقطاعات":"المجموع")}</td><td class='num'>{Display(s.Total)}</td>");
            for(int i=s.AmountColumn+1;i<s.Columns.Length;i++)b.Append("<td></td>");b.Append("</tr></tbody></table>");
            if(blocks)b.Append("</div>");
        }
        bool separate=ContractInfo?.Detailed==true;
        int perPage=4;
        if(separate){
            int longest=Sheets.SelectMany(y=>new[]{1,2}.SelectMany(c=>y.Rows.Select(r=>r[c]).Append(ContractPaymentInfo.Subtotal(y,c))))
                .Max(v=>Display(v).Length);
            if(longest>10)perPage=longest>15?2:3;
        }
        if(Person==""){foreach(var s in Sheets){b.Append("<section>");Table(s,true);b.Append("</section>");}}
        else for(int i=0;i<Sheets.Count;i+=perPage){
            var years=Sheets.Skip(i).Take(perPage).ToList();
            if(ContractInfo is {} info){
                b.Append($"<section class='employee'><header><b>{Display(Header)}</b><h1>{ContractPaymentPerson.Title}</h1></header>");
                b.Append("<table class='identity'><colgroup><col style='width:14%'><col style='width:36%'><col style='width:14%'><col></colgroup>");
                void Pair(string a,string b1,string c,string d)=>b.Append($"<tr><th>{a}</th><td>{Display(b1)}</td><th>{c}</th><td>{Display(d)}</td></tr>");
                Pair("الاسم الكامل",Person,"الرتبة",Rank);
                Pair("محل العمل",info.Place,"فترة الكشف",info.Span);
                Pair("أول راتب",info.First,"آخر راتب",info.Last);
                b.Append("</table><div style='display:flex;justify-content:space-between;margin-bottom:5pt'><b>التسديدات الشهرية المعتمدة</b><span>المبالغ بالدينار العراقي</span></div>");
            }else{
                b.Append("<section class='employee'><header><b>قيادة شرطة محافظة الأنبار / قسم الحسابات</b><h1>كشف استقطاعات</h1></header>");
                b.Append($"<table class='identity'><colgroup><col style='width:14%'><col style='width:19%'><col style='width:16%'><col></colgroup><tr><th>الاسم الكامل</th><td colspan='3'>{Display(Person)}</td></tr><tr><th>الرتبة</th><td>{Display(Rank)}</td><th>جهة الاستقطاع</th><td>{Display(Agency)}</td></tr><tr><th>عدد الأشهر</th><td>{PaidMonths}</td><th>{EmployeeDetailLabel}</th><td>{Display(EmployeeDetail)}</td></tr></table>");
            }
            b.Append("<table class='ledger'><colgroup><col style='width:17%'>");
            var columns=years.SelectMany(y=>Enumerable.Range(1,separate?2:1).Select(c=>(year:y,index:c))).ToArray();
            foreach(var column in columns)b.Append("<col>");
            if(separate){
                b.Append("</colgroup><thead><tr><th rowspan='2'>الشهر</th>");
                foreach(var year in years)b.Append($"<th colspan='2' scope='colgroup'>{Display(year.Name)}</th>");
                b.Append("</tr><tr>");
            }else b.Append("</colgroup><thead><tr><th>الشهر</th>");
            foreach(var (year,index) in columns)b.Append($"<th>{Display(separate?year.Columns[index]:year.Name)}</th>");
            b.Append("</tr></thead><tbody>");
            for(int month=0;month<12;month++){
                b.Append($"<tr><th scope='row'>{Display(Arabic.Months[month])}</th>");
                foreach(var (year,index) in columns){
                    var value=year.Rows[month][index];
                    b.Append(value is decimal ? $"<td class='num'>{Display(value)}</td>" : $"<td>{Display(value)}</td>");
                }
                b.Append("</tr>");
            }
            b.Append("</tbody><tfoot><tr><td>مجموع السنة</td>");
            foreach(var (year,index) in columns)b.Append($"<td class='num'>{Display(separate?ContractPaymentInfo.Subtotal(year,index):year.Total)}</td>");
            b.Append("</tr></tfoot></table>");
            if(i+years.Count==Sheets.Count){
                if(ContractInfo!=null){
                    b.Append($"<table class='grand'><tr><td>الأشهر المعتمدة</td><td>{PaidMonths}</td><td>إجمالي المسدّد ١٧٪</td><td>{Display(Sheets.Sum(a=>a.Total))}</td></tr></table>");
                    b.Append("<div style='font-size:10pt'>علامة (—) تعني عدم وجود تسديد معتمد، والخانة الفارغة خارج فترة الكشف.</div>");
                }else b.Append($"<table class='grand'><tr><td>{(Partial?"مجموع القيود المتوفرة":"المجموع الكلي للاستقطاعات")}</td><td class='num'>{Display(Sheets.Sum(a=>a.Total))}</td></tr></table>");
                if(Partial)b.Append("<p class='warn'>توجد أشهر غير متحققة؛ المجموع للقيود المتوفرة فقط.</p>");
                b.Append("<p class='audit'>التدقيق</p>");
            }
            b.Append("</section>");
        }
        return b.Append("</html>").ToString();
    }
    // Measure in points. At 96 DPI one standard Excel column unit is about 5.25 pt.
    static void FitContractWorkbook(IXLWorksheet sheet,Sheet roster,int headingRow)
    {
        if(!SystemFonts.TryGet("Arial",out var family) && !SystemFonts.TryGet("DejaVu Sans",out family))
            family=SystemFonts.Families.First();
        const double unit=5.25;
        var heading=new TextOptions(family.CreateFont(11.5f,FontStyle.Bold)){Dpi=72};
        var data=new TextOptions(family.CreateFont(10.5f,FontStyle.Bold)){Dpi=72};
        var widths=roster.Columns.Select(title=>(double)TextMeasurer.MeasureAdvance(title,heading).Width).ToArray();
        var measured=new Dictionary<string,float>(StringComparer.Ordinal);
        foreach(var values in roster.Rows){
            for(int c=0;c<widths.Length;c++){
                string text=values[c] is decimal amount?Arabic.Money(amount):Convert.ToString(values[c],CultureInfo.InvariantCulture)??"";
                if(!measured.TryGetValue(text,out var width)){
                    width=TextMeasurer.MeasureAdvance(text,data).Width;
                    measured.Add(text,width);
                }
                widths[c]=Math.Max(widths[c],width);
            }
        }
        for(int c=0;c<widths.Length;c++){
            double units=Math.Ceiling(widths[c]/unit)+2;
            sheet.Column(c+1).Width=c switch {1=>Math.Min(22,units),2=>Math.Min(48,units),_=>units};
        }
        var rank=new TextOptions(data){WrappingLength=(float)((sheet.Column(2).Width-1)*unit),WordBreaking=WordBreaking.BreakWord};
        var name=new TextOptions(data){WrappingLength=(float)((sheet.Column(3).Width-1)*unit),WordBreaking=WordBreaking.BreakWord};
        for(int i=0;i<roster.Rows.Count;i++){
            var values=roster.Rows[i];
            int lines=Math.Max(TextMeasurer.CountLines(values[1]?.ToString()??"",rank),TextMeasurer.CountLines(values[2]?.ToString()??"",name));
            int height=Math.Max(1,lines)*15+3;
            if(height>409)throw new InvalidDataException("اسم أو رتبة أطول من ارتفاع الصف المسموح به في Excel.");
            sheet.Row(headingRow+1+i).Height=height;
        }
    }

    public void Excel(string file) => Excel(file,false);
    public void Excel(string file,bool cacheTotals)
    {
        const decimal maxExcel=999_999_999_999_999m;
        if(Sheets.Any(s=>s.Rows.Count>1_048_570||s.Total>maxExcel||s.Rows.SelectMany(r=>r).Any(v=>v is string text&&text.Length>32_767||v is decimal amount&&(Math.Abs(amount)>maxExcel||!WideTable&&(decimal)(double)amount!=amount))))
            throw new InvalidDataException("تعذّر تمثيل جميع بيانات الكشف بدقة في Excel.");
        using var book=new XLWorkbook();
        IEnumerable<Sheet> pages=ContractInfo?.Detailed==true
            ? Sheets.Chunk(4).Select(ContractPaymentInfo.WorkbookPage) : Sheets;
        foreach(var s in pages){
            var stem=string.Concat(s.Name.Select(c=>"[]:*?/\\".Contains(c)?' ':c)).Trim(' ','\'');
            if(stem.Length==0)stem="كشف";stem=stem[..Math.Min(31,stem.Length)];var name=stem;
            for(int i=2;book.Worksheets.Contains(name);i++){var end=" "+i;name=stem[..Math.Min(stem.Length,31-end.Length)]+end;}
            var w=book.Worksheets.Add(name);w.RightToLeft=true;int width=s.Columns.Length;
            void Heading(int row,string title){w.Range(row,1,row,width).Merge().FirstCell().SetValue(title);}
            var month=s.ExecutionMonth;
            bool execution=month!=null, summary=s.ExecutionSummary;
            Heading(1,execution?"قيادة شرطة محافظة الانبار / قسم الحسابات":Header);
            if(execution){
                w.Row(1).Height=15;
                var title=summary?"خلاصة استقطاعات جهات التنفيذ":"قائمة استقطاعات "+s.Name;
                w.Range(2,1,2,width-1).Merge().FirstCell().SetValue(GroupBookTitle==null?title:GroupBookTitle+" · "+title);
                w.Cell(2,width).SetValue(month!);
            }else Heading(2,s.Title);
            int head=3;
            if(ContractInfo is {} info){
                Heading(3,Person+" · "+Rank+" · "+info.Place);
                Heading(4,"فترة الكشف · "+info.Span);
                Heading(5,"أول راتب "+info.First+" · آخر راتب "+info.Last);
                w.Row(3).Height=44;w.Row(5).Height=32;head=6;
            }else if(s.Annual){Heading(3,Person+"　"+Rank+"　"+Agency);Heading(4,EmployeeDetailLabel+"　"+EmployeeDetail);head=5;}
            for(int j=0;j<width;j++)w.Cell(head,j+1).SetValue(s.Columns[j]);int row=head+1;
            foreach(var values in s.Rows){
                for(int j=0;j<values.Length;j++){var c=w.Cell(row,j+1);switch(values[j]){case decimal d:c.SetValue((double)d);break;case int n:c.SetValue(n);break;default:c.SetValue(values[j]?.ToString()??"");break;}}
                w.Row(row).Height=s.Annual?Math.Max(19,16*Math.Ceiling((values[1]?.ToString()?.Length??0)/36.0)+3):Math.Max(20,20*values.Select((v,index)=>v is string t?(int)Math.Ceiling(t.Length/(double)(index==3||index==1?14:32)):1).Max());row++;
            }
            if(s.ShowTotal){
            int labelWidth=summary?s.AmountColumn-1:s.AmountColumn;
            if(labelWidth>1)w.Range(row,1,row,labelWidth).Merge();
            w.Cell(row,1).SetValue(summary?"المجموع الكلي":execution?"مجموع الاستقطاعات":"المجموع");
            if(summary)w.Cell(row,3).FormulaA1=$"SUM(C4:C{row-1})";
            var amount=w.Cell(row,s.AmountColumn+1);if(s.Annual)amount.SetValue((double)s.Total);else amount.FormulaA1=$"SUM({amount.Address.ColumnLetter}{head+1}:{amount.Address.ColumnLetter}{row-1})";
            } else row--;
            if(ContractInfo!=null){
                w.Cell(row,1).SetValue("مجموع السنة");
                w.Cell(row+1,1).SetValue("الأشهر المعتمدة");w.Cell(row+1,2).SetValue(PaidMonths);
                w.Cell(row+2,1).SetValue("إجمالي المسدّد ١٧٪");w.Cell(row+2,2).SetValue((double)Sheets.Sum(a=>a.Total));
            }else if(s.Annual){Heading(row+1,(Partial?"مجموع القيود المتوفرة":"المجموع الكلي للاستقطاعات")+"　"+Arabic.Money(Sheets.Sum(a=>a.Total)));}
            var used=w.RangeUsed()!;used.Style.Font.FontName="Arial";used.Style.Font.FontSize=s.Annual?12:11.5;used.Style.Font.Bold=true;used.Style.Alignment.WrapText=true;used.Style.Alignment.Vertical=XLAlignmentVerticalValues.Center;
            w.Range(head,1,row,width).Style.Border.InsideBorder=XLBorderStyleValues.Thin;w.Range(head,1,row,width).Style.Border.OutsideBorder=XLBorderStyleValues.Thin;
            var table=w.Range(head,1,row,width);
            table.Style.Border.InsideBorderColor=table.Style.Border.OutsideBorderColor=XLColor.FromHtml("#4A6259");
            var titleRow=w.Range(2,1,2,width);
            titleRow.Style.Fill.BackgroundColor=XLColor.White;
            titleRow.Style.Font.FontColor=XLColor.FromHtml("#193C32");
            titleRow.Style.Alignment.Horizontal=XLAlignmentHorizontalValues.Right;
            w.Range(1,1,1,width).Style.Border.BottomBorder=XLBorderStyleValues.Medium;
            w.Range(1,1,1,width).Style.Border.BottomBorderColor=XLColor.FromHtml("#264B40");
            if(s.ShowTotal)w.Range(row,1,row,width).Style.Fill.BackgroundColor=XLColor.FromHtml("#DFEAE4");
            w.Range(head,1,head,width).Style.Fill.BackgroundColor=XLColor.FromHtml("#E4EEE9");w.Column(s.AmountColumn+1).Style.NumberFormat.Format="#,##0.###############";
            for(int j=1;j<=width;j++)w.Column(j).Width=s.Annual?34:j==1?7:j==3||j==5?39:20;
            if(execution){
                double[] widths=summary?[6,46,19,22]:width==4?[7,21,53,25]:[6,15,34,19,32];
                var printedAmounts=s.Rows.Select(values=>(decimal)values[s.AmountColumn]!).Append(s.Total);
                int digits=printedAmounts.Max(value=>value.ToString("#,##0.###############",CultureInfo.InvariantCulture).Length);
                widths[s.AmountColumn]=Math.Max(widths[s.AmountColumn],digits*1.3+3);
                for(int j=0;j<width;j++)w.Column(j+1).Width=widths[j];
                var heading=w.Range(2,1,2,width);
                heading.Style.Fill.BackgroundColor=XLColor.White;
                heading.Style.Font.FontColor=XLColor.FromHtml("#193C32");
                heading.Style.Alignment.Horizontal=XLAlignmentHorizontalValues.Right;
                w.Cell(2,1).Style.Font.FontSize=15;
                w.Cell(2,width).Style.Alignment.Horizontal=XLAlignmentHorizontalValues.Left;
                double titleHeight=20*Math.Ceiling(w.Cell(2,1).GetString().Length*1.4/(widths.Sum()-widths[^1]-5));
                double monthHeight=16*Math.Ceiling(month!.Length*1.15/(widths[^1]-5))+4;
                w.Row(2).Height=Math.Max(30,Math.Max(titleHeight,monthHeight));
                var org=w.Range(1,1,1,width);
                org.Style.Alignment.Horizontal=XLAlignmentHorizontalValues.Right;
                org.Style.Border.BottomBorder=XLBorderStyleValues.Medium;
                org.Style.Border.BottomBorderColor=XLColor.FromHtml("#264B40");
                var grid=w.Range(head,1,row,width);
                grid.Style.Border.InsideBorderColor=grid.Style.Border.OutsideBorderColor=XLColor.FromHtml("#4A6259");
                w.Range(head,1,head,width).Style.Fill.BackgroundColor=XLColor.FromHtml("#E4EEE9");
                w.Row(head).Height=24;
                for(int r=head+1;r<row;r++){
                    if((r-head)%2==0)w.Range(r,1,r,width).Style.Fill.BackgroundColor=XLColor.FromHtml("#F6F8F7");
                    var values=s.Rows[r-head-1];
                    var lines=values.Select((v,c)=>v is string t?t.Split('\n').Sum(part=>Math.Max(1,(int)Math.Ceiling(part.Length*1.15/(widths[c]-2)))):1).Max();
                    w.Row(r).Height=lines<=1?15:16*lines+4;
                }
                var totals=w.Range(row,1,row,width);
                totals.Style.Fill.BackgroundColor=XLColor.FromHtml("#DFEBE4");
                totals.Style.Font.FontColor=XLColor.FromHtml("#173C2F");
                w.Row(row).Height=24;
                for(int r=head+1;r<=row;r++){
                    var value=r==row?s.Total:(decimal)s.Rows[r-head-1][s.AmountColumn]!;
                    var cell=w.Cell(r,s.AmountColumn+1);
                    cell.Style.NumberFormat.Format=value==decimal.Truncate(value)?"#,##0":"#,##0.###############";
                    cell.Style.Alignment.WrapText=false;
                    cell.Style.Alignment.Horizontal=XLAlignmentHorizontalValues.Center;
                }
                w.PageSetup.Margins.Top=12/25.4;
                w.PageSetup.Margins.Left=w.PageSetup.Margins.Right=13/25.4;
                w.ShowGridLines=false;
            }
            if(s.Annual){
                w.Column(1).Width=20;w.Column(2).Width=52;
                var compactHeader=XLColor.FromHtml("#E7EEEC");
                var compactTotal=XLColor.FromHtml("#E2ECE7");
                used.Style.Font.FontColor=XLColor.Black;
                w.Range(2,1,2,width).Style.Fill.BackgroundColor=compactHeader;
                w.Range(head,1,head,width).Style.Fill.BackgroundColor=compactHeader;
                w.Range(row,1,row+(ContractInfo==null?1:2),width).Style.Fill.BackgroundColor=compactTotal;
                if(ContractInfo?.Detailed==true){
                    for(int c=2;c<=width;c++){
                        w.Column(c).Width=20;
                        w.Range(head+1,c,row,c).Style.NumberFormat.Format="#,##0.########";
                    }
                }
                used.Style.Border.InsideBorder=XLBorderStyleValues.Thin;
                used.Style.Border.OutsideBorder=XLBorderStyleValues.Thin;
            }
            if(s.Name=="فروقات المصروفات" && width==5 && s.Columns[0]=="الجهة أو البند"){
                w.Column(1).Width=42;w.Columns(2,4).Width=23;w.Column(5).Width=18;
                w.Columns(2,4).Style.NumberFormat.Format="#,##0";
                w.Range(row,1,row,width).Style.Fill.BackgroundColor=XLColor.FromHtml("#E4EEE9");
            }
            if(WideTable && s.CompactWidths==null){w.Columns(3,width).Style.NumberFormat.Format="#,##0.############";w.Columns(2,width).Width=23;}
            if(s.CompactWidths is {} compactWidths){
                w.ShowGridLines=false;
                w.Column(1).Style.NumberFormat.Format="0";
                w.PageSetup.Margins.Top=12/25.4;
                w.Range(1,1,1,width).Style.Border.BottomBorder=XLBorderStyleValues.Medium;
                w.Range(1,1,1,width).Style.Border.BottomBorderColor=XLColor.FromHtml("#264B40");
                w.Range(2,1,2,width).Style.Font.FontSize=15;
                w.Row(2).Height=Math.Max(28,20*Math.Ceiling(s.Title.Length*1.4/compactWidths.Sum()));
                w.Range(2,1,2,width).Style.Fill.BackgroundColor=XLColor.White;
                used.Style.Font.FontColor=XLColor.FromHtml("#193C32");
                w.Range(head,1,head,width).Style.Fill.BackgroundColor=XLColor.FromHtml("#E4EEE9");
                var grid=w.Range(head,1,row,width);
                grid.Style.Border.InsideBorderColor=grid.Style.Border.OutsideBorderColor=XLColor.FromHtml("#4A6259");
                for(int c=0;c<width;c++)w.Column(c+1).Width=compactWidths[c];
                if(s.BankChange && row>head){
                    var accounts=w.Range(head+1,3,row,4);
                    accounts.Style.Alignment.WrapText=true;
                    accounts.Style.Alignment.Horizontal=XLAlignmentHorizontalValues.Center;
                    accounts.Style.Font.FontSize=10;
                }
                if(s.ContractRoster && row>head){
                    w.Range(head+1,1,row,width).Style.Font.FontSize=10.5;
                    var serials=w.Range(head+1,1,row,1);
                    serials.Style.Alignment.WrapText=false;
                    serials.Style.Alignment.Horizontal=XLAlignmentHorizontalValues.Center;
                    var amounts=w.Range(head+1,4,row,width);
                    amounts.Style.Alignment.WrapText=false;
                    amounts.Style.Alignment.Horizontal=XLAlignmentHorizontalValues.Center;
                }
                for(int r=head+1;r<=row;r++){
                    if((r-head)%2==0)w.Range(r,1,r,width).Style.Fill.BackgroundColor=XLColor.FromHtml("#F6F8F7");
                    var values=s.Rows[r-head-1];
                    if(!s.ContractRoster){
                        int lines=values.Select((v,c)=>v is string text?text.Split('\n').Sum(t=>Math.Max(1,(int)Math.Ceiling(t.Length*1.15/(compactWidths[c]-2)))):1).Max();
                        w.Row(r).Height=Math.Max(19,lines*16+3);
                    }
                    for(int c=0;c<width;c++)if(values[c] is decimal d)
                        w.Cell(r,c+1).Style.NumberFormat.Format=d==decimal.Truncate(d)?"#,##0":"#,##0.############";
                }
            }
            if(s.ContractRoster)FitContractWorkbook(w,s,head);
            if(s.HighlightLastRow && s.Rows.Count>0)
                w.Range(row,1,row,width).Style.Fill.BackgroundColor=XLColor.FromHtml("#DFEAE4");
            if(WholeDinarAmounts)w.Range(head+1,3,row,width).Style.NumberFormat.Format="#,##0";
            if(s.Command){
                w.Range(head+3,3,head+3,6).Merge();
                w.Range(head+1,3,row,7).Style.NumberFormat.Format="#,##0";
            }
            w.PageSetup.Footer.Center.AddText("صفحة ");w.PageSetup.Footer.Center.AddText(XLHFPredefinedText.PageNumber);w.PageSetup.Footer.Center.AddText(" من ");w.PageSetup.Footer.Center.AddText(XLHFPredefinedText.NumberOfPages);
            w.PageSetup.Footer.Right.AddText("قيادة شرطة محافظة الانبار / قسم الحسابات");
            if(s.ComparisonYears.Length>0){
                w.Row(head).InsertRowsAbove(1);
                w.Range(head,1,head+1,1).Merge().FirstCell().SetValue("الشهر");
                for(int i=0;i<s.ComparisonYears.Length;i++){
                    int col=2+i*2;
                    w.Range(head,col,head,col+1).Merge().FirstCell().SetValue(s.ComparisonYears[i]);
                    w.Cell(head+1,col).SetValue(ContractInfo?.Detailed==true?"٥٪":"عدد العقود");
                    w.Cell(head+1,col+1).SetValue(ContractInfo?.Detailed==true?"١٢٪":"المسدّد ١٧٪");
                }
                w.Range(head,1,head,width).Style.Fill.BackgroundColor=XLColor.FromHtml("#E4EEE9");
                if(ContractInfo?.Detailed==true){
                    w.Range(head,1,head+1,width).Style.Alignment.Horizontal=XLAlignmentHorizontalValues.Center;
                    for(int r=row+2;r<=row+3;r++)w.Range(r,2,r,width).Merge();
                }
                head++;
            }
            w.SheetView.FreezeRows(head);w.PageSetup.PaperSize=XLPaperSize.A4Paper;w.PageSetup.PageOrientation=WideTable||s.Annual||s.Command?XLPageOrientation.Landscape:XLPageOrientation.Portrait;w.PageSetup.FitToPages(1,s.ContractStatistics?1:0);w.PageSetup.SetRowsToRepeatAtTop(1,head);
        }
        if(cacheTotals)book.SaveAs(file,new SaveOptions{EvaluateFormulasBeforeSaving=true});
        else book.SaveAs(file);
    }
}
