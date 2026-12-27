using AnbarPayroll;
using A=SalaryDesktop.Core;
using System.Text.Json;

static class WindowsReports {
    internal static A.ReportAssets Fonts(){
        const string path="/System/Library/Fonts/Supplemental/";
        return new(File.ReadAllBytes(path+"Arial.ttf"),File.ReadAllBytes(path+"Arial Bold.ttf"),null);
    }
    internal static byte[] Logo(){
        using var stream=typeof(WindowsReports).Assembly.GetManifestResourceStream("IraqEmblem.png")!;
        using var bytes=new MemoryStream();
        stream.CopyTo(bytes);
        return bytes.ToArray();
    }
    internal static byte[] Reconciliation(A.BackupSnapshot source,A.BankPeriod period){
        var totals=A.BankReconciliation.Calculate(period);
        var complete=period.IsConfirmed || (totals.Funding>0 && totals.Balance==0);
        return A.ReconciliationPdf.Statement(period,A.TransferPreparation.Account(source),complete,Fonts());
    }
    public static object Make(Store store,string dir,string kind,string month,string name,string compare,string entity,string mode=""){
        string FileAt(string ext)=>Path.Combine(dir,"report."+ext);
        object Pdf(byte[] bytes,Func<byte[]>? excel=null){
            File.WriteAllBytes(FileAt("pdf"),bytes);
            if(excel!=null && mode!="preview")File.WriteAllBytes(FileAt("xlsx"),excel());
            return new {landscape=false,hasExcel=excel!=null};
        }
        object Print(Statement statement){
            if(mode!="excel")File.WriteAllText(FileAt("html"),statement.Html());
            if(mode!="preview")statement.Excel(FileAt("xlsx"));
            return new {landscape=statement.Landscape,hasExcel=true};
        }
        string header=store.Metadata("header") is {Length:>0} h?h:"قيادة شرطة محافظة الانبار";
        if(kind is "directorateOptions" or "directorateExcel"){
            int key=Arabic.Period(month);
            if(key<=0 || !store.Months().Any(m=>m.Name==month && m.Verified))
                throw new InvalidDataException("لا توجد استقطاعات مكتملة لهذا الشهر.");
            var groups=store.Find(new Filters(Year:key/100,Month:key%100,Category:"مديريات التنفيذ"))
                .Where(r=>r.Month==month && r.Status.Length==0)
                .GroupBy(r=>r.Agency,StringComparer.Ordinal)
                .OrderBy(g=>g.Key,StringComparer.Create(System.Globalization.CultureInfo.GetCultureInfo("ar-IQ"),false)).ToArray();
            if(kind=="directorateOptions")
                return new {directorates=groups.Select(g=>new {title=g.Key,count=g.Count(),
                    total=g.Any(r=>r.Amount is null or <0)?null:Arabic.Money(g.Sum(r=>r.Amount!.Value))}).ToArray()};
            var selected=JsonSerializer.Deserialize<string[]>(compare)??[];
            var titles=selected.ToHashSet(StringComparer.Ordinal);
            if(titles.Count==0 || titles.Count!=selected.Length || !titles.IsSubsetOf(groups.Select(g=>g.Key)))
                throw new InvalidDataException("راجع المديريات المحددة وأعد المحاولة.");
            var sheets=new List<Sheet>();
            foreach(var g in groups.Where(g=>titles.Contains(g.Key))){
                if(g.Any(r=>r.Amount is null or <0))
                    throw new InvalidDataException("راجع مبالغ الاستقطاعات في "+g.Key);
                var rows=g.Select((r,i)=>new object?[]{i+1,r.Rank,r.Name,r.Amount,r.Reference}).ToList();
                sheets.Add(Sheet.AgencyList(g.Key,g.Key,month,rows,g.Sum(r=>r.Amount!.Value)));
            }
            new Statement(header,sheets).Excel(FileAt("xlsx"),cacheTotals:true);
            return new {hasExcel=true};
        }
        var now=DateTime.Now;
        if(kind is "contractPeople" or "contractPerson" or "contractShares"){
            var snapshot=store.Snapshot();
            var people=store.ContractPeople(snapshot,kind=="contractPeople"?null:name);
            if(kind=="contractPeople")return new {people=people.Select(p=>new {name=p.Name,rank=p.Rank,workplace=p.Workplace,first=p.First,last=p.Last,payments=p.Payments,ambiguous=p.Ambiguous})};
            var person=people.SingleOrDefault(p=>p.Name==name)??throw new InvalidDataException("لا توجد تسديدات معتمدة لهذا الاسم.");
            var statement=store.ContractPersonReport(snapshot,person,int.Parse(compare),int.Parse(entity));
            return Print(kind=="contractShares"?statement.SeparateContractShares():statement);
        }
        if(kind=="mergePreview")return MacLetters.Merge(store,name,entity,JsonSerializer.Deserialize<MacLetters.Change>(compare)!);
        if(kind is "personOptions" or "personRange"){
            var pick=JsonSerializer.Deserialize<MacLetters.Selection>(compare)!;
            if(kind=="personOptions")return MacLetters.PersonOptions(store,name,entity,pick);
            return Print(store.PersonStatement(name,entity,pick.reference,pick.start,pick.end,header,pick.AmountValue));
        }
        if(kind is "personRows" or "ledgerRows" or "ledgerReport"){
            var parts=compare.Split(':');
            if(parts.Length!=3 || !int.TryParse(parts[0],out int year) || !int.TryParse(parts[1],out int number)
                || !int.TryParse(parts[2],out int offset) || offset<0 || year<0 || number<0 || number>12)
                throw new InvalidDataException("راجع فترة الاستقطاعات.");
            if(month.Length>0){
                int key=Arabic.Period(month);
                if(key<=0)throw new InvalidDataException("اختر شهر عمل صالحاً.");
                year=key/100;number=key%100;
            }
            var filters=new Filters(Search:name,Agency:entity,Year:year,Month:number,
                SearchField:kind=="personRows"?DeductionSearchField.Employee:DeductionSearchField.Any);
            if(kind=="ledgerReport")return Print(Statement.Entities(store.Find(filters),header,true));
            var total=store.DeductionTotals(filters);
            const int size=100;
            var rows=store.Find(filters,size,offset).Select(r=>new {month=r.Month,person=r.Name,rank=r.Rank,
                agency=r.Agency,reference=r.Reference,amount=r.Value,status=r.Status}).ToArray();
            return new {rows,count=total.Count,people=total.People,total=Arabic.Money(total.Total),size,
                agencies=store.Agencies(),months=Arabic.Months,
                years=store.Months().Where(m=>m.Key>0).Select(m=>m.Key/100).Distinct().OrderDescending().ToArray()};
        }
        if(kind=="dashboard")return MacLetters.Dashboard(store,month);
        if(kind=="homeDeductions")return Print(MacLetters.DeductionCases(store,month,name,header));
        if(kind=="annual"){
            int year=int.Parse(compare);
            return Print(store.PersonStatement(name,entity,"",year*100+1,year*100+12,header));
        }
        if(kind=="agencies")
            return Print(Statement.Entities(store.Find(new Filters(Agency:entity)).Where(d=>d.Month==month && (entity==""||d.Agency==entity)),header,true));
        if(kind is "salary" or "staff"){
            var source=store.PersonSnapshot(name);
            if(kind=="staff")return Pdf(A.StaffReportPdf.Generate(Store.StaffForPerson(source,name).Single(),Fonts(),Logo(),now));
            var m=A.PersonProfiles.Build(source,name,null).Months.Single(m=>m.Month==month);
            if(m.Ambiguous||m.Employee==null)throw new InvalidDataException("راجع تطابق اسم المنتسب في هذا الشهر.");
            return Pdf(A.SalaryReportPdf.Generate([A.SalaryReports.Make(m,true,false)],Fonts(),Logo(),now));
        }
        if(kind is "contractMonth" or "contractYear" or "contractStats"){
            var source=store.ContractYearSnapshot(month);
            if(kind=="contractMonth")return Print(WorkReports.ApprovedContractList(source,month));
            if(kind=="contractYear")return Print(store.ApprovedContractYear(source,int.Parse(compare)));
            return Print(store.ContractStatistics(source,compare==""?null:int.Parse(compare)));
        }
        if(kind=="contractHistory"){
            var snap=store.Snapshot(month);
            var archive=ContractArchive.Read(snap.SettingsPlists.GetValueOrDefault(ContractArchive.Key));
            return Print(WorkReports.ArchivedContractList(snap,month,archive.Approvals[month][int.Parse(compare)]));
        }
        if(kind=="contracts")return Print(WorkReports.ContractGuarantee(store.ContractYearSnapshot(month),month));
        if(kind is "bankPeriods" or "bankReconciliation"){
            // Reconciliation periods can outlive the payroll month that funded them.
            var source=store.Snapshot();
            var periods=A.BankReconciliation.ReadFromBackup(source);
            if(kind=="bankReconciliation"){
                if(!Guid.TryParse(name,out var id))throw new InvalidDataException("اختر فترة مطابقة محفوظة.");
                var period=periods.SingleOrDefault(p=>p.Id==id && p.Month==month)
                    ??throw new InvalidDataException("تغيّرت فترة المطابقة. أعد فتح الكشف.");
                return Pdf(Reconciliation(source,period));
            }
            return new {periods=periods.OrderByDescending(p=>p.Start).ThenByDescending(p=>p.End).Select(p=>{
                var totals=A.BankReconciliation.Calculate(p);
                return new {id=p.Id,month=p.Month,start=p.Start.ToString("yyyy-MM-dd"),end=p.End.ToString("yyyy-MM-dd"),
                    confirmed=A.BankReconciliation.ConfirmedTime(p)?.ToString("yyyy-MM-dd HH:mm"),count=p.Movements.Count,
                    opening=Arabic.Money(p.OpeningBalance),funding=Arabic.Money(totals.Funding),credits=Arabic.Money(totals.Credits),
                    debits=Arabic.Money(totals.Debits),balance=Arabic.Money(totals.Balance)};
            }).ToArray()};
        }
        var s=kind=="variance"?store.Snapshot(compare,month):store.Snapshot(month);
        if(kind is "foodOverview" or "foodSubscribers"){
            var groups=A.FoodContractReport.RowsForMonth(s,month);
            if(kind=="foodSubscribers"){
                var group=groups.SingleOrDefault(r=>FoodContractNotes.Field(month,r)==entity)
                    ??throw new InvalidDataException("اختر مبلغ الاستقطاع من جديد.");
                var sheet=A.FoodContractReport.SubscriberSheet(A.ReportSheet.HeaderFor(s),month,group);
                return Pdf(A.ReportPdf.Generate([sheet],Fonts(),now),()=>A.XlsxReport.Generate(sheet));
            }
            var notes=FoodContractNotes.Read(s);
            var item=groups.FirstOrDefault()?.Item??"";
            var split=new A.FoodContractReport.Split(groups.Sum(r=>r.Total));
            return new {month,count=groups.Sum(r=>r.Count),total=Arabic.Money(split.Total),
                fund=Arabic.Money(split.Fund),tax=Arabic.Money(split.Tax),company=Arabic.Money(split.Company),
                footer=notes.GetValueOrDefault(FoodContractNotes.LeaveField(month,item),A.FoodContractReport.DefaultLeaveNote),
                originalFooter=A.FoodContractReport.DefaultLeaveNote,size=FoodContractNotes.LeaveSize(notes,month,item),
                minSize=A.FoodContractReport.MinimumLeaveSize,maxSize=A.FoodContractReport.MaximumLeaveSize,defaultSize=A.FoodContractReport.DefaultLeaveSize,
                groups=groups.Select(r=>new {id=FoodContractNotes.Field(month,r),amount=Arabic.Money(r.Amount),
                    total=Arabic.Money(r.Total),original=r.PayrollNotes,note=notes.GetValueOrDefault(FoodContractNotes.Field(month,r),r.PayrollNotes),
                    people=r.People.Select(p=>new {name=p.Name,workplace=p.Workplace,note=p.Note})})};
        }
        if(kind is "bankScreen" or "bankMonthly" or "bankMovements"){
            // The payroll statement is independent of whether a reconciliation has been started.
            A.BankSummary? summary=s.Employees.Any(e=>e.Month==month)?A.BankStatementCalculator.Calculate(s,month):null;
            var rows=new List<object>();
            var warnings=new List<string>();
            if(kind!="bankMovements" && summary!=null){
                var sheet=A.MonthlyBankReport.Sheet(s,summary);
                rows.AddRange(sheet.Rows.Select((r,i)=>new {section=r[0],label=r[1],amount=Arabic.Money(sheet.Amounts[i])}));
                if(!summary.ExecutionMatched)warnings.Add("مطابقة استقطاعات المصارف مع ملف التنفيذ غير مكتملة");
                if(summary.ContractOverrideStale)warnings.Add("تغيّر أساس ضمان العقود، راجع الاعتماد");
                if(summary.MissingNet>0)warnings.Add($"صافي الراتب مفقود في {summary.MissingNet} قيد");
            }
            var movements=new List<object>();
            var suggestions=new List<object>();
            var periods=kind=="bankMonthly" ? Array.Empty<A.BankPeriod>() : A.BankReconciliation.ReadFromBackup(s).Where(p=>p.Month==month).OrderByDescending(p=>p.Start).ToArray();
            foreach(var period in periods){
                foreach(var movement in period.Movements.OrderBy(m=>m.Date)){
                    var kindLabel=movement.Direction==A.MovementDirection.Credit?"إيداع":"سحب";
                    movements.Add(new {section=$"{movement.Date:yyyy-MM-dd} · {kindLabel}",label=movement.Description,
                        amount=Arabic.Money(movement.Amount),matched=movement.Matched});
                }
                if(!period.IsConfirmed && summary!=null){
                    try{
                        foreach(var option in BankSuggestions.For(s,period))
                            suggestions.Add(new {section=$"{period.Start:yyyy-MM-dd} — {period.End:yyyy-MM-dd}",label=option.Title,amount=Arabic.Money(option.Amount)});
                    }catch(InvalidDataException){warnings.Add("تعذّر تجهيز المقترحات لهذه الفترة. راجع بيانات الحوالات.");}
                }
            }
            var contract=summary!=null && (summary.ContractCount>0 || summary.ContractOverrideStale || summary.ApprovedContractTotal.HasValue)
                ? new {amount=Arabic.Money(summary.ContractContribution),calculated=Arabic.Money(summary.CalculatedContractContribution),
                       approved=summary.ApprovedContractTotal.HasValue,count=summary.ContractCount,missing=summary.UnreviewedContractNominal,stale=summary.ContractOverrideStale}
                : null;
            // Include the small form in the monthly response, even if no payroll exists.
            JsonElement? settings=kind=="bankMonthly"
                ? JsonSerializer.SerializeToElement(MacLetters.BankSettings(s,month,summary?.Manual),JsonSerializerOptions.Web):null;
            return new {month,rows,warnings,movements,suggestions,contract,settings,openPeriods=periods.Count(p=>!p.IsConfirmed),
                total=summary==null?null:Arabic.Money(summary.BankTotal),
                net=summary==null?null:Arabic.Money(summary.Net),
                deductions=summary==null?null:Arabic.Money(summary.BankDeductions)};
        }
        if(!s.Employees.Any(e=>e.Month==month))throw new InvalidDataException("لا توجد رواتب لهذا الشهر.");
        switch(kind){
            case "bank":return Print(WorkReports.MonthlyBank(A.MonthlyBankReport.Sheet(s,A.BankStatementCalculator.Calculate(s,month))));
            case "command":return Print(WorkReports.Command(s,month));
            case "funding":return Print(WorkReports.Expenses(s,month));
            case "variance":return Print(WorkReports.ExpenseVariance(s,compare,month,false));
            case "food":{
                var rows=A.FoodContractReport.RowsForMonth(s,month).ToArray();
                if(rows.Length==0)throw new InvalidDataException("لا توجد قيود للإطعام.");
                var notes=FoodContractNotes.Read(s);
                var note=notes.GetValueOrDefault(FoodContractNotes.LeaveField(month,rows[0].Item),A.FoodContractReport.DefaultLeaveNote);
                var size=FoodContractNotes.LeaveSize(notes,month,rows[0].Item);
                rows=rows.Select(r=>r with {CustomNote=notes.GetValueOrDefault(FoodContractNotes.Field(month,r))}).ToArray();
                return Pdf(A.FoodContractReport.Pdf(rows,A.ReportSheet.HeaderFor(s),month,Fonts(),now,note,size),
                    ()=>A.FoodContractReport.Excel(rows,A.FoodContractReport.Title(s,month),note,size));
            }
            case "health":case "fund":{
                bool health=kind=="health";
                var items=s.Employees.Where(e=>e.Month==month).SelectMany(e=>e.Items==null?[]:JsonSerializer.Deserialize<Dictionary<string,decimal>>(e.Items)!.Keys.AsEnumerable())
                    .Distinct().Where(t=>health?A.HealthCareReport.Applies(t):A.FundReport.Applies(t)).ToArray();
                if(items.Length==0)throw new InvalidDataException("لم يُعثر على بند لهذا الكشف في رواتب الشهر.");
                if(items.Length>1&&!items.Contains(entity))return new {items};
                var item=items.Length==1?items[0]:entity;
                if(health){
                    var data=A.HealthCareReport.Build(s,month,item);
                    var title=A.HealthCareReport.Title(s,month,false);
                    var other=A.HealthCareReport.Title(s,month,true);
                    return Pdf(A.HealthCareReport.Pdf(data,title,other,Fonts(),now),()=>A.HealthCareReport.Excel(data,title,other));
                }
                var fund=A.FundReport.Summary(s,month,item);
                var caption=A.FundReport.Title(s,month);
                return Pdf(A.FundReport.Pdf(fund,caption,Fonts(),now),()=>A.FundReport.Excel(fund,caption));
            }
            default:throw new InvalidDataException();
        }
    }
}
