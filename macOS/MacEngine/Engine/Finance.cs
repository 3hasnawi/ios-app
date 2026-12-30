using AnbarPayroll;
using A=SalaryDesktop.Core;
using System.IO.Compression;
using ClosedXML.Excel;
using System.Text.Json;
using System.Globalization;

static partial class MacLetters {
    record Cmd(string Title,string Op,string Id="",string Key="",string Mode="");
    record Field(string Key,string Title,string Value="",string[]? Options=null);
    record Item(string Title,string Detail,string Value,params Cmd[] Commands){
        [System.Text.Json.Serialization.JsonIgnore(Condition=System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)]
        public TransferBookInfo? TransferBook {get;init;}
    }
    public class Page {
        public string Title{get;set;}="";
        public string Info{get;set;}="";
        public List<string> Warnings{get;}=[];
        public List<object> Actions{get;}=[];
        public List<object> Fields{get;}=[];
        public List<object> Rows{get;}=[];
        public string File{get;set;}="";
        public object? TransferSummary{get;set;}
        public object? RefundBatch{get;set;}
        public string? LetterKind{get;set;}
        public Guid? LetterId{get;set;}
        public A.LetterTemplate? RefundTemplate{get;set;}
        public string Marker{get;set;}="";
        public bool Landscape{get;set;}
        public bool Changed{get;set;}
    }
    static string Money(decimal n)=>Arabic.Money(n);
    static string Norm(string value)=>A.PayrollAnalysis.Normalize(value);
    static void Check(bool ok,string text="تغيّرت البيانات. افتح القسم من جديد."){
        if(!ok)throw new InvalidDataException(text);
    }
    static string GroupName(A.TransferGroup g)=>g switch{
        A.TransferGroup.Rafidain=>"مجموعة الرافدين",A.TransferGroup.OtherBanks=>"الرشيد والمصارف الأخرى",A.TransferGroup.Anbar=>"فرع الأنبار",_=>"بحاجة للربط"};
    static Page LetterFile(string dir,string title,byte[] bytes,string kind,Guid? templateId=null){
        var result=FilePage(dir,title,"pdf",bytes);
        result.LetterKind=kind;
        result.LetterId=templateId;
        return result;
    }
    static Page FilePage(string dir,string title,string ext,byte[] bytes,string marker=""){
        Check(bytes.Length>0,"الملف فارغ.");
        File.WriteAllBytes(Path.Combine(dir,"out."+ext),bytes);
        return new(){Title=title,File=ext,Marker=marker};
    }
    static Page SheetPage(string dir,string title,Statement statement){
        File.WriteAllText(Path.Combine(dir,"out.html"),statement.Html());
        statement.Excel(Path.Combine(dir,"out.xlsx"));
        return new(){Title=title,File="html",Landscape=statement.Landscape};
    }
    static Page BundlePage(string dir,string title,Dictionary<string,byte[]> files){
        Check(files.Count>0,"لا توجد ملفات قابلة للتصدير.");
        if(files.Count==1){
            var file=files.First();
            return FilePage(dir,Path.GetFileNameWithoutExtension(file.Key),Path.GetExtension(file.Key).TrimStart('.'),file.Value);
        }
        using var mem=new MemoryStream();
        using(var zip=new ZipArchive(mem,ZipArchiveMode.Create,true)){
            foreach(var (name,data) in files){
                var safe=Path.GetFileName(name.Replace('\\','/'));
                Check(safe.Length>0 && safe!="." && safe!="..");
                using var stream=zip.CreateEntry(safe).Open();stream.Write(data);
            }
        }
        return FilePage(dir,title,"zip",mem.ToArray());
    }
    static Page Saved(Store store,string dir,string title){
        var output=Path.Combine(dir,"backup.zip");
        if(File.Exists(output))throw new IOException("ملف الحفظ موجود مسبقاً.");
        store.ExportBookCopy(output);
        return new(){Changed=true,Title=title};
    }
    static List<A.ExecutionAccount> ReadAccounts(string path){
        using(var zip=ZipFile.OpenRead(path))Check(zip.Entries.Sum(e=>e.Length)<=128*1024*1024,"ملف الحسابات كبير جداً.");
        using var book=new XLWorkbook(path);
        var sheet=book.Worksheets.First();
        var headers=sheet.FirstRowUsed()?.CellsUsed().ToArray()??[];
        int Find(params string[] choices)=>headers.FirstOrDefault(c=>choices.Any(n=>Norm(n)==Norm(c.GetString().Trim())))?.Address.ColumnNumber??0;
        int entity=Find("الجهة المستفيدة","الجهة","اسم المستفيد","Entity"),branch=Find("المصرف والفرع","الفرع","Branch"),iban=Find("IBAN","الايبان"),swift=Find("SWIFT","BIC"),local=Find("الحساب المحلي","Local");
        if(entity==0){
            foreach(var row in sheet.RowsUsed().Take(15)){
                headers=row.CellsUsed().ToArray();
                entity=Find("الجهة المستفيدة","الجهة","اسم المستفيد","Entity");
                if(entity==0)continue;
                branch=Find("المصرف والفرع","الفرع","Branch");iban=Find("IBAN","الايبان");swift=Find("SWIFT","BIC");local=Find("الحساب المحلي","Local");break;
            }
        }
        Check(entity>0 && (iban>0 || local>0),"راجع عناوين الجهة والآيبان والحساب المحلي.");
        List<A.ExecutionAccount> values=[];
        foreach(var row in sheet.RowsUsed().Where(r=>r.RowNumber()>headers.First().Address.RowNumber)){
            string V(int col)=>col==0?"":row.Cell(col).GetFormattedString(CultureInfo.InvariantCulture).Trim();
            if(V(entity)=="" && V(iban)=="" && V(local)=="")continue;
            try { values.Add(AccountDirectory.Account(V(entity),V(branch),V(iban),V(swift),V(local))); }
            catch(InvalidDataException e){throw new InvalidDataException($"الصف {row.RowNumber()} · {e.Message}",e);}
        }
        Check(values.Count>0 && values.DistinctBy(a=>Norm(a.Entity)).Count()==values.Count,"ملف الحسابات فارغ أو يحتوي جهات مكررة.");
        return values;
    }
    public static Page Finance(Store store,string dir,string month,Func<string,string> get){
        string op=get("op"),id=get("id"),key=get("key");
        if(op is "mergeAgency" or "mergeReference"){
            Merge(store,get("person"),get("agency"),new Change(get("reference"),get("target"),op=="mergeAgency",month),true);
            return Saved(store,dir,op=="mergeAgency"?"توحيد جهة التنفيذ":"توحيد رقم الإضبارة");
        }
        if(new[]{"bank","trust","audit","tax","leave"}.Any(prefix=>op.StartsWith(prefix,StringComparison.Ordinal)))return new LedgerDesk(store,dir,month,get).Open();
        if(op=="refunds")return RefundRegister(store);
        // These forms use the directory and settings, never monthly salary rows.
        // An original must never fall through to live transfer preparation.
        if(op=="original"){
            var current=store.SavedApprovals().SingleOrDefault(r=>r.Period==Arabic.Period(month)&&r.CancelledAt==null);
            if(current==null || current.Id.ToString()!=id || !int.TryParse(key,out var index) ||
               index<0 || index>=current.Files.Length)
                throw new InvalidDataException("تعذّر العثور على الملف المعتمد لهذا الشهر. أعد فتح الدفعة الشاملة.");
            var file=current.Files[index];
            var ext=file.Ext.ToLowerInvariant();
            Check(ext is "csv" or "pdf","صيغة الملف المعتمد غير مدعومة.");
            return FilePage(dir,file.Title,ext,ext=="csv"?A.TransferPreparation.CheckSavedCsv(file.Data):file.Data);
        }
        bool metadataOnly=op is "csvReport" or "zeroReport" or "zero" or "zeroEdit" or "saveZero"
            or "accounts" or "account" or "reviewAccount" or "saveAccount" or "payer" or "savePayer" or "exportAccounts"
            or "refundLetter" or "refundTemplateSave" or "refundOpen" or "refundList" or "refundCsv"
            or "refundBundle" or "refundNew" or "refundMeta" or "refundSave" or "refundRemove" or "refundFinal";
        var s=store.Active==null?null:metadataOnly ? store.BookSnapshot():store.Snapshot(month);
        if(op=="foodSave"){
            if(s==null)throw new InvalidDataException("افتح نسخة محفوظة أولاً.");
            var groups=A.FoodContractReport.RowsForMonth(s,month);
            var notes=FoodContractNotes.Read(s);
            var edits=System.Text.Json.JsonSerializer.Deserialize<Dictionary<string,string>>(get("notes"));
            if(groups.Count==0 || edits==null || edits.Count!=groups.Count ||
               !int.TryParse(get("size"),out var size) || size<A.FoodContractReport.MinimumLeaveSize || size>A.FoodContractReport.MaximumLeaveSize)
                throw new InvalidDataException("راجع الملاحظات وحجم الخط.");
            void Update(string field,string? value,string original){
                if(value==null)throw new InvalidDataException("تغيّرت فئات الكشف. أعد فتحه.");
                if(value==original)notes.Remove(field);else notes[field]=value;
            }
            foreach(var row in groups){
                var field=FoodContractNotes.Field(month,row);
                Update(field,edits.GetValueOrDefault(field),row.PayrollNotes);
            }
            var item=groups[0].Item;
            Update(FoodContractNotes.LeaveField(month,item),System.Text.Json.JsonSerializer.Deserialize<string>(get("footer")),A.FoodContractReport.DefaultLeaveNote);
            Update(FoodContractNotes.LeaveSizeField(month,item),size.ToString(),A.FoodContractReport.DefaultLeaveSize.ToString());
            store.SaveFoodContractNotes(s,notes);
            return Saved(store,dir,"ملاحظات عراق الجوال · "+month);
        }
        var accounts=s?.Accounts.ToList()??[];
        var payer=s==null?("",""):A.TransferPreparation.Payer(s);
        var page=new Page();
        string path=Path.Combine(dir,"input.xlsx");
        string header=s==null?A.ReportSheet.DefaultHeader:A.ReportSheet.HeaderFor(s);
        void FieldOf(string k,string label,string? value=null,string[]? options=null)=>page.Fields.Add(new Field(k,label,value??"",options));
        void Payer(string? who=null,string? iban=null){FieldOf("payer","الجهة الدافعة",who??payer.Item1);FieldOf("account","آيبان الدافع",iban??payer.Item2);}
        void Action(string title,string cmd,string item="",string arg="",string mode="")=>page.Actions.Add(new Cmd(title,cmd,item,arg,mode));
        string acct=A.TransferPreparation.NormalizeAccount(get("account"));
        if(op=="accounts"){
            page.Title="دليل حسابات IBAN";page.Info=accounts.Count+" حساب";
            Action("حساب جديد","account");Action("استيراد Excel","importAccounts","","","pick");
            if(accounts.Count>0)Action("تصدير Excel","exportAccounts");
            if(s!=null)Action("حساب الدافع","payer");
            Action("تصفير حساب","zero");
            foreach(var a in accounts.OrderBy(a=>a.Entity))page.Rows.Add(new Item(a.Entity,a.Branch+" · "+a.Swift+" · "+a.LocalAccount,a.Iban,new Cmd("تعديل","account",a.Entity)));
            return page;
        }
        if(op=="exportAccounts"){
            var ordered=accounts.OrderBy(a=>a.Entity).ToArray();
            var filter=get("visibleRows");
            if(filter!=""){
                var indices=JsonSerializer.Deserialize<int[]>(filter)??[];
                Check(indices.Length>0 && indices.Distinct().Count()==indices.Length && indices.All(i=>i>=0 && i<ordered.Length),"لا توجد نتائج مطابقة للتصدير.");
                ordered=indices.Select(i=>ordered[i]).ToArray();
            }
            return FilePage(dir,"دليل الحسابات","xlsx",AccountDirectory.Excel(ordered,header));
        }
        if(op is "importAccounts" or "saveAccounts"){
            var incoming=ReadAccounts(path);
            var existing=accounts.ToDictionary(a=>Norm(a.Entity));
            // A partial directory sheet must not erase fields omitted from its columns.
            incoming=incoming.Select(a=>existing.TryGetValue(Norm(a.Entity),out var previous)
                ? AccountDirectory.Account(a.Entity,a.Branch.Length==0?previous.Branch:a.Branch,a.Iban.Length==0?previous.Iban:a.Iban,
                    a.Swift.Length==0?previous.Swift:a.Swift,a.LocalAccount??previous.LocalAccount??"")
                : a).ToList();
            var added=incoming.Where(a=>!existing.ContainsKey(Norm(a.Entity))).ToList();
            var updates=incoming.Where(a=>existing.TryGetValue(Norm(a.Entity),out var old) && old!=a).ToList();
            Check(added.Count+updates.Count>0,"الحسابات مطابقة للدليل ولا توجد تغييرات.");
            if(op=="saveAccounts"){
                foreach(var next in updates)
                    store.SaveDirectoryAccount(store.Snapshot(),existing[Norm(next.Entity)],next);
                if(added.Count>0)store.ImportDirectory(store.Active==null?null:store.Snapshot(),added);
                return Saved(store,dir,"تم استيراد الحسابات وتحديث الروابط");
            }
            page.Title="مراجعة الحسابات";page.Info=added.Count+" جديد · "+updates.Count+" تحديث";
            foreach(var a in added)page.Rows.Add(new Item(a.Entity,a.Branch+" · "+a.Swift,a.Iban));
            foreach(var a in updates){
                var effects=store.SaveDirectoryAccount(s,existing[Norm(a.Entity)],a,true);
                page.Rows.Add(new Item(a.Entity,string.Join("\n",effects),""));
            }
            if(updates.Count>0)page.Warnings.Add("راجع الحسابات والكتب المتأثرة. تبقى الملفات المعتمدة كما هي وأعد تصدير الملفات غير المعتمدة.");
            Action("تأكيد تحديث الدليل والروابط","saveAccounts","","","write");return page;
        }
        if(op is "account" or "reviewAccount" or "saveAccount"){
            var old=id==""?null:accounts.Single(a=>a.Entity==id);
            if(op!="account"){
                var next=op=="saveAccount" && old!=null
                    ? JsonSerializer.Deserialize<A.ExecutionAccount>(key)??throw new InvalidDataException("أعد فتح معاينة الحساب.")
                    : AccountDirectory.Account(get("entity"),get("branch"),get("iban"),get("swift"),get("local"));
                if(op=="reviewAccount"){
                    Check(old!=null && old!=next,"لم تتغير بيانات الحساب.");
                    page.Title="مراجعة حساب "+next.Entity;
                    var effects=store.SaveDirectoryAccount(s,old,next,true);
                    page.Info=string.Join("\n",effects.Take(2));
                    page.Warnings.Add("تبقى الملفات المعتمدة كما هي. أعد تصدير الملفات غير المعتمدة بعد التعديل.");
                    foreach(var effect in effects.Skip(2))page.Rows.Add(new Item(effect,"",""));
                    Action("تأكيد تحديث الحساب والروابط","saveAccount",id,JsonSerializer.Serialize(next),"write");
                    return page;
                }
                store.SaveDirectoryAccount(s,old,next);
                return Saved(store,dir,"حُفظ حساب "+next.Entity);
            }
            page.Title=old==null?"إضافة حساب":"تعديل الحساب";
            FieldOf("entity","اسم الجهة",old?.Entity);FieldOf("branch","المصرف والفرع",old?.Branch);FieldOf("iban","IBAN",old?.Iban);
            FieldOf("swift","SWIFT",old?.Swift);FieldOf("local","الحساب المحلي",old?.LocalAccount);
            if(old==null)Action("حفظ الحساب","saveAccount",id,"","write");
            else Action("مراجعة التغييرات","reviewAccount",id);
            return page;
        }
        if(op=="payer"){page.Title="حساب الدافع";Payer();Action("حفظ","savePayer","","","write");return page;}
        if(op=="savePayer"){
            Check(s!=null && get("payer").Length>0 && A.TransferPreparation.ValidIban(acct),"راجع اسم الجهة الدافعة والآيبان.");
            store.SaveAccounts(s!,get("payer"),acct,accounts);return Saved(store,dir,"حُفظ حساب الدافع");
        }
        if(op is "zero" or "zeroEdit" or "saveZero" or "zeroReport"){
            var form=AccountZeroForm.Open(s,month);
            if(op=="zeroReport")return SheetPage(dir,form.Title,form.Report());
            if(op=="zero"){
                page.Title="تصفير حساب";page.Info=form.Title+" · "+form.Month;Action("معاينة وتصدير","zeroReport");
                for(int i=0;i<form.Accounts.Count;i++){
                    var row=form.Accounts[i];
                    page.Rows.Add(new Item(row[2],row[3]+" · "+row[4],row[10],new Cmd("تحرير","zeroEdit",i.ToString())));
                }
                return page;
            }
            int idx=int.Parse(id);
            if(op=="saveZero"){
                form.Accounts[idx]=AccountZeroForm.Fields.Select((_,i)=>get("v"+i)).ToArray();
                store.SaveAccountZero(s,form with{Title=get("title"),Month=get("period")});return Saved(store,dir,"حُفظ نموذج التصفير");
            }
            page.Title="تعديل نموذج التصفير";FieldOf("title","عنوان الكشف",form.Title);FieldOf("period","الشهر",form.Month);
            for(int i=0;i<AccountZeroForm.Fields.Length;i++)FieldOf("v"+i,AccountZeroForm.Fields[i],form.Accounts[idx][i]);
            Action("حفظ","saveZero",id,"","write");return page;
        }
        if(op=="csv" || op.StartsWith("csv")){
            var batches=BankCsvLibrary.Read(s?.SettingsPlists.GetValueOrDefault(BankCsvLibrary.Key)).Batches;
            if(op=="csv"){
                page.Title="حوالات CSV";page.Info="استورد Excel بأعمدة المستفيد والمبلغ والمصرف والسويفت والآيبان.";
                Action("استيراد Excel","csvOpen","","","pick");
                foreach(var b in batches)page.Rows.Add(new Item(b.Name,b.Filename+" · "+b.Rows.Count+" حوالة",Money(b.Rows.Sum(r=>(decimal)r.Amount)),new Cmd("فتح","csvOpen",b.Id.ToString()),new Cmd("حذف","csvDelete",b.Id.ToString(),b.Name,"delete")));
                return page;
            }
            var prior=id==""?null:batches.Single(b=>b.Id.ToString()==id);
            var rows=(prior?.Rows??A.BankCsvWorkbook.Read(path)).ToList();
            for(int i=0;i<rows.Count;i++){
                string prefix="edit"+i+".";
                if(get(prefix+"change")!="1"&&!(op=="csvApply"&&key==i.ToString()))continue;
                var amount=A.PayrollSpreadsheet.ParseMoney(get(prefix+"amount"));
                if(amount is null or <=0 or >999999999999999 || decimal.Truncate(amount.Value)!=amount.Value)
                    throw new InvalidDataException("أدخل المبلغ بالدينار كعدد صحيح موجب.");
                var changed=new A.BankCsvPayment(get(prefix+"name"),(long)amount.Value,get(prefix+"bank"),get(prefix+"bic").ToUpperInvariant(),A.TransferPreparation.NormalizeAccount(get(prefix+"iban")));
                changed.ValidateForTransfer();
                rows[i]=changed;
            }
            if(op=="csvRow"){
                var row=rows[int.Parse(key)];
                string prefix="edit"+key+".";
                page.Title="تعديل الحوالة";page.Info="يُطبّق التعديل على المعاينة إلى أن تحفظ الدفعة.";
                FieldOf(prefix+"name","المستفيد",row.Beneficiary);
                FieldOf(prefix+"amount","المبلغ",row.Amount.ToString());
                FieldOf(prefix+"iban","IBAN",row.Iban);
                FieldOf(prefix+"bank","المصرف",row.Bank);
                FieldOf(prefix+"bic","SWIFT",row.Bic);
                Action("تطبيق على الدفعة","csvApply",id,key);return page;
            }
            var title=prior?.Name??Path.GetFileNameWithoutExtension(get("filename"));
            string filename=prior?.Filename??get("filename");
            var duplicates=rows.GroupBy(r=>(r.Iban,r.Amount)).Where(g=>g.Count()>1).ToArray();
            if(op is "csvOpen" or "csvApply"){
                page.Title="مراجعة الحوالات";page.Info=rows.Count+" حوالة · "+Money(rows.Sum(r=>(decimal)r.Amount))+" دينار";
                FieldOf("batch","اسم الدفعة",title);Payer(prior?.Payer,prior?.Account);FieldOf("info","تفاصيل الحوالة",prior?.Information??title);
                if(duplicates.Length>0)page.Warnings.Add("تكرار الآيبان والمبلغ في "+duplicates.Length+" مجموعة. راجع الحوالات قبل الحفظ والتصدير.");
                var previous=batches.Where(b=>b.Id!=prior?.Id).SelectMany(b=>b.Rows).Select(r=>(r.Iban,r.Amount)).ToHashSet();
                var repeats=rows.Count(r=>previous.Contains((r.Iban,r.Amount)));
                if(repeats>0)page.Warnings.Add("عدد الحوالات المطابقة في الآيبان والمبلغ لدفعات محفوظة أخرى "+repeats+". تحقّق من عدم تكرار الصرف.");
                var duplicated=duplicates.Select(g=>g.Key).ToHashSet();
                Action("حفظ الدفعة","csvSave",id,"","write");Action("كشف الدفعة","csvReport",id);Action("تصدير كل المصارف","csvExport",id);
                foreach(var group in rows.GroupBy(r=>r.BankCode))page.Rows.Add(new Item(group.Key,group.Count()+" حوالة",Money(group.Sum(r=>(decimal)r.Amount)),new Cmd("تصدير CSV","csvExport",id,group.Key)));
                foreach(var (r,index) in rows.Select((r,i)=>(r,i)))page.Rows.Add(new Item(r.Beneficiary,(duplicated.Contains((r.Iban,r.Amount))||previous.Contains((r.Iban,r.Amount))?"مكرر محتمل · ":"")+r.Bank+" · "+r.Iban+" · "+r.Bic,Money(r.Amount),new Cmd("تعديل","csvRow",id,index.ToString())));
                return page;
            }
            if(op=="csvReport")return SheetPage(dir,get("batch"),BankCsvLibrary.PaymentReport(rows,header,get("batch")));
            if(op=="csvExport")return BundlePage(dir,get("batch"),A.BankCsvWorkbook.Files(rows.Where(r=>key==""||r.BankCode==key).ToArray(),get("payer"),acct,get("info"),A.BankReconciliation.BaghdadDay(DateTimeOffset.UtcNow)));
            Check(op is "csvSave" or "csvDelete");
            var guid=prior?.Id??Guid.NewGuid();
            if(op=="csvSave")Check(!batches.Any(b=>b.Id!=guid && Norm(b.Name)==Norm(get("batch"))),"اسم الدفعة مستخدم. اختر اسماً آخر.");
            store.SaveCsvBatch(s,guid,op=="csvDelete"?null:new(guid,get("batch"),filename,get("payer"),acct,get("info"),rows));
            return Saved(store,dir,op=="csvDelete"?"حُذفت الدفعة":"حُفظت دفعة الحوالات");
        }
        if(s==null)throw new InvalidDataException("افتح نسخة الرواتب أولاً.");
        return op.StartsWith("refund")?Recovery(store,s,dir,month,get):Payments(store,s,dir,month,get);
    }
}
