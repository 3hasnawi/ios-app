using System.Text.Json;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;
public static class WorkReports
{
    public static Statement MonthlyBank(A.ReportSheet bank)
    {
        var rows=bank.Rows.Select((r,i)=>new object?[]{r[0],r[1],bank.Amounts[i]}).ToList();
        var sheet=new Sheet("كشف حساب البنك",bank.Title,bank.Columns.Select(c=>c.Title).ToArray(),
            rows,bank.AmountColumn,bank.Amounts[^1],ShowTotal:false){
            CompactWidths=bank.Columns.Select(c=>c.Width).ToArray(),HighlightLastRow=true
        };
        var header=bank.Header==A.ReportSheet.DefaultHeader?bank.Header+" / قسم الحسابات":bank.Header;
        return new(header,[sheet]);
    }

    public const string ContractGuaranteeTitle = "ضمان العقود 17٪";
    public static Statement ContractGuarantee(A.BackupSnapshot snapshot, string month)=>ContractGuarantee(snapshot,month,out _,out _);

    public static Statement ContractGuarantee(A.BackupSnapshot snapshot,string month,out ContractBankMonth link)
        =>ContractGuarantee(snapshot,month,out link,out _);

    public static Statement ContractGuarantee(A.BackupSnapshot snapshot, string month,out ContractBankMonth link,out ContractSettlement.Suggestion? suggestion)
    {
        return ContractGuarantee(new ContractPaymentBook(snapshot),month,out link,out suggestion);
    }

    public static Statement ContractGuarantee(ContractPaymentBook book,string month,out ContractBankMonth link,out ContractSettlement.Suggestion? suggestion)
    {
        var snapshot=book.Source;
        var (bank, people) = ContractArchive.List(snapshot,month,book.Archive);
        var saved=book.Ledger.GetValueOrDefault(month);
        link=people.Count==0 && !snapshot.Months.Any(m=>m.Name==month && m.EmployeeCount>0) && saved?.ApprovedRows!=null ? new(saved.BankManaged,saved.Actual,saved,"قائمة معتمدة محفوظة") : ContractBankMonth.Resolve(month,people,ContractBankMonth.UsesBank(month)?MonthlyApproval.Read(snapshot):[],saved);
        var settlement=link.Record;
        suggestion=settlement?.Suggest(month,people);
        if(people.Count==0 && settlement?.ApprovedRows is {} archived){
            var summary=new Sheet(ContractGuaranteeTitle,ContractGuaranteeTitle+" · "+month,["ت","الرتبة","الاسم الكامل","مبلغ 17٪"],
                archived.Select((p,i)=>new object?[]{i+1,p.Rank,p.Name,p.Amount}).ToList(),3,settlement.Actual,ShowTotal:false){CompactWidths=[6,14,46,21]};
            return new(A.ReportSheet.HeaderFor(snapshot),[summary]);
        }
        var ordered = people.OrderBy(p => p.Name, StringComparer.Create(new System.Globalization.CultureInfo("ar-IQ"), false)).ToArray();
        var rows = ordered.Select((p, i) => new object?[] { i + 1, p.Rank, p.Name,
            (object?)p.Share ?? "—", (object?)p.Retirement ?? "—", (object?)p.Total ?? "—" }).ToList();
        decimal share = people.Sum(p => p.Share) ?? 0m;
        decimal withheld = people.Sum(p => p.Retirement) ?? 0m;
        bool complete = (people.Count > 0 || bank.ContractCount > 0) && people.All(p => p.Total != null);
        decimal? total = people.Count>0 || bank.ContractCount>0 ? people.Sum(p=>p.Total) : null;
        decimal? difference = bank.ContractOverrideStale || !complete ? null : bank.ContractContribution - total;
        string status = people.Count == 0 ? "لا توجد عقود لهذا الشهر" : !complete ? "بيانات العقود غير مكتملة" :
            bank.ContractOverrideStale ? "اعتماد البنك يحتاج مراجعة" : difference == 0 ? "مطابق" : "يوجد فرق";
        rows.Add([null, null, complete ? "مجموع الأسماء" : "مجموع القيم المتاحة", share, withheld, (object?)total ?? "—"]);
        if(!complete && people.Count>0)rows.Add([null,null,"أسماء تحتاج مراجعة قيمة غير صالحة",null,null,people.Count(p=>p.Total==null)]);
        bool imported=book.Archive.Sources.Keys.Any(k=>Arabic.Period(k)==Arabic.Period(month));
        rows.Add([null, null, imported?"ضمان العقود المحتسب":"ضمان العقود في كشف البنك", null, null, bank.ContractContribution]);
        if (complete && bank.ContractNominalShare != share)
            rows.Add([null, null, "فرق تقريب حصة 12٪", null, null, bank.ContractNominalShare - share]);
        if (bank.ApprovedContractTotal is {} approved && approved != bank.CalculatedContractContribution)
            rows.Add([null, null, "التعديل اليدوي في كشف البنك", null, null, approved - bank.CalculatedContractContribution]);
        rows.Add([null, null, (settlement!=null?"الفرق قبل التسوية · ":imported?"فرق التقريب · ":"الفرق (البنك − القائمة) · ") + status, null, null, (object?)difference ?? "—"]);
        string[] columns=["ت","الرتبة","الاسم الكامل","حصة 12٪","التوقيفات الفعلية","مبلغ 17٪"];
        double[] widths=[6,13,35,18,20,18];
        if(settlement!=null){
            columns=[..columns,"التسوية","بعد التسوية"];
            widths=[..widths,16,18];
            bool current=settlement.Current(people);
            var changes=settlement.Entries.ToDictionary(e=>(e.Name,e.Workplace),e=>e.Revised-e.Original);
            for(int i=0;i<rows.Count;i++){
                if(i<ordered.Length && current){
                    var p=ordered[i]; decimal change=changes.GetValueOrDefault((p.Name,p.Workplace));
                    rows[i]=[..rows[i],change,p.Total+change];
                }else rows[i]=[..rows[i],null,null];
            }
            void SettlementLine(string label,object? change,object? value)=>rows.Add([null,null,label,null,null,null,change,value]);
            SettlementLine(link.Linked?"مبلغ كتاب التحويل المعتمد":"المحوّل فعلياً",null,settlement.Actual);
            if(current){
                var net=settlement.Basis+changes.Values.Sum()+settlement.General;
                SettlementLine("تسوية عامة للشهر",settlement.General,null);
                SettlementLine("الإجمالي بعد التسوية",null,net);
                SettlementLine(settlement.General!=0?"الفرق المتبقي للتوزيع على الأسماء":settlement.Actual==net?"فرق المحوّل عن الأسماء · مطابق":"فرق المحوّل عن الأسماء",null,settlement.Actual-settlement.NamesTotal);
            }else SettlementLine("تغيّر أساس التسوية · تحتاج مراجعة",null,"—");
        }
        var sheet = new Sheet(ContractGuaranteeTitle, ContractGuaranteeTitle + " · " + month,columns, rows, 5, 0, ShowTotal:false)
            { CompactWidths=widths, HighlightLastRow=true };
        return new(A.ReportSheet.HeaderFor(snapshot), [sheet]);
    }

    public static Statement ApprovedContractList(A.BackupSnapshot source,string month)
    {
        var saved=ContractBankMonth.Read(source,month).Record;
        return ArchivedContractList(source,month,saved);
    }

    public static Statement ArchivedContractList(A.BackupSnapshot source,string month,ContractSettlement? saved)
    {
        var people=ApprovedContractPeople(source,month,saved);
        // Earlier approvals stored withholding and the original total for every edited name.
        if(people.Any(p=>p.Nominal==null && p.Withheld!=null)){
            var counts=people.GroupBy(p=>p.Name).ToDictionary(g=>g.Key,g=>g.Count());
            var edits=saved!.Entries.ToLookup(e=>e.Name);
            people=people.Select(row=>{
                if(row.Nominal!=null || row.Withheld is not {} withheld)return row;
                var original=row.Amount;
                if(edits.Contains(row.Name)){
                    var changes=edits[row.Name];
                    if(counts[row.Name]!=1 || changes.Count()!=1 || changes.First().Revised!=row.Amount)return row;
                    original=changes.First().Original;
                }
                var share=original-withheld;
                var nominal=share*100/12;
                return ContractSettlement.SourceAmount(nominal) && nominal*0.12m==share ? row with {Nominal=nominal} : row;
            }).ToList();
        }
        var rows=people.Select((p,i)=>new object?[]{i+1,p.Rank,p.Name,(object?)p.Nominal??"—",(object?)(p.Amount-p.ReportedWithholding)??"—",(object?)p.ReportedWithholding??"—",p.Amount}).ToList();
        object?[] totals=["","","المجموع الكلي",null,null,null,null];
        for(int c=3;c<totals.Length;c++)
            totals[c]=rows.All(row=>row[c] is decimal)?rows.Sum(row=>(decimal)row[c]!):"—";
        rows.Add(totals);
        int serialDigits=people.Count.ToString(System.Globalization.CultureInfo.InvariantCulture).Length;
        double[] widths=[Math.Max(6,serialDigits+3),8,34,13,11,11,11];
        foreach(var row in rows)
            for(int c=3;c<widths.Length;c++)
                if(row[c] is decimal amount)
                    widths[c]=Math.Max(widths[c],Math.Ceiling(Arabic.Money(amount).Length*1.15+2));
        var sheet=new Sheet(ContractGuaranteeTitle,ContractGuaranteeTitle+" · "+month,
            ["ت","الرتبة","الاسم الكامل","الراتب الاسمي","مبلغ ١٢٪","مبلغ ٥٪","مبلغ ١٧٪"],rows,6,saved!.Actual,ShowTotal:false)
            {CompactWidths=widths,ContractRoster=true,HighlightLastRow=true};
        return new(A.ReportSheet.HeaderFor(source),[sheet]);
    }

    internal static List<ApprovedContractRow> ApprovedContractPeople(A.BackupSnapshot source,string month,ContractSettlement? saved,ContractArchive? cached=null)
    {
        if(saved?.ApprovedRows is not {} people)throw new InvalidDataException("اعتمد القائمة أولاً.");
        if(people.Any(r=>r.Withheld==null || r.Nominal==null) && ContractArchive.IsImportPeriod(Arabic.Period(month))){
            var archive=cached??ContractArchive.Read(source.SettingsPlists.GetValueOrDefault(ContractArchive.Key));
            var payroll=archive.Sources.FirstOrDefault(p=>Arabic.Period(p.Key)==Arabic.Period(month)).Value;
            if(payroll!=null){
                var roster=payroll.Select(r=>new A.BankStatementCalculator.ContributionRow(r.Rank,r.Name,r.Workplace,r.Nominal,r.Withheld)).ToList();
                var draft=saved with {ApprovedRows=null};
                if(draft.Current(roster)){
                    var rebuilt=draft.Approve(roster).ApprovedRows!.ToLookup(r=>(r.Name,r.Rank,r.Amount));
                    var groups=people.GroupBy(r=>(r.Name,r.Rank,r.Amount));
                    if(groups.All(g=>rebuilt[g.Key].Count()==g.Count())){
                        people=people.Select(row=>{
                            if(row.Withheld!=null && row.Nominal!=null)return row;
                            var matches=rebuilt[(row.Name,row.Rank,row.Amount)].Where(r=>
                                (row.Withheld==null || row.Withheld==r.Withheld) && (row.Nominal==null || row.Nominal==r.Nominal)).ToList();
                            if(matches.Count==0)return row;
                            var first=matches[0];
                            return row with {
                                Withheld=matches.All(r=>r.Withheld==first.Withheld)?first.Withheld:row.Withheld,
                                Nominal=matches.All(r=>r.Nominal==first.Nominal)?first.Nominal:row.Nominal
                            };
                        }).ToList();
                    }
                }
            }
        }
        return people;
    }

    public static Statement Expenses(A.BackupSnapshot snapshot,string month)
    {
        var source=ExpenseSource(snapshot,month);
        return source.Data.Report(source.Header,source.Archived);
    }

    static (FundingSnapshot Data,string Header,bool Archived) ExpenseSource(A.BackupSnapshot snapshot,string month)
    {
        if(snapshot.Employees.Any(e=>e.Month==month))
            return (FundingData(snapshot,month),A.ReportSheet.HeaderFor(snapshot),false);
        if(Store.FundingHistory(snapshot,month).LastOrDefault() is { RevokedAt:null } saved)
            return (saved.Snapshot,saved.Header,true);
        throw new InvalidDataException("لا توجد بيانات مصروفات محفوظة لشهر "+month+".");
    }

    public static Statement ExpenseVariance(A.BackupSnapshot snapshot,string from,string to,bool all)
    {
        if(from==to)throw new InvalidDataException("اختر شهرين مختلفين للمقارنة.");
        var previous=ExpenseSource(snapshot,from);
        var current=ExpenseSource(snapshot,to);
        return previous.Data.Compare(current.Data,current.Header,all,previous.Archived,current.Archived);
    }
    public static FundingSnapshot FundingData(A.BackupSnapshot snapshot,string month)
    {
        if(!snapshot.Employees.Any(p=>p.Month==month))throw new InvalidDataException("لا توجد رواتب لهذا الشهر.");
        var b=A.BankStatementCalculator.Calculate(snapshot,month);var groups=A.PayrollAnalysis.Groups(snapshot,month);
        var food=new A.FoodContractReport.Split(b.Breakdown.GetValueOrDefault("شركة عراق الجوال"));
        var lines=new List<FundingRow>();
        void Add(string title,decimal amount)=>lines.Add(new(lines.Count,title,amount));
        Add("رواتب البطاقة",b.Card);Add("رواتب الكاش",b.Cash);
        if(b.UnclassifiedCount>0)Add("رواتب غير مصنفة حسب طريقة الدفع",b.Unclassified);
        Add("الإجازات المتراكمة",b.Manual.AccumulatedLeave);Add("مكافآت المنتسبين",b.Manual.EmployeeRewards);
        string[] known=["الرعاية الصحية","صندوق شهداء الشرطة","الضريبة","الحماية الاجتماعية"];
        foreach(var title in known)Add(title,b.Breakdown.GetValueOrDefault(title));
        Add("عقد عراق الجوال - حصة صندوق الشهداء ٣٪",food.Fund);Add("عقد عراق الجوال - الضريبة ١٫٨٪ من الباقي",food.Tax);Add("عقد عراق الجوال - صافي الشركة",food.Company);
        foreach(var kv in b.Breakdown.OrderBy(k=>k.Key,StringComparer.Ordinal))if(kv.Key!="شركة عراق الجوال"&&!known.Contains(kv.Key))Add(kv.Key,kv.Value);
        if(b.ContractCount>0||b.ContractContribution!=0)Add("الضمان الاجتماعي للعقود",b.ContractContribution);
        if(b.Manual.SingleList!=0)Add("المفردة",b.Manual.SingleList);
        foreach(var g in groups.OrderByDescending(g=>g.Total).ThenBy(g=>g.Title,StringComparer.Ordinal))Add("جهة تنفيذ: "+g.Title,g.Total);
        if(lines.Any(r=>r.Amount<0||r.Amount!=decimal.Truncate(r.Amount))||lines.Sum(r=>r.Amount)>A.SalaryTrust.Maximum||b.BankTotal>A.SalaryTrust.Maximum||groups.Sum(g=>g.Total)!=b.ExecutionDeductions)throw new InvalidDataException("راجع مصادر مبالغ الشهر.");
        return new(month,lines,b.BankTotal,b.UnclassifiedCount,b.ExecutionCount>0,b.MissingNet,b.UnreviewedContractNominal,b.MissingExecutionAmounts,b.ContractOverrideStale);
    }
    internal static Dictionary<string,string> Fields(A.Employee e)
    {
        var result=new Dictionary<string,string>(StringComparer.Ordinal);
        if(e.RawColumns!=null){using var doc=JsonDocument.Parse(e.RawColumns);var h=doc.RootElement.GetProperty("headers").EnumerateArray().ToArray();
            var v=doc.RootElement.GetProperty("values").EnumerateArray().ToArray();if(h.Length!=v.Length)throw new InvalidDataException("أعمدة الراتب غير مكتملة.");
            for(int i=0;i<h.Length;i++)result.TryAdd(Arabic.Key(h[i].GetString()??""),v[i].GetString()??"");}
        if(e.Details!=null)foreach(var (key,value) in JsonSerializer.Deserialize<Dictionary<string,string>>(e.Details)!)result.TryAdd(Arabic.Key(key),value);
        return result;
    }
    public static Statement Command(A.BackupSnapshot snapshot,string month)
    {
        string[] titles=["صندوق شهداء الشرطة","مديرية التدريب البدني والعاب الشرطة","مديرية شؤون الرعاية الصحية"];
        string[][] aliases=[["صندوق الشهداء","صندوق شهداء الشرطة"],["نشاط رياضي","النشاط الرياضي"],["رعاية صحية","الرعاية الصحية"]];
        var kinds=aliases.SelectMany((names,i)=>names.Select(name=>(name,i))).ToDictionary(x=>Arabic.Key(x.name),x=>x.i);
        var sums=new long[3];var found=new bool[3];
        foreach(var employee in snapshot.Employees.Where(p=>p.Month==month)){
            var row=new long?[3];
            void Record(int kind,decimal? value){
                if(value is null or <0 or >long.MaxValue || value!=decimal.Truncate(value.Value) || (row[kind] is {} old&&old!=value))
                    throw new InvalidDataException("راجع مبلغ "+titles[kind]+" في رواتب الشهر.");
                row[kind]=(long)value.Value;
            }
            void Read(int kind,string? text)=>Record(kind,string.IsNullOrWhiteSpace(text)?0m:A.PayrollSpreadsheet.ParseMoney(text));
            if(employee.RawColumns!=null){
                using var doc=JsonDocument.Parse(employee.RawColumns);var headers=doc.RootElement.GetProperty("headers");var values=doc.RootElement.GetProperty("values");
                if(headers.GetArrayLength()!=values.GetArrayLength())throw new InvalidDataException("أعمدة الراتب غير مكتملة.");
                foreach(var (h,v) in headers.EnumerateArray().Zip(values.EnumerateArray()))
                    if(kinds.TryGetValue(Arabic.Key(h.GetString()??""),out int kind))Read(kind,v.GetString());
            }
            if(row.Contains(null)){
                var absent=row.Select(v=>v==null).ToArray();
                if(employee.Details!=null)foreach(var (title,value) in JsonSerializer.Deserialize<Dictionary<string,string>>(employee.Details)!)
                    if(kinds.TryGetValue(Arabic.Key(title),out int kind)&&absent[kind])Read(kind,value);
                if(employee.Items!=null)foreach(var (title,value) in JsonSerializer.Deserialize<Dictionary<string,decimal>>(employee.Items)!)
                    if(kinds.TryGetValue(Arabic.Key(title),out int kind)&&absent[kind])Record(kind,value);
            }
            for(int i=0;i<row.Length;i++){
                if(row[i] is {} value){found[i]=true;sums[i]=checked(sums[i]+value);}
                else if(employee.RawColumns!=null)throw new InvalidDataException("راجع عمود "+titles[i]+" في رواتب الشهر.");
            }
        }
        if(found.Contains(false))throw new InvalidDataException("لم تُستكمل أعمدة استقطاعات القيادة.");
        List<object?[]> rows=[
            [1,titles[0],5000,4000,4000,2000,(decimal)sums[0]],
            [2,titles[1],4000,2000,2000,0,(decimal)sums[1]],
            [3,titles[2],"لكل فرد بالعائلة ٣٬٥٠٠",null,null,null,(decimal)sums[2]]];
        return new(A.ReportSheet.HeaderFor(snapshot),[new("استقطاعات القيادة","جدول استقطاعات قيادة شرطة الانبار لشهر ( "+Arabic.Eastern(month)+" )",
            ["ت","نوع الاستقطاع","ضباط","موظفين","مراتب","عقود","مجموع التسديد الشهري"],rows,6,sums.Sum(),ShowTotal:false,Command:true){CompactWidths=[6,40,12,12,12,12,24]}]);
    }
}
