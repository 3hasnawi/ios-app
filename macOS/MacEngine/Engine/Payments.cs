using AnbarPayroll;
using A=SalaryDesktop.Core;
using System.Text.Json;

static partial class MacLetters {
    // Keep the original command indices, including when a saved PDF follows a CSV.
    sealed record TransferBookInfo(string? Amount,string[] Notes);
    sealed record TransferNotice(string Title,string Detail,Cmd[] Targets);
    static void TransferSummary(Page page,decimal required,IEnumerable<ApprovalLine> source,
        IEnumerable<string> warnings,List<(string Title,Cmd Command,int Index,string Kind)> previews,A.BankSummary? bank=null){
        bool saved=bank==null;
        var rows=source.ToArray();
        var covered=rows.Sum(x=>x.Current+x.Deferred);
        var net=required-covered;
        var issues=new List<TransferNotice>();
        var byTitle=previews.ToLookup(p=>p.Title.Trim(),p=>p.Command);
        var links=page.Rows.OfType<Item>().SelectMany(x=>x.Commands)
            .Where(c=>c.Op=="choose").ToLookup(c=>c.Id);
        foreach(var row in rows.Where(r=>r.Difference!=0 || r.Notes.Length>0)){
            var notes=row.Notes.ToList();
            if(row.Difference!=0)notes.Insert(0,(row.Difference>0?"نقص ":"زيادة ")+Money(Math.Abs(row.Difference))+" د.ع");
            var names=row.Books.Select(n=>n.Trim()).Distinct().ToList();
            var kind=row.Id switch {"social" or "incomeTax"=>"tax_social","cash_salary" or "food_company" or "food_tax" or "contracts"=>row.Id,_=>""};
            if(names.Count==0 && kind!="")names.Add(BookTitles[kind]);
            var targets=names.SelectMany(n=>byTitle[n]).Distinct().ToList();
            if(!saved && links[row.Id].FirstOrDefault() is Cmd link)
                targets.Insert(0,link with {Title="معالجة الجهة"});
            if(row.Expected>0)notes.Insert(0,"المبلغ "+Money(row.Expected));
            issues.Add(new(row.Title,string.Join(" · ",notes.Distinct()),targets.ToArray()));
        }
        foreach(var warning in page.Warnings.Concat(warnings).Where(w=>!string.IsNullOrWhiteSpace(w)).Distinct()){
            var title=warning.Split(" · ",2)[0];
            if(warning=="راجع مبلغ ضمان العقود.")title=BookTitles["contracts"];
            issues.Add(new(warning,"",byTitle[title].Distinct().ToArray()));
        }
        if(net!=0 && !rows.Any(r=>r.Difference!=0))
            issues.Add(new("الموزّع على الكتب لا يطابق المطلوب للدفعة.","",[]));
        // Book totals are for this payment only. Never allocate a deferred share to a saved PDF.
        var allocations=rows.SelectMany(row=>row.Books.Select(n=>n.Trim()).Where(n=>n!="").Distinct()
            .Select(name=>(name,row))).ToLookup(pair=>pair.name,pair=>pair.row);
        var messages=issues.SelectMany(issue=>issue.Targets.Select(target=>(target,issue)))
            .ToLookup(pair=>pair.target,pair=>pair.issue.Detail=="" ? pair.issue.Title : pair.issue.Title+" · "+pair.issue.Detail);
        foreach(var (title,command,index,kind) in previews){
            var item=(Item)page.Rows[index];
            var notes=messages[command].Distinct().ToList();
            string? amount=null;
            var related=allocations[title.Trim()].ToArray();
            if(saved){
                if(byTitle[title.Trim()].Count()!=1)notes.Add("تكرّر العنوان في الاعتماد، وتعذّر تحديد مبلغ كل كتاب.");
                else if(related.Length==0)notes.Add("لم تُحفظ بنود مرتبطة بهذا الكتاب.");
                else if(related.Any(r=>r.Books.Select(n=>n.Trim()).Where(n=>n!="").Distinct().Count()>1))
                    notes.Add("بنود مشتركة بين عدة كتب، لا يمكن فصل حصة هذا الكتاب.");
                else amount=Money(related.Sum(r=>r.Current));
            }else if(item.Value!="")amount=item.Value;
            else if(kind is "food_company" or "food_tax" or "contracts" or "cash_salary" or "tax_social"){
                try{
                    var figures=A.IndividualLetterPreparation.PayrollFigures(kind,bank!);
                    amount=Money(figures.Total);
                    notes.AddRange(figures.Notices);
                }catch(InvalidDataException ex){notes.Add(ex.Message);}
            }else if(related.Length>0)amount=Money(related.Sum(r=>r.Current));
            else notes.Add("اختر بنود الكتاب لتحديد المبلغ.");
            page.Rows[index]=item with {TransferBook=new(amount,notes.Distinct().ToArray())};
        }
        var dist=BookCoverage.Distribution(rows);
        var distribution=dist.Select(pair=>new {label=GroupName(pair.Key),amount=Money(pair.Value),pending=pair.Key==A.TransferGroup.Unresolved});
        page.TransferSummary=new {distribution,allocated=Money(dist.Where(p=>p.Key!=A.TransferGroup.Unresolved).Sum(p=>p.Value)),required=Money(required),covered=Money(covered),difference=Money(Math.Abs(net)),
            direction=Math.Sign(net),issues};
    }

    static Page Payments(Store store,A.BackupSnapshot s,string dir,string month,Func<string,string> get){
        string op=get("op"),id=get("id"),key=get("key");
        bool held=get("page")=="deferred";
        var page=new Page{Title=held?"الدفعات المؤجلة":"الدفعة الشاملة"};
        void Add(string label,string action,string arg="",string mode="")=>page.Actions.Add(new Cmd(label,action,arg,"",mode));
        var previews=new List<(string Title,Cmd Command,int Index,string Kind)>();
        var current=MonthlyApproval.Read(s).SingleOrDefault(r=>r.Period==Arabic.Period(month)&&r.CancelledAt==null);
        Page ApprovalSaved(string title){
            store.ExportBookCopy(Path.Combine(dir,"backup.zip"));
            return new(){Changed=true,Title=title};
        }
        Page Differences(IEnumerable<ApprovalLine> lines,decimal required,string title,A.TransferSnapshot? editable=null){
            var all=lines.ToArray();
            page.Title=title+" · "+month;
            var missing=all.Sum(r=>Math.Max(0,r.Difference));
            var excess=all.Sum(r=>Math.Max(0,-r.Difference));
            page.Info="المطلوب "+Money(required)+" · المغطى "+Money(all.Sum(r=>r.Current+r.Deferred))+" · النقص "+Money(missing)+" · الزيادة "+Money(excess);
            foreach(var row in all.Where(r=>r.Difference!=0 || r.Notes.Length>0)){
                var note=string.Join(" · ",row.Books.Concat(row.Notes));
                var amounts="مطلوب "+Money(row.Expected)+" · حالي "+Money(row.Current)+" · مؤجل "+Money(row.Deferred);
                var delta=row.Difference==0?"مراجعة":(row.Difference>0?"نقص ":"زيادة ")+Money(Math.Abs(row.Difference));
                var entry=editable?.Entries.FirstOrDefault(e=>e.Id==row.Id);
                page.Rows.Add(new Item(row.Title,note==""?amounts:note+"\n"+amounts,delta,
                    entry==null?[]:[new Cmd("معالجة الجهة","choose",entry.Id)]));
            }
            if(page.Rows.Count==0 && page.Warnings.Count==0)page.Info+=" · لا توجد فروقات";
            return page;
        }
        if(op=="confirmDeductionName"){
            Check(!held && current==null,"تغيّرت حالة الدفعة. راجع الشهر مجدداً.");
            store.ConfirmDeductionName(s,month,id);
            return Saved(store,dir,"تأكد مجموع الاسم لهذا الشهر. أعد مراجعة الاعتماد.");
        }
        if(!held&&current!=null){
            if(op=="cancelApproval"){
                Check(current.Id.ToString()==id);
                store.ChangeApproval(s,current,true);return ApprovalSaved("أُلغي اعتماد الشهر");
            }
            page.Info="معتمدة · المطلوب "+Money(current.Required)+" دينار · "+current.Files.Length+" ملف محفوظ";
            page.Warnings.AddRange(current.Warnings);
            if(op=="differences")return Differences(current.Rows,current.Required,"فروقات الاعتماد المحفوظ");
            Add("إلغاء الاعتماد وحذف ملفاته","cancelApproval",current.Id.ToString(),"delete");
            Add("مراجعة الفروقات","differences");
            foreach(var (f,i) in current.Files.Select((f,i)=>(f,i))){
                var open=new Cmd("فتح","original",current.Id.ToString(),i.ToString());
                page.Rows.Add(new Item(f.Title,"النسخة المعتمدة",f.Ext.ToUpperInvariant(),open));
                if(f.Ext.Equals("pdf",StringComparison.OrdinalIgnoreCase))previews.Add((f.Title,open with {Title=f.Title},page.Rows.Count-1,""));
            }
            if(op=="transfers")TransferSummary(page,current.Required,current.Rows,[],previews);
            foreach(var r in current.Rows)page.Rows.Add(new Item(r.Title,string.Join(" · ",r.Books)+"\nحالي "+Money(r.Current)+" · مؤجل "+Money(r.Deferred)+" · الفرق "+Money(r.Difference),Money(r.Expected)));
            return page;
        }
        var batch=Store.ActiveBatch(s,month);
        if(!held&&batch==null&&Store.HasCancelledConfirmation(s,month))page.Warnings.Add("توجد حوالات مؤكدة قبل إلغاء التأجيل. راجعها قبل الصرف.");
        if(held){
            if(op=="deleteSplit"){
                Check(Store.CancelledContracts(s).Any(c=>c.Id==id&&c.Month==month));
                store.DeleteCancelledContract(s,id);return Saved(store,dir,"حُذف الفصل الملغى");
            }
            if(op=="cancelSplit"){
                Check(batch!=null&&batch.Id==id);
                store.UpdateBatch(s,month);return Saved(store,dir,"أُلغي فصل العقود");
            }
            foreach(var c in Store.CancelledContracts(s).Where(c=>c.Month==month))
                page.Rows.Add(new Item("فصل ملغى",c.Cancelled.ToString("yyyy-MM-dd")+" · مجهز "+c.Prepared+" · مؤكد "+c.Confirmed,Money(c.Held),new Cmd("حذف","deleteSplit",c.Id,"","delete")));
            if(Store.HasCancelledConfirmation(s,month))page.Warnings.Add("يوجد فصل ملغى بحوالات مؤكدة. تحقّق من عدم تكرار الصرف.");
            if(batch==null){
                if(current!=null){page.Info="ألغِ اعتماد الشهر قبل فصل العقود.";return page;}
                ContractBatch proposal;
                try{proposal=Store.PrepareBatch(s,month);}
                catch(InvalidDataException ex){page.Warnings.Add(ex.Message);return page;}
                if(op=="split"){
                    store.UpdateBatch(s,month,proposal);return Saved(store,dir,"حُفظ فصل العقود");
                }
                page.Info="معاينة قبل الفصل · المؤجل "+Money(proposal.Held)+" دينار";
                page.Info+=" · ضمان العقود "+Money(proposal.Guarantee);
                foreach(var impact in ContractLetterImpact.For(proposal)){
                    page.Rows.Add(new Item(impact.Title,"قبل الفصل "+Money(impact.Before)+" · بعد الفصل "+Money(impact.Current)+" · مؤجل",Money(impact.Deferred)));
                    foreach(var e in impact.Recipients)page.Rows.Add(new Item(e.Title,GroupName(e.Group),Money(e.Amount)));
                }
                Add("تثبيت فصل العقود","split","","write");return page;
            }
            if(current==null)Add("إلغاء الفصل","cancelSplit",batch.Id,"delete");
        }
        var live=A.TransferPreparation.Prepare(s,month);
        var plan=batch?.Plan(held)??live;
        bool stale=batch!=null&&s.Months.Single(m=>m.Name==month).ImportedAt!=batch.ImportedAt;
        if(stale)page.Warnings.Add("تغيّرت الرواتب بعد فصل العقود. راجع بيانات الفصل المحفوظة.");
        if(stale&&op is "group" or "book" or "review" or "approve" or "prepared")throw new InvalidDataException("تغيّر استيراد الشهر بعد اعتماد الفصل. راجع الدفعات المؤجلة قبل التصدير أو الاعتماد.");
        if(op is "book" or "review" or "approve" or "prepared" or "confirm"){
            A.TransferPreparation.RequireDistinct(live.Entries);
            if(batch!=null)A.TransferPreparation.RequireDistinct(batch.Plan(false).Entries.Concat(batch.Plan(true).Entries));
        }
        page.Warnings.AddRange(plan.SourceWarnings);
        page.Info=plan.Payer+" · "+plan.PayerAccount+" · "+Money(plan.Entries.Sum(e=>e.Amount))+" دينار";
        var branch=BranchBooks(s,plan,batch,held);
        var links=A.TransferPreparation.SettingDictionary(s,"transferPayrollAccountLinks");
        if(!held && current==null && batch==null && op is "replaceLetter" or "selectLetter" or "choose" or "link" or "unlink" or "assign" or "createLinked"){
            var e=live.Entries.Single(e=>e.Id==id);
            var link=A.TransferPreparation.AccountLinkKey(e);
            var unlinked=branch.Any(b=>b.Id=="entry_only" && b.Entry?.Id==id);
            var payer=A.TransferPreparation.Payer(s);
            bool ready=!string.IsNullOrWhiteSpace(payer.Name) && payer.Name.IndexOfAny(['|','\n','\r','"'])<0 && A.TransferPreparation.ValidIban(payer.Iban);
            const string needPayer="أكمل اسم الدافع وآيبانه في إعدادات كشف البنك قبل ربط الجهة أو إنشاء كتاب.";
            var existing=SourceBooks(s,live,branch,e);
            if(op is "replaceLetter" or "selectLetter" or "link" or "createLinked" or "assign")Check(ready,needPayer);
            var canCreate=unlinked && e.Account!=null && A.TransferPreparation.Issues(e).Count==0;
            if(op=="createLinked"){
                Check(canCreate,"تغيّر ربط الجهة أو أصبح لها كتاب. أعد فتح المراجعة.");
                var draft=Store.BeneficiaryTemplate(s,e);
                var taken=Store.LetterLibrary(s).Select(t=>t.Title).Concat(BookTitles.Values).ToHashSet();
                for(int suffix=2;taken.Contains(draft.Title);suffix++)draft=draft with{Title=e.Title+" · "+suffix};
                store.SaveLetterTemplate(s,null,draft);
                return Saved(store,dir,"حُفظ قالب الجهة. راجع المعاينة والتواقيع من الكتب.");
            }
            else if(op=="unlink")store.UnlinkTransferAccount(s,e,links[link]);
            else if(op is "assign" or "selectLetter" or "replaceLetter"){
                var builtin=LinkableBooks.Contains(key);
                if(op=="assign")Check(existing.Length==0 && builtin,"لهذا البند كتاب. راجع ربط الكتب أولاً.");
                else if(op=="replaceLetter")Check(builtin && existing.Length==1 && BookKey(existing[0])!=key,"تغيّر الربط. أعد فتح المراجعة.");
                else Check(existing.Length>1 && existing.Any(b=>BookKey(b)==key),"تغيّر الربط. أعد فتح المراجعة.");
                if(e.Group!=A.TransferGroup.Anbar)Check(key is "rafidain_group" or "other_banks_group","راجع مجموعة الحساب في دليل IBAN.");
                if(builtin){
                    Check(e.Id.StartsWith("deduction|") && (key=="rafidain_anbar" ? A.TransferPreparation.IsDirectAnbar(e.Title) : e.Account!=null),"راجع جهة الكتاب وحسابها.");
                    Check(branch.All(b=>b.Id!=key || b.Entry?.Id==id),"الكتاب مرتبط ببند آخر.");
                }
                store.SelectLetter(s,e,key,existing.Where(b=>LinkableBooks.Contains(b.Id)).Select(b=>b.Id).ToArray(),
                    existing.Where(b=>b.Template!=null).Select(b=>b.Template!.Id).ToArray(),builtin,updated=>{
                        var after=SourceBooks(updated,live,BranchBooks(updated,live,null,false),e);
                        Check(after.Length==1 && BookKey(after[0])==key,"تعذّر حصر البند بكتاب واحد. راجع ربط الجهة.");
                    });
                return Saved(store,dir,"حُفظ كتاب البند وبقيت القوالب محفوظة.");
            }else if(op=="link"){
                var a=s.Accounts.Single(a=>a.Entity==key);
                var candidate=e with {Account=a};
                var conflicting=live.Entries.Where(other=>other.Id!=e.Id && other.Account!=null && A.TransferPreparation.SameAccount(other.Account,a));
                A.TransferPreparation.RequireDistinct(conflicting.Append(candidate));
                var group=A.TransferPreparation.Classify(a);
                Check(group!=A.TransferGroup.Unresolved,"حدّد المصرف والفرع في حسابات IBAN ثم أعد الربط.");
                var defects=A.TransferPreparation.Issues(candidate with{Group=group,Beneficiary=a.Entity},accountOnly:true);
                Check(defects.Count==0,string.Join(" · ",defects)+" · صحّح الحساب في دليل IBAN.");
                store.SaveAccounts(s,plan.Payer,plan.PayerAccount,s.Accounts,new Dictionary<string,string>{{link,Norm(a.Entity)}});
            }else{
                page.Title=e.Title;page.Info=Money(e.Amount)+" د.ع · اختر حساباً من حسابات IBAN. تتحدد المجموعة حسب المصرف والفرع.";
                if(!ready){
                    page.Warnings.Add(needPayer);
                    Add("إكمال حساب الدافع في كشف البنك","payer");
                    return page;
                }
                Add("إضافة حساب IBAN","account");
                if(e.Account!=null)Add("تعديل بيانات الحساب","account",e.Account.Entity);
                if(canCreate){
                    page.Info+=" سيستخدم القالب مبلغ كل شهر لنفس الجهة والحساب. راجع التواقيع من الكتب.";
                    Add("إنشاء كتاب وحفظه كقالب","createLinked",id,"write");
                }
                if(e.MissingAmounts>0 || e.DuplicateSource || e.Amount<=0)page.Warnings.Add("صحّح ملف المصدر وأعد استيراد الشهر.");
                page.Warnings.AddRange(A.TransferPreparation.Issues(e));
                if(links.ContainsKey(link))Add("فك الربط","unlink",id,"delete");
                if(existing.Length>1){
                    page.Warnings.Add("البند مكرر · اختر كتاباً واحداً لهذا البند والأشهر اللاحقة. يُفك الربط الآخر وتبقى القوالب والاعتمادات السابقة.");
                    foreach(var book in existing){
                        var title=book.Template?.Title??BookTitles[book.Id];
                        var label=book.Template==null?"كتاب معتمد بالنظام":"قالب · "+BookKey(book)[..8];
                        page.Rows.Add(new Item(title,label,Money(e.Amount),
                            e.Group==A.TransferGroup.Anbar || book.Template==null ?
                                [new Cmd("اختيار هذا الكتاب وفك الباقي","selectLetter",id,BookKey(book),"write")]:[]));
                    }
                }else if(existing.Length==1)page.Info+=" · الكتاب المرتبط "+(existing[0].Template?.Title??BookTitles[existing[0].Id]);
                if(existing.Length<=1 && e.Group==A.TransferGroup.Anbar && e.Id.StartsWith("deduction|")){
                    foreach(var b in LinkableBooks.Where(k=>branch.All(x=>x.Id!=k) &&
                        (k=="rafidain_anbar" ? A.TransferPreparation.IsDirectAnbar(e.Title) : e.Account!=null))){
                        var replace=existing.Length==1;
                        page.Rows.Add(new Item(BookTitles[b],replace?"فك الربط السابق مع حفظ القالب":"كتاب فردي",Money(e.Amount),
                            new Cmd(replace?"اختيار هذا الكتاب وفك السابق":"ربط الكتاب",replace?"replaceLetter":"assign",id,b,"write")));
                    }
                }
                foreach(var a in s.Accounts.OrderBy(a=>a.Entity)){
                    var group=A.TransferPreparation.Classify(a);
                    page.Rows.Add(new Item(a.Entity,GroupName(group)+" · "+a.Branch+" · "+a.LocalAccount,a.Iban,new Cmd("ربط الحساب","link",id,a.Entity,"write")));
                }
                if(page.Rows.Count==0)page.Info="لا توجد حسابات متاحة للربط. أضف حساب الجهة في قسم حسابات IBAN.";
                return page;
            }
            return Saved(store,dir,"تحدّث ربط الجهة");
        }
        if(op=="differences"){
            var bank=A.BankStatementCalculator.Calculate(s,month);
            var report=MonthlyCoverage(bank,live,batch,held?BranchBooks(s,batch?.Plan(false)??live,batch,false):branch,s,
                s.Employees.Any(e=>e.Month==month),A.TemplateLetterPdf.Summary(s,month),stale);
            page.Warnings.AddRange(report.Warnings);
            return Differences(report.Rows.Select(r=>new ApprovalLine(r.Key,r.Title,r.Expected,r.Current,r.Deferred,r.Books.ToArray(),r.Notes.ToArray())),
                report.Required,"فروقات الكتب",batch==null?live:null);
        }
        if(op is "review" or "approve"){
            Check(!held&&s.Employees.Any(e=>e.Month==month),"لا توجد رواتب لهذا الشهر.");
            var bank=A.BankStatementCalculator.Calculate(s,month);
            var report=MonthlyCoverage(bank,live,batch,branch,s,true,A.TemplateLetterPdf.Summary(s,month),stale);
            var audit=A.ApprovalChecks.Inspect(s,month);
            audit.CheckPayer(plan.Payer,plan.PayerAccount);
            page.Title="مراجعة اعتماد "+month;
            page.Info="أساس البنك "+Money(report.Required-report.TreasurySupplement)+" · طابع ومدارس "+Money(report.TreasurySupplement)+" · المطلوب "+Money(report.Required)+" · المغطى "+Money(report.Covered);
            foreach(var review in audit.Reviews.OrderBy(x=>x.Confirmed)){
                var title=review.Name+(review.Confirmed?" · تأكد المجموع":" · اسم مكرر");
                page.Rows.Add(new Item(title,review.Detail,Money(review.Total),review.Confirmed?Array.Empty<Cmd>():
                    new[]{new Cmd("تأكيد المجموع للشهر","confirmDeductionName",review.Token,"","write")}));
            }
            if(audit.Notices.Count>0){
                page.Warnings.Add("تنبيه فقط · قارن قائمة أمانات الشهر بكاش الرواتب قبل الصرف. لا تخصم الدفعات من أصل الأمانات.");
                page.Warnings.AddRange(audit.Notices);
            }
            foreach(var r in report.Rows.OrderByDescending(r=>r.NeedsReview))page.Rows.Add(new Item(r.Title,string.Join(" · ",r.Books.Concat(r.Notes))+"\nحالي "+Money(r.Current)+" · مؤجل "+Money(r.Deferred)+" · الفرق "+Money(r.Difference),Money(r.Expected)));
            if(!report.Complete || audit.Errors.Count>0){
                Check(op!="approve","تعذر الاعتماد. افتح مراجعة الاعتماد لمعرفة الفروقات.");
                page.Warnings.Insert(0,report.Complete ? "الاعتماد متوقف. عالج الملاحظات أدناه ثم أعد الفحص." : "الاعتماد متوقف. راجع البنود أدناه وصحّح ربط الحساب أو الكتاب المفقود أو المكرر من التحويلات. راجع ضمان العقود من كشف البنك.");
                page.Warnings.AddRange(report.Warnings.Except(page.Warnings).ToArray());
                page.Warnings.AddRange(audit.Errors);
                if(batch==null)Add("معالجة الجهات ومراجعة الفروقات","differences");
                return page;
            }
            var reviewed=new Dictionary<string,(string[] Items,byte[] Pdf)>();
            foreach(var b in branch.Where(x=>x.Id=="treasury_schools"&&get(x.Id+"first")!="")){
                var first=get(b.Id+"first");var second=get(b.Id+"second");
                reviewed[b.Id]=(second==""?[first]:[first,second],TreasuryDocument(s,month,b.Id,first,second));
            }
            var record=CaptureApproval(s,plan,batch,bank,report,branch,reviewed);
            var signature=Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new{s.SourceDigest,plan,record.Rows,record.Warnings,audit.Notices,files=record.Files.Select(f=>new{f.Title,f.Ext})})));
            if(record.Warnings.Length>0){
                Check(op!="approve","تعذّر تجهيز كل الملفات. راجع الاعتماد من جديد.");
                page.Warnings.Insert(0,"الاعتماد متوقف. راجع معاينة الكتب وبيانات حسابات الملفات التالية ثم أعد الفحص.");
                page.Warnings.AddRange(record.Warnings);
                return page;
            }
            if(op=="approve"){
                Check(id==signature,"تغيّرت نتيجة المراجعة. راجع الدفعة من جديد.");
                store.ChangeApproval(s,record,false);return ApprovalSaved("اعتُمدت الدفعة الشاملة");
            }
            page.Info+=" · "+record.Files.Length+" ملف";
            Add(audit.Notices.Count>0?"اعتماد مع تنبيه الأمانات":"اعتماد الشهر","approve",signature,"write");return page;
        }
        if(!held)Add("مراجعة الاعتماد","review");
        Add("مراجعة الفروقات","differences");
        if(batch==null)Add("حساب الدافع","payer");
        foreach(var g in new[]{A.TransferGroup.Rafidain,A.TransferGroup.OtherBanks}){
            var entries=plan.Entries.Where(e=>e.Group==g).ToArray();if(entries.Length==0)continue;
            var gid=g==A.TransferGroup.Rafidain?"rafidain_group":"other_banks_group";
            var marker=(held?"deferred":"current")+"|group|"+JsonNamingPolicy.CamelCase.ConvertName(g.ToString());
            if(op=="prepared"&&id==marker&&batch!=null){
                store.UpdateBatch(s,month,prepared:marker,date:DateTime.UtcNow);return Saved(store,dir,"سُجّل تجهيز الملف");
            }
            if(op=="group"&&id==gid){
                if(batch==null){
                    var coverage=MonthlyCoverage(A.BankStatementCalculator.Calculate(s,month),live,null,branch,s,true,A.TemplateLetterPdf.Summary(s,month),false);
                    var problem=coverage.Rows.FirstOrDefault(r=>r.NeedsReview && entries.Any(e=>e.Id==r.Key));
                    Check(problem==null,problem?.Title+" · راجع ربط الحساب والكتب في هذه المجموعة قبل التصدير.");
                }
                var data=A.GroupLetterPreparation.Prepare(plan,g,A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow));
                return key=="csv"?FilePage(dir,GroupName(g),"csv",data.Csv,batch==null || Store.PreparedDate(s,month,marker)!=null?"":marker):
                    LetterFile(dir,GroupName(g),A.GroupLetterPdf.Generate(data,Builtin(s,gid).Style(),LetterFont(),Fonts().Bold,Logo()),gid);
            }
            var date=batch==null?null:Store.PreparedDate(s,month,marker);
            previews.Add((BookTitles[gid],new Cmd(BookTitles[gid],"group",gid),page.Rows.Count,gid));
            page.Rows.Add(new Item(GroupName(g),entries.Length+" جهة"+(date==null?"":" · جُهّز "+date.Value.ToString("yyyy-MM-dd")),Money(entries.Sum(e=>e.Amount)),new Cmd("الكتاب","group",gid),new Cmd("CSV","group",gid,"csv",date==null?"":"repeat")));
        }
        foreach(var (b,i) in branch.Select((b,i)=>(b,i.ToString()))){
            if(b.Id=="entry_only")continue;
            var marker=batch==null ? "" : b.Id switch {
                "contracts" => (held?"deferred":"current")+"|guarantee",
                "split" => (held?"deferred":"current")+"|entity|deductions|"+month+"|false|"+b.Entry!.Title+"|execution",
                _ => ""
            };
            var prepared=marker==""?null:Store.PreparedDate(s,month,marker);
            if(op=="prepared" && marker!="" && id==marker){
                store.UpdateBatch(s,month,prepared:marker,date:DateTime.UtcNow);
                return Saved(store,dir,"سُجّل تجهيز الملف");
            }
            if(op=="book"&&id==i){
                if(batch==null && b.Entry!=null)Check(branch.Count(x=>x.Entry?.Id==b.Entry.Id)==1,"البند مكرر. افتح معالجة الجهة واختر كتاباً واحداً.");
                if(b.Template!=null)return LetterFile(dir,b.Title,A.TemplateLetterPdf.Custom(b.Template,s,month,DocumentFonts(),plan),"custom",b.Template.Id);
                if(b.Id=="treasury_guarantee")
                    return LetterFile(dir,b.Title,TreasuryDocument(s,month,b.Id,b.Entry!.Title,""),b.Id);
                if(b.Id=="treasury_schools"){
                    var names=A.TemplateLetterPdf.Items(s,month).ToArray();
                    var sources=SchoolSources(Builtin(s,b.Id),names);
                    if(key=="pdf")return LetterFile(dir,b.Title,TreasuryDocument(s,month,b.Id,get(b.Id+"first"),get(b.Id+"second")),b.Id);
                    page.Title=b.Title;page.Info="اختر البنود لمعاينة الكتاب قبل الاعتماد";
                    page.Fields.Add(new Field(b.Id+"first","البند الأول",get(b.Id+"first")!=""?get(b.Id+"first"):sources[0]??"",names));
                    page.Fields.Add(new Field(b.Id+"second","البند الثاني",sources[1]??"",names));
                    page.Actions.Add(new Cmd("معاينة","book",id,"pdf"));return page;
                }
                var templateKind=b.Id=="split"?(b.Entry?.Account==null?"rafidain_anbar":"ramadi"):b.Id;
                var t=Builtin(s,templateKind);
                if(b.Id=="split")t=t with{Body=DefaultBody(b.Entry?.Account==null?"rafidain_anbar":"ramadi")};
                var files=IndividualFiles(s,plan,batch,held,b.Id,b.Entry)(t.Style(),t.Account,key!="all");
                var output=key=="all"?BundlePage(dir,b.Title,files):LetterFile(dir,b.Title,files["الكتاب.pdf"],templateKind);
                if(prepared==null && (key=="all" || b.Id=="contracts"))output.Marker=marker;
                return output;
            }
            List<Cmd> commands=[new("معاينة","book",i)];
            if(b.Template==null&&!b.Id.StartsWith("treasury_"))commands.Add(new(marker==""?"المرفقات":b.Id=="split"?"تصدير الحزمة":"تصدير كتاب الخزينة","book",i,"all",prepared==null?"":"repeat"));
            string displayedAmount=b.Entry==null?"":Money(b.Entry.Amount);
            if(b.Id=="contracts" && batch==null && !held){
                var summary=A.BankStatementCalculator.Calculate(s,month);
                if(summary.ContractCount>0){
                    if(summary.ContractOverrideStale || summary.UnreviewedContractNominal>0)commands.Clear();
                    else if(summary.ApprovedContractTotal.HasValue)commands[0]=new Cmd("معاينة","book",i,Mode:"approvedContract");
                    commands.Add(new Cmd(summary.ApprovedContractTotal.HasValue?"تعديل المبلغ ومعاينة الكتاب":"اعتماد المبلغ ومعاينة الكتاب","contractBank"));
                    displayedAmount=summary.ContractOverrideStale || summary.UnreviewedContractNominal>0 ?
                        "يحتاج مراجعة" : Money(summary.ContractContribution);
                }
            }
            if(batch==null && b.Entry!=null && branch.Count(x=>x.Entry?.Id==b.Entry.Id)>1)
                    commands=[new Cmd("اختيار الكتاب","choose",b.Entry.Id)];
            if(commands.FirstOrDefault(c=>c.Op=="book") is Cmd preview){
                var title=b.Template?.Title??BookTitles.GetValueOrDefault(b.Id,b.Title);
                previews.Add((title,preview with {Title=title},page.Rows.Count,b.Id));
            }
            page.Rows.Add(new Item(b.Title,prepared==null?"كتاب فردي":"جُهّز "+prepared.Value.ToString("yyyy-MM-dd"),displayedAmount,commands.ToArray()));
        }
        foreach(var e in plan.Entries){
            var detail=string.Join(" · ",new[]{GroupName(e.Group),e.Beneficiary,e.Account?.Iban}.Concat(A.TransferPreparation.Issues(e)).Where(x=>!string.IsNullOrEmpty(x)));
            page.Rows.Add(new Item(e.Title,detail,Money(e.Amount),batch==null?[new Cmd("الربط","choose",e.Id)]:[]));
        }
        if(!held && op=="transfers"){
            try{
                var bank=A.BankStatementCalculator.Calculate(s,month);
                var report=MonthlyCoverage(bank,live,batch,branch,s,s.Employees.Any(e=>e.Month==month),A.TemplateLetterPdf.Summary(s,month),stale);
                var groups=(batch==null?live.Entries:batch.Plan(false).Entries.Concat(batch.Plan(true).Entries))
                    .GroupBy(e=>e.Id).ToDictionary(g=>g.Key,g=>g.First().Group.ToString());
                TransferSummary(page,report.Required,report.Rows.Select(r=>new ApprovalLine(r.Key,r.Title,r.Expected,r.Current,r.Deferred,
                    r.Books.ToArray(),r.Notes.ToArray(),groups.GetValueOrDefault(r.Key))),report.Warnings,previews,bank);
            }catch(InvalidDataException ex){
                page.Warnings.Add("تعذّر احتساب ملخص الدفعة · "+ex.Message);
            }
        }
        return page;
    }
}
