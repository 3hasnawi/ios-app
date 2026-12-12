using AnbarPayroll;
using A=SalaryDesktop.Core;

static class MacContracts {
    static void Require(bool valid){
        if(!valid)throw new InvalidDataException("تغيّرت حالة القائمة أو لا يُسمح بهذا الإجراء. راجع الشهر والمبالغ.");
    }
    static string Money(decimal? amount)=>amount.HasValue?Arabic.Money(amount.Value):"—";
    static object? Proposal(ContractSettlement.Suggestion? s)=>s==null?null:new{
        remaining=Money(s.Remaining),complete=s.Remaining==0,adjustment=Money(s.Adjustment),
        lines=s.Lines.Select(l=>new {name=l.Person.Name,place=l.Person.Workplace,before=Money(l.Before),after=Money(l.After),
            fiveBefore=Money(l.BeforeWithholding),fiveAfter=Money(l.PaidWithholding),
            twelveBefore=Money(l.Before-l.BeforeWithholding),twelveAfter=Money(l.After-l.PaidWithholding)})
    };
    public static object Run(Store store,string dir,string month,Func<string,string> get){
        string action=get("action");
        decimal Amount(string key)=>A.PayrollSpreadsheet.ParseMoney(get(key)) is {} n && n>=0 ? n:throw new InvalidDataException("راجع المبلغ المدخل.");
        object Commit(){
            File.Copy(store.Archive,Path.Combine(dir,"backup.zip"));
            return new {month};
        }
        if(action=="import"){
            int year=int.Parse(get("year"));
            store.ImportContractYear(store.Active,Path.Combine(dir,"input.xlsx"),year);
            month=Arabic.Months[ContractArchive.FirstMonth(year)-1]+" "+year;
            return Commit();
        }
        var initial=store.Active;
        if(initial==null)throw new InvalidDataException("افتح نسخة محفوظة أولاً.");
        if(action is "bank" or "bankRead"){
            var payroll=store.Snapshot(month);
            var bank=A.BankStatementCalculator.ContractList(payroll,month).Item1;
            if(bank.ContractCount==0 && !bank.ContractOverrideStale && !bank.ApprovedContractTotal.HasValue){
                if(action=="bankRead")return new {month,unavailable=true};
                throw new InvalidDataException("لا توجد عقود لهذا الشهر.");
            }
            if(action=="bankRead")return new {month,amount=Money(bank.ContractContribution),calculated=Money(bank.CalculatedContractContribution),
                approved=bank.ApprovedContractTotal.HasValue,count=bank.ContractCount,missing=bank.UnreviewedContractNominal,stale=bank.ContractOverrideStale};
            store.ApproveContract(payroll,month,Amount("actual"));
            return Commit();
        }
        var source=store.Snapshot(month);
        var archive=ContractArchive.Read(source.SettingsPlists.GetValueOrDefault(ContractArchive.Key));
        var ledger=ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
        var names=ledger.Keys.Concat(source.Months.Select(m=>m.Name)).Concat(archive.Sources.Keys).Concat(archive.Approvals.Keys)
            .Where(n=>Arabic.Period(n)>0).DistinctBy(Arabic.Period).ToDictionary(Arabic.Period,n=>n);
        if(Arabic.Period(month)<=0)month=names.OrderByDescending(p=>p.Key).FirstOrDefault().Value??"";
        if(month=="")return new {month};
        int active=Arabic.Period(month);
        var requested=month;
        month=names.GetValueOrDefault(active,month);
        if(active>=202601 || requested!=month){
            source=store.ContractYearSnapshot(month);
            ledger=ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
            archive=ContractArchive.Read(source.SettingsPlists.GetValueOrDefault(ContractArchive.Key));
        }
        var report=WorkReports.ContractGuarantee(source,month,out var link,out var offer).Sheets[0];
        var saved=link.Record;
        var people=ContractArchive.List(source,month).People;
        bool uses=ContractBankMonth.UsesBank(month) && source.Months.Any(m=>m.Name==month && m.EmployeeCount>0);
        bool editable=names.ContainsKey(active) && saved?.ApprovedRows==null && (!link.Linked || saved!=null);
        var letter=link.Linked?link.Transferred:link.AvailableLetter;
        var choices=people.GroupBy(p=>(p.Name,p.Workplace)).Where(g=>g.Count()==1 && g.First().Total!=null).Select(g=>g.First()).OrderBy(p=>p.Name).ToArray();
        var edits=saved?.Entries.ToDictionary(e=>(e.Name,e.Workplace));
        if(action=="read"){
            if(initial!=store.Active)Commit();
            string Cell(object? v)=>v is decimal n?Money(n):v?.ToString()??"";
            var raw=report.Rows.FirstOrDefault(r=>r.Length>=6 && r[0]==null && r[2] is "مجموع الأسماء" or "مجموع القيم المتاحة");
            var total=saved?.NamesTotal;
            if(raw?[5] is decimal sum && (total==null || report.Rows.Any(r=>r[2]?.ToString()?.StartsWith("تغيّر أساس التسوية")==true)))total=sum;
            decimal? paid=link.Linked?link.Transferred:saved?.Actual;
            var state=!names.ContainsKey(active)?"بانتظار البيانات":link.Linked?link.Status:saved?.ApprovedRows!=null?"قائمة معتمدة":saved==null?"لم تبدأ التسوية":saved.CanApprove?"جاهز للاعتماد":"قيد التسوية";
            return new {month,key=active,state,uses,linked=link.Linked,letter=Money(letter),editable,approved=saved?.ApprovedRows!=null,
                canApprove=saved?.CanApprove==true,hasRecord=saved!=null,actual=Money(paid),total=Money(total),difference=Money(paid-total),
                partial=raw?[2] is "مجموع القيم المتاحة",general=Money(saved?.General??0),offer=Proposal(offer),
                periods=names.Select(p=>new {key=p.Key,label=p.Value,status=ledger.TryGetValue(p.Value,out var r)?(r.ApprovedRows!=null?3:2):1}),
                history=(archive.Approvals.GetValueOrDefault(month)??[]).Select(r=>Money(r.Actual)),
                choices=choices.Select(p=>new {name=p.Name,place=p.Workplace,amount=Money(edits?.GetValueOrDefault((p.Name,p.Workplace))?.Revised??p.Total)}),
                columns=report.Columns,rows=report.Rows.Where(r=>r[0]!=null).Select(r=>r.Select(Cell)),
                details=report.Rows.Where(r=>r[0]==null).Select(r=>string.Join("   ·   ",new[]{Cell(r[2])}.Concat(r.Select((v,i)=>i>=3 && v!=null?report.Columns[i]+" "+Cell(v):null).Where(v=>v!=null))))
            };
        }
        if(action=="letter" && uses && !link.Linked && letter==null){
            store.WaitForContractLetter(source,month);
            return Commit();
        }
        ContractSettlement? next;
        switch(action){
            case "manual":case "letter":
                Require(uses && link.Linked==(action=="manual"));
                next=ContractSettlement.ChooseSource(people,ledger.GetValueOrDefault(month),action=="manual"?Amount("actual"):letter!.Value,action=="letter");break;
            case "approve":Require(!link.Linked && saved?.CanApprove==true);next=saved!.Approve(people);break;
            case "reopen":Require(!link.Linked && saved?.ApprovedRows!=null);next=saved! with {ApprovedRows=null};break;
            case "accept":Require(saved!=null && offer!=null);next=saved!.Accept(month,people,offer!);break;
            case "clear":
                Require(editable && saved!=null);
                next=!link.Linked && ContractBankMonth.UsesBank(month)?ContractSettlement.Edit(people,null,saved!.Actual,null,null):null;break;
            case "general":case "person":case "allocate":case "preview":
                Require(editable);
                bool allocate=action=="allocate";
                if(allocate)Require(saved!=null && saved.General!=0);
                var actual=allocate?saved!.Actual:link.Linked?link.Transferred!.Value:Amount("actual");
                var person=action is "person" or "allocate"?choices.SingleOrDefault(p=>p.Name==get("name") && p.Workplace==get("place"))??throw new InvalidDataException("اختر اسماً مميزاً."):null;
                decimal? final=null;
                if(person!=null){
                    var prior=edits?.GetValueOrDefault((person.Name,person.Workplace))?.Revised??person.Total;
                    final=allocate?prior+Math.Sign(saved!.General)*Amount("value"):Amount("value");
                }
                if(action=="preview")return new {month,offer=Proposal(ContractSettlement.Edit(people,saved,actual,null,null).Suggest(month,people))};
                next=ContractSettlement.Settle(people,saved,actual,person,final,allocate,!link.Linked);
                if(action=="general" && get("consent")=="yes"){
                    var proposal=ContractSettlement.Edit(people,saved,actual,null,null).Suggest(month,people);
                    Require(proposal!=null);
                    next=next.Accept(month,people,proposal!);
                }
                break;
            default:throw new InvalidDataException("إجراء العقود غير معروف.");
        }
        store.SaveContractSettlement(source,month,next);
        return Commit();
    }
}
