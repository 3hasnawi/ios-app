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
        var old = A.SalaryTrust.ReadFromBackup(snapshot);
        var ledger = A.SalaryTrust.AddPayrollCash(old,Arabic.Period(month),snapshot.Employees);
        var count = ledger.Entries.Count - old.Entries.Count;
        if (!ReferenceEquals(old,ledger)) SaveTrustChanges(snapshot,ledger);
        return count;
    }
    public void ResolveTrustName(A.BackupSnapshot source,string newId,string? oldId){
        var ledger=A.SalaryTrust.ReadFromBackup(source);
        SaveTrustChanges(source,A.SalaryTrust.ResolveName(ledger,newId,oldId));
    }
    public void CancelTrustPayment(A.BackupSnapshot source,string entryId,string paymentId,string reason) {
        var ledger=A.SalaryTrust.ReadFromBackup(source);
        SaveTrustChanges(source,A.SalaryTrust.CancelPayment(ledger,entryId,paymentId,reason));
    }
    public void DeleteTrustEntry(A.BackupSnapshot source,string entryId) {
        var ledger=A.SalaryTrust.ReadFromBackup(source);
        if(ledger.Entries.Any(e=>e.Id==entryId && !A.SalaryTrust.CanDelete(e)))
            throw new InvalidDataException("لا يمكن حذف أمانة مصروفة أو مرتبطة بكتاب.");
        var remaining=ledger.Entries.Where(entry=>entry.Id!=entryId).ToArray();
        if(remaining.Length!=ledger.Entries.Count-1)throw new InvalidDataException("تغيّر القيد. أعد فتح الأمانات.");
        SaveTrustChanges(source,ledger with {Entries=remaining});
    }
    public void EditTrust(A.BackupSnapshot source,A.SalaryTrustEntry entry) {
        var old = A.SalaryTrust.ReadFromBackup(source);
        var prior=old.Entries.SingleOrDefault(e=>e.Id==entry.Id) ?? throw new InvalidDataException("أعد فتح القيد.");
        if(prior.NameReviewIds!=null)throw new InvalidDataException("احسم تصحيح الاسم من مراجعة الأسماء.");
        if ((prior.LegacyPaid && (!entry.LegacyPaid || entry.Amount!=prior.Amount)) ||
            !entry.Payments.Take(prior.Payments.Count).SequenceEqual(prior.Payments))
            throw new InvalidDataException("استخدم إلغاء حركة الصرف.");
        var ledger = old with { Entries = old.Entries.Select(e=>e.Id==entry.Id ? entry with {LocallyManaged=true,AutomaticCash=false} : e).ToArray() };
        SaveTrustChanges(source,ledger);
    }
    public void PayTrustMonths(A.BackupSnapshot source,string personKey,IReadOnlyDictionary<string,long> amounts) {
        var ledger=A.SalaryTrust.ReadFromBackup(source);
        var pending=amounts.ToDictionary(p=>p.Key,p=>p.Value,StringComparer.Ordinal);
        if(pending.Count==0)throw new InvalidDataException("أدخل مبلغ صرف.");
        var entries=ledger.Entries.ToArray();
        for(int i=0;i<entries.Length;i++){
            var entry=entries[i];
            if(!pending.Remove(entry.Id,out var value))continue;
            if(entry.CashDetached==true || A.PersonProfiles.Key(entry.Name)!=personKey || entry.ReviewPending || value<=0 || value>A.SalaryTrust.Remaining(entry))
                throw new InvalidDataException("راجع مبالغ الصرف وأرصدة الأشهر.");
            var payment=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),value,"","","");
            entries[i]=entry with {Payments=entry.Payments.Append(payment).ToArray(),LocallyManaged=true};
        }
        if(pending.Count!=0)throw new InvalidDataException("تغيّرت القيود؛ أعد مراجعة الصرف.");
        SaveTrustChanges(source,ledger with {Entries=entries});
    }
    void SaveTrustChanges(A.BackupSnapshot source,A.SalaryTrustLedger ledger) {
        A.SalaryTrust.ValidateBooks(ledger,source.Books);
        var bytes=A.SalaryTrust.Plist(ledger);
        if(bookWorkspace && bytes.Length<=64_000_000){
            var revision=Path.GetDirectoryName(source.SourcePath);
            if(revision!=Active || !source.SettingsPlists.TryGetValue(A.SalaryTrust.SettingsKey,out var original))
                throw new InvalidDataException("تغيّرت بيانات الأمانات. أعد فتح الشاشة.");
            Install(source.SourcePath,null,default,true,revision,changeSupportingFiles:path=>{
                PatchSupportingEntries(path,(zip,manifest,updates)=>{
                    var saved=BackupReader.ReadTrust(zip,source.Version,null);
                    if(saved==null || !saved.AsSpan().SequenceEqual(original) ||
                        (int?)manifest["salaryTrustEntries"]!=ledger.Entries.Count)
                        throw new InvalidDataException("تغيّرت بيانات الأمانات. أعد فتح الشاشة.");
                    // A payment never changes the schema of other ledgers or the entry count.
                    updates.Add(BackupReader.TrustFile,bytes);
                });
                using var staged=System.IO.Compression.ZipFile.OpenRead(path);
                var written=BackupReader.ReadTrust(staged,source.Version,null);
                if(written==null || !written.AsSpan().SequenceEqual(bytes))
                    throw new InvalidDataException("تعذّر التحقق من حفظ الأمانات.");
            });
            return;
        }
        if(bookWorkspace){
            // The ledger grew past the inline limit. Re-read the complete settings before repartitioning.
            bookWorkspace=false;
        }
        Rewrite(Path.GetDirectoryName(source.SourcePath),null,new Dictionary<string,byte[]>{{A.SalaryTrust.SettingsKey,bytes}});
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
        SaveUnindexedSettings(ReadSnapshot([],null,Path.Combine(revision,BackupName)),new Dictionary<string,byte[]>{{"transferReferenceArchiveData",Plist(new NSData(bytes))}});
    }
    // Commit both link stores together. A disabled built-in must not fall back to a Word reference.
    public string SelectLetter(A.BackupSnapshot s,A.TransferEntry entry,string selected,string[] builtins,
        Guid[] templates,bool assign,Action<A.BackupSnapshot> verify){
        var changes=new Dictionary<string,byte[]>();
        if(builtins.Length>0 || assign){
            var links=A.IndividualLetterLinks.Read(s);
            var binding=A.IndividualLetterLinks.FromEntry(entry);
            foreach(var id in builtins)links[id]=binding with{Inactive=true};
            if(assign)links[selected]=binding;
            changes["transferLetterEntityLinks"]=A.IndividualLetterLinks.Encode(links);
        }
        if(templates.Length>0){
            var root=LetterData(s,LibraryKey);
            var list=root["templates"]!.AsArray().OfType<JsonObject>().ToArray();
            foreach(var id in templates){
                var link=list.Single(t=>t["id"]!.GetValue<Guid>()==id)["transferLink"]!.AsObject();
                link["entryId"]=entry.Id;
                if(selected==id.ToString())link.Remove("inactive");
                else link["inactive"]=true;
            }
            changes[LibraryKey]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(root)));
        }
        var settings=new Dictionary<string,byte[]>(s.SettingsPlists);
        foreach(var (key,value) in changes)settings[key]=value;
        verify(s with{SettingsPlists=settings});
        return SaveUnindexedSettings(s,changes);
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
            Install(Path.Combine(revision,BackupName),null,default,true,revision,changeSupportingFiles:path=>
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
        var knownMonths=bookWorkspace ? BookSnapshot().Months.Select(m=>m.Name).ToHashSet() : Months().Select(m=>m.Name).ToHashSet();
        void Edit(JsonArray index){
            var row=index.OfType<JsonObject>().SingleOrDefault(r=>Guid.TryParse((string?)r["id"],out var key)&&key==id)
                ??throw new InvalidDataException("الكتاب غير موجود في الأرشيف.");
            if(string.IsNullOrWhiteSpace(month) || month!=(string?)row["month"] && !knownMonths.Contains(month))
                throw new InvalidDataException("راجع شهر الكتاب.");
            if(expandedPdf!=null){
                if(pageCount<1)throw new InvalidDataException("يجب الاحتفاظ بصفحة واحدة على الأقل.");
                row["pages"]=pageCount;
            }
            row["title"]=title;
            row["month"]=month;
            if(entity.Length==0)row.Remove("entity");else row["entity"]=entity;
            if(number.Length==0)row.Remove("number");else row["number"]=number;
        }
        Install(Path.Combine(revision,BackupName),null,default,true,revision,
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

    // Only a historical spelling can be selected. Re-read the index on confirmation.
    public object CorrectAgency(string month,string from,string target,bool save=false){
        var revision=Active??throw new InvalidDataException("لا توجد استقطاعات.");
        var latest=Months().Where(m=>m.Actual>0 && m.Key>0).MaxBy(m=>m.Key);
        if(latest==null || latest.Name!=month)
            throw new InvalidDataException("اختر قيداً من أحدث شهر استقطاعات فقط "+latest?.Name);
        var prior=new HashSet<string>(StringComparer.Ordinal);
        var current=new Dictionary<string,int>(StringComparer.Ordinal);
        using(var db=Open()){
            using var cmd=db.CreateCommand();
            cmd.CommandText="SELECT agency, month=$month, COUNT(*) FROM deductions WHERE month=$month OR (period>0 AND period<$key) GROUP BY agency,month=$month";
            cmd.Parameters.AddWithValue("$month",month);
            cmd.Parameters.AddWithValue("$key",latest.Key);
            using var reader=cmd.ExecuteReader();
            while(reader.Read()){
                var name=reader.GetString(0);
                if(reader.GetBoolean(1))current[name]=reader.GetInt32(2);
                else if(!string.IsNullOrWhiteSpace(name) && name!=from)prior.Add(name);
            }
        }
        if(string.IsNullOrWhiteSpace(from)||!current.TryGetValue(from,out var count))
            throw new InvalidDataException("لم يُعثر على الجهة في أحدث شهر.");
        var choices=prior.Order().ToArray();
        string account="";
        if(save || target.Length>0){
            if(!prior.Contains(target)||target.Length>300||target.Any(char.IsControl))
                throw new InvalidDataException("اختر تسمية محفوظة في شهر أقدم.");
            var next=A.PayrollAnalysis.Normalize(target);
            if(next.Length==0 || current.Keys.Any(n=>n!=from && A.PayrollAnalysis.Normalize(n)==next))
                throw new InvalidDataException("الجهة موجودة بالفعل في هذا الشهر. راجع ملف الاستقطاعات لتجنّب دمج بندين.");
            var source=Snapshot();
            var links=A.TransferPreparation.SettingDictionary(source,"transferPayrollAccountLinks");
            var categories=A.TransferPreparation.SettingDictionary(source,"transferEntityCategories");
            (A.ExecutionAccount? Account,string? Category,bool Direct) Resolve(string name){
                var key=A.PayrollAnalysis.Normalize(name);
                var linked=links.TryGetValue("deduction|"+key,out var selected);
                var matches=source.Accounts.Where(a=>A.PayrollAnalysis.Normalize(a.Entity)==(selected??key)).ToArray();
                if(matches.Length>1 || linked && matches.Length==0)
                    throw new InvalidDataException("راجع ربط حساب "+name+" في التحويلات قبل التوحيد.");
                var ac=matches.FirstOrDefault();
                var category=categories.GetValueOrDefault(key+"|"+ac?.Iban+"|"+A.PayrollAnalysis.Normalize(ac?.Branch??""));
                return (ac,category,ac==null && A.TransferPreparation.IsDirectAnbar(name));
            }
            var before=Resolve(from);
            var after=Resolve(target);
            if(before.Account!=null && before.Account!=after.Account || before.Direct!=after.Direct ||
               before.Category!=null && before.Category!=after.Category)
                throw new InvalidDataException("التصحيح يغيّر حساب الجهة أو تصنيف التحويل. راجع الربط في التحويلات أولاً.");
            account=after.Account?.Entity??(after.Direct?"فرع الأنبار المباشر":"غير مرتبط");
            if(save){
                int changed=0;
                JsonElement Edit(JsonElement row){
                    if(row.GetProperty("month").GetString()!=month || row.GetProperty("title").GetString()!=from)return row;
                    var node=row.Deserialize<JsonObject>()!;
                    node["title"]=target;
                    changed++;
                    return JsonSerializer.SerializeToElement(node);
                }
                Rewrite(revision,null,null,editDeduction:Edit,changeManifest:_=>{
                    if(changed!=count)throw new InvalidDataException("تغيّر عدد القيود. أعد مراجعة التوحيد.");
                });
            }
        }
        return new {target,choices,count,months=1,account};
    }
}

public sealed partial class Store {
    public void AppendLocalTrust(A.BackupSnapshot? source,A.SalaryTrustEntry item){
        var old=source==null?new A.SalaryTrustLedger(2,[],false):A.SalaryTrust.ReadFromBackup(source);
        var ledger=old with{Entries=old.Entries.Append(item).ToArray()};
        A.SalaryTrust.Validate(ledger);
        if(source!=null)SaveTrustChanges(source,ledger);
        else Rewrite(null,null,new Dictionary<string,byte[]>{{A.SalaryTrust.SettingsKey,A.SalaryTrust.Plist(ledger)}},
            m=>{m["contentVersion"]=11;m["salaryTrustEntries"]=ledger.Entries.Count;});
    }
}
