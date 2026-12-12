using AnbarPayroll;
using A=SalaryDesktop.Core;
using System.Text.Json.Nodes;
using System.Globalization;

static partial class MacLetters{
    static Page Recovery(Store store,A.BackupSnapshot s,string dir,string month,Func<string,string> get){
        var page=new Page{Title="إعادة المبالغ"};
        string op=get("op"),id=get("id"),key=get("key");
        var batches=store.Refunds();
        var draft=batches.SingleOrDefault(b=>b.ArchiveId=="draft");
        var day=A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow);
        var payer=A.TransferPreparation.Payer(s);
        void Action(string label,string command,string arg="",string mode="")=>page.Actions.Add(new Cmd(label,command,id,arg,mode));
        Page Save(RefundBatch value,bool final=false,bool remove=false){
            store.SaveRefund(value,store.Active,remove:remove,asDraft:!final&&!remove);
            return Saved(store,dir,remove?"حُذفت الدفعة":final?"حُفظت دفعة الإعادة":"حُفظت المسودة");
        }
        if(op=="refunds"){
            if(draft==null){
                Action("مسودة جديدة","refundNew");Action("استرجاع CSV","refundRead","","recover");
            }
            foreach(var b in batches.OrderByDescending(x=>x.ArchiveId=="draft").ThenByDescending(x=>x.Date))
                page.Rows.Add(new Item((b.ArchiveId=="draft"?"مسودة · ":"")+b.Source+" · "+b.Date.ToString("yyyy-MM-dd"),b.Payer+" · "+b.People.Count+" مستفيد",Money(b.People.Sum(p=>(decimal)p.Amount)),new Cmd("فتح","refundOpen",b.ArchiveId!),new Cmd("حذف","refundRemove",b.ArchiveId!,"","delete")));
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
        bool edit=batch.ArchiveId=="draft";
        if(op=="refundRemove")return Save(batch,remove:true);
        if(op is "refundNew" or "refundMeta" or "refundSave"){
            Check(edit&&(id!=""||draft==null));
            if(op=="refundSave"){
                Check(DateOnly.TryParseExact(get("date"),"yyyy-MM-dd",CultureInfo.InvariantCulture,DateTimeStyles.None,out var date),"اكتب التاريخ بصيغة yyyy-MM-dd.");
                return Save(batch with{Source=get("source"),Date=date,Payer=get("payer"),Account=A.TransferPreparation.NormalizeAccount(get("account"))});
            }
            page.Fields.Add(new Field("source","مصدر الإعادة",batch.Source));
            page.Fields.Add(new Field("date","تاريخ الإعادة",batch.Date.ToString("yyyy-MM-dd")));
            page.Fields.Add(new Field("payer","الدافع",batch.Payer));page.Fields.Add(new Field("account","آيبان الدافع",batch.Account));
            Action("حفظ المسودة","refundSave","","write");return page;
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
                    return Save(batch);
                }
                page.Title=person.Name;page.Info=person.Iban;
                page.Fields.Add(new Field("amount","المبلغ",person.Amount.ToString()));page.Fields.Add(new Field("bank","المصرف",person.Bank));page.Fields.Add(new Field("bic","SWIFT",person.Bic));
                Action("تحديث","refundUpdate",key,"write");return page;
            }
            Action("بيانات المسودة","refundMeta");Action("إضافة منتسب","refundFind");
            if(batch.People.Count>0)Action("تثبيت الدفعة","refundFinal","","write");
        }
        page.Info=batch.Source+" · "+batch.Payer+" · "+batch.Account+" · "+Money(batch.People.Sum(p=>(decimal)p.Amount));
        if(batch.People.Count>0){
            if(op=="refundList"){
                var sheet=batch.ListSheet(batch.Payer);
                File.WriteAllBytes(Path.Combine(dir,"out.xlsx"),A.XlsxReport.Generate(sheet));
                return FilePage(dir,"كشف الإعادة","pdf",A.ReportPdf.Generate([sheet],Fonts(),DateTime.Now));
            }
            Action("الكشف","refundList");
            List<RefundBank> groups;
            try{groups=batch.Groups();}catch(InvalidDataException ex){page.Warnings.Add(ex.Message);groups=[];}
            foreach(var g in groups){
                if(op=="refundCsv"&&key==g.Code)return FilePage(dir,"إعادة "+g.Code,"csv",batch.Csv(g,day));
                page.Rows.Add(new Item(g.Name,g.Bic,Money(g.Total),new Cmd("CSV","refundCsv",id,g.Code)));
            }
            foreach(var set in groups.GroupBy(g=>g.Code=="RAFB")){
                string name=set.Key?"الرافدين":"المصارف الأخرى",code=set.Key?"rafidain_group":"other_banks_group";
                if(op=="refundLetter"&&key==code)return FilePage(dir,"إعادة "+name,"pdf",batch.Letter(set.ToList(),batch.LetterStyle(set.Key,Builtin(s,code).Style()),DocumentFonts()));
                page.Rows.Add(new Item("كتاب "+name,"",Money(set.Sum(g=>(decimal)g.Total)),new Cmd("معاينة","refundLetter",id,code)));
            }
        }
        for(int i=0;i<batch.People.Count;i++){
            var p=batch.People[i];
            page.Rows.Add(new Item(p.Name,p.Month+" · "+p.Iban+" · "+p.Bic,Money(p.Amount),edit?[new Cmd("تعديل","refundEdit",id,i.ToString()),new Cmd("إزالة","refundDrop",id,i.ToString(),"delete")]:[]));
        }
        return page;
    }
}
