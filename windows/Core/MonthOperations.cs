using System.IO.Compression;
using System.Text.Json;
using System.Text.Json.Nodes;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;
public sealed partial class Store
{
    public void ImportTrust(A.SalaryTrustLedger incoming,string? revision){
        A.SalaryTrust.Validate(incoming);
        if(incoming.Version!=2||incoming.Entries.Count==0)throw new InvalidDataException("لا توجد أمانات للاستبدال.");
        // Preserve document links for the same employee and month when replacing Excel input.
        var snapshot=revision==null?null:Snapshot();
        var old=snapshot==null?A.SalaryTrust.Empty:A.SalaryTrust.ReadFromBackup(snapshot);
        var ledger=A.SalaryTrust.ReplaceSpreadsheet(incoming,old);
        A.SalaryTrust.ValidateBooks(ledger,snapshot?.Books??[]);
        Rewrite(revision,null,new Dictionary<string,byte[]>{{A.SalaryTrust.SettingsKey,A.SalaryTrust.Plist(ledger)}},m=>{m["contentVersion"]=11;m["salaryTrustEntries"]=ledger.Entries.Count;});
    }
    public int AddSavedTrustCash(A.BackupSnapshot source, string month) {
        var snapshot = Snapshot(month);
        if (snapshot.SourcePath != source.SourcePath) throw new IOException("تغيّرت النسخة. افتح الأمانات من جديد.");
        // Never reconstruct a saved transfer list from payroll outside a complete payroll import.
        return 0;
    }
    public void CancelTrustPayment(A.BackupSnapshot source,string id,string? movement,string reason)=>
        SaveTrustChanges(source,A.SalaryTrust.CancelPayment(A.SalaryTrust.ReadFromBackup(source),id,movement,reason));
    public void ResolveTrustName(A.BackupSnapshot source,string id,string? candidate)=>
        SaveTrustChanges(source,A.SalaryTrust.ResolveName(A.SalaryTrust.ReadFromBackup(source),id,candidate));
    public void AppendLocalTrust(A.BackupSnapshot source,A.SalaryTrustEntry item) {
        var ledger=A.SalaryTrust.ReadFromBackup(source);
        if(A.PersonProfiles.Key(item.Name).Length==0 || item.Amount<=0 || item.ReviewPending || item.LegacyPaid || item.Payments.Count!=0)
            throw new InvalidDataException("راجع الاسم ومبلغ الأمانة الجديدة.");
        if(ledger.Entries.Any(e=>A.SalaryTrust.Key(e)==A.SalaryTrust.Key(item)))
            throw new InvalidDataException("يوجد قيد لهذا المنتسب في الشهر نفسه.");
        var updated=ledger with{Entries=[..ledger.Entries,item with{LocallyManaged=true,AutomaticCash=false}]};
        A.SalaryTrust.Validate(updated);
        SaveTrustChanges(source,updated);
    }
    public void DeleteTrustEntry(A.BackupSnapshot source,string entryId) {
        var ledger=A.SalaryTrust.ReadFromBackup(source);
        if(!ledger.Entries.Any(e=>e.Id==entryId && A.SalaryTrust.CanDelete(e)))
            throw new InvalidDataException("لا يمكن حذف قيد له صرف أو كتاب مرتبط أو مراجعة اسم.");
        var remaining=ledger.Entries.Where(entry=>entry.Id!=entryId).ToArray();
        if(remaining.Length!=ledger.Entries.Count-1)throw new InvalidDataException("تغيّر القيد. أعد فتح الأمانات.");
        SaveTrustChanges(source,ledger with {Entries=remaining});
    }
    public void CorrectTrustMonth(A.BackupSnapshot source,string entryId,int month) {
        var ledger=A.SalaryTrust.ReadFromBackup(source);
        var prior=ledger.Entries.SingleOrDefault(e=>e.Id==entryId)
            ?? throw new InvalidDataException("لم يُعثر على قيد الأمانة. أعد فتح الأمانات.");
        if(!A.SalaryTrust.CorrectionMonths(ledger,prior).Contains(month))
            throw new InvalidDataException("اختر شهراً تاريخياً آخر من السنة نفسها لا يضم قيداً لهذا المنتسب.");
        var updated=ledger with {Entries=ledger.Entries.Select(e=>e.Id==entryId ? e with {Month=month} : e).ToArray()};
        // Rebuild the month in search and profile indexes together with the ledger.
        SaveTrustChanges(source,updated);
    }

    public void EditTrust(A.BackupSnapshot source,A.SalaryTrustEntry entry) {
        var old = A.SalaryTrust.ReadFromBackup(source);
        var prior=old.Entries.FirstOrDefault(e=>e.Id==entry.Id)??throw new InvalidDataException("أعد فتح القيد.");
        if(A.SalaryTrust.PendingName(prior) || prior.CashDetached!=entry.CashDetached || prior.CashUnifiedId!=entry.CashUnifiedId ||
            prior.CashDetached==true && (prior.Amount!=entry.Amount || prior.LegacyPaid!=entry.LegacyPaid || prior.Payments.Count!=entry.Payments.Count))
            throw new InvalidDataException("راجع القيد المعلّق قبل تعديل الصرف.");
        if(prior.Year!=entry.Year || prior.Month!=entry.Month || A.SalaryTrust.Key(prior)!=A.SalaryTrust.Key(entry) ||
            !prior.Payments.SequenceEqual(entry.Payments.Take(prior.Payments.Count)) ||
            (prior.LegacyPaid && (!entry.LegacyPaid || prior.Amount!=entry.Amount)) ||
            !(prior.BookIds??[]).SequenceEqual(entry.BookIds??[]) || prior.ImportedPaymentDate!=entry.ImportedPaymentDate)
            throw new InvalidDataException("لا يمكن تغيير شهر الاستحقاق أو حذف حركات الصرف أو بياناتها السابقة.");
        var ledger = old with { Entries = old.Entries.Select(e=>e.Id==entry.Id ? entry with {LocallyManaged=true,AutomaticCash=false} : e).ToArray() };
        // The people search row contains these fields. Rebuild it if any of them changed.
        bool sameSearchRow=prior.Name==entry.Name && prior.Year==entry.Year && prior.Month==entry.Month &&
            prior.Amount==entry.Amount && prior.ImportedStatus==entry.ImportedStatus && prior.ImportedPaymentDate==entry.ImportedPaymentDate;
        SaveTrustChanges(source,ledger,sameSearchRow ? A.PersonProfiles.Key(entry.Name) : null);
    }
    public void PayTrustMonths(A.BackupSnapshot source,string personKey,IReadOnlyDictionary<string,long> amounts) {
        var ledger=A.SalaryTrust.ReadFromBackup(source);
        var pending=amounts.ToDictionary(p=>p.Key,p=>p.Value,StringComparer.Ordinal);
        if(pending.Count==0)throw new InvalidDataException("أدخل مبلغ صرف.");
        var entries=ledger.Entries.ToArray();
        for(int i=0;i<entries.Length;i++){
            var entry=entries[i];
            if(!pending.Remove(entry.Id,out var value))continue;
            if(A.PersonProfiles.Key(entry.Name)!=personKey || entry.ReviewPending || value<=0 || value>A.SalaryTrust.Remaining(entry))
                throw new InvalidDataException("راجع مبالغ الصرف وأرصدة الأشهر.");
            var payment=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),value,"","","");
            entries[i]=entry with {Payments=entry.Payments.Append(payment).ToArray(),LocallyManaged=true};
        }
        if(pending.Count!=0)throw new InvalidDataException("تغيّرت القيود؛ أعد مراجعة الصرف.");
        SaveTrustChanges(source,ledger with {Entries=entries},personKey);
    }
    void SaveTrustChanges(A.BackupSnapshot source,A.SalaryTrustLedger ledger,string? changedPerson=null) {
        var revision=Path.GetDirectoryName(source.SourcePath);
        if(revision!=Active)throw new IOException("تغيّرت النسخة بعد فتح الشاشة.");
        A.SalaryTrust.ValidateBooks(ledger,source.Books);
        var encoded=A.SalaryTrust.Plist(ledger);
        // Older, segmented or newly created ledgers require the full settings writer.
        if(changedPerson==null || source.Version<15 || encoded.Length>64_000_000 ||
            !source.SettingsPlists.TryGetValue(A.SalaryTrust.SettingsKey,out var original) || original.Length>64_000_000 ||
            source.SettingsPlists.Keys.Any(DeviceKeys.Contains) || !StandaloneTrust(source)){
            Rewrite(revision,null,new Dictionary<string,byte[]>{{A.SalaryTrust.SettingsKey,encoded}});
            return;
        }
        Install(source.SourcePath,null,default,true,revision,changeSupportingFiles:path=>{
            PatchSupportingEntries(path,(zip,manifest,updates)=>{
                var saved=BackupReader.ReadTrust(zip,source.Version,null);
                if(saved==null || !saved.AsSpan().SequenceEqual(original) || (int?)manifest["salaryTrustEntries"]!=ledger.Entries.Count)
                    throw new InvalidDataException("تغيّرت بيانات الأمانات. أعد فتح الشاشة.");
                updates.Add(BackupReader.TrustFile,encoded);
            });
            using var staged=LocalArchive.Open(path);
            var written=BackupReader.ReadTrust(staged,source.Version,null);
            if(written==null || !written.AsSpan().SequenceEqual(encoded))
                throw new InvalidDataException("تعذّر التحقق من حفظ الأمانات.");
        },trustChange:(changedPerson,ledger));
    }
    static bool StandaloneTrust(A.BackupSnapshot source){
        if(source.Version!=BackupSettings.Version)return true;
        // v17 may store even a small ledger in parts, with an empty placeholder.
        using var zip=LocalArchive.Open(source.SourcePath);
        return zip.GetEntry(BackupReader.TrustFile) is {Length:>0};
    }
    public void ImportStaff(IReadOnlyList<A.StaffMember> members,string file,string? revision,long? sourceBytes=null){
        if(members.Count is 0 or >500000||members.Any(r=>string.IsNullOrWhiteSpace(r.Name)||r.Details==null))throw new InvalidDataException("راجع أسماء الملاك وتفاصيلهم.");
        var statuses=members.Where(m=>m.Status.Length>0).GroupBy(m=>m.Status).ToDictionary(g=>g.Key,g=>g.Count());
        var importedAt=new NSDate(DateTime.UtcNow);
        var measurement=new NSDictionary();
        if(sourceBytes is long length){
            measurement["importedAt"]=importedAt;
            measurement["bytes"]=new NSNumber(length);
        }
        var settings=new Dictionary<string,byte[]>{{"staffCount",Plist(new NSNumber(members.Count))},{"staffFileName",Plist(new NSString(Path.GetFileNameWithoutExtension(file)))},
            {"staffImportedAt",Plist(importedAt)},{"staffSourceMeasurement",Plist(measurement)},{"staffStatuses",Plist(new NSArray(statuses.OrderByDescending(p=>p.Value).ThenBy(p=>p.Key).Select(p=>(NSObject)new NSString(p.Key)).ToArray()))}};
        Rewrite(revision,null,settings,staff:members);
    }
    public void ImportReferences(byte[] bytes,string? revision){
        if(revision==null)throw new InvalidDataException("استورد الرواتب أو الملاك أو الأمانات أولاً لحفظ مراجع الكتب ضمن نسختها.");
        _=A.LetterReferencePack.ReadArchive(bytes);
        SaveUnindexedSettings(ReadSnapshot([],null,RevisionPath(revision)),new Dictionary<string,byte[]>{{"transferReferenceArchiveData",Plist(new NSData(bytes))}});
    }
    public string LinkIndividual(A.BackupSnapshot s,string id,A.TransferEntry entry,IReadOnlyList<A.TransferEntry> monthEntries,bool replace=false){
        if(id is not ("ramadi" or "housing" or "water" or "rafidain_anbar")||entry.Group!=A.TransferGroup.Anbar)throw new InvalidDataException("اختر جهة من الكتب المنفردة.");
        if(id!="rafidain_anbar" && entry.Account==null)
            throw new InvalidDataException("اختر «تعديل الحساب وربط الجهة» وحدّد حساب هذه الجهة أولاً، ثم اربطها بالكتاب.");
        if(!replace && LinkedBooks(s,entry,monthEntries).Any(x=>x.Id!=id))
            throw new InvalidDataException("أكّد استبدال الكتاب المرتبط أولاً.");
        return ChooseLetter(s,entry,monthEntries,id,true);
    }
    public void UpdateTrustBook(A.BackupSnapshot s,IReadOnlySet<string> rows,Guid bookId,bool unlink=false){
        if(s.Books.All(b=>b.Id!=bookId))throw new InvalidDataException("الكتاب غير موجود في الأرشيف.");
        var ledger=A.SalaryTrust.ReadFromBackup(s);
        if(unlink){
            if(rows.Count==0 || !rows.IsSubsetOf(ledger.Entries.Select(e=>e.Id).ToHashSet()))throw new InvalidDataException("أعد اختيار قيود الأمانات.");
            ledger=ledger with{Entries=ledger.Entries.Select(e=>rows.Contains(e.Id)?e with{
                BookIds=e.BookIds?.Where(raw=>Guid.Parse(raw)!=bookId).ToArray()}:e).ToArray()};
        }else ledger=A.SalaryTrust.Link(ledger,bookId,rows);
        Rewrite(Path.GetDirectoryName(s.SourcePath),null,new Dictionary<string,byte[]>{{A.SalaryTrust.SettingsKey,A.SalaryTrust.Plist(ledger)}});
    }
    public void ArchivePdf(A.BackupSnapshot s,string title,string month,string? entity,byte[] pdf,IReadOnlySet<string>? trustRows=null,string? number=null){
        var ledger=trustRows==null?null:A.SalaryTrust.ReadFromBackup(s);
        bool knownMonth=s.Months.Any(m=>m.Name==month)||ledger?.Entries.Any(e=>trustRows!.Contains(e.Id)&&A.SalaryTrust.MonthLabel(e.Year,e.Month)==month)==true;
        if(!knownMonth)throw new InvalidDataException("راجع شهر الكتاب.");
        var book=ArchiveBook(title,month,entity,number,pdf);
        var revision=Path.GetDirectoryName(s.SourcePath)!;
        if(ledger==null){
            SaveArchiveBook(revision,s.Version,book,pdf);
            return;
        }
        var changes=new Dictionary<string,byte[]>{{A.SalaryTrust.SettingsKey,A.SalaryTrust.Plist(A.SalaryTrust.Link(ledger,book.Id,trustRows!))}};
        Rewrite(revision,null,changes,book:(book,pdf));
    }

    public void ArchivePdf(string revision,string title,string month,string? entity,byte[] pdf,string? number=null)
    {
        if(Active!=revision)throw new IOException("تغيّرت النسخة. أعد فتح الأرشيف.");
        if(!Months().Any(m=>m.Name==month))throw new InvalidDataException("راجع شهر الكتاب.");
        int version=int.Parse(Metadata("format"),System.Globalization.CultureInfo.InvariantCulture);
        SaveArchiveBook(revision,version,ArchiveBook(title,month,entity,number,pdf),pdf);
    }

    void SaveArchiveBook(string revision,int version,A.ArchiveBook book,byte[] pdf)
    {
        if(version>=12)
            Install(RevisionPath(revision),null,default,true,revision,changeSupportingFiles:path=>
                ChangeBookIndex(path,index=>index.Add(JsonSerializer.SerializeToNode(book,IosJson)),(book.Id,pdf)));
        else
            Rewrite(revision,null,null,book:(book,pdf));
    }

    public void EditBook(string revision,Guid id,string title,string month,string entity,string number,byte[]? expandedPdf=null)
    {
        if(Active!=revision)throw new IOException("تغيّرت النسخة. أعد فتح الأرشيف.");
        title=title.Trim();number=number.Trim();entity=entity.Trim();
        ValidateBookFields(title,number);
        int pageCount=0;
        if(expandedPdf!=null){
            if(expandedPdf.Length>60_000_000)throw new InvalidDataException("تجاوز حجم ملف الكتاب 60 ميغابايت.");
            using var document=UglyToad.PdfPig.PdfDocument.Open(expandedPdf);
            pageCount=document.NumberOfPages;
        }
        var knownMonths=Months().Select(m=>m.Name).ToHashSet();
        void Edit(JsonArray index){
            var row=index.OfType<JsonObject>().SingleOrDefault(r=>Guid.TryParse((string?)r["id"],out var key)&&key==id)
                ??throw new InvalidDataException("الكتاب غير موجود في الأرشيف.");
            if(string.IsNullOrWhiteSpace(month) || month!=(string?)row["month"] && !knownMonths.Contains(month))
                throw new InvalidDataException("راجع شهر الكتاب.");
            if(expandedPdf!=null){
                if(pageCount<1 || pageCount<(int)row["pages"]!)throw new InvalidDataException("عدد الصفحات المحفوظة أقل من صفحات الكتاب الأصلي.");
                row["pages"]=pageCount;
            }
            row["title"]=title;
            row["month"]=month;
            if(entity.Length==0)row.Remove("entity");else row["entity"]=entity;
            if(number.Length==0)row.Remove("number");else row["number"]=number;
        }
        Install(RevisionPath(revision),null,default,true,revision,
            changeSupportingFiles:path=>ChangeBookIndex(path,Edit,expandedPdf==null?null:(id,expandedPdf),replacePdf:expandedPdf!=null));
    }

    static void ValidateBookFields(string title,string? number){
        if(title.Length is 0 or >300 || title.Any(char.IsControl))throw new InvalidDataException("راجع اسم الكتاب.");
        if(number?.Any(char.IsControl)==true)throw new InvalidDataException("راجع رقم الكتاب.");
    }

    static A.ArchiveBook ArchiveBook(string title,string month,string? entity,string? number,byte[] pdf)
    {
        title=title.Trim();number=number?.Trim();ValidateBookFields(title,number);
        if(pdf.Length is <6 or >60000000||!pdf.AsSpan(0,5).SequenceEqual("%PDF-"u8))throw new InvalidDataException("راجع عنوان الكتاب والشهر وملف PDF.");
        using var document=UglyToad.PdfPig.PdfDocument.Open(pdf);
        if(document.NumberOfPages<1)throw new InvalidDataException("ملف الكتاب لا يحتوي على صفحات.");
        foreach(var page in document.GetPages())if(page.Width<=0||page.Height<=0)throw new InvalidDataException("صفحة غير صالحة.");
        return new(Guid.NewGuid(),title,month,document.NumberOfPages,entity,NowIos,string.IsNullOrEmpty(number)?null:number);
    }
    public void UnifyCaseReference(string revision,Deduction selected,string input)
    {
        var target=input.Trim();
        if(string.IsNullOrWhiteSpace(selected.Name) || string.IsNullOrWhiteSpace(selected.Agency))
            throw new InvalidDataException("يجب أن يكون اسم المنتسب وجهة التنفيذ محدّدين.");
        var key=Arabic.CaseKey(selected.Reference);
        if(key.Length==0 || target.Length==0 || target.StartsWith(BackupReader.StatusPrefix,StringComparison.Ordinal) ||
            target.Any(char.IsControl))throw new InvalidDataException("أدخل رقم إضبارة صالحاً.");
        bool changed=false;
        JsonElement Edit(JsonElement row){
            if(row.GetProperty("name").GetString()!=selected.Name || row.GetProperty("title").GetString()!=selected.Agency)return row;
            bool withoutAmount=!row.TryGetProperty("amount",out var value) || value.ValueKind==JsonValueKind.Null;
            var (reference,_,marker)=BackupReader.ReadReference(row.GetProperty("note").GetString()!,withoutAmount);
            if(reference==target || Arabic.CaseKey(reference)!=key)return row;
            var updated=row.Deserialize<JsonObject>()!;
            updated["note"]=marker.Length==0?target:marker+" "+target;
            changed=true;
            return JsonSerializer.SerializeToElement(updated);
        }
        Rewrite(revision,null,null,changeManifest:_=>{
            if(!changed)throw new InvalidDataException("لا توجد قيود تحتاج إلى تغيير رقم الإضبارة.");
        },editDeduction:Edit);
    }

    public sealed record AgencyChange(string Month,string From,string To,int Count,string Account);
    public (string Month,string[] Sources,string[] Targets) AgencyChoices(){
        using var db=Open(); using var cmd=db.CreateCommand();
        cmd.CommandText="SELECT month,agency,period FROM deductions WHERE period>0 GROUP BY period,month,agency ORDER BY period DESC,agency";
        using var reader=cmd.ExecuteReader();
        string month="";int latest=0;
        var current=new HashSet<string>();var old=new HashSet<string>();
        while(reader.Read()){
            int period=reader.GetInt32(2);
            if(latest==0){latest=period;month=reader.GetString(0);}
            if(period==latest && reader.GetString(0)!=month)throw new InvalidDataException("راجع تكرار تسمية الشهر.");
            (period==latest?current:old).Add(reader.GetString(1));
        }
        return(month,current.ToArray(),old.Except(current).ToArray());
    }
    public AgencyChange CheckAgency(A.BackupSnapshot s,string from,string target){
        if(s.SourcePath!=DataPath)throw new IOException("تغيّرت النسخة. أعد فتح التوحيد.");
        var options=AgencyChoices();
        if(!options.Sources.Contains(from) || !options.Targets.Contains(target))
            throw new InvalidDataException("اختر تسمية من أحدث شهر وتسمية سابقة غير موجودة في ذلك الشهر.");
        string old=A.PayrollAnalysis.Normalize(from),next=A.PayrollAnalysis.Normalize(target);
        JsonNode? Get(string key)=>s.SettingsPlists.TryGetValue(key,out var plist)&&PlistData.Unwrap(plist) is {Length:>0} raw?JsonNode.Parse(raw):null;
        var links=Get("transferPayrollAccountLinks")?.AsObject()??new();
        A.ExecutionAccount? Find(string n)=>s.Accounts.SingleOrDefault(a=>A.PayrollAnalysis.Normalize(a.Entity)==((string?)links["deduction|"+n]??n));
        var a=Find(old);var b=Find(next);
        if(a!=null && (b==null || a.Iban!=b.Iban || a.Swift!=b.Swift || a.Branch!=b.Branch || a.LocalAccount!=b.LocalAccount))
            throw new InvalidDataException("راجع ربط حساب الجهة بالتسمية السابقة في دليل IBAN قبل التوحيد.");
        var categories=Get("transferEntityCategories")?.AsObject();
        string Category(string n,A.ExecutionAccount? ac)=>n+"|"+ac?.Iban+"|"+A.PayrollAnalysis.Normalize(ac?.Branch??"");
        if(categories?[Category(old,a)] is {} category && !JsonNode.DeepEquals(categories[Category(next,b)],category))
            throw new InvalidDataException("تصنيف التحويل مختلف للجهتين. راجع الربط.");
        using var db=Open();using var cmd=db.CreateCommand();
        cmd.CommandText="SELECT COUNT(*) FROM deductions WHERE month=$m AND agency=$a";
        cmd.Parameters.AddWithValue("$m",options.Month);cmd.Parameters.AddWithValue("$a",from);
        int count=Convert.ToInt32(cmd.ExecuteScalar());
        if(count<=0 || s.SourcePath!=DataPath)throw new IOException("تغيّرت البيانات.");
        return new(options.Month,from,target,count,b==null?"غير مرتبط":b.Entity+" · "+b.Iban);
    }
    public void RenameAgency(A.BackupSnapshot s,string from,string target){
        var change=CheckAgency(s,from,target);
        int count=0;
        JsonElement Edit(JsonElement row){
            if(row.GetProperty("month").GetString()!=change.Month || row.GetProperty("title").GetString()!=from)return row;
            var result=row.Deserialize<JsonObject>()!;result["title"]=target;count++;
            return JsonSerializer.SerializeToElement(result);
        }
        Rewrite(Path.GetDirectoryName(s.SourcePath),null,null,changeManifest:_=>{
            if(count!=change.Count)throw new InvalidDataException("اختلف عدد القيود. أعد المراجعة.");
        },editDeduction:Edit);
    }
}
