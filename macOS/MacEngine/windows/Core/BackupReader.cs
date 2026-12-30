using System.Buffers.Binary;
using System.Globalization;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.Data.Sqlite;

namespace AnbarPayroll;

internal static class BackupReader
{
    private static InvalidDataException Invalid()=>new("تعذّر التحقق من محتوى نسخة الآيفون.");
    internal const int ApprovalVersion = 16;
    internal const string TrustFile = "salary-trust.plist";
    internal static byte[]? ReadTrust(ZipArchive archive,int version,byte[]? embedded)
    {
        var entry=archive.GetEntry(TrustFile);
        if(version>=ApprovalVersion && entry==null && embedded==null)return null;
        if(version<15){
            if(entry!=null)throw Invalid();
            return embedded;
        }
        if(version==BackupSettings.Version && entry?.Length==0 && embedded!=null)return embedded;
        if(embedded!=null || entry==null || entry.Length is <=0 or >64_000_000)throw Invalid();
        var bytes=new byte[checked((int)entry.Length)];
        using var stream=entry.Open();
        stream.ReadExactly(bytes);
        if(stream.ReadByte()!=-1)throw Invalid();
        return bytes;
    }
    private static string Text(JsonElement r,string key)=>r.GetProperty(key).GetString()??throw Invalid();
    internal const string StatusPrefix="⟦حالة الاستقطاع:";
    internal static (string Reference,string Status,string Marker) ReadReference(string note,bool withoutAmount)
    {
        note=note.Trim();
        if(withoutAmount && note.StartsWith(StatusPrefix,StringComparison.Ordinal)){
            int end=note.IndexOf('⟧');
            if(end>=StatusPrefix.Length){
                var status=Arabic.Key(note[StatusPrefix.Length..end]);
                if(status is "موقوف" or "هارب" or "محكوم")return (note[(end+1)..].Trim(),status,note[..(end+1)]);
            }
        }
        return (note,"","");
    }
    private static byte[]? Data(JsonElement r,string key)=>r.TryGetProperty(key,out var v)&&v.ValueKind!=JsonValueKind.Null?v.GetBytesFromBase64():null;
    private static int Count(JsonElement r,string key)=>r.TryGetProperty(key,out var v)&&v.ValueKind!=JsonValueKind.Null?v.GetInt32():0;
    private static JsonDocument Read(ZipArchiveEntry entry,long limit)
    {
        if(entry.Length>limit)throw Invalid();
        using var stream=entry.Open();return JsonDocument.Parse(stream);
    }
    // A damaged row cannot cause the whole expanded JSONL entry to be allocated.
    internal static int Lines(ZipArchiveEntry entry,Action<JsonElement> consume,CancellationToken token)
    {
        using var stream=entry.Open();using var line=new MemoryStream();
        var buffer=new byte[65536];int n,count=0;
        void Finish(){if(line.Length>0){using var doc=JsonDocument.Parse(line.GetBuffer().AsMemory(0,(int)line.Length));consume(doc.RootElement);count++;line.SetLength(0);}}
        while((n=stream.Read(buffer))>0){
            token.ThrowIfCancellationRequested();int start=0;
            while(start<n){var end=Array.IndexOf(buffer,(byte)10,start,n-start);var stop=end<0?n:end;
                if(line.Length+stop-start>64L*1024*1024)throw Invalid();
                line.Write(buffer,start,stop-start);start=stop+1;if(end>=0)Finish();}
        }
        Finish();return count;
    }
    internal static void RequireContents(JsonElement manifest,bool localTrust,byte[]? bank)
    {
        if(manifest.TryGetProperty("hasAccountZeroForm",out var form) && form.ValueKind==JsonValueKind.True)return;
        if(Count(manifest,"contentVersion") is 14 or 15 || localTrust || (Count(manifest,"contentVersion")>=13 && manifest.TryGetProperty("csvBatchCount",out _)) || manifest.GetProperty("months").GetArrayLength()>0)return;
        string[] counts=["employees","deductions","staff","accounts","books","leavePayments","approvalCount","taxDepositMonths","salaryTrustEntries","contractBatchCount","refundBatchCount"];
        if(counts.Any(key=>Count(manifest,key)>0))return;
        if(manifest.TryGetProperty("hasRefundDraft",out var draft) && draft.ValueKind==JsonValueKind.True)return;
        if(bank!=null && SalaryDesktop.Core.BankReconciliation.ReadLedger(bank).Count>0)return;
        throw new InvalidDataException("النسخة فارغة.");
    }

    internal sealed record RetainedIndex(bool Deductions,bool Staff,bool Trust,bool Leave);

    internal static void Index(string path,SqliteConnection db,IProgress<string>? progress,CancellationToken token,bool localLedger=false,RetainedIndex? retained=null,bool reportsOnly=false)
    {
        using var zip=ZipFile.OpenRead(path);
        var entries=zip.Entries.ToDictionary(e=>e.FullName,StringComparer.Ordinal);
        ZipArchiveEntry Entry(string name)=>entries.GetValueOrDefault(name)??throw Invalid();
        long manifestLimit=1_000_000;
        foreach(var e in entries.Values.Where(e=>e.FullName is "months.jsonl" or "settings.json" || e.FullName.StartsWith(BackupSettings.Prefix,StringComparison.Ordinal)))
            manifestLimit+=Math.Min(e.Length,(long.MaxValue-manifestLimit)/64)*64;
        using var manifest=Read(Entry("manifest.json"),manifestLimit);var m=manifest.RootElement;var version=Count(m,"version");
        if(version>BackupSettings.Version)throw new InvalidDataException("النسخة من إصدار أحدث من التطبيق. حدّث التطبيق ثم أعد المحاولة.");
        if(version is <1 or 7)throw new InvalidDataException("صيغة النسخة غير مدعومة في هذه النسخة.");
        if(version>=12 && Count(m,"contentVersion") is not (5 or 6 or 8 or 9 or 10 or 11 or 12 or 13 or 14 or 15))throw Invalid();
        if(version==ApprovalVersion && (Count(m,"approvalCount")<=0 ||
            m.TryGetProperty("salaryTrustEntries",out _)!=entries.ContainsKey(TrustFile)))throw Invalid();
        if(version==BackupSettings.Version && m.TryGetProperty("salaryTrustEntries",out _)!=entries.ContainsKey(TrustFile))throw Invalid();
        int bookCount=Count(m,"books");
        if(bookCount<0 || bookCount>entries.Count)throw Invalid();
        long bookLimit=version>=BackupSettings.Version?Math.Max(1,bookCount)*10_000_000L:10_000_000;
        if(version>=3){
            using var books=Read(Entry("books/index.json"),bookLimit);
            if(books.RootElement.GetArrayLength()!=Count(m,"books"))throw Invalid();
            foreach(var book in books.RootElement.EnumerateArray())Entry("books/"+Guid.Parse(Text(book,"id")).ToString().ToUpperInvariant()+".pdf");
        }
        var headers=Array.Empty<byte[]>();
        if(version>=12){
            progress?.Report("التحقق من بصمات الملفات…");
            if(retained==null){
                using var schemas=Read(Entry("payroll-headers.json"),48*1024*1024);
                headers=schemas.RootElement.EnumerateArray().Select(v=>v.GetBytesFromBase64()).ToArray();
            }
            var hashes=new SortedDictionary<string,byte[]>(StringComparer.Ordinal);
            foreach(var e in entries.Values.Where(e=>e.FullName is not ("manifest.json" or "employees.jsonl"))){
                using var digest=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);using var stream=e.Open();byte[] buf=new byte[262144];int n;
                while((n=stream.Read(buf))>0){token.ThrowIfCancellationRequested();digest.AppendData(buf,0,n);}
                hashes.Add(e.FullName,digest.GetHashAndReset());
            }
            if(!Convert.FromBase64String(Store.SupportingDigest(hashes)).SequenceEqual(Data(m,"supportingDigest")??[]))throw Invalid();
            Store.SaveSupportingHashes(path,hashes);
        }
        progress?.Report("التحقق من الرواتب وفهرسة الاستقطاعات…");
        if(retained==null)Store.Exec(db,"PRAGMA journal_mode=DELETE; CREATE TABLE months(name TEXT PRIMARY KEY,key INTEGER,expected INTEGER,actual INTEGER DEFAULT 0); CREATE TABLE people(kind TEXT,person TEXT,month TEXT,info TEXT,search TEXT); CREATE TABLE trustcash(period INTEGER,name TEXT,rank TEXT,place TEXT,amount INTEGER); CREATE TABLE payidentity(period INTEGER,personkey TEXT,rank TEXT,unified TEXT); CREATE TABLE deductions(id INTEGER PRIMARY KEY,month TEXT,period INTEGER,person TEXT,rank TEXT,agency TEXT,reference TEXT,casekey TEXT,amount TEXT,status TEXT,search TEXT); CREATE TABLE meta(key TEXT PRIMARY KEY,value TEXT)");
        using var tx=db.BeginTransaction();
        if(retained!=null){
            using var reset=db.CreateCommand();
            reset.Transaction=tx;
            reset.CommandText="DELETE FROM months; DELETE FROM meta WHERE key NOT IN ('profileTrustVersion','profileTrustOpening');";
            if(!retained.Deductions)reset.CommandText+="DELETE FROM deductions;";
            if(!retained.Staff)reset.CommandText+="DELETE FROM people WHERE kind='ملاك'; DELETE FROM profile_rows WHERE kind='staff';";
            if(!retained.Leave)reset.CommandText+="DELETE FROM people WHERE kind='إجازات'; DELETE FROM profile_rows WHERE kind='leave';";
            if(!retained.Trust)reset.CommandText+="DELETE FROM people WHERE kind='أمانات'; DELETE FROM profile_rows WHERE kind='trust'; DELETE FROM meta WHERE key IN ('profileTrustVersion','profileTrustOpening');";
            reset.ExecuteNonQuery();
        }
        // Mac searches records.sqlite. Reports need payidentity and deductions, but
        // read employee details from the verified snapshot. Never skip input validation.
        using var profiles=reportsOnly ? null : new PersonIndexWriter(db,tx,existing:retained!=null);
        SqliteCommand Command(string sql,params string[] keys){var c=db.CreateCommand();c.Transaction=tx;c.CommandText=sql;foreach(var k in keys)c.Parameters.Add(new SqliteParameter(k,DBNull.Value));return c;}
        static void Insert(SqliteCommand c,params object?[] values){for(int i=0;i<values.Length;i++)c.Parameters[i].Value=values[i]??DBNull.Value;c.ExecuteNonQuery();}
        using var month=Command("INSERT INTO months(name,key,expected) VALUES($a,$b,$c)","$a","$b","$c");
        var names=new HashSet<string>();
        Lines(Entry("months.jsonl"),r=>{var name=Text(r,"name");names.Add(name);Insert(month,name,Arabic.Period(name),Count(r,"deductionCount"));},token);
        if(!names.SetEquals(m.GetProperty("months").EnumerateArray().Select(v=>v.GetString()!)))throw Invalid();
        using var payHash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        void Int(ulong n){Span<byte> bytes=stackalloc byte[8];BinaryPrimitives.WriteUInt64BigEndian(bytes,n);payHash.AppendData(bytes);}
        void Field(byte[]? b){Int(b==null?ulong.MaxValue:(ulong)b.Length);if(b!=null)payHash.AppendData(b);}
        using var personIndex=Command("INSERT INTO people VALUES($k,$p,$m,$i,$s)","$k","$p","$m","$i","$s");
        void Person(string kind,string person,string month,string info,string extra=""){
            if(!reportsOnly)Insert(personIndex,kind,person,month,info,Arabic.Key(person+" "+month+" "+info+" "+extra));
        }
        using var cashRow=Command("INSERT INTO trustcash VALUES($k,$n,$r,$w,$v)","$k","$n","$r","$w","$v");
        using var identity=Command("INSERT INTO payidentity VALUES($k,$p,$r,$u)","$k","$p","$r","$u");
        if(retained==null){
            var paid=Lines(Entry("employees.jsonl"),r=>{
                if(!names.Contains(Text(r,"month")))throw Invalid();
                var info=Text(r,"rank")+" · "+Text(r,"workplace");
                var fields=Data(r,"details");
                var details=fields==null?null:JsonSerializer.Deserialize<Dictionary<string,string>>(fields)??throw Invalid();
                string extra=reportsOnly || details==null?"":string.Join(" ",details.Values);
                // Report sessions omit general search. Keep only contract payroll identity
                // so first/last salary months include unapproved and out-of-range months.
                if(reportsOnly && Arabic.Key(Text(r,"rank"))=="عقود")
                    Insert(personIndex,"راتب",Text(r,"name"),Text(r,"month"),info,"");
                else Person("راتب",Text(r,"name"),Text(r,"month"),info,extra);
                var period=Arabic.Period(Text(r,"month"));
                if(period>=SalaryDesktop.Core.SalaryTrust.FirstCashMonth){
                    decimal? amount=r.TryGetProperty("net",out var value) && value.ValueKind==JsonValueKind.Number && value.TryGetDecimal(out var money)?money:null;
                    try {
                        if(SalaryDesktop.Core.SalaryTrust.CashMethod(details?.GetValueOrDefault("طريقة الدفع")??"",amount))
                            Insert(cashRow,period,Text(r,"name"),Text(r,"rank"),Text(r,"workplace"),(long)amount!.Value);
                    } catch(InvalidDataException) {
                        // An old ambiguous payroll must not prevent restoring the backup.
                        Insert(cashRow,period,"","","",-1);
                    }
                }
                Insert(identity,period,Arabic.Match(Text(r,"name")),Text(r,"rank"),Store.ProfileNumber(details?.GetValueOrDefault("الرقم الموحد")));
                if(profiles==null)_=PersonIndexWriter.ReadPayroll(r);
                else profiles.Payroll(r);
                if(version<12)return;
                foreach(var key in new[]{"month","name","rank","workplace"})Field(Encoding.UTF8.GetBytes(Text(r,key)));
                if(r.TryGetProperty("net",out var net)&&net.ValueKind!=JsonValueKind.Null){Int(1);Int(BitConverter.DoubleToUInt64Bits(net.GetDouble()));}else Int(0);
                Field(Data(r,"items"));Field(Data(r,"details"));var raw=Data(r,"rawColumns");
                bool hasIndex=r.TryGetProperty("headerIndex",out var idx)&&idx.ValueKind!=JsonValueKind.Null;
                bool hasOffset=r.TryGetProperty("headerOffset",out var ofs)&&ofs.ValueKind!=JsonValueKind.Null;
                if(hasIndex!=hasOffset)throw Invalid();
                if(hasIndex){
                    var i=idx.GetInt32();var offset=ofs.GetInt32();
                    if(raw==null||i<0||i>=headers.Length||offset<0||offset>raw.Length)throw Invalid();
                    Int((ulong)raw.Length+(ulong)headers[i].Length);payHash.AppendData(raw,0,offset);payHash.AppendData(headers[i]);payHash.AppendData(raw,offset,raw.Length-offset);
                }else Field(raw);
            },token);
            if(paid!=Count(m,"employees")||version>=12&&!payHash.GetHashAndReset().SequenceEqual(Data(m,"payrollDigest")??[]))throw Invalid();
        }
        using var deduct=Command("INSERT INTO deductions(month,period,person,rank,agency,reference,casekey,amount,status,search) VALUES($a,$b,$c,$d,$e,$f,$g,$h,$i,$j)","$a","$b","$c","$d","$e","$f","$g","$h","$i","$j");
        if(retained?.Deductions!=true && Lines(Entry("deductions.jsonl"),r=>{
            var mo=Text(r,"month");if(!names.Contains(mo))throw Invalid();
            var person=Text(r,"name");var rank=Text(r,"rank");var agency=Text(r,"title");var note=Text(r,"note").Trim();
            decimal? amount=r.TryGetProperty("amount",out var a)&&a.ValueKind!=JsonValueKind.Null?a.GetDecimal():null;
            if(amount<0)throw Invalid();
            var (reference,status,_)=ReadReference(note,amount==null);
            Insert(deduct,mo,Arabic.Period(mo),person,rank,agency,reference,Arabic.CaseKey(reference),amount?.ToString(CultureInfo.InvariantCulture),status,Arabic.Key(person+" "+agency+" "+reference));
        },token)!=Count(m,"deductions"))throw Invalid();
        if(retained?.Staff!=true && Lines(Entry("staff.jsonl"),r=>{profiles?.Staff(r);Person("ملاك",Text(r,"name"),"",Text(r,"rank")+" · "+Text(r,"workplace"),Text(r,"mother")+" "+Text(r,"stat")+" "+Text(r,"unified"));},token)!=Count(m,"staff"))throw Invalid();
        if(version>=2&&Lines(Entry("accounts.jsonl"),r=>{
            foreach(var field in new[]{"entity","iban","branch","swift"})
                if(r.ValueKind!=JsonValueKind.Object || !r.TryGetProperty(field,out var value) || value.ValueKind!=JsonValueKind.String)
                    throw new InvalidDataException("تعذّرت قراءة حقل "+field+" في حسابات النسخة.");
            if(r.TryGetProperty("localAccount",out var local) && local.ValueKind is not (JsonValueKind.String or JsonValueKind.Null))
                throw new InvalidDataException("تعذّرت قراءة رقم الحساب المحلي في النسخة.");
        },token)!=Count(m,"accounts"))throw Invalid();
        bool hasRefunds=version==14 || (version>=15 && m.TryGetProperty("refundBatchCount",out _));
        if(version>=15 && (hasRefunds!=entries.ContainsKey("refunds.jsonl") || hasRefunds!=m.TryGetProperty("hasRefundDraft",out _)))throw Invalid();
        if(hasRefunds){
            bool draft=false;var ids=new HashSet<string>();
            Lines(Entry("refunds.jsonl"),r=>{var id=Text(r,"id");if(id=="draft"){if(draft)throw Invalid();draft=true;}else if(!ids.Add(id))throw Invalid();
                Store.ReadRefund(r.GetProperty("contents").GetBytesFromBase64(),id);},token);
            if(ids.Count!=m.GetProperty("refundBatchCount").GetInt32()||draft!=m.GetProperty("hasRefundDraft").GetBoolean())throw Invalid();
        }
        var settings=BackupSettings.Read(zip,m);
        if(settings.TryGetValue(SalaryDesktop.Core.BankStatementCalculator.ManualSettingsKey,out var manual))
            SalaryDesktop.Core.BankStatementCalculator.ValidateManualSettings(manual);
        RequireContents(m,localLedger && version>=15 && entries.ContainsKey(TrustFile),settings.GetValueOrDefault("bankReconciliations"));
        using var meta=Command("INSERT INTO meta VALUES($key,$value)","$key","$value");
        Insert(meta,"format",version.ToString());Insert(meta,"refunds",Count(m,"refundBatchCount").ToString());
        if(MonthlyApproval.FromPlist(settings.GetValueOrDefault(MonthlyApproval.Key)).Count!=Count(m,"approvalCount"))throw Invalid();
        bool hasForm=settings.TryGetValue(AccountZeroForm.Key,out _);
        if(hasForm!=(m.TryGetProperty("hasAccountZeroForm",out var form) && form.ValueKind==JsonValueKind.True))throw Invalid();
        if(hasForm)AccountZeroForm.Read(settings.GetValueOrDefault(AccountZeroForm.Key)!);
        bool hasCsv=settings.TryGetValue(BankCsvLibrary.Key,out _);
        bool hasSettlements=settings.TryGetValue(ContractSettlement.Key,out var settlementData);
        bool hasArchive=settings.TryGetValue(ContractArchive.Key,out var archive);
        if(hasArchive!=(Count(m,"contentVersion")==15) || !hasArchive && hasSettlements!=(Count(m,"contentVersion")==14))throw Invalid();
        if(hasArchive)ContractArchive.Read(archive);
        if(hasSettlements)ContractSettlement.Read(settlementData);
        if((!hasArchive && !hasSettlements && hasCsv!=(Count(m,"contentVersion")==13)) || hasCsv!=m.TryGetProperty("csvBatchCount",out _))throw Invalid();
        if(hasCsv && BankCsvLibrary.Read(settings.GetValueOrDefault(BankCsvLibrary.Key)).Batches.Count!=Count(m,"csvBatchCount"))throw Invalid();
        var leave=SalaryDesktop.Core.LeaveRegister.Read(settings.GetValueOrDefault(SalaryDesktop.Core.LeaveRegister.Key));
        if((Count(m,"contentVersion")<13 && settings.TryGetValue(SalaryDesktop.Core.LeaveRegister.Key,out _) != (Count(m,"contentVersion")==12)) || leave.Rows.Count!=Count(m,"leavePayments"))throw Invalid();
        if(retained?.Leave!=true){
            foreach(var row in leave.Rows){
                profiles?.Leave(row);
                Person("إجازات",row.Name,"",row.Rank);
            }
        }
        int taxMonths=0;
        if(settings.TryGetValue("bankReconciliations",out var wrapped)){
            taxMonths=SalaryDesktop.Core.MobileTaxLedger.Read(wrapped).Count;
            byte[] bank=PlistData.Unwrap(wrapped);
            if(bank.Length>0){using var ledger=JsonDocument.Parse(bank);if(Count(ledger.RootElement,"version")!=1)throw Invalid();Insert(meta,"bank",Encoding.UTF8.GetString(bank));}
        }
        if(m.TryGetProperty("taxDepositMonths",out var expectedTax) && expectedTax.GetInt32()!=taxMonths)throw Invalid();
        var trust=ReadTrust(zip,version,settings.GetValueOrDefault(SalaryDesktop.Core.SalaryTrust.SettingsKey));
        if(trust!=null){
            var data=PlistData.Unwrap(trust);
            var ledger=data.Length==0 ? SalaryDesktop.Core.SalaryTrust.Empty : SalaryDesktop.Core.SalaryTrust.Decode(data);
            if(version>=15){
                if(m.GetProperty("salaryTrustEntries").GetInt32()!=ledger.Entries.Count ||
                    (Count(m,"contentVersion")<12 && (ledger.Version==2)!=(Count(m,"contentVersion")==11)))throw Invalid();
                using var bookIndex=Read(Entry("books/index.json"),bookLimit);
                var books=bookIndex.RootElement.Deserialize<List<SalaryDesktop.Core.ArchiveBook>>(new JsonSerializerOptions{PropertyNameCaseInsensitive=true})!;
                SalaryDesktop.Core.SalaryTrust.ValidateBooks(ledger,books);
            }
            if(data.Length>0 && retained?.Trust!=true){
                profiles?.Trust(ledger);
                foreach(var item in ledger.Entries)
                    Person("أمانات",item.Name,SalaryDesktop.Core.SalaryTrust.MonthLabel(item.Year,item.Month),Arabic.Money(item.Amount)+" · "+item.ImportedStatus+" · "+item.ImportedPaymentDate);
            }
        }
        if(settings.TryGetValue("reportHeader",out var head))Insert(meta,"header",PlistData.String(head));
        using var finish=Command("CREATE INDEX IF NOT EXISTS pay_name ON payidentity(personkey,period); CREATE INDEX IF NOT EXISTS d_name ON deductions(person_key(person)); CREATE INDEX IF NOT EXISTS d_month ON deductions(month); CREATE INDEX IF NOT EXISTS d_person ON deductions(person,agency,casekey); CREATE INDEX IF NOT EXISTS d_agency ON deductions(agency,period); UPDATE months SET actual=(SELECT count(*) FROM deductions WHERE month=months.name)");
        finish.ExecuteNonQuery();profiles?.Finish();token.ThrowIfCancellationRequested();tx.Commit();
    }
}
