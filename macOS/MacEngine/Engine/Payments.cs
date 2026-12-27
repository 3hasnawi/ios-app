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
            if(!saved && targets.Count==0 && links[row.Id].FirstOrDefault() is Cmd link)
                targets.Add(link with {Title="ربط الجهة"});
            issues.Add(new(row.Title,string.Join(" · ",notes.Distinct()),targets.ToArray()));
        }
        foreach(var warning in page.Warnings.Concat(warnings).Where(w=>!string.IsNullOrWhiteSpace(w)).Distinct()){
            var title=warning.Split(" · ",2)[0];
            if(warning=="راجع مبلغ ضمان العقود.")title=BookTitles["contracts"];
            issues.Add(new(warning,"",byTitle[title].Distinct().ToArray()));
        }
        if(net!=0 && !rows.Any(r=>r.Difference!=0))
            issues.Add(new("الموزّع على الكتب لا يطابق المطلوب حسب كشف البنك.","",[]));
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
        page.TransferSummary=new {required=Money(required),covered=Money(covered),difference=Money(Math.Abs(net)),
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
        Page Differences(IEnumerable<ApprovalLine> lines,decimal required,string title){
            var all=lines.ToArray();
            page.Title=title+" · "+month;
            var missing=all.Sum(r=>Math.Max(0,r.Difference));
            var excess=all.Sum(r=>Math.Max(0,-r.Difference));
            page.Info="المطلوب "+Money(required)+" · المغطى "+Money(all.Sum(r=>r.Current+r.Deferred))+" · النقص "+Money(missing)+" · الزيادة "+Money(excess);
            foreach(var row in all.Where(r=>r.Difference!=0 || r.Notes.Length>0)){
                var note=string.Join(" · ",row.Books.Concat(row.Notes));
                var amounts="مطلوب "+Money(row.Expected)+" · حالي "+Money(row.Current)+" · مؤجل "+Money(row.Deferred);
                var delta=row.Difference==0?"مراجعة":(row.Difference>0?"نقص ":"زيادة ")+Money(Math.Abs(row.Difference));
                page.Rows.Add(new Item(row.Title,note==""?amounts:note+"\n"+amounts,delta));
            }
            if(page.Rows.Count==0 && page.Warnings.Count==0)page.Info+=" · لا توجد فروقات";
            return page;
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
        page.Warnings.AddRange(plan.SourceWarnings);
        page.Info=plan.Payer+" · "+plan.PayerAccount+" · "+Money(plan.Entries.Sum(e=>e.Amount))+" دينار";
        var branch=BranchBooks(s,plan,batch,held);
        var links=A.TransferPreparation.SettingDictionary(s,"transferPayrollAccountLinks");
        if(batch==null&&op is "choose" or "link" or "unlink" or "assign"){
            var e=live.Entries.Single(e=>e.Id==id);
            var link=A.TransferPreparation.AccountLinkKey(e);
            if(op=="unlink")store.UnlinkTransferAccount(s,e,links[link]);
            else if(op=="assign"){
                Check(LinkableBooks.Contains(key));
                store.LinkIndividual(s,key,e,live.Entries.Where(x=>x.Group==A.TransferGroup.Anbar).ToArray());
            }else if(op=="link"){
                var a=s.Accounts.Single(a=>a.Entity==key);
                var group=A.TransferPreparation.Classify(a);
                Check(group!=A.TransferGroup.Unresolved&&(group==A.TransferGroup.Anbar?A.TransferPreparation.LocalAccount(a)!=null:A.TransferPreparation.ValidIban(a.Iban)&&A.TransferPreparation.ValidSwift(a.Swift)),"بيانات الحساب غير مكتملة.");
                store.SaveAccounts(s,plan.Payer,plan.PayerAccount,s.Accounts,new Dictionary<string,string>{{link,Norm(a.Entity)}});
            }else{
                page.Title=e.Title;page.Info="اختر حساب الجهة أو اربط كتاب فرع الأنبار";
                if(links.ContainsKey(link))Add("فك الربط","unlink",id,"delete");
                if(e.Group==A.TransferGroup.Anbar)foreach(var b in LinkableBooks)page.Rows.Add(new Item(BookTitles[b],"كتاب فردي","",new Cmd("ربط الكتاب","assign",id,b,"write")));
                foreach(var a in s.Accounts.OrderBy(a=>a.Entity))page.Rows.Add(new Item(a.Entity,a.Branch+" · "+a.LocalAccount,a.Iban,new Cmd("ربط الحساب","link",id,a.Entity,"write")));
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
            return Differences(report.Rows.Select(r=>new ApprovalLine("",r.Title,r.Expected,r.Current,r.Deferred,r.Books.ToArray(),r.Notes.ToArray())),
                report.Required,"فروقات الكتب");
        }
        if(op is "review" or "approve"){
            Check(!held&&s.Employees.Any(e=>e.Month==month),"لا توجد رواتب لهذا الشهر.");
            var bank=A.BankStatementCalculator.Calculate(s,month);
            var report=MonthlyCoverage(bank,live,batch,branch,s,true,A.TemplateLetterPdf.Summary(s,month),stale);
            var reviewed=new Dictionary<string,(string[] Items,byte[] Pdf)>();
            foreach(var b in branch.Where(x=>x.Id=="treasury_schools"&&get(x.Id+"first")!="")){
                var first=get(b.Id+"first");var second=get(b.Id+"second");
                reviewed[b.Id]=(second==""?[first]:[first,second],TreasuryDocument(s,month,b.Id,first,second));
            }
            var record=CaptureApproval(s,plan,batch,bank,report,branch,reviewed);
            var signature=Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new{record.Rows,record.Warnings,files=record.Files.Select(f=>new{f.Title,f.Ext})})));
            if(op=="approve"){
                Check(id==signature,"تغيّرت نتيجة المراجعة. راجع الدفعة من جديد.");
                store.ChangeApproval(s,record,false);return ApprovalSaved("اعتُمدت الدفعة الشاملة");
            }
            page.Title="مراجعة اعتماد "+month;
            page.Info="المطلوب "+Money(report.Required)+" · المغطى "+Money(report.Covered)+" · الناقص "+Money(report.Missing)+" · الزائد "+Money(report.Excess)+" · "+record.Files.Length+" ملف";
            page.Warnings.AddRange(record.Warnings);
            if(!report.Complete)page.Warnings.Add("التغطية غير مكتملة أو تحتاج مراجعة. ستُحفظ الملفات المتاحة فقط.");
            foreach(var r in report.Rows)page.Rows.Add(new Item(r.Title,string.Join(" · ",r.Books.Concat(r.Notes))+"\nحالي "+Money(r.Current)+" · مؤجل "+Money(r.Deferred)+" · الفرق "+Money(r.Difference),Money(r.Expected)));
            Add(page.Warnings.Count>0?"اعتماد رغم التحذيرات":"اعتماد الشهر","approve",signature,"write");return page;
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
                TransferSummary(page,report.Required,report.Rows.Select(r=>new ApprovalLine(r.Key,r.Title,r.Expected,r.Current,r.Deferred,
                    r.Books.ToArray(),r.Notes.ToArray())),report.Warnings,previews,bank);
            }catch(InvalidDataException ex){
                page.Warnings.Add("تعذّر احتساب ملخص الدفعة · "+ex.Message);
            }
        }
        return page;
    }
}
