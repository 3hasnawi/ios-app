using AnbarPayroll;
using A=SalaryDesktop.Core;
using System.Text.Json.Nodes;
using System.Text.Json;
using System.Globalization;

static partial class MacLetters{
    // The register belongs to the archive. A payroll snapshot is only needed for detail actions.
    static Page RefundRegister(Store store){
        var page=new Page{Title="إعادة المبالغ"};
        var batches=store.Refunds();
        if(!batches.Any(b=>b.ArchiveId=="draft")){
            page.Actions.Add(new Cmd("مسودة جديدة","refundNew"));
            page.Actions.Add(new Cmd("استرجاع CSV","refundRead",Mode:"recover"));
        }
        foreach(var b in batches.OrderByDescending(x=>x.Date).ThenByDescending(x=>x.ArchiveId=="draft")){
            var date=b.Date.ToString("yyyy-MM-dd",CultureInfo.InvariantCulture);
            var source=string.IsNullOrWhiteSpace(b.Source)?"إعادة مبالغ":b.Source;
            page.Rows.Add(new {
                Title=(b.ArchiveId=="draft"?"مسودة · ":"")+source+" · "+date,
                Detail=(string.IsNullOrWhiteSpace(b.Payer)?"":b.Payer+" · ")+b.People.Count+" مستفيد",
                Value=Money(b.People.Sum(p=>(decimal)p.Amount)),
                Commands=new[]{new Cmd("فتح","refundOpen",b.ArchiveId!)},
                Refund=new {Date=date,Source=source,PayrollMonth=b.People.FirstOrDefault()?.Month??"",
                    Names=string.Join("\n",b.People.Select(p=>p.Name))}
            });
        }
        return page;
    }
    static Page Recovery(Store store,A.BackupSnapshot s,string dir,string month,Func<string,string> get){
        var page=new Page{Title="إعادة المبالغ"};
        string op=get("op"),id=get("id"),key=get("key");
        // Avoid decoding unrelated archived letters on each preview or edit.
        var batches=store.Refunds(id=="" || op is "refundRead" or "refundRecover" or "refundProfile" or "refundProfileSave" ? "draft":id);
        var draft=batches.SingleOrDefault(b=>b.ArchiveId=="draft");
        var day=A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow);
        var payer=A.TransferPreparation.Payer(s);
        void Action(string label,string command,string arg="",string mode="")=>page.Actions.Add(new Cmd(label,command,id,arg,mode));
        A.LetterTemplate Committee(string code){
            var t=Builtin(s,code);
            return A.GroupLetterSettingsReader.BankCommittee(s) is {} c
                ? t with{FirstSigner=c.First,SecondSigner=c.Second,ThirdSigner=c.Third}:t;
        }
        Page Save(RefundBatch value,bool final=false,bool remove=false){
            // Seed only draft placeholders. Archived letters keep their own committee.
            if(!remove && (value.ArchiveId is null or "draft" || value.Original?["letters"]==null)){
                value=value.SeedCommittee(Committee);
            }
            store.SaveRefund(value,store.Active,remove:remove,asDraft:!final&&!remove);
            var saved=Saved(store,dir,remove?"حُذفت الدفعة":final?"حُفظت دفعة الإعادة":"حُفظت المسودة");
            if(final && !remove)saved.Marker=value.ArchiveId=="draft"?value.Id:value.ArchiveId??value.Id;
            return saved;
        }
        if(op is "refundProfile" or "refundProfileSave"){
            var source=store.PersonSnapshot(get("person"));
            var activeDraft=draft??new RefundBatch(Guid.NewGuid().ToString().ToUpperInvariant(),"",day,payer.Name,payer.Iban,[],ArchiveId:"draft");
            var period=activeDraft.People.FirstOrDefault()?.Month??month;
            var matches=source.Employees.Where(e=>e.Month==period).ToArray();
            Check(matches.Length==1,"تعذّر تحديد سجل راتب واحد لهذا المنتسب في شهر الدفعة.");
            var person=RefundBatch.Employee(matches[0]);
            Check(A.TransferPreparation.ValidIban(person.Iban),"راجع آيبان المنتسب في رواتب شهر "+period);
            if(op=="refundProfileSave"){
                return Save(activeDraft.SetSearchAmount(person,RefundBatch.ParseAmount(get("amount"))));
            }
            var prior=activeDraft.People.FirstOrDefault(p=>p.Iban==person.Iban);
            page.Title=person.Name;
            page.Info=period+" · "+person.Bank+" · …"+person.Iban[^4..];
            page.Marker=period;
            page.Fields.Add(new Field("amount","مبلغ الإعادة بالدينار",prior?.Amount.ToString(CultureInfo.InvariantCulture)??""));
            if(!A.TransferPreparation.ValidSwift(person.Bic)||!person.Bic.StartsWith(person.Iban.Substring(4,4)+"IQ"))
                page.Warnings.Add("راجع عمود الرفرنس في الرواتب قبل إصدار ملفات المصرف.");
            return page;
        }
        if(op is "refundRead" or "refundRecover"){
            Check(draft==null);
            var recovered=RefundRecovery.Read(Directory.GetFiles(dir,"*.csv").Order(),month,s.Employees);
            if(op=="refundRecover")return Save(recovered with{ArchiveId="draft"});
            page.Info=recovered.Source+" · "+recovered.Payer+" · "+recovered.Account;
            foreach(var p in recovered.People)page.Rows.Add(new Item(p.Name,p.Iban,Money(p.Amount)));
            Action("استرجاع كمسودة","refundRecover","","write");return page;
        }
        var batch=id==""?new RefundBatch(Guid.NewGuid().ToString().ToUpperInvariant(),"",day,payer.Name,payer.Iban,[],ArchiveId:"draft"):batches.Single(b=>b.ArchiveId==id);
        bool draftMode=batch.ArchiveId=="draft";
        bool edit=draftMode || op is "refundEdit" or "refundUpdate" or "refundMeta" or "refundSave";
        if(op=="refundRemove")return Save(batch,remove:true);
        if(op is "refundNew" or "refundMeta" or "refundSave"){
            Check(edit&&(id!=""||draft==null));
            if(op=="refundSave"){
                Check(DateOnly.TryParseExact(get("date"),"yyyy-MM-dd",CultureInfo.InvariantCulture,DateTimeStyles.None,out var date),"اكتب التاريخ بصيغة yyyy-MM-dd.");
                return Save(batch with{Source=get("source"),Date=date,Payer=get("payer"),Account=A.TransferPreparation.NormalizeAccount(get("account"))},final:!draftMode);
            }
            page.Fields.Add(new Field("source","مصدر الإعادة",batch.Source));
            page.Fields.Add(new Field("date","تاريخ الإعادة",batch.Date.ToString("yyyy-MM-dd")));
            page.Fields.Add(new Field("payer","الدافع",batch.Payer));page.Fields.Add(new Field("account","آيبان الدافع",batch.Account));
            Action(draftMode?"حفظ المسودة":"حفظ تعديلات الدفعة","refundSave","","write");return page;
        }
        if(edit){
            if(op=="refundFinal")return Save(batch,true);
            if(op is "refundFind" or "refundPerson" or "refundAdd"){
                var people=s.Employees.Where(e=>e.Month==month).ToArray();
                if(op=="refundFind"){
                    page.Title="اختيار منتسب";page.Info=month;
                    for(int i=0;i<people.Length;i++){
                        var e=people[i];page.Rows.Add(new Item(e.Name,e.Rank+" · "+e.Workplace,"",new Cmd("اختيار","refundPerson",id,i.ToString())));
                    }
                    return page;
                }
                var candidate=RefundBatch.Employee(people[int.Parse(key)]);
                if(op=="refundAdd")return Save(batch.SetSearchAmount(candidate,RefundBatch.ParseAmount(get("amount"))));
                page.Title=candidate.Name;page.Info=candidate.Workplace+" · "+candidate.Iban+" · "+candidate.Bic;
                var prior=batch.People.FirstOrDefault(p=>p.Iban==candidate.Iban);
                page.Fields.Add(new Field("amount","المبلغ بالدينار",prior?.Amount.ToString()??""));
                Action(prior==null?"إضافة":"تحديث المبلغ","refundAdd",key,"write");return page;
            }
            if(op is "refundEdit" or "refundUpdate" or "refundDrop"){
                var index=int.Parse(key);var person=batch.People[index];
                if(op=="refundDrop"){batch.People.RemoveAt(index);return Save(batch);}
                if(op=="refundUpdate"){
                    var bic=A.TransferPreparation.NormalizeAccount(get("bic"));
                    var row=person.Original?.DeepClone().AsObject();
                    if(row?["candidate"]?["person"] is JsonObject info){
                        info["bank"]=get("bank");info["payrollBIC"]=new JsonObject{["value"]=new JsonObject{["_0"]=bic}};
                    }
                    batch.People[index]=person with{Amount=RefundBatch.ParseAmount(get("amount")),Bank=get("bank"),Bic=bic,BicState="value",Original=row};
                    return Save(batch,final:!draftMode);
                }
                page.Title=person.Name;page.Info=person.Iban;
                page.Fields.Add(new Field("amount","المبلغ",person.Amount.ToString()));page.Fields.Add(new Field("bank","المصرف",person.Bank));page.Fields.Add(new Field("bic","SWIFT",person.Bic));
                Action("تحديث","refundUpdate",key,"write");return page;
            }
            Action("بيانات المسودة","refundMeta");Action("إضافة منتسب","refundFind");
            if(batch.People.Count>0)Action("حفظ وفتح ملفات الدفعة","refundFinal","","write");
        }
        if(!draftMode)Action("تعديل الدفعة","refundMeta");
        page.Info=batch.Date.ToString("yyyy-MM-dd",CultureInfo.InvariantCulture)+" · "+batch.Source+" · "+batch.Payer+" · "+batch.Account+" · "+Money(batch.People.Sum(p=>(decimal)p.Amount));
        List<RefundBank> groups=[];
        if(batch.People.Count>0){
            try{groups=batch.Groups();}catch(InvalidDataException ex){page.Warnings.Add(ex.Message);}
            if(op=="refundList"){
                Check(groups.Count>0,"راجع بيانات الدفعة قبل إصدار الكشف.");
                var sheet=batch.ListSheet(batch.Payer,groups);
                File.WriteAllBytes(Path.Combine(dir,"out.xlsx"),A.XlsxReport.Generate(sheet));
                return FilePage(dir,"كشف الإعادة","pdf",A.ReportPdf.Generate([sheet],Fonts(),DateTime.Now));
            }
            if(groups.Count>0)Action("معاينة الكشف","refundList");
            if(op=="refundBundle"){
                Check(groups.Count>0,"راجع مصارف الدفعة قبل التصدير.");
                var files=new Dictionary<string,byte[]>();
                var sheet=batch.ListSheet(batch.Payer,groups);
                files.Add("قائمة منتسبي إعادة المبالغ.xlsx",A.XlsxReport.Generate(sheet));
                files.Add("قائمة منتسبي إعادة المبالغ.pdf",A.ReportPdf.Generate([sheet],Fonts(),DateTime.Now));
                foreach(var bank in groups)files.Add("إعادة مبالغ - "+bank.Code+".csv",batch.Csv(bank,day));
                foreach(var recipients in groups.GroupBy(g=>g.Code=="RAFB")){
                    var code=recipients.Key?"rafidain_group":"other_banks_group";
                    var title="كتاب إعادة مبالغ - "+(recipients.Key?"الرافدين":"الرشيد والمصارف الأخرى")+".pdf";
                    files.Add(title,batch.Letter(recipients.ToList(),batch.LetterStyle(recipients.Key,Builtin(s,code).Style()),DocumentFonts()));
                }
                return BundlePage(dir,"إعادة مبالغ "+batch.Date.ToString("yyyy-MM-dd"),files);
            }
            if(groups.Count>0)Action("تصدير جميع الملفات","refundBundle");
            foreach(var g in groups){
                if(op=="refundCsv"&&key==g.Code)return FilePage(dir,"إعادة "+g.Code,"csv",batch.Csv(g,day));
                page.Rows.Add(new Item(g.Name,g.Bic,Money(g.Total),new Cmd("CSV","refundCsv",id,g.Code)));
            }
            foreach(var set in groups.GroupBy(g=>g.Code=="RAFB")){
                string name=set.Key?"الرافدين":"المصارف الأخرى",code=set.Key?"rafidain_group":"other_banks_group";
                if((op is "refundLetter" or "refundTemplateSave") && key==code){
                    var committee=Committee(code);
                    var style=batch.LetterStyle(set.Key,committee.Style());
                    var editing=get("refundTemplate");
                    if(editing.Length>0){
                        var draftTemplate=JsonSerializer.Deserialize<A.LetterTemplate>(editing,A.LetterTemplate.Json)
                            ??throw new InvalidDataException("تعذّر قراءة قالب الإعادة.");
                        RefundBatch.ValidateRefundTemplate(draftTemplate);
                        style=draftTemplate.Style();
                    }
                    var pdf=batch.Letter(set.ToList(),style,DocumentFonts());
                    if(op=="refundTemplateSave"){
                        Check(editing.Length>0 && !draftMode);
                        store.SaveRefundTemplate(batch,store.Active,set.Key,style.Template!);
                        store.ExportBookCopy(Path.Combine(dir,"backup.zip"));
                        return new Page{Changed=true,Title="حُفظ قالب كتاب الإعادة لهذه الدفعة."};
                    }
                    var result=LetterFile(dir,"إعادة "+name,pdf,"refund");
                    result.RefundTemplate=RefundBatch.RefundEditor(style);
                    result.RefundCommittee=[committee.FirstSigner,committee.SecondSigner,committee.ThirdSigner];
                    if(editing.Length==0 && batch.Original?["letters"]?[set.Key?"rafidain":"otherBanks"]?["template"]==null &&
                       new[]{style.First,style.Second,style.Third}.All(string.IsNullOrWhiteSpace))
                        result.RefundTemplate=result.RefundTemplate with{FirstSigner=committee.FirstSigner,SecondSigner=committee.SecondSigner,ThirdSigner=committee.ThirdSigner};
                    result.Marker=id;
                    result.Info=code;
                    return result;
                }
                page.Rows.Add(new Item("كتاب "+name,"",Money(set.Sum(g=>(decimal)g.Total)),new Cmd("معاينة","refundLetter",id,code)));
            }
        }
        page.RefundBatch=new{
            Date=batch.Date.ToString("yyyy-MM-dd",CultureInfo.InvariantCulture),batch.Source,batch.Payer,batch.Account,
            Total=Money(batch.People.Sum(p=>(decimal)p.Amount)),Count=batch.People.Count,
            Banks=groups.Select(g=>new{g.Name,g.Bic,Count=g.People.Count,Total=Money(g.Total)})
        };
        Action(draftMode?"حذف المسودة":"حذف الدفعة","refundRemove","","delete");
        for(int i=0;i<batch.People.Count;i++){
            var p=batch.People[i];
            page.Rows.Add(new Item(p.Name,p.Month+" · "+p.Iban+" · "+p.Bic,Money(p.Amount),draftMode?[new Cmd("تعديل","refundEdit",id,i.ToString()),new Cmd("إزالة","refundDrop",id,i.ToString(),"delete")]:[new Cmd("تعديل","refundEdit",id,i.ToString())]));
        }
        return page;
    }
}
