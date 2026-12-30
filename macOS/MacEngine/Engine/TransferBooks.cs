using AnbarPayroll;
using A=SalaryDesktop.Core;

// Non-UI calculations and letter generation shared with Windows Desktop.
static partial class MacLetters {
    static byte[] LetterFont()=>File.ReadAllBytes("/System/Library/Fonts/Supplemental/Times New Roman Bold.ttf");
    static A.ReportAssets Fonts()=>WindowsReports.Fonts();
    static byte[] Logo()=>WindowsReports.Logo();
    static A.ReportSheet SplitSheet(A.BackupSnapshot s,SplitPart part,bool held){
        var rows=held?part.Deferred:part.Current;
        return A.StandardReports.FitAgencyReference(part.Entity.Group.Title,new(A.ReportSheet.HeaderFor(s),part.Entity.Group.Title+" · "+part.Entity.Group.Month,
            [new("ت",5,A.ReportColumnKind.Serial),new("الرتبة",15,A.ReportColumnKind.Text),new("الاسم الكامل",35,A.ReportColumnKind.Text),new("المبلغ",15,A.ReportColumnKind.Amount),new("رقم وتاريخ الاضبارة",28,A.ReportColumnKind.Text)],
            rows.Select((r,i)=>new[]{(i+1).ToString(),r.Rank,r.Name,Arabic.Money(r.Amount),r.Note}).ToArray(),rows.Select(r=>r.Amount).ToArray()));
    }
    record IndividualBook(string Title,string Id,A.TransferEntry? Entry=null,A.LetterTemplate? Template=null)
    {
        public bool NeedsLink => Entry==null && LinkableBooks.Contains(Id);
    }
    static readonly string[] LinkableBooks=["ramadi","housing","water","rafidain_anbar"];

    static List<IndividualBook> BranchBooks(A.BackupSnapshot source,A.TransferSnapshot transfer,ContractBatch? split,bool held)
    {
        var books=new List<IndividualBook>();
        var entities=transfer.Entries.Where(e=>e.Group==A.TransferGroup.Anbar).ToArray();
        if(split!=null)books.AddRange(entities.Select(e=>new IndividualBook(e.Title,e.Id.StartsWith("deduction|")?"split":"entry_only",e)));
        else {
            var references = new Lazy<IReadOnlyDictionary<string,byte[]>>(() => A.LetterReferencePack.Read(source));
            string? Reference(string id) {
                if(!source.SettingsPlists.ContainsKey("transferReferenceArchiveData"))return null;
                try { return A.LetterReferencePack.IndividualAccount(references.Value,id,transfer.PayerAccount); }
                catch(System.IO.InvalidDataException) { return null; }
            }
            foreach(var id in LinkableBooks){
                var entry=A.IndividualLetterLinks.Resolve(source,id,entities,()=>Reference(id));
                if(entry!=null)books.Add(new(entry.Title,id,entry));
            }
        }
        if(split==null){
            var linked=books.Select(b=>b.Entry?.Id).ToHashSet();
            var templates=Store.LetterLibrary(source).Where(t=>t.TransferLink!=null).ToArray();
            foreach(var entry in entities){
                var matches=templates.Where(t=>A.TemplateLetterPdf.MatchesBeneficiary(t,entry) &&
                    (t.TransferLink!.EntryId==entry.Id || t.TransferLink.EntryId==null && transfer.Entries.Count(e=>A.TemplateLetterPdf.MatchesBeneficiary(t,e))==1)).ToArray();
                if(matches.Length==0 && !linked.Contains(entry.Id)){
                    if(entry.Id.StartsWith("deduction|") && A.TreasuryGuarantee.IsTitle(entry.Title))
                        books.Add(new(BookTitles["treasury_guarantee"],"treasury_guarantee",entry));
                    else books.Add(new(entry.Title,"entry_only",entry));
                }
                else books.AddRange(matches.Select(t=>new IndividualBook(t.Title,"beneficiary",entry,t)));
            }
        }
        if(!held)foreach(var id in new[]{"food_company","food_tax","tax_social","cash_salary","treasury_schools"})
            books.Add(new(BookTitles[id],id));
        if(split==null||held&&split.Guarantee>0)books.Add(new(BookTitles["contracts"],"contracts"));
        return books;
    }

    static string BookKey(IndividualBook b)=>b.Template?.Id.ToString()??b.Id;
    static IndividualBook[] SourceBooks(A.BackupSnapshot s,A.TransferSnapshot plan,List<IndividualBook> books,A.TransferEntry entry){
        if(entry.Group==A.TransferGroup.Anbar)
            return books.Where(b=>b.Entry?.Id==entry.Id && (b.Template!=null || LinkableBooks.Contains(b.Id))).ToArray();
        if(entry.Group is not (A.TransferGroup.Rafidain or A.TransferGroup.OtherBanks))return [];
        var group=entry.Group==A.TransferGroup.Rafidain?"rafidain_group":"other_banks_group";
        return [new(BookTitles[group],group,entry),..Store.LetterLibrary(s)
            .Where(t=>t.TransferLink!=null && A.TemplateLetterPdf.MatchesBeneficiary(t,entry) &&
                (t.TransferLink.EntryId==entry.Id || t.TransferLink.EntryId==null &&
                    plan.Entries.Count(e=>A.TemplateLetterPdf.MatchesBeneficiary(t,e))==1))
            .Select(t=>new IndividualBook(t.Title,"beneficiary",entry,t))];
    }

    delegate Dictionary<string,byte[]> RenderFiles(A.GroupLetterSettings style,string? account=null,bool letterOnly=false);

    static RenderFiles IndividualFiles(A.BackupSnapshot s,A.TransferSnapshot transfer,ContractBatch? split,bool held,string id,A.TransferEntry? entity){
        var references=new Lazy<IReadOnlyDictionary<string,byte[]>>(()=>id=="split"?new Dictionary<string,byte[]>():A.LetterReferencePack.Read(s));
        var cashList=new Lazy<A.CashSalaryList?>(()=>id=="cash_salary"?A.CashSalaryListPreparation.Prepare(s,transfer.Month):null);
        A.IndividualLetterPlan? payroll=null;
        A.IndividualEntityPlan? individual=null;
        Dictionary<string,byte[]> Generate(A.GroupLetterSettings style,string? account=null,bool letterOnly=false){
            var files=new Dictionary<string,byte[]>();var refs=references.Value;
            if(entity!=null){
                A.IndividualEntityPlan plan;
                if(split==null)plan=individual??=A.IndividualEntityPreparation.Prepare(s,transfer,id,entity.Id,refs);
                else{
                    var part=split.Parts.Single(p=>p.Entity.Group.Title==entity.Title);var rows=held?part.Deferred:part.Current;
                    var persons=rows.Select(r=>new A.IndividualEntityPerson(r.Name,r.Rank,checked((long)r.Amount))).ToArray();
                    var local=entity.Account==null?null:A.TransferPreparation.LocalAccount(entity.Account)??throw new System.IO.InvalidDataException("راجع الحساب المحلي للجهة.");
                    var amount=checked((long)entity.Amount);
                    plan=new(local==null?"rafidain_anbar":"ramadi",transfer.Month,entity.Title,transfer.Payer,transfer.PayerAccount,local,entity.Account?.Entity??entity.Title,entity.Account?.Branch,amount,A.ArabicAmountWords.Dinars(amount),persons,entity.People);
                    if(!letterOnly)files["قائمة الجهة.pdf"]=A.ReportPdf.Generate([SplitSheet(s,part,held)],Fonts(),DateTime.Now);
                }
                if(!string.IsNullOrWhiteSpace(account))plan=plan with{BeneficiaryAccount=A.TransferPreparation.NormalizeAccount(account)};
                files["الكتاب.pdf"]=A.IndividualEntityPdf.Generate(plan,style,LetterFont(),Logo(),id=="split");
            }else{
                A.IndividualLetterPlan plan;
                if(split!=null&&id=="contracts"){
                    var reference=A.LetterReferencePack.IndividualAccount(refs,id,split.Iban)??throw new System.IO.InvalidDataException("حساب الضمان غير موجود في المرجع.");
                    var acc=A.IndividualAccountCustomization.Resolve(s,id,id,reference,reference)??reference;
                    var share=(long)((decimal?)split.Figures["contractNominalShare"]??(decimal?)split.Figures["availableContractNominalShare"]??0);var retirement=(long)(decimal)split.Figures["contractRetirement"]!;
                    long total=checked((long)split.Guarantee);
                    var lines=new List<A.IndividualLetterLine>{new("حصة التقاعد من الراتب الاسمي",share),new("التوقيفات التقاعدية",retirement)};
                    if(total!=share+retirement)lines.Add(new("التعديل اليدوي",total-share-retirement));
                    plan=new(id,transfer.Month,split.Payer,split.Iban,acc,total,A.ArabicAmountWords.Dinars(total),lines,null,null,[]);
                }else plan=payroll??=A.IndividualLetterPreparation.Payroll(id,A.BankStatementCalculator.Calculate(s,transfer.Month),transfer.Payer,transfer.PayerAccount,refs,customization:s);
                var cash=cashList.Value;
                if(!string.IsNullOrWhiteSpace(account))plan=plan with{BeneficiaryAccount=A.TransferPreparation.NormalizeAccount(account)};
                files["الكتاب.pdf"]=A.IndividualPayrollPdf.Generate(plan,style,LetterFont(),Fonts().Bold,Logo(),style.FoodContractReference,cash);
            }
            return files;
        }
        return Generate;
    }

    static string?[] SchoolSources(A.LetterTemplate template,IEnumerable<string> names)
    {
        var available=names.ToHashSet(StringComparer.Ordinal);
        string? Resolve(int index,params string[] labels){
            if(template.TreasuryItems is {} saved && index<saved.Length)
                return available.Contains(saved[index])?saved[index]:null;
            var keys=labels.Select(A.PayrollAnalysis.Normalize).ToHashSet();
            var matches=available.Where(n=>keys.Contains(A.PayrollAnalysis.Normalize(n))).Take(2).ToArray();
            return matches.Length==1?matches[0]:null;
        }
        return
            [Resolve(0,"رسم طابع","رسم الطابع","رسم الطابع الضريبي"),Resolve(1,"بناء المدارس","بناء مدارس")];
    }

    static BookCoverage MonthlyCoverage(A.BankSummary bank,A.TransferSnapshot live,ContractBatch? batch,
        List<IndividualBook> books,A.BackupSnapshot source,bool hasPayroll,IReadOnlyDictionary<string,A.TemplateLetterPdf.ItemSummary> items,bool staleSplit){
        var links=books.Where(b=>b.Entry!=null && (b.Template!=null || b.Id=="treasury_guarantee" || LinkableBooks.Contains(b.Id))).GroupBy(b=>b.Entry!.Id)
            .ToDictionary(g=>g.Key,g=>g.Select(b=>b.Template?.Title??BookTitles[b.Id]).ToArray());
        if(batch==null){
            var custom=Store.LetterLibrary(source).Where(t=>t.TransferLink!=null);
            foreach(var t in custom){
                var matches=live.Entries.Where(e=>A.TemplateLetterPdf.MatchesBeneficiary(t,e) &&
                    (t.TransferLink!.EntryId==null || t.TransferLink.EntryId==e.Id)).Take(2).ToArray();
                if(matches.Length==1 && matches[0].Group is A.TransferGroup.Rafidain or A.TransferGroup.OtherBanks){
                    var key=matches[0].Id;
                    links[key]=[..links.GetValueOrDefault(key,[]),t.Title];
                }
            }
        }
        var report=BookCoverage.Calculate(bank,live,batch,hasPayroll,staleSplit,links);
        foreach(var id in new[]{"treasury_schools"}){
            var names=SchoolSources(Builtin(source,id),items.Where(p=>p.Value.Total>0).Select(p=>p.Key));
            if(names.All(n=>n!=null) && names.Distinct().Count()==names.Length)
                foreach(var name in names)report.AddTreasuryItem(id,BookTitles[id],name!,items[name!].Total);
            else if(names.Any(n=>n!=null))
                report.Warnings.Add("راجع ربط رسم الطابع وبناء المدارس. اختر بندين مختلفين من رواتب الشهر في إعدادات الكتاب.");
        }
        return report;
    }

    static MonthlyApproval CaptureApproval(A.BackupSnapshot source,A.TransferSnapshot plan,ContractBatch? split,
        A.BankSummary bank,BookCoverage report,List<IndividualBook> branch,Dictionary<string,(string[] Items,byte[] Pdf)> reviewedTreasury){
        var date=DateTimeOffset.UtcNow;
        var files=new List<ApprovalFile>();var warnings=report.Warnings.ToList();
        var titles=report.Rows.Where(r=>r.Current>0).SelectMany(r=>r.Books).ToHashSet();
        foreach(var group in new[]{A.TransferGroup.Rafidain,A.TransferGroup.OtherBanks}){
            if(!plan.Entries.Any(e=>e.Group==group))continue;
            string id=group==A.TransferGroup.Rafidain?"rafidain_group":"other_banks_group";
            string title=BookTitles[id];
            try{
                var data=A.GroupLetterPreparation.Prepare(plan,group,A.BankReconciliation.BaghdadDay(date));
                files.Add(new(title,"csv",data.Csv));
                files.Add(new(title,"pdf",A.GroupLetterPdf.Generate(data,Builtin(source,id).Style(),LetterFont(),Fonts().Bold,Logo())));
            }catch(Exception e){warnings.Add(title+" · "+e.Message);}
        }
        // Only resolved books belong to this month's plan. Titles are not unique IDs.
        foreach(var book in branch){
            var id=book.Id;
            var title=book.Template?.Title??(id=="split"?book.Title:BookTitles.GetValueOrDefault(id,""));
            if(!titles.Contains(title))continue;
            try{
                byte[] pdf;
                if(book.Template!=null)pdf=A.TemplateLetterPdf.Custom(book.Template,source,plan.Month,DocumentFonts(),plan);
                else if(id=="treasury_guarantee" && book.Entry!=null){
                    pdf=TreasuryDocument(source,plan.Month,id,book.Entry.Title,"");
                }
                else if(id=="treasury_schools"){
                    var items=report.Rows.Where(r=>r.Key.StartsWith(id+"|") && r.Current>0).Select(r=>r.Title).ToHashSet();
                    if(reviewedTreasury.TryGetValue(id,out var reviewed)){
                        if(!items.SetEquals(reviewed.Items))throw new InvalidDataException("تغيّرت بنود الخزينة. راجع ربط الكتاب.");
                        pdf=reviewed.Pdf;
                    }else{
                        var selected=report.Rows.Where(r=>r.Key.StartsWith(id+"|") && r.Current>0).Select(r=>r.Title).ToArray();
                        if(selected.Length!=2)throw new InvalidDataException("راجع بندي رسم الطابع وبناء المدارس.");
                        pdf=TreasuryDocument(source,plan.Month,id,selected[0],selected[1]);
                    }
                }
                else{
                    var template=Builtin(source,id=="split"?(book.Entry?.Account==null?"rafidain_anbar":"ramadi"):id);
                    if(id=="split")template=template with{Body=DefaultBody(book.Entry?.Account==null?"rafidain_anbar":"ramadi")};
                    pdf=IndividualFiles(source,plan,split,false,id,book.Entry)(template.Style(),template.Account,true)["الكتاب.pdf"];
                }
                files.Add(new(title,"pdf",pdf));
            }catch(Exception e){warnings.Add(title+" · "+e.Message);}
        }
        foreach(var duplicate in files.GroupBy(f=>(f.Title,f.Ext)).Where(g=>g.Count()>1))
            warnings.Add(duplicate.Key.Title+" · تكرر الملف. صحّح عنوان الكتاب أو ربطه.");
        foreach(var title in titles)
            if(!files.Any(f=>f.Title==title && f.Ext=="pdf" && f.Data.Length>0))
                warnings.Add(title+" · راجع ربط الكتاب ومعاينته، لم يُحفظ ملف PDF.");
        int period=A.MonthNames.SortKey(plan.Month);
        var tax=period>202611 && bank.FoodPayrollTotal is decimal gross?A.MobileTaxLedger.FromFood(period,gross):null;
        var categories=plan.Entries.ToDictionary(e=>e.Id,e=>System.Text.Json.JsonNamingPolicy.CamelCase.ConvertName(e.Group.ToString()));
        if(split!=null)foreach(var e in split.Plan(true).Entries)categories.TryAdd(e.Id,System.Text.Json.JsonNamingPolicy.CamelCase.ConvertName(e.Group.ToString()));
        return new(Guid.NewGuid(),period,plan.Month,date.ToUnixTimeSeconds(),null,report.Required,
            report.Rows.Select(r=>new ApprovalLine(r.Key,r.Title,r.Expected,r.Current,r.Deferred,[..r.Books],[..r.Notes],categories.GetValueOrDefault(r.Key,r.Books.Count==0?"unresolved":"anbar"))).ToArray(),
            [..warnings],plan.Payer,plan.PayerAccount,plan.Entries.Select(e=>new ApprovalEntry(e.Title,e.Beneficiary,e.Account,e.Amount,
            System.Text.Json.JsonNamingPolicy.CamelCase.ConvertName(e.Group.ToString()))).ToArray(),tax,[..files]);
    }

    static byte[] TreasuryDocument(A.BackupSnapshot s,string month,string id,string firstName,string secondName){
        var template=Builtin(s,id);
        bool schools=id=="treasury_schools";
        string? linkedIban=null;
        if(schools && firstName==secondName)throw new InvalidDataException("اختر بندين مختلفين.");

        string Money(long value)=>A.AdaptiveLetterPdf.Eastern(A.AdaptiveLetterPdf.Grouped(value));
        long Total(A.ReportSheet sheet)=>A.TemplateLetterPdf.Whole(sheet.Amounts!.Sum(v=>(decimal)A.TemplateLetterPdf.Whole(v)));
        var summaries=A.TemplateLetterPdf.Summary(s,month);
        void Verify(string item,A.ReportSheet sheet){
            if(!summaries.TryGetValue(item,out var summary)||summary.Count!=sheet.Rows.Count||summary.Total!=sheet.Total)
                throw new InvalidDataException("تفاصيل الرواتب لا تطابق ملخص بند "+item);
        }
        long total;
        A.LetterTable table;
        if(schools){
            var report=A.StandardReports.ItemList(s,month,firstName);
            Verify(firstName,report);
            total=Total(report);
            var secondReport=A.StandardReports.ItemList(s,month,secondName);Verify(secondName,secondReport);long other=Total(secondReport);var stamp=total;total=A.TemplateLetterPdf.Whole((decimal)total+other);
            table=new([], [new[]{"رسم طابع ضريبي",Money(stamp)},new[]{"بناء المدارس",Money(other)},new[]{"المجموع",Money(total)}],"Times New Roman",22,[2,1],BoldLastRow:true,WidthFraction:.5,AlignRight:true);
        }else{
            var treasury=A.BankStatementCalculator.Calculate(s,month).Treasury;
            if(treasury.Error!=null || treasury.Title!=firstName || treasury.Total<=0)
                throw new InvalidDataException(treasury.Error??"راجع قيد التضمين للشهر.");
            var entry=A.TransferPreparation.Prepare(s,month).Entries.SingleOrDefault(e=>e.Id=="deduction|"+firstName);
            if(entry==null || entry.Group!=A.TransferGroup.Anbar || entry.Amount!=treasury.Total || A.TransferPreparation.Issues(entry).Count>0)
                throw new InvalidDataException("راجع ربط قيد التضمين وحسابه في فرع الأنبار.");
            if(entry.Account?.Iban is {Length:>0} iban){
                linkedIban=A.TransferPreparation.NormalizeAccount(iban);
                if(string.IsNullOrWhiteSpace(template.Account))template=template with{Account=linkedIban};
            }
            if(treasury.Rows.Any(r=>string.IsNullOrWhiteSpace(r.Rank)))throw new InvalidDataException("راجع الرتبة في استقطاعات التضمين.");
            total=A.TemplateLetterPdf.Whole(treasury.Total);
            var ordered=treasury.Rows.OrderBy(x=>A.PayrollAnalysis.Normalize(x.Name));
            var rows=ordered.Select((p,i)=>new[]{(i+1).ToString(System.Globalization.CultureInfo.InvariantCulture),p.Rank,p.Name,A.AdaptiveLetterPdf.Grouped(A.TemplateLetterPdf.Whole(p.Amount!.Value)),"خزينة الأنبار"}).ToList();
            rows.Add(["","","المجموع",A.AdaptiveLetterPdf.Grouped(total),""]);
            table=new(["ت","الرتبة","الاسم الكامل","المبلغ","جهة التنفيذ"],rows,"Arial",18,[34,75,190,101,169],BoldLastRow:true,TreasuryNames:true);
        }
        template=template with{TreasuryItems=schools?[firstName,secondName]:[firstName]};
        var payer=A.TransferPreparation.Payer(s).Iban;
        if(string.IsNullOrEmpty(template.Account)&&s.SettingsPlists.ContainsKey("transferReferenceArchiveData"))
            template=template with{Account=A.LetterReferencePack.IndividualAccount(A.LetterReferencePack.Read(s),"tax_social",payer)??""};
        byte[] Render(A.LetterTemplate t){
            t.Validate();A.IndividualLetterBody.Validate(id,t.Body);
            var beneficiary=A.TransferPreparation.NormalizeAccount(t.Account);
            if(linkedIban!=null && beneficiary!=linkedIban)throw new InvalidDataException("حساب الكتاب لا يطابق حساب جهة التضمين.");
            if(!A.TransferPreparation.ValidIban(payer)||!A.TransferPreparation.ValidIban(beneficiary)||beneficiary==payer)throw new InvalidDataException("راجع آيبان الجهة الدافعة والخزينة.");
            int key=A.LetterDates.BodyKey(month,t.BodyMonth);
            var values=new Dictionary<string,string>{{"المبلغ",Money(total)},{"المبلغ كتابة",A.ArabicAmountWords.Dinars(total)},{"الشهر",A.AdaptiveLetterPdf.MonthName(key%100)},{"السنة",A.AdaptiveLetterPdf.Eastern((key/100).ToString())},{"حسابنا",payer},{"حساب المستفيد",beneficiary},{"سبب التضمين","مبالغ الإيراد النهائي للتضمين لمنسوبي قيادتنا المدرجة أسماؤهم أدناه"}};
            var result=A.TemplateLetterPdf.Document(t,A.LetterTemplate.Fill(A.LetterTemplate.FormatNumbers(t.Body),values),DocumentFonts(),table,[payer,beneficiary,total.ToString()]);
            using var document=UglyToad.PdfPig.PdfDocument.Open(result);
            if(document.NumberOfPages!=1)throw new InvalidDataException("لا يتسع كتاب الخزينة في صفحة واحدة. راجع حجم الخط وطول المتن والجدول.");
            return result;
        }
        return Render(template);
    }
}
