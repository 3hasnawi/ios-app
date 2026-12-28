using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using AnbarPayroll;
using A=SalaryDesktop.Core;

Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
CultureInfo.CurrentCulture=CultureInfo.InvariantCulture;
var dir=Path.GetFullPath(args.Single());
using var workspaceLease=WorkspaceLease.Acquire(dir);
string FileAt(string path)=>Path.Combine(dir,path);
void Finish(object value)=>File.WriteAllBytes(FileAt("result.json"),JsonSerializer.SerializeToUtf8Bytes(value));
bool deleting=false;
try {
    var request=JsonNode.Parse(File.ReadAllBytes(FileAt("request.json")))!;
    string Get(string key)=>request[key]?.GetValue<string>()?.Trim()??"";
    var operation=Get("operation");var label=Get("month");
    if(operation=="letterLayout" && Get("action")=="preview"){
        // Manual layouts do not require any archive, even on first use.
        Finish(MacLetters.Run(store:new Store(FileAt("scratch")),request:request,dir:dir,month:label));
        return 0;
    }
    if(operation=="profile"&&!File.Exists(FileAt("report-session"))){
        var result=Store.Profile(FileAt("base.zip"),Get("name"));
        File.WriteAllBytes(FileAt("result.json"),JsonSerializer.SerializeToUtf8Bytes(result,new JsonSerializerOptions{PropertyNamingPolicy=JsonNamingPolicy.CamelCase}));
        return 0;
    }
    if(operation=="inspectMonth"){
        var sourceFile=Directory.GetFiles(dir,"input.*").Single();
        var ext=Path.GetExtension(sourceFile);
        string kind;
        if(ext==".zip")kind="references";
        else if(ext is ".mdb" or ".accdb")kind="staff";
        else{
            using var stream=File.OpenRead(sourceFile);
            kind=ImportWorkbook.Inspect(stream).Kind switch{
                ImportData.Staff=>"staff",ImportData.Trust=>"trust",
                ImportData.Salaries=>"salary",ImportData.Deductions=>"deduction",
                (ImportData.Salaries|ImportData.Deductions)=>"both",
                _=>throw new InvalidDataException("تعذّر تحديد محتوى الملف.")
            };
        }
        var (period,source)=kind is "salary" or "deduction" or "both" ? ImportPeriod.Read(sourceFile,Get("filename")):(0,"");
        Finish(new{kind,period,source});return 0;
    }
    var store=new Store(FileAt("scratch"));
    if(File.Exists(FileAt("report-session"))){
        // The parent owns a private directory tied to one verified backup revision.
        // Each command is serialized and has a single completion byte on stdout.
        using var input=Console.OpenStandardInput();
        using var output=Console.OpenStandardOutput();
        var trust=new MacLetters.TrustReader(store);
        var ready=false;
        while(input.ReadByte()>=0){
            try{
                if (!ready) {
                    var staged = FileAt("base.zip");
                    ReportIndex.Open(store, staged);
                    ready = true;
                    // A cold import copies the private input, a cache hit moves it.
                    // The worker now reads only the imported store.
                    if (workspaceLease != null) {
                        try { File.Delete(staged); }
                        catch (IOException) { }
                        catch (UnauthorizedAccessException) { }
                    }
                }
                request=JsonNode.Parse(File.ReadAllBytes(FileAt("request.json")))!;
                var action=Get("action");
                var op=Get("op");
                if(Get("operation")=="profile")
                    File.WriteAllBytes(FileAt("result.json"),JsonSerializer.SerializeToUtf8Bytes(Store.Profile(store.Archive,Get("name")),new JsonSerializerOptions(JsonSerializerDefaults.Web)));
                else if(Get("operation")=="contractDesk" && action is "read" or "preview" or "bankRead")
                    Finish(MacContracts.Run(store,dir,Get("month"),Get));
                else if(Get("operation")=="finance" && ReadOnlyFinance(op,Get("key"))){
                    var page=MacLetters.TrustReader.Handles(op) ? trust.Read(dir,Get("month"),Get) : MacLetters.Finance(store,dir,Get("month"),Get);
                    File.WriteAllBytes(FileAt("result.json"),JsonSerializer.SerializeToUtf8Bytes(page,new JsonSerializerOptions(JsonSerializerDefaults.Web)));
                }
                else if(Get("operation")=="report")
                    Finish(WindowsReports.Make(store,dir,Get("kind"),Get("month"),Get("name"),Get("compare"),Get("entity"),Get("mode")));
                else Finish(new {ready});
            }catch(Exception ex){
                var error=(ex is InvalidDataException or InvalidOperationException) && ex.Message.Any(c=>c>='ء'&&c<='ي')?ex.Message:"تعذّر إعداد الكشف. راجع بيانات الشهر.";
                Finish(new {error});
            }
            output.WriteByte(1);output.Flush();
            if(!ready)break;
        }
        return 0;
    }
    var financeCopy=operation=="finance" && Get("op") is ("trustPaySave" or "trustSave" or "refundTemplateSave" or "bankSettingsSave" or
        "transfers" or "review" or "original" or "differences" or "approve" or "cancelApproval" or
        "bank" or "bankOpen" or "bankMove" or "bankPeriod" or "bankReview" or "bankPeriodSave" or "bankMoveSave" or "bankConfirm" or "bankUnlock" or "bankPost") && Get("bookDigest").Length==64;
    if(financeCopy || (operation is "letters" or "archiveBook" && Get("bookDigest").Length==64))
        store.OpenBookCopy(FileAt("base.zip"),Get("bookDigest"));
    if(operation=="letters"){
        if(store.Active==null)store.Import(FileAt("base.zip"));
        var reply=MacLetters.Run(store,request,dir,label);
        File.WriteAllBytes(FileAt("result.json"),JsonSerializer.SerializeToUtf8Bytes(reply,A.LetterTemplate.Json));
        return 0;
    }
    if(!financeCopy && (operation!="contractDesk" || store.Active==null) && File.Exists(FileAt("base.zip")))store.Import(FileAt("base.zip"));
    if(operation=="archiveBook"){
        var source=store.BookSnapshot();
        var action=Get("action");
        var data=File.Exists(FileAt("input.pdf"))?File.ReadAllBytes(FileAt("input.pdf")):null;
        if(action=="create"&&data!=null)
            store.ArchivePdf(source,Get("title"),label,Get("entity"),data,number:Get("number"));
        else if(action=="edit")
            store.EditBook(store.Active!,Guid.Parse(Get("id")),Get("title"),label,Get("entity"),Get("number"),data);
        else if(action=="delete")store.DeleteArchiveBook(source,Guid.Parse(Get("id")));
        else throw new InvalidDataException("اختر ملف الكتاب.");
        store.ExportBookCopy(FileAt("backup.zip"));
        Finish(new{change="تحديث الأرشيف"});return 0;
    }
    if(operation=="finance"){
        var screen=MacLetters.Finance(store,dir,label,Get);
        File.WriteAllBytes(FileAt("result.json"),JsonSerializer.SerializeToUtf8Bytes(screen,new JsonSerializerOptions(JsonSerializerDefaults.Web)));
        return 0;
    }
    if(operation=="contractDesk"){Finish(MacContracts.Run(store,dir,label,Get));return 0;}
    if(operation=="report"){Finish(WindowsReports.Make(store,dir,Get("kind"),label,Get("name"),Get("compare"),Get("entity")));return 0;}
    var before=store.Active==null?null:store.Snapshot();
    var oldMonths=before?.Months??[];
    var change="";var staff=false;var impact="";
    var independent=false;
    void ApplyInput(string file,string filename,string selectedPart,string periodLabel){
        change="";impact="";staff=false;independent=false;
        var access=Path.GetExtension(file) is ".mdb" or ".accdb";
        ImportWorkbook info;
        if(Path.GetExtension(file)==".zip"){
            if(new FileInfo(file).Length>10_000_000)throw new InvalidDataException("حزمة المراجع كبيرة جداً.");
            var bytes=File.ReadAllBytes(file);
            var count=A.LetterReferencePack.ReadArchive(bytes).Count;
            store.ImportReferences(bytes,store.Active);
            independent=true;
            change="مراجع الكتب · "+count+" نموذج";
            impact="تستبدل الحزمة مراجع الكتب المحفوظة فقط وتبقى بيانات الأشهر كما هي.";
        }else{
        if(access)info=new(ImportData.Staff,StaffAccess.Read(file));
        else {using var fs=File.OpenRead(file);info=ImportWorkbook.Inspect(fs);}
        if(info.Kind==ImportData.Staff){
            if(!access && selectedPart is "salary" or "deduction")throw new InvalidDataException("هذا ملف ملاك. اختر التعرّف التلقائي لاستيراده.");
            staff=true;
            store.ImportStaff(info.Members,filename,store.Active,new FileInfo(file).Length);
            change="استبدال الملاك · "+info.Members.Count+" سجل";
        }else if(info.Kind==ImportData.Trust){
            if(selectedPart is "salary" or "deduction")throw new InvalidDataException("الملف يحتوي على أمانات الرواتب.");
            var incoming=A.SalaryTrustSpreadsheet.Read(file);
            store.ImportTrust(incoming,store.Active);
            independent=true;
            change="أمانات الرواتب · "+incoming.Entries.Count+" قيد";
            impact="مجموع الملف "+Arabic.Money(incoming.Entries.Sum(e=>(decimal)e.Amount))+" دينار. يُستبدل سجل Excel مع الاحتفاظ بالقيود المحلية والدفعات وفق قواعد الاستيراد.";
        }else{
            var part=selectedPart switch {"salary"=>ImportData.Salaries,"deduction"=>ImportData.Deductions,_=>info.Kind};
            if((info.Kind&part)!=part)throw new InvalidDataException("لا يتضمّن الملف القسم المحدد.");
            if(Arabic.Period(periodLabel)==0)throw new InvalidDataException("اختر شهر البيانات وسنته.");
            impact=part switch{
                ImportData.Salaries=>"تُستبدل رواتب الشهر وتبقى استقطاعاته محفوظة.",
                ImportData.Deductions=>"تُستبدل استقطاعات الشهر وتبقى رواتبه محفوظة.",
                _=>"تُستبدل رواتب الشهر واستقطاعاته."
            };
            var preview=store.PreviewExcel(file,periodLabel,part);
            if(operation=="importBatch" && ((part.HasFlag(ImportData.Salaries)&&preview.Employees.Count==0) ||
                (part.HasFlag(ImportData.Deductions)&&preview.Deductions.Count==0)))
                throw new InvalidDataException("لم يُعثر على سجلات لأحد الأقسام المختارة.");
            store.ApplyExcel(preview,store.Active);
            change=preview.Employees.Count>0?(preview.Deductions.Count>0?"رواتب واستقطاعات":"رواتب فقط"):"استقطاعات فقط";
        }
        }
    }
    if(operation=="importBatch"){
        // The working store lives in this request's scratch directory. Only a
        // completed batch returns an archive for explicit installation by Swift.
        var items=request["items"]!.AsArray();
        if(items.Count==0)throw new InvalidDataException("اختر ملفاً للاستيراد.");
        var used=new HashSet<(string,int)>();
        var summaries=new List<object>();
        foreach(var (item,index) in items.Select((node,i)=>(node!,i))){
            string Field(string key)=>item[key]?.GetValue<string>()??"";
            string filename=Field("filename"),part=Field("part"),month=Field("month");
            try{
                bool monthly=part is "both" or "salary" or "deduction";
                int period=monthly?Arabic.Period(month):0;
                if(!monthly && part is not ("staff" or "trust" or "references"))throw new InvalidDataException("نوع الملف غير مدعوم.");
                string[] parts=part=="both"?["salary","deduction"]:[part];
                foreach(var section in parts)
                    if(!used.Add((section,period)))throw new InvalidDataException("تكرّر القسم للفترة نفسها.");
                string file=Directory.GetFiles(dir,$"batch-{index}.*").Single();
                ApplyInput(file,filename,part,month);
                if((monthly && (staff||independent)) || (part=="staff" && !staff))
                    throw new InvalidDataException("تغيّر نوع البيانات. أعد اختيار الملف.");
                summaries.Add(new {change,impact});
            }catch(Exception ex)when(ex is InvalidDataException or InvalidOperationException){
                throw new InvalidDataException($"«{filename}» · {ex.Message}",ex);
            }
        }
        var finalMonths=store.Snapshot().Months;
        bool Retained(int period)=>finalMonths.Any(x=>Arabic.Period(x.Name)==period && x.EmployeeCount>0);
        if(used.Any(x=>x.Item1=="salary" && !Retained(x.Item2)))
            throw new InvalidDataException("تحتوي الدفعة على رواتب خارج آخر ١٢ شهراً. راجع الفترات قبل الاعتماد.");
        var removed=oldMonths.Where(m=>m.EmployeeCount>0 && !Retained(Arabic.Period(m.Name))).Select(m=>m.Name).ToArray();
        File.Copy(store.Archive,FileAt("backup.zip"));
        Finish(new {summaries,dropped=removed});
        return 0;
    }
    if(operation=="import"){
        ApplyInput(Directory.GetFiles(dir,"input.*").Single(),Get("filename"),Get("part"),label);
    }else if(operation=="create"){
        if(Arabic.Period(label)==0)throw new InvalidDataException("اختر الشهر والسنة.");
        store.CreatePeriod(label);change="إضافة شهر فارغ";
    }else if(operation=="remove"){
        deleting=true;store.DeletePeriod(label);change="حذف رواتب الشهر واستقطاعاته دون حذف مستندات الأرشيف";
    }else if(operation=="edit"){
        var snap=store.Snapshot(label);
        var index=request["index"]!.GetValue<int>();
        var name=Get("name");var rank=Get("rank");var place=Get("place");
        var amount=A.PayrollSpreadsheet.ParseMoney(Get("amount"));
        if(name.Length==0||amount==null)throw new InvalidDataException("راجع الاسم والمبلغ. يجب أن يكون المبلغ رقماً غير سالب.");
        if(Get("part")=="salary"){
            var list=snap.Employees.ToArray();var row=list[index];
            if(row.Name!=Get("original").Trim() && row.Name.Trim()!=Get("original"))throw new InvalidDataException("تغيّر السجل المحدد.");
            byte[]? raw=row.RawColumns;
            if(raw!=null&&raw.Length>0){
                var obj=JsonNode.Parse(raw)!;
                var headers=obj["headers"]!.AsArray().Select(n=>A.PayrollAnalysis.Normalize(n!.GetValue<string>())).ToArray();
                var values=obj["values"]!.AsArray();
                var (n,net,_)=A.PayrollSpreadsheet.MonthlyColumns(headers);
                void Put(int i,string val){if(i<0||i>=values.Count)throw new InvalidDataException("تعذّرت مطابقة عمود في الملف الأصلي. استورد الشهر من ملف مصحح.");values[i]=val;}
                int Find(params string[] keys)=>Array.FindIndex(headers,h=>keys.Select(A.PayrollAnalysis.Normalize).Contains(h));
                if(row.Name!=name)Put(n,name);
                if(row.Net!=amount)Put(net,amount.Value.ToString(CultureInfo.InvariantCulture));
                if(row.Rank!=rank)Put(Find("الرتبة","الرتبه","rank"),rank);
                if(row.Workplace!=place)Put(Find("محل العمل","مكان العمل","جهة العمل","NO_markaz","المركز","القسم","الوحدة","الدائرة","اسم المديرية","workplace"),place);
                raw=JsonSerializer.SerializeToUtf8Bytes(obj);
            }
            list[index]=row with{Name=name,Rank=rank,Workplace=place,Net=amount,RawColumns=raw};
            store.ApplyExcel(new(label,list,[],[]),store.Active);
            change="تعديل راتب · "+name;
        }else{
            var list=snap.Deductions.ToArray();var row=list[index];
            if(row.Amount==null || row.Note.StartsWith("⟦حالة الاستقطاع:"))throw new InvalidDataException("هذا قيد حالة استقطاع. غيّر الحالة في ملف المصدر وأعد استيراد الاستقطاعات.");
            if(row.Name.Trim()!=Get("original")||place.Length==0||amount<=0)throw new InvalidDataException("راجع جهة التنفيذ ومبلغ الاستقطاع.");
            list[index]=row with{Name=name,Rank=rank,Title=place,Amount=amount,Note=Get("note")};
            store.ApplyExcel(new(label,[],list,[]),store.Active);
            change="تعديل استقطاع · "+name;
        }
    }else throw new InvalidDataException();
    var after=store.Snapshot();
    var dropped=oldMonths.Where(m=>m.EmployeeCount>0 && after.Months.Any(x=>x.Name==m.Name&&x.EmployeeCount==0)).Select(m=>m.Name).ToArray();
    var target=staff||independent?"":after.Months.FirstOrDefault(m=>m.Name==label||Arabic.Period(m.Name)==Arabic.Period(label))?.Name??label;
    File.Copy(store.Archive,FileAt("backup.zip"));
    Finish(new {change,month=target,staff,dropped,impact});
}catch(Exception ex){
    var error=(ex is InvalidDataException or InvalidOperationException) && ex.Message.Any(c=>c>='ء'&&c<='ي')?ex.Message:"تعذّرت معالجة الملف. راجع الصيغة والعناوين وصحة السجلات ومساحة التخزين.";
    if(deleting && error=="النسخة فارغة.")error="سيترك الحذف نسخة فارغة لا يمكن استعادتها. أضف شهراً آخر قبل حذف هذا الشهر.";
    Finish(new {error});
    if(Environment.GetEnvironmentVariable("MAC_LEDGER_FIXTURES")=="1")Console.Error.WriteLine(ex);
    return 1;
}
return 0;

// Keep writes and user-supplied workbooks outside the shared report worker.
static bool ReadOnlyFinance(string op,string key)=>MacLetters.TrustReader.Handles(op) || op switch {
    "group"=>key=="",
    "book"=>key is "" or "pdf",
    "accounts" or "account" or "payer" or "csv" or "zero" or "zeroEdit" or "refunds" or "refundOpen" or
    "refundFind" or "differences" or "review" or "refundProfile" or "refundEdit" or "refundPerson" or "refundMeta" or "refundNew" or
    "transfers" or "deferred" or "choose" or "bank" or "bankSettings" or "bankOpen" or "leave" or "tax" or "audit" or
    "trustPreview" or "trustBooks" or "taxReport" or "auditReport" or "bankReport" or "zeroReport" or
    "csvReport" or "refundList" or "refundLetter" or "original"=>true,
    _=>false
};
