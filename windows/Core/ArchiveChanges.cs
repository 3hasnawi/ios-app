using Claunia.PropertyList;
using System.Buffers.Binary;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed partial class Store
{
    public const int PayrollMonthLimit = 12;
    static readonly JsonSerializerOptions IosJson=new(){PropertyNamingPolicy=JsonNamingPolicy.CamelCase,PropertyNameCaseInsensitive=true,
        DefaultIgnoreCondition=System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull};
    static double NowIos=>(DateTime.UtcNow-new DateTime(2001,1,1,0,0,0,DateTimeKind.Utc)).TotalSeconds;
    static T? ReadJson<T>(LocalArchive? archive,string name)
    {
        var entry=archive?.GetEntry(name);if(entry==null)return default;
        using var stream=entry.Open();return JsonSerializer.Deserialize<T>(stream,IosJson);
    }
    static Dictionary<string,byte[]> ReadSettings(LocalArchive zip,CancellationToken token=default)=>BackupSettings.Read(zip,ReadJson<JsonElement>(zip,"manifest.json"),token);
    static Dictionary<string,byte[]> ReadLedgerSettings(LocalArchive? source,int version,CancellationToken token=default)
    {
        var settings=source==null?new Dictionary<string,byte[]>():ReadSettings(source,token);
        token.ThrowIfCancellationRequested();
        if(source!=null && BackupReader.ReadTrust(source,version,settings.GetValueOrDefault(A.SalaryTrust.SettingsKey)) is {} trust)
            settings[A.SalaryTrust.SettingsKey]=trust;
        token.ThrowIfCancellationRequested();
        return settings;
    }
    static void Records(LocalArchive? archive,string name,Action<JsonElement> handle,CancellationToken token=default)
    {
        if(archive?.GetEntry(name) is {} entry)BackupReader.Lines(entry,handle,token);
    }
    static A.Employee Expanded(JsonElement row,IReadOnlyList<byte[]> headers)
    {
        var e=row.Deserialize<A.Employee>(IosJson)??throw new InvalidDataException();
        if(!row.TryGetProperty("headerIndex",out var i)||i.ValueKind==JsonValueKind.Null)return e;
        var raw=e.RawColumns!;var offset=row.GetProperty("headerOffset").GetInt32();var schema=headers[i.GetInt32()];
        var restored=new byte[checked(raw.Length+schema.Length)];raw.AsSpan(0,offset).CopyTo(restored);
        schema.CopyTo(restored,offset);raw.AsSpan(offset).CopyTo(restored.AsSpan(offset+schema.Length));return e with{RawColumns=restored};
    }
    static void Fingerprint(IncrementalHash hash,A.Employee row)
    {
        void Integer(ulong n){Span<byte> bytes=stackalloc byte[8];BinaryPrimitives.WriteUInt64BigEndian(bytes,n);hash.AppendData(bytes);}
        void Bytes(byte[]? bytes){Integer(bytes==null?ulong.MaxValue:(ulong)bytes.Length);if(bytes!=null)hash.AppendData(bytes);}
        foreach(var s in new[]{row.Month,row.Name,row.Rank,row.Workplace})Bytes(Encoding.UTF8.GetBytes(s));
        Integer(row.Net.HasValue?1UL:0UL);if(row.Net.HasValue)Integer(BitConverter.DoubleToUInt64Bits((double)row.Net.Value));
        Bytes(row.Items);Bytes(row.Details);Bytes(row.RawColumns);
    }
    public A.BackupSnapshot Snapshot(params string[] periods)=>ReadSnapshot(periods,null);
    public A.BackupSnapshot Snapshot(CancellationToken token,params string[] periods)=>ReadSnapshot(periods,null,token:token);
    // شاشة المطابقة تحتاج أسماء الأشهر ودفتر المصرف وإعدادات الحساب فقط.
    // تُقرأ الرواتب عند طلب المقترحات أو اعتماد شهر يستلزم احتساب الضريبة.
    public A.BackupSnapshot BankSnapshot(CancellationToken token=default)
    {
        token.ThrowIfCancellationRequested();
        var file=DataPath;
        using var zip=LocalArchive.Open(file);
        var manifest=ReadJson<JsonElement>(zip,"manifest.json");
        var months=new List<A.PayrollMonth>();
        Records(zip,"months.jsonl",r=>months.Add(r.Deserialize<A.PayrollMonth>(IosJson)!),token);
        var settings=BackupSettings.ReadBankSettings(zip,manifest,token);
        return new(file,File.ReadAllText(Path.Combine(Path.GetDirectoryName(file)!,"archive.sha256")),
            manifest.GetProperty("version").GetInt32(),months,[],[],manifest.GetProperty("staff").GetInt32(),[],[],settings);
    }
    public static A.BackupSnapshot CustomBookData(A.BackupSnapshot source,string month,string amountSource)
    {
        if(amountSource=="execution"){
            var rows=new List<A.Deduction>();
            using var archive=LocalArchive.Open(source.SourcePath);
            Records(archive,"deductions.jsonl",row=>{
                if(row.GetProperty("month").GetString()==month)rows.Add(row.Deserialize<A.Deduction>(IosJson)!);
            });
            return source with{Deductions=rows};
        }
        if(amountSource=="payroll" && source.Months.FirstOrDefault(m=>m.Name==month)?.Summary is not {Length:>0}){
            var rows=new List<A.Employee>();
            using var archive=LocalArchive.Open(source.SourcePath);
            var schemas=ReadJson<byte[][]>(archive,"payroll-headers.json")??[];
            Records(archive,"employees.jsonl",row=>{
                if(row.GetProperty("month").GetString()==month)rows.Add(Expanded(row,schemas));
            });
            return source with{Employees=rows};
        }
        return source;
    }
    public static List<A.StaffMember> StaffForPerson(A.BackupSnapshot snapshot,string name){
        using var zip=LocalArchive.Open(snapshot.SourcePath);var list=new List<A.StaffMember>();var key=A.PersonProfiles.Key(name);
        Records(zip,"staff.jsonl",row=>{
            if(A.PersonProfiles.Key(row.GetProperty("name").GetString()??"")==key)list.Add(row.Deserialize<A.StaffMember>(IosJson)!);
        });
        return list;
    }
    public A.BackupSnapshot PersonSnapshot(string name)=>ReadSnapshot([],A.PersonProfiles.Key(name));
    public A.BackupSnapshot RefundPayroll(string month)=>ReadSnapshot([month],null,payrollOnly:true);
    public A.BackupSnapshot RefundCandidate(string name)=>ReadSnapshot([],A.PersonProfiles.Key(name),payrollOnly:true);
    A.BackupSnapshot ReadSnapshot(string[] periods,string? person,string? path=null,CancellationToken token=default,bool payrollOnly=false)
    {
        token.ThrowIfCancellationRequested();
        var file=path??DataPath;using var zip=LocalArchive.Open(file);
        var manifest=ReadJson<JsonObject>(zip,"manifest.json")!;
        var emps=new List<A.Employee>();var deductions=new List<A.Deduction>();var accounts=new List<A.ExecutionAccount>();var months=new List<A.PayrollMonth>();
        bool Selected(JsonElement row)=>person!=null?A.PersonProfiles.Key(row.GetProperty("name").GetString()??"")==person:periods.Contains(row.GetProperty("month").GetString(),StringComparer.Ordinal);
        if(periods.Length>0||person!=null){
            var schemas=ReadJson<byte[][]>(zip,"payroll-headers.json")??[];
            Records(zip,"employees.jsonl",r=>{if(Selected(r))emps.Add(Expanded(r,schemas));},token);
        }
        if(!payrollOnly && (periods.Length>0||person!=null))Records(zip,"deductions.jsonl",r=>{if(Selected(r))deductions.Add(r.Deserialize<A.Deduction>(IosJson)!);},token);
        Records(zip,"accounts.jsonl",r=>accounts.Add(r.Deserialize<A.ExecutionAccount>(IosJson)!),token);
        Records(zip,"months.jsonl",r=>months.Add(r.Deserialize<A.PayrollMonth>(IosJson)!),token);
        return new(file,File.ReadAllText(Path.Combine(Path.GetDirectoryName(file)!,"archive.sha256")),manifest["version"]!.GetValue<int>(),months,emps,deductions,
            manifest["staff"]!.GetValue<int>(),accounts,ReadJson<List<A.ArchiveBook>>(zip,"books/index.json")??[],ReadLedgerSettings(zip,(int)manifest["version"]!,token)){StaffSection=zip.StaffSource};
    }
    public A.PayrollImportPreview PreviewExcel(string file,string month,ImportData parts=ImportData.Salaries|ImportData.Deductions)
    {
        var p=A.PayrollSpreadsheet.Read(file,month,parts.HasFlag(ImportData.Salaries),parts.HasFlag(ImportData.Deductions));
        if(p.Problems.Count>0){
            var details=p.Problems.Take(10).Select(x=>x.Row>0?$"ورقة «{x.Sheet}» · الصف {x.Row} · {x.Message}":$"ورقة «{x.Sheet}» · {x.Message}");
            string message=string.Join("\n",details);
            if(p.Problems.Count>10)message+=$"\nعُرضت أول 10 ملاحظات من {p.Problems.Count}.";
            throw new InvalidDataException(message);
        }
        return p;
    }
    HashSet<string>? stagedImports;
    public string? SplitNotice {get;private set;}
    void RefreshSplit(string month,bool strict=false){
        var s=Snapshot(month);
        var prior=ActiveBatch(s,month);
        if(prior==null)return;
        var record=ActiveRecord(ContractRecords(s),month)!;
        if(((NSDictionary)record["confirmed"]).Count>0){
            SplitNotice+="\n"+month+" · تنفيذ مؤكد، راجع الفصل دون تكرار التنفيذ.";
            return;
        }
        ContractBatch? next;
        try{next=BuildBatch(s,month);}
        catch(InvalidDataException e) when(!strict){
            // ImportedAt no longer matches. The old split remains locked for the next retry.
            SplitNotice+="\n"+month+" · أوقف تصدير الفصل لحين إكمال الاستيراد. "+e.Message;
            return;
        }
        UpdateBatch(s,month);
        if(next!=null)UpdateBatch(Snapshot(month),month,next);
        SplitNotice+="\n"+month+(next==null?" · عاد للشاملة.":" · تجدد الفصل، أعد تصدير ملفاته.");
    }
    // Only the last Install changes the live pointer. All files and derived records are staged together.
    public void ApplyImportBatch(string? expected,IReadOnlyList<Action<Store>> files,CancellationToken token=default){
        if(files.Count==0)throw new InvalidDataException("لم تُحدّد ملفات للاستيراد.");
        if(expected!=Active)throw new IOException("تغيّرت النسخة بعد المراجعة.");
        var folder=Directory.CreateTempSubdirectory("payroll-batch-");
        try{
            var staging=new Store(folder.FullName){stagedImports=new()};
            if(expected!=null)staging.Import(PortablePath(expected,token),null,token);
            foreach(var apply in files){token.ThrowIfCancellationRequested();apply(staging);}
            token.ThrowIfCancellationRequested();
            foreach(var month in staging.stagedImports){token.ThrowIfCancellationRequested();staging.RefreshSplit(month);}
            Install(staging.Archive,null,token,true,expected);
            SplitNotice=staging.SplitNotice;
        }finally{folder.Delete(true);}
    }

    public void ApplyExcel(A.PayrollImportPreview preview,string? expected)
    {
        if(preview.Problems.Count>0||preview.Employees.Count+preview.Deductions.Count==0)throw new InvalidDataException("راجع ملف Excel.");
        if(expected!=Active)throw new IOException("تغيّرت بيانات الشهر. أعد فتح الاستيراد.");
        if(expected!=null){
            var state=Snapshot();
            var saved=state.Months.SingleOrDefault(x=>Arabic.Period(x.Name)==Arabic.Period(preview.Month));
            if(saved!=null && saved.Name!=preview.Month)preview=preview with{Month=saved.Name};
            if(stagedImports==null && ActiveBatch(state,preview.Month)!=null){
                ApplyImportBatch(expected,[s=>s.ApplyExcel(preview,s.Active)]);
                return;
            }
        }
        SplitNotice=null;
        Rewrite(expected,preview,null);
        stagedImports?.Add(preview.Month);
    }
    public string ApproveContract(A.BackupSnapshot snapshot,string month,decimal total)
    {
        var summary=A.BankStatementCalculator.Calculate(snapshot,month);
        var value=new A.ContractOverride(total,summary.ContractNominal,summary.ContractRetirement,summary.ContractCount,summary.MissingContractNominal);
        var key=A.ContractOverrides.SettingsKey;
        var data=A.ContractOverrides.Set(snapshot.SettingsPlists.GetValueOrDefault(key),month,value);
        var changes=new Dictionary<string,byte[]>{{key,data}};
        return SaveUnindexedSettings(snapshot,changes,
            manifest=>{if((int?)manifest["contentVersion"]==5)manifest["contentVersion"]=6;});
    }
    static void PreserveContractApproval(A.BackupSnapshot snapshot,string month,ContractSettlement? previous,ContractSettlement? next,Dictionary<string,byte[]> changes)
    {
        var archive=ContractArchive.Read(changes.GetValueOrDefault(ContractArchive.Key)??snapshot.SettingsPlists.GetValueOrDefault(ContractArchive.Key));
        bool changed=archive.Remember(month,previous);
        if(archive.Remember(month,next) || changed)changes[ContractArchive.Key]=archive.Encode();
    }
    static void UpdateContractRoster(A.BackupSnapshot snapshot,A.BankSummary bank,
        IReadOnlyList<A.BankStatementCalculator.ContributionRow> people,IReadOnlyList<MonthlyApproval> approvals,Dictionary<string,byte[]> changes)
    {
        if(!ContractBankMonth.UsesBank(bank.Month))return;
        var original=changes.GetValueOrDefault(ContractSettlement.Key)??snapshot.SettingsPlists.GetValueOrDefault(ContractSettlement.Key);
        var book=ContractSettlement.Read(original);
        var previous=book.GetValueOrDefault(bank.Month);
        var link=ContractBankMonth.Resolve(bank.Month,people,approvals,previous);
        if(!link.Linked)return;
        var next=link.Record ?? (previous?.BankManaged==true ? previous with {ApprovedRows=null} : null);
        if(next==null || previous!=null && next.Actual==previous.Actual && next.General==previous.General &&
            next.Basis==previous.Basis && next.Count==previous.Count && next.BankManaged==previous.BankManaged &&
            next.Entries.SequenceEqual(previous.Entries) && (next.ApprovedRows==null ? previous.ApprovedRows==null :
            previous.ApprovedRows!=null && next.ApprovedRows.SequenceEqual(previous.ApprovedRows)))return;
        PreserveContractApproval(snapshot,bank.Month,previous,next,changes);
        book[bank.Month]=next;
        changes[ContractSettlement.Key]=Plist(new Claunia.PropertyList.NSData(ContractSettlement.Encode(book)));
    }

    public decimal? MobileTaxGross(A.BackupSnapshot source,string month)
    {
        if(!source.Months.Any(m=>m.Name==month))return null;
        var payroll=source.Employees.Any(e=>e.Month==month)?source:ReadSnapshot([month],null,source.SourcePath);
        return A.BankStatementCalculator.Calculate(payroll,month).FoodPayrollTotal;
    }
    public void SaveBank(A.BackupSnapshot snapshot,IReadOnlyList<A.BankPeriod> periods, decimal? judicial=null)
    {
        var before=A.BankReconciliation.ReadFromBackup(snapshot);
        A.BankReconciliation.CheckLocked(before,periods);
        var ledger=A.MobileTaxLedger.Read(snapshot.SettingsPlists.GetValueOrDefault(A.BankReconciliation.SettingsKey));
        foreach(var period in periods.Where(p=>p.IsConfirmed && !before.Any(old=>old.Id==p.Id && old.IsConfirmed))){
            int key=A.MonthNames.SortKey(period.Month);
            if(key<202601 || key>202611 || ledger.ContainsKey(key))continue;
            if(MobileTaxGross(snapshot,period.Month) is not decimal gross)continue;
            var row=A.MobileTaxLedger.FromFood(key,gross,judicial)
                ?? throw new InvalidDataException("أدخل رسم الطابع العدلي المسجّل لهذا الشهر.");
            ledger.Add(key,row);
        }
        // LedgerPlist validates every period. Patch only the bank settings on the staged copy.
        var changes=new Dictionary<string,byte[]>{{A.BankReconciliation.SettingsKey,A.BankReconciliation.LedgerPlist(periods,ledger.Values)}};
        SaveUnindexedSettings(snapshot,changes,m=>m["taxDepositMonths"]=ledger.Count);
    }
    public void ImportMobileTax(string? revision,IReadOnlyList<A.MobileTaxMonth> rows)
    {
        if(revision!=Active)throw new IOException("تغيّرت النسخة بعد فتح الملف.");
        var snapshot=revision==null?null:Snapshot();
        var bank=snapshot?.SettingsPlists.GetValueOrDefault(A.BankReconciliation.SettingsKey);
        var ledger=A.MobileTaxLedger.Read(bank);
        foreach(var row in rows)ledger.TryAdd(row.Period,row);
        Rewrite(revision,null,new Dictionary<string,byte[]>{{A.BankReconciliation.SettingsKey,A.MobileTaxLedger.WithRows(bank,ledger.Values)}});
    }
    static void ChangeBookIndex(string path,Action<JsonArray> change,(Guid Id,byte[] Bytes)? newPdf=null,bool replacePdf=false)
    {
        PatchSupportingEntries(path,(source,manifest,updates)=>{
            const string indexName="books/index.json";
            if(newPdf is {} addition){
                string pdfName="books/"+addition.Id.ToString().ToUpperInvariant()+".pdf";
                bool exists=source.GetEntry(pdfName)!=null;
                if(exists!=replacePdf)
                    throw new InvalidDataException("تعذّر حفظ ملف الكتاب في الأرشيف.");
                updates.Add(pdfName,addition.Bytes);
            }
            var index=ReadJson<JsonArray>(source,indexName)??throw new InvalidDataException("فهرس الكتب مفقود.");
            change(index);
            var indexBytes=JsonSerializer.SerializeToUtf8Bytes(index,IosJson);
            if((indexBytes.Length>=10_000_000 || index.Count>10_000) && source.GetEntry(BackupSettings.Index)==null)updates[BackupSettings.Index]="[]"u8.ToArray();
            updates.Add(indexName,indexBytes);
            manifest["books"]=index.Count;
        });
    }

    static void PatchSupportingEntries(string path,Action<LocalArchive,JsonObject,Dictionary<string,byte[]>> prepare)
    {
        const string manifestName="manifest.json";
        var updates=new Dictionary<string,byte[]>(StringComparer.Ordinal);
        var removed=new List<string>();
        using(var source=LocalArchive.Open(path)){
            var manifest=ReadJson<JsonObject>(source,manifestName)??throw new InvalidDataException("بيانات النسخة مفقودة.");
            bool segmented=(int?)manifest["version"]==BackupSettings.Version;
            prepare(source,manifest,updates);
            if(!segmented && !updates.ContainsKey(BackupSettings.Index) && JsonSerializer.SerializeToUtf8Bytes(manifest,IosJson).Length>=990_000)
                updates[BackupSettings.Index]="[]"u8.ToArray();
            if(segmented || updates.ContainsKey(BackupSettings.Index))manifest["version"]=BackupSettings.Version;
            // InlineBook replaces settings.json alone. Only a replacement index
            // supersedes the old ledger parts.
            if(updates.ContainsKey(BackupSettings.Index)){
                foreach(var e in source.Entries.Where(e=>e.FullName.StartsWith(BackupSettings.Prefix,StringComparison.Ordinal)))
                    if(!updates.ContainsKey(e.FullName))removed.Add(e.FullName);
            }
            if((int?)manifest["version"]!=BackupSettings.Version && (int?)manifest["approvalCount"]>0)manifest["version"]=BackupReader.ApprovalVersion;
            if((int)manifest["version"]!>=12){
                var hashes=SupportingHashes(path,source,manifest);

                foreach(var name in removed)hashes.Remove(name);
                foreach(var (name,bytes) in updates.ToArray()){
                    var hash=SHA256.HashData(bytes);
                    if(name.StartsWith(BackupSettings.Prefix,StringComparison.Ordinal) && hashes.TryGetValue(name,out var prior) && hash.SequenceEqual(prior))updates.Remove(name);
                    hashes[name]=hash;
                }
                manifest["supportingDigest"]=SupportingDigest(hashes);
                SaveSupportingHashes(path,hashes);
            }
            manifest["createdAt"]=NowIos;
            var manifestBytes=JsonSerializer.SerializeToUtf8Bytes(manifest,IosJson);

            updates.Add(manifestName,manifestBytes);
        }
        if(LocalArchive.IsLocal(path)){LocalArchive.Patch(path,updates,removed);return;}
        using var updated=ZipFile.Open(path,ZipArchiveMode.Update);
        foreach(var name in removed)updated.GetEntry(name)?.Delete();
        foreach(var (name,bytes) in updates){
            updated.GetEntry(name)?.Delete();
            using var output=updated.CreateEntry(name,CompressionLevel.Fastest).Open();
            output.Write(bytes);
        }
    }

    const string SupportingHashFile="supporting-hashes.json";
    internal static void SaveSupportingHashes(string archive,SortedDictionary<string,byte[]> hashes)
        =>File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(archive)!,SupportingHashFile),JsonSerializer.SerializeToUtf8Bytes(hashes));

    static SortedDictionary<string,byte[]> SupportingHashes(string path,LocalArchive archive,JsonObject manifest)
    {
        var cache=Path.Combine(Path.GetDirectoryName(path)!,SupportingHashFile);
        string expected=Convert.ToBase64String(Convert.FromBase64String((string)manifest["supportingDigest"]!));
        if(File.Exists(cache)){
            try{
                var values=JsonSerializer.Deserialize<Dictionary<string,byte[]>>(File.ReadAllBytes(cache));
                if(values!=null && values.Values.All(hash=>hash?.Length==32)){
                    var cached=new SortedDictionary<string,byte[]>(values,StringComparer.Ordinal);
                    if(SupportingDigest(cached)==expected)return cached;
                }
            }catch(JsonException){ /* يعاد اشتقاق الفهرس المحلي من النسخة الموثقة. */ }
        }
        var hashes=new SortedDictionary<string,byte[]>(StringComparer.Ordinal);
        foreach(var entry in archive.Entries){
            if(entry.FullName is "manifest.json" or "employees.jsonl")continue;
            using var stream=entry.Open();
            hashes.Add(entry.FullName,SHA256.HashData(stream));
        }
        if(SupportingDigest(hashes)!=expected)throw new InvalidDataException("بصمة ملفات النسخة غير مطابقة.");
        return hashes;
    }

    internal static string SupportingDigest(SortedDictionary<string,byte[]> hashes)
    {
        using var combined=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        foreach(var (name,digest) in hashes){
            combined.AppendData(Encoding.UTF8.GetBytes(name));combined.AppendData([0]);combined.AppendData(digest);
        }
        return Convert.ToBase64String(combined.GetHashAndReset());
    }
    // للحقول التي لا تغيّر فهرس الرواتب والأشخاص والاستقطاعات.
    string SaveUnindexedSettings(A.BackupSnapshot? source,IReadOnlyDictionary<string,byte[]> changes,
        Action<JsonObject>? changeManifest=null,IReadOnlyCollection<A.ExecutionAccount>? accounts=null)
    {
        var revision=source==null?null:Path.GetDirectoryName(source.SourcePath);
        if(revision!=Active)throw new IOException("تغيّرت النسخة بعد فتح الشاشة.");
        if(source==null || source.Version<12 || (source.Version<15 && source.SettingsPlists.ContainsKey(A.SalaryTrust.SettingsKey)))
            return Rewrite(revision,null,changes,changeManifest,accounts:accounts);
        return Install(source.SourcePath,null,default,true,revision,changeSupportingFiles:path=>
            PatchSupportingEntries(path,(archive,manifest,updates)=>{
                if(changes.Count>0 && changes.All(p=>p.Value.Length>0 && p.Key is
                    (LibraryKey or BuiltinKey or "bankStatementAccountName" or "bankStatementIBAN" or A.BankStatementCalculator.ManualSettingsKey or A.BankReconciliation.SettingsKey))
                    && BackupSettings.InlineBook(archive,changes,DeviceKeys) is {} compact){
                    updates.Add("settings.json",compact);
                }else if(changes.Count>0 || source.SettingsPlists.Keys.Any(DeviceKeys.Contains)){
                    var settings=ReadSettings(archive);
                    foreach(var key in DeviceKeys)settings.Remove(key);
                    foreach(var (key,value) in changes){
                        if(value.Length==0)settings.Remove(key);
                        else settings[key]=value;
                    }
                    var inline=BackupSettings.Write(settings,manifest,updates.Add);
                    updates.Add("settings.json",inline);
                }
                if(accounts!=null){
                    using var lines=new MemoryStream();
                    foreach(var account in accounts){
                        long start=lines.Position;
                        JsonSerializer.Serialize(lines,account,IosJson);
                        if(lines.Position-start>64L*1024*1024)throw new InvalidDataException("تجاوز سجل الحساب الحجم المدعوم.");
                        lines.WriteByte(10);
                    }
                    updates.Add("accounts.jsonl",lines.ToArray());
                    manifest["accounts"]=accounts.Count;
                    if(accounts.Count==0)BackupReader.RequireContents(JsonSerializer.SerializeToElement(manifest),
                        (int)manifest["version"]! >= 15 && archive.GetEntry(BackupReader.TrustFile)!=null,
                        ()=>BackupReader.HasBankPeriods(ReadSettings(archive)));
                }
                changeManifest?.Invoke(manifest);
                if(source.SettingsPlists.ContainsKey(ContractSettlement.Key) || changes.ContainsKey(ContractSettlement.Key))manifest["contentVersion"]=14;
                if(source.SettingsPlists.ContainsKey(ContractArchive.Key) || changes.ContainsKey(ContractArchive.Key))manifest["contentVersion"]=15;
            }));
    }
    internal string Rewrite(string? expected,A.PayrollImportPreview? payroll,IReadOnlyDictionary<string,byte[]>? changes, Action<JsonObject>? changeManifest=null, IReadOnlyDictionary<string,byte[]?>? refunds=null,IReadOnlyCollection<A.ExecutionAccount>? accounts=null, IReadOnlyList<A.StaffMember>? staff=null, (A.ArchiveBook Book,byte[] Pdf)? book=null, Func<JsonElement,JsonElement>? editDeduction=null)
    {
        if(expected!=Active)throw new IOException("تغيّرت النسخة بعد فتح الشاشة.");
        Directory.CreateDirectory(Root);
        string output=Path.Combine(Root,"edit-"+Guid.NewGuid().ToString("N")+".zip");
        try {
            BackupReader.RetainedIndex? retainedIndex=null;
            LocalArchive.Delta? delta=null;
            using(var source=expected==null?null:LocalArchive.Open(RevisionPath(expected)))
            using(var target=ZipFile.Open(output,ZipArchiveMode.Create)){
                // نتحقق من المصدر قبل إعادة حساب البصمات حتى عند استيراد رواتب جديدة.
                if(source is {Split:false}){using var input=File.OpenRead(RevisionPath(expected!));VerifyArchive(input,expected!);}
                var manifest=ReadJson<JsonObject>(source,"manifest.json")??new JsonObject{["version"]=12,["contentVersion"]=5,["staff"]=0,["accounts"]=0,["books"]=0};
                int version=(int)manifest["version"]!;
                var priorHashes=source is {Split:true} && version>=12?SupportingHashes(RevisionPath(expected!),source,manifest):null;
                if(priorHashes!=null)delta=new(output,new(StringComparer.Ordinal));
                var settings=ReadLedgerSettings(source,version);
                if(payroll!=null)RevokeImportedMonth(settings,Arabic.Period(payroll.Month));
                foreach(var key in DeviceKeys)settings.Remove(key);
                if(changes!=null)foreach(var (key,bytes) in changes){if(bytes.Length==0)settings.Remove(key);else settings[key]=bytes;}
                if (payroll?.Employees.Count > 0 && Arabic.Period(payroll.Month) >= A.SalaryTrust.FirstCashMonth) {
                    var ledger = settings.TryGetValue(A.SalaryTrust.SettingsKey,out var encoded)
                        ? A.SalaryTrust.Decode(PlistData.Unwrap(encoded)) : A.SalaryTrust.Empty;
                    var merged = A.SalaryTrust.AddPayrollCash(ledger,Arabic.Period(payroll.Month),payroll.Employees);
                    if (!ReferenceEquals(merged,ledger)) settings[A.SalaryTrust.SettingsKey] = A.SalaryTrust.Plist(merged);
                }
                var content=(int?)manifest["contentVersion"]??Math.Max(5,version);
                if(version<12){manifest["contentVersion"]=content;manifest["version"]=12;}
                bool expandedArchive=version==BackupSettings.Version || source?.GetEntry("refunds.jsonl")?.Length>512L*1024*1024 ||
                    source?.GetEntry("books/index.json")?.Length>=10_000_000;
                bool copyPayroll=source!=null&&version>=12&&!(payroll?.Employees.Count>0);
                bool copyDeductions=source!=null && !(payroll?.Deductions.Count>0) && editDeduction==null;
                if(copyPayroll){
                    retainedIndex=new(copyDeductions,staff==null,changes?.ContainsKey(A.SalaryTrust.SettingsKey)!=true,changes?.ContainsKey(A.LeaveRegister.Key)!=true);
                }
                int schemaBytes=0;
                var outputSchemas=new List<byte[]>();var schemaIndex=new Dictionary<string,int>();
                var months=new Dictionary<string,JsonObject>();
                Records(source,"months.jsonl",r=>months.Add(r.GetProperty("name").GetString()!,r.Deserialize<JsonObject>()!));
                string? replacing=payroll?.Month;
                if(payroll!=null){
                    var aliases=months.Keys.Where(m=>Arabic.Period(m)==Arabic.Period(replacing!)).ToArray();
                    if(aliases.Length>1)throw new InvalidDataException("يوجد أكثر من تسمية للشهر نفسه.");
                    replacing=aliases.FirstOrDefault()??payroll.Month;
                    if(!months.ContainsKey(replacing))months[replacing]=new JsonObject{["name"]=replacing,["employeeCount"]=0,["deductionCount"]=0};
                    months[replacing]["importedAt"]=NowIos;
                }
                var payCounts=new Dictionary<string,int>();var cutCounts=new Dictionary<string,int>();
                var retained=months.Where(p=>(int)p.Value["employeeCount"]!>0||p.Key==replacing&&payroll?.Employees.Count>0)
                    .OrderByDescending(p=>Arabic.Period(p.Key)).Take(PayrollMonthLimit).Select(p=>p.Key).ToHashSet();
                if(payroll?.Employees.Count>0&&!retained.Contains(replacing!))throw new InvalidDataException($"الشهر المختار أقدم من آخر {Arabic.Eastern(PayrollMonthLimit.ToString())} شهراً محفوظاً من الرواتب.");
                var digests=new SortedDictionary<string,byte[]>(StringComparer.Ordinal);
                void Entry(string name,Action<Stream> write,bool supporting=true){
                    using var dest=target.CreateEntry(name,CompressionLevel.Optimal).Open();
                    if(!supporting){write(dest);return;}
                    using var hash=SHA256.Create();using var stream=new CryptoStream(dest,hash,CryptoStreamMode.Write,true);
                    write(stream);stream.FlushFinalBlock();digests.Add(name,hash.Hash!);
                }
                void CopyOriginal(ZipArchiveEntry entry,bool supporting=true){
                    var name=entry.FullName;
                    if(delta==null){
                        Entry(name,d=>{using var stream=entry.Open();stream.CopyTo(d);},supporting);
                        return;
                    }
                    var digest=supporting?priorHashes![name]:Array.Empty<byte>();
                    delta.Kept.Add(name,digest);
                    if(supporting)digests.Add(name,digest);
                }
                void Json(string name,object value,bool supporting=true)=>Entry(name,s=>JsonSerializer.Serialize(s,value,IosJson),supporting);
                long Line(Stream stream,JsonElement row){using var writer=new Utf8JsonWriter(stream);row.WriteTo(writer);writer.Flush();stream.WriteByte(10);return writer.BytesCommitted+1;}
                var replaced=new HashSet<string>{BackupSettings.Index,BackupReader.TrustFile,"settings.json","employees.jsonl","payroll-headers.json","months.jsonl","deductions.jsonl","manifest.json"};
                if(staff!=null)replaced.Add("staff.jsonl");
                if(book!=null)replaced.Add("books/index.json");
                foreach(var entry in source?.Entries.AsEnumerable()??Enumerable.Empty<ZipArchiveEntry>()){
                    if(entry.FullName.StartsWith(BackupSettings.Prefix,StringComparison.Ordinal)||replaced.Contains(entry.FullName)||refunds!=null&&entry.FullName=="refunds.jsonl"||accounts!=null&&entry.FullName=="accounts.jsonl")continue;
                    CopyOriginal(entry);
                }
                if(accounts!=null){Entry("accounts.jsonl",s=>{foreach(var account in accounts)Line(s,JsonSerializer.SerializeToElement(account,IosJson));});manifest["accounts"]=accounts.Count;}
                if(staff!=null){
                    Entry("staff.jsonl",stream=>{foreach(var member in staff)Line(stream,JsonSerializer.SerializeToElement(member,IosJson));});manifest["staff"]=staff.Count;
                }
                if(book is {} addition){
                    var index=ReadJson<JsonArray>(source,"books/index.json")??new JsonArray();
                    index.Add(JsonSerializer.SerializeToNode(addition.Book,IosJson));
                    var indexBytes=JsonSerializer.SerializeToUtf8Bytes(index,IosJson);
                    expandedArchive|=indexBytes.Length>=10_000_000;
                    Entry("books/index.json",s=>s.Write(indexBytes));Entry("books/"+addition.Book.Id.ToString().ToUpperInvariant()+".pdf",s=>s.Write(addition.Pdf));
                    manifest["books"]=index.Count;
                }
                foreach(var name in new[]{"accounts.jsonl","staff.jsonl","books/index.json"})if(!digests.ContainsKey(name))Entry(name,s=>{if(name.EndsWith(".json"))s.Write("[]"u8);});
                using var payHash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                if(copyPayroll){
                    CopyOriginal(source!.GetEntry("employees.jsonl")!,false);
                    CopyOriginal(source!.GetEntry("payroll-headers.json")!);
                }else{
                    var schemas=ReadJson<List<byte[]>>(source,"payroll-headers.json")??[];
                    Entry("employees.jsonl",s=>{
                        void Emit(JsonElement row,bool existing){
                            var month=row.GetProperty("month").GetString()!;
                            if(existing&&payroll?.Employees.Count>0&&(!retained.Contains(month)||month==replacing))return;
                            var person=existing?Expanded(row,schemas):row.Deserialize<A.Employee>(IosJson)!;
                            Fingerprint(payHash,person);payCounts[month]=payCounts.GetValueOrDefault(month)+1;
                            var node=row.Deserialize<JsonObject>()!;node.Remove("headerIndex");node.Remove("headerOffset");
                            if(person.RawColumns!=null){
                                var parts=A.SharedPayrollColumns.Split(person.RawColumns);
                                if(parts!=null && parts.Prefix.Length>=32 && (schemaIndex.ContainsKey(parts.SchemaId) || (outputSchemas.Count<100_000 && parts.Prefix.Length<=32*1024*1024-schemaBytes))){
                                    if(!schemaIndex.TryGetValue(parts.SchemaId,out int index)){index=outputSchemas.Count;outputSchemas.Add(parts.Prefix);schemaBytes+=parts.Prefix.Length;schemaIndex.Add(parts.SchemaId,index);}
                                    node["headerIndex"]=index;node["headerOffset"]=parts.Before.Length;node["rawColumns"]=Convert.ToBase64String([..parts.Before,..parts.Tail]);
                                }else node["rawColumns"]=Convert.ToBase64String(person.RawColumns);
                            }
                            Line(s,JsonSerializer.SerializeToElement(node));
                        }
                        Records(source,"employees.jsonl",r=>Emit(r,true));
                        if(payroll!=null)foreach(var p in payroll.Employees)Emit(JsonSerializer.SerializeToElement(p with{Month=replacing!},IosJson),false);
                    },false);
                    Json("payroll-headers.json",outputSchemas);
                    manifest["employees"]=payCounts.Values.Sum();manifest["payrollDigest"]=Convert.ToBase64String(payHash.GetHashAndReset());
                }
                if(copyDeductions){
                    CopyOriginal(source!.GetEntry("deductions.jsonl")!);
                }else Entry("deductions.jsonl",s=>{
                    void Emit(JsonElement row){string m=row.GetProperty("month").GetString()!;cutCounts[m]=cutCounts.GetValueOrDefault(m)+1;
                        Line(s,editDeduction==null?row:editDeduction(row));}
                    Records(source,"deductions.jsonl",r=>{if(payroll?.Deductions.Count>0&&r.GetProperty("month").GetString()==replacing)return;Emit(r);});
                    if(payroll!=null)foreach(var d in payroll.Deductions)Emit(JsonSerializer.SerializeToElement(d with{Month=replacing!},IosJson));
                });
                Entry("months.jsonl",s=>{foreach(var (name,record) in months){
                    int count=payCounts.GetValueOrDefault(name);
                    if(payroll?.Employees.Count>0 && (name==replacing||!retained.Contains(name))){record["employeeCount"]=count;
                        if(name==replacing)record["summary"]=Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(A.TemplateLetterPdf.Summarize(payroll.Employees),IosJson));
                        else record.Remove("summary");}
                    if(name==replacing&&payroll?.Deductions.Count>0)record["deductionCount"]=cutCounts.GetValueOrDefault(name);
                    Line(s,JsonSerializer.SerializeToElement(record));}});
                if(refunds!=null){
                    int history=0;long refundBytes=0;bool draft=false;
                    Entry("refunds.jsonl",s=>{
                        void WriteRefund(JsonElement row){
                            if(row.GetProperty("id").GetString()=="draft")draft=true;else history++;
                            refundBytes+=Line(s,row);
                        }
                        Records(source,"refunds.jsonl",row=>{if(!refunds.ContainsKey(row.GetProperty("id").GetString()!))WriteRefund(row);});
                        foreach(var (id,bytes) in refunds)if(bytes!=null)WriteRefund(JsonSerializer.SerializeToElement(new{id,contents=bytes}));
                    });
                    expandedArchive|=history>10_000 || refundBytes>512L*1024*1024;
                    manifest["version"]=14;manifest["refundBatchCount"]=history;manifest["hasRefundDraft"]=draft;
                }
                changeManifest?.Invoke(manifest);
                if(settings.Remove(A.SalaryTrust.SettingsKey,out var trust)){
                    var data=PlistData.Unwrap(trust);
                    var ledger=data.Length==0 ? A.SalaryTrust.Empty : A.SalaryTrust.Decode(data);
                    manifest["version"]=15;
                    manifest["salaryTrustEntries"]=ledger.Entries.Count;
                    if(ledger.Version==2)manifest["contentVersion"]=11;
                    if(trust.Length>64_000_000){
                        settings[A.SalaryTrust.SettingsKey]=trust;
                        Entry(BackupReader.TrustFile,_=>{});
                    }else Entry(BackupReader.TrustFile,s=>s.Write(trust));
                }
                if(settings.TryGetValue(MonthlyApproval.Key,out var approvals)){
                    int count=MonthlyApproval.FromPlist(approvals).Count;
                    manifest["approvalCount"]=count;
                    if(count>0)manifest["version"]=BackupReader.ApprovalVersion;
                }
                if(settings.TryGetValue(A.BankReconciliation.SettingsKey,out var bankData))
                    manifest["taxDepositMonths"]=A.MobileTaxLedger.Read(bankData).Count;
                if(settings.ContainsKey(A.LeaveRegister.Key))manifest["contentVersion"]=12;
                if(settings.ContainsKey(BankCsvLibrary.Key))manifest["contentVersion"]=13;
                if(settings.ContainsKey(ContractSettlement.Key))manifest["contentVersion"]=14;
                if(settings.ContainsKey(ContractArchive.Key))manifest["contentVersion"]=15;
                manifest["months"]=JsonSerializer.SerializeToNode(months.Keys.OrderByDescending(Arabic.Period));
                if(JsonSerializer.SerializeToUtf8Bytes(manifest,IosJson).Length>=990_000)expandedArchive=true;
                if(expandedArchive || (int?)manifest["books"]>10_000)manifest["version"]=BackupSettings.Version;
                var inline=BackupSettings.Write(settings,manifest,(name,data)=>Entry(name,s=>s.Write(data)));
                Entry("settings.json",s=>s.Write(inline));
                manifest["createdAt"]=NowIos;
                if(!copyDeductions)manifest["deductions"]=cutCounts.Values.Sum();
                manifest["accounts"]??=0;manifest["books"]??=0;
                manifest["supportingDigest"]=SupportingDigest(digests);
                Json("manifest.json",manifest,false);
            }
            return Install(delta==null?output:RevisionPath(expected!),null,default,true,expected,retainedIndex:retainedIndex,delta:delta);
        }finally{if(File.Exists(output))File.Delete(output);}
    }
}
