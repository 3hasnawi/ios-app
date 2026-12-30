using System.Windows.Controls;
using A=SalaryDesktop.Core;
namespace AnbarPayroll.Desktop;
public partial class MainWindow
{
    static A.ReportSheet SplitSheet(A.BackupSnapshot s,SplitPart part,bool held){
        var rows=held?part.Deferred:part.Current;
        return A.StandardReports.FitAgencyReference(part.Entity.Group.Title,new A.ReportSheet(A.ReportSheet.HeaderFor(s),part.Entity.Group.Title+" · "+part.Entity.Group.Month,
            [new("ت",5,A.ReportColumnKind.Serial),new("الرتبة",15,A.ReportColumnKind.Text),new("الاسم الكامل",35,A.ReportColumnKind.Text),new("المبلغ",15,A.ReportColumnKind.Amount),new("رقم وتاريخ الاضبارة",28,A.ReportColumnKind.Text)],
            rows.Select((r,i)=>new[]{(i+1).ToString(),r.Rank,r.Name,Arabic.Money(r.Amount),r.Note}).ToArray(),rows.Select(r=>r.Amount).ToArray(),ForcePortrait:true));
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

    static TransferRow BookRow(IndividualBook book,A.BackupSnapshot source,string month,ContractBatch? split,
        IReadOnlyDictionary<string,decimal> originals,bool hasPayroll,Lazy<A.BankSummary> bank,Lazy<Dictionary<string,A.TemplateLetterPdf.ItemSummary>> items)
    {
        decimal? amount=null;
        string sourceName="",issue="";
        var entry=book.Entry;
        try{
            if(entry!=null){
                amount=entry.Amount;
                sourceName=entry.Title;
                var notes=A.TransferPreparation.Issues(entry).ToList();
                if(book.Id=="entry_only")notes.Add("قيد تحويل بلا كتاب منفرد مرتبط");
                else if(book.Id=="treasury_guarantee"){
                    sourceName="الاستقطاعات · "+entry.Title;
                    if(bank.Value.Treasury.Error is {} error)notes.Add(error);
                }
                else if(book.Template!=null)notes.Insert(0,"كتاب الجهة");
                else if(LinkableBooks.Contains(book.Id))notes.Insert(0,"مرتبط بكتاب «"+BookTitles[book.Id]+"»");
                issue=string.Join("، ",notes);
            }else if(book.NeedsLink)issue="اختر جهة استقطاع الشهر من خيارات الربط";
            else if(book.Id.StartsWith("treasury_")){
                var summaries=items.Value;
                var names=SchoolSources(Builtin(source,book.Id),summaries.Where(kv=>kv.Value.Total>0).Select(kv=>kv.Key));
                sourceName=string.Join(" + ",names.OfType<string>());
                if(names.All(n=>n!=null) && names.Distinct().Count()==names.Length)
                    amount=names.Sum(n=>summaries[n!].Total);
                else issue="اختر بنود الرواتب داخل الكتاب";
            }else if(book.Id=="contracts" && split!=null)amount=split.Guarantee;
            else if(book.Id=="contracts" && hasPayroll){
                var summary=bank.Value;
                amount=summary.ContractContribution;
                sourceName=summary.ApprovedContractTotal.HasValue?"كشف البنك · معتمد":"كشف البنك · محتسب";
                if(summary.ContractOverrideStale)issue="تغيّر أساس العقود. راجع المبلغ واعتمده من خيارات الصف.";
                else if(summary.UnreviewedContractNominal>0)issue=$"بلا راتب اسمي {summary.UnreviewedContractNominal} · راجع المبلغ واعتمده قبل المعاينة";
            }
            else if(hasPayroll){
                amount=A.IndividualLetterPreparation.PayrollFigures(book.Id,bank.Value).Total;
                sourceName="رواتب "+month;
            }else issue="لا توجد رواتب لهذا الشهر";
        }catch(System.IO.InvalidDataException error){issue=error.Message;}
        return new(entry,book,book.Title,sourceName,entry==null||!originals.TryGetValue(entry.Id,out var original)?amount:original,amount,issue);
    }

    enum BookCommand { Preview, Export, EditForExport, Edit }

    async Task PreviewTransferLetter(string title,Func<byte[]> generate,Action? export=null,Func<Task>? edit=null)
    {
        while(!busy){
            var origin=generation;
            byte[] pdf;
            try{
                using var activity=BeginActivity(ActivityKind.Execute,"جارٍ تجهيز معاينة الكتاب…");
                busy=true;
                pdf=await Task.Run(generate);
                activity.Complete();
            }
            catch(Exception ex){Error(ex);return;}
            finally{busy=false;}
            if(origin!=generation)return;
            var preview=new ReportWindow(pdf,title,exportLetter:export!=null,editable:edit!=null,editCaption:"تعديل القالب"){Owner=this};
            if(preview.ShowDialog()==true){export?.Invoke();return;}
            if(!preview.EditRequested || edit==null)return;
            try{await edit();}catch(Exception ex){Error(ex);return;}
        }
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

    void OpenIndividual(A.BackupSnapshot s,A.TransferSnapshot transfer,ContractBatch? split,bool held,IndividualBook selected,BookCommand command){
        var (title,id,entity,_)=selected;
        if(split==null && selected.Entry is {} chosen)Store.RequireExclusive(s,chosen,transfer);
        if(selected.Template is {} template){
            byte[] RenderLinked(A.LetterTemplate t)=>A.TemplateLetterPdf.Custom(t,s,transfer.Month,DocumentFonts(),transfer);
            async Task Edit(){
                var updated=await SaveEditedLetter(s,transfer.Month,"custom",template,RenderLinked);
                if(updated!=null){s=updated;template=Store.LetterLibrary(updated).Single(t=>t.Id==template.Id);}
            }
            void ExportLinked()=>_=SaveFile(template.Title,"pdf",()=>RenderLinked(template));
            if(command==BookCommand.Preview)_=PreviewTransferLetter(template.Title,()=>RenderLinked(template),ExportLinked,Edit);
            else if(command==BookCommand.Edit)EditTransferTemplate(s,transfer.Month,"custom",template);
            else ExportLinked();
            return;
        }
        if(selected.NeedsLink)throw new System.IO.InvalidDataException("اربط جهة التنفيذ بهذا الكتاب أولاً.");
        if(id.StartsWith("treasury_")){TreasuryBook(s,transfer.Month,id,command);return;}
        string marker=(held?"deferred":"current")+"|"+(entity==null?"guarantee":("entity|deductions|"+transfer.Month+"|false|"+entity.Title+"|execution"));
        // Payroll letters unrelated to the suspended amounts are issued from the current month.
        bool mark=split!=null&&(id=="contracts"||entity!=null);
        var Generate=IndividualFiles(s,transfer,split,held,id,entity);
        var book=id=="split"?(entity?.Account==null?"rafidain_anbar":"ramadi"):id;
        var initial=Builtin(s,book);
        if(id=="split")initial=initial with{Body=DefaultBody(book)};
        byte[] Render(A.LetterTemplate bookTemplate)=>Generate(bookTemplate.Style(),bookTemplate.Account,true)["الكتاب.pdf"];
        if(command==BookCommand.Edit){
            _=EditOriginal();return;
        }
        async Task EditOriginal(){
            try{await SaveEditedLetter(s,transfer.Month,book,render:Render);}catch(Exception ex){Error(ex);}
        }
        if(command==BookCommand.EditForExport){
            var draft=EditLetter(initial,book,s,transfer.Month,render:Render);
            if(draft==null)return;
            initial=draft;
        }
        initial.Validate();
        A.IndividualLetterBody.Validate(book,initial.Body);
        var style=initial.Style();
        var files=new Lazy<Dictionary<string,byte[]>>(()=>Generate(style));
        void Export()=>_=SaveFile(title,"zip",()=>Package(files.Value),
            mark?()=>store.UpdateBatch(s,transfer.Month,prepared:marker,date:DateTime.Today):null,
            mark?()=>ShowPage(held?DeferredTransfers:CurrentTransfers):null);
        if(command==BookCommand.Preview)_=PreviewTransferLetter(title,()=>files.Value["الكتاب.pdf"],Export,async ()=>{
            if(id=="split"){
                var draft=EditLetter(initial,book,s,transfer.Month,render:Render);
                if(draft==null)return;
                initial=draft;
            }else{
                var saved=await SaveEditedLetter(s,transfer.Month,book,render:Render);
                if(saved==null)return;
                s=saved;initial=Builtin(s,book);Generate=IndividualFiles(s,transfer,split,held,id,entity);
            }
            style=initial.Style();
            files=new Lazy<Dictionary<string,byte[]>>(()=>Generate(style));
        });
        else Export();
    }
}
