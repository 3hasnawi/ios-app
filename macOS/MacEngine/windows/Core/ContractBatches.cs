using System.Buffers.Binary;
using System.Runtime.InteropServices;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record SplitRow(int Id,string Name,string Rank,string Workplace,decimal Amount,string Note,string Entity,string PersonKey);
public sealed record SplitGroup(string Kind,string Month,string Title,int Count,decimal Total,bool ByEntity=false);
public sealed record SplitEntity(SplitGroup Group,A.ExecutionAccount? Account,string Category,int MissingAmounts,string? BeneficiaryName,string? PayrollRecipient,bool DuplicateSource);
public sealed record SplitPart(SplitEntity Entity,SplitRow[] Current,SplitRow[] Deferred)
{
    public A.TransferEntry? Portion(bool deferred){
        var entity=Entity;var group=entity.Group;var rows=deferred?Deferred:Current;
        bool fixedAmount=entity.PayrollRecipient!=null&&entity.PayrollRecipient!="fundDonations";
        if(fixedAmount?deferred:rows.Length==0)return null;
        return new((entity.PayrollRecipient==null?"deduction|"+group.Title:"payroll|"+entity.PayrollRecipient),group.Month,group.Title,
            fixedAmount?group.Total:rows.Sum(x=>x.Amount),fixedAmount?group.Count:rows.DistinctBy(x=>x.PersonKey).Count(),entity.MissingAmounts,
            entity.Account,Enum.Parse<A.TransferGroup>(entity.Category,true),entity.BeneficiaryName,entity.DuplicateSource);
    }
}
public sealed record ContractBatch(string Id,string Month,double ImportedAt,double Created,JsonObject Figures,string Payer,string Iban,byte[] Links,SplitPart[] Parts)
{
    [System.Text.Json.Serialization.JsonIgnore] public decimal Guarantee=>(decimal?)Figures["contractOverrideTotal"]??((decimal?)Figures["contractNominalShare"]??(decimal?)Figures["availableContractNominalShare"]??0)+(decimal)Figures["contractRetirement"]!;
    [System.Text.Json.Serialization.JsonIgnore] public decimal Held=>Guarantee+Parts.Sum(p=>p.Deferred.Sum(r=>r.Amount));
    public A.TransferSnapshot Plan(bool deferred)=>new(Month,Payer,Iban,Parts.Select(p=>p.Portion(deferred)).OfType<A.TransferEntry>().ToArray(),[],"0"+Arabic.Period(Month)+(deferred?"2":"1"));
}
public sealed record ContractLetterImpact(string Title,decimal Before,decimal Deferred,IReadOnlyList<A.TransferEntry> Recipients)
{
    public decimal Current=>Before-Deferred;
    public static List<ContractLetterImpact> For(ContractBatch batch){
        var result=new List<ContractLetterImpact>();
        // يشمل أصل الكتاب كل مستلميه حتى إن لم يكن لبعضهم مبلغ مؤجل.
        var groups=batch.Parts.GroupBy(p=>(p.Entity.Category,Individual:p.Entity.Category=="anbar"?p.Entity.Group.Title:""));
        foreach(var group in groups.OrderBy(g=>g.Key.Category switch{"rafidain"=>0,"otherBanks"=>1,_=>2})){
            var held=group.Select(p=>p.Portion(true)).OfType<A.TransferEntry>().ToList();
            if(held.Count==0)continue;
            var title=group.Key.Category switch{
                "rafidain"=>"كتاب الرافدين","otherBanks"=>"كتاب الرشيد والمصارف الأخرى",
                "anbar"=>"كتاب منفرد · "+group.Key.Individual,_=>throw new InvalidDataException("مجموعة غير معروفة في الدفعة المؤجلة.")};
            result.Add(new(title,group.Sum(p=>p.Entity.Group.Total),held.Sum(e=>e.Amount),held));
        }
        if(batch.Guarantee>0)result.Add(new("كتاب ضمان العقود",batch.Guarantee,batch.Guarantee,[]));
        return result;
    }
}
public sealed partial class Store
{
    const string ContractKey="contractTransferBatchesV1";
    internal static readonly DateTime AppleEpoch=new(2001,1,1,0,0,0,DateTimeKind.Utc);
    // COMPRESSION_LZFSE in the macOS SDK. Keep the original length and SHA-256 envelope.
    [DllImport("/usr/lib/libcompression.dylib",CallingConvention=CallingConvention.Cdecl)] static extern nuint compression_decode_buffer([Out]byte[] dst,nuint dstLength,byte[] src,nuint srcLength,IntPtr scratch,int algorithm);
    [DllImport("/usr/lib/libcompression.dylib",CallingConvention=CallingConvention.Cdecl)] static extern nuint compression_encode_buffer([Out]byte[] dst,nuint dstLength,byte[] src,nuint srcLength,IntPtr scratch,int algorithm);
    static byte[] Packed(byte[] bytes,bool encode){
        const int limit=64*1024*1024;
        if(encode){
            if(bytes.Length==0||bytes.Length>limit)throw new InvalidDataException();
            var buf=new byte[checked(bytes.Length+4096)];int size=checked((int)compression_encode_buffer(buf,(nuint)buf.Length,bytes,(nuint)bytes.Length,IntPtr.Zero,0x801));
            if(size<=0)throw new InvalidDataException("تعذّر ضغط الدفعة.");
            var result=new byte[36+size];BinaryPrimitives.WriteInt32BigEndian(result,bytes.Length);SHA256.HashData(bytes,result.AsSpan(4,32));buf.AsSpan(0,size).CopyTo(result.AsSpan(36));return result;
        }
        if(bytes.Length<=36)throw new InvalidDataException();int length=BinaryPrimitives.ReadInt32BigEndian(bytes);
        if(length<=0||length>limit)throw new InvalidDataException();
        var outbuf=new byte[length+1];var input=bytes[36..];var count=compression_decode_buffer(outbuf,(nuint)outbuf.Length,input,(nuint)input.Length,IntPtr.Zero,0x801);
        if(count!=(nuint)length||!SHA256.HashData(outbuf.AsSpan(0,length)).AsSpan().SequenceEqual(bytes.AsSpan(4,32)))throw new InvalidDataException("بصمة دفعة العقود غير مطابقة.");
        return outbuf[..length];
    }
    internal static byte[] Plist(NSObject value){using var stream=new MemoryStream();PropertyListParser.SaveAsBinary(value,stream);return stream.ToArray();}
    static byte[] PayerNameSetting(string payer){
        if(string.IsNullOrWhiteSpace(payer)||payer.IndexOfAny(['|','\n','\r','"'])>=0)
            throw new InvalidDataException("راجع اسم الجهة الدافعة.");
        return Plist(new NSString(payer.Trim()));
    }
    static byte[] PayerIbanSetting(string iban){
        string normal=A.TransferPreparation.NormalizeAccount(iban);
        if(!A.TransferPreparation.ValidIban(normal))throw new InvalidDataException("راجع آيبان الجهة الدافعة.");
        return Plist(new NSString(normal));
    }
    public void SaveBankStatementSettings(A.BackupSnapshot source,string month,A.BankManualAmounts? amounts,string payer,string iban,A.GroupLetterSettingsReader.Committee? committee=null, IReadOnlyList<A.BankAddition>? items=null){
        var changes=new Dictionary<string,byte[]>();
        if(committee!=null){
            var names=new[]{committee.First,committee.Second,committee.Third};
            if(names.Any(n=>n.Length>500 || n.Contains('\0')))throw new InvalidDataException("راجع طول ونص التواقيع.");
            if(committee!=(A.GroupLetterSettingsReader.BankCommittee(source)??new("","",""))){
                var root=LetterData(source,BuiltinKey);
                root["common"]??=new JsonObject();
                var fields=root["bankCommittee"]?.AsObject()??new JsonObject();
                fields["first"]=committee.First;
                fields["second"]=committee.Second;
                fields["third"]=committee.Third;
                root["bankCommittee"]??=fields;
                if(root["individual"] is JsonObject books)
                    foreach(var (_,book) in books)
                        if(book is JsonObject item && item.ContainsKey("manualCommittee"))item["manualCommittee"]=false;
                changes[BuiltinKey]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(root)));
            }
        }
        var account=A.TransferPreparation.Payer(source);
        if(payer.Trim()!=account.Name.Trim())changes["bankStatementAccountName"]=PayerNameSetting(payer);
        if(A.TransferPreparation.NormalizeAccount(iban)!=A.TransferPreparation.NormalizeAccount(account.Iban))
            changes["bankStatementIBAN"]=PayerIbanSetting(iban);
        if(amounts!=null && (items!=null || amounts!=A.BankStatementCalculator.Manual(source,month)))
            changes[A.BankStatementCalculator.ManualSettingsKey]=Plist(new NSData(A.BankStatementCalculator.UpdatedManualJson(source,month,amounts,items)));
        if(changes.Count>0 || bookWorkspace)SaveUnindexedSettings(source,changes);
    }
    public void UnlinkTransferAccount(A.BackupSnapshot snapshot,A.TransferEntry entry,string expected){
        const string key="transferPayrollAccountLinks";
        var links=A.TransferPreparation.SettingDictionary(snapshot,key);
        var source=A.TransferPreparation.AccountLinkKey(entry);
        if(!links.TryGetValue(source,out var linked) || linked!=expected)
            throw new InvalidDataException("تغيّر ربط الحساب. افتح الجهة من جديد.");
        links.Remove(source);
        SaveUnindexedSettings(snapshot,new Dictionary<string,byte[]>{{key,Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(links)))}});
    }
    public void SaveAccounts(A.BackupSnapshot s,string payer,string iban,IReadOnlyCollection<A.ExecutionAccount> accounts,IReadOnlyDictionary<string,string>? addedLinks=null){
        var previous=s.Accounts.ToHashSet();
        if(accounts.Any(a=>!previous.Contains(a) && a.Iban.Length>0 && a.Swift.Length>0 && !A.TransferPreparation.SwiftMatchesIban(a.Iban,a.Swift)))
            throw new InvalidDataException("راجع مطابقة رموز SWIFT لمصارف الآيبان.");
        var keys=accounts.Select(a=>A.PayrollAnalysis.Normalize(a.Entity)).ToHashSet();if(keys.Contains("")||keys.Count!=accounts.Count)throw new InvalidDataException("اسم حساب مكرر أو فارغ.");
        // A link requires the saved bank statement payer and must never overwrite it.
        var settings=new Dictionary<string,byte[]>();
        if(addedLinks==null){
            settings["bankStatementAccountName"]=PayerNameSetting(payer);
            settings["bankStatementIBAN"]=PayerIbanSetting(iban);
        }else{
            var current=A.TransferPreparation.Payer(s);
            _=PayerNameSetting(current.Name);
            _=PayerIbanSetting(current.Iban);
            var links=s.SettingsPlists.TryGetValue("transferPayrollAccountLinks",out var old)?JsonSerializer.Deserialize<Dictionary<string,string>>(((NSData)SalaryDesktop.Core.AccountingPlist.Parse(old)).Bytes)!:new();
            foreach(var (k,v) in addedLinks){if(!keys.Contains(v))throw new InvalidDataException("حساب الربط غير موجود.");links[k]=v;}
            settings["transferPayrollAccountLinks"]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(links)));
        }
        SaveUnindexedSettings(s,settings,accounts:accounts);
    }
    static List<NSDictionary> ContractRecords(A.BackupSnapshot s){
        if(!s.SettingsPlists.TryGetValue(ContractKey,out var bytes))return [];
        var root=(NSDictionary)SalaryDesktop.Core.AccountingPlist.Parse(((NSData)SalaryDesktop.Core.AccountingPlist.Parse(bytes)).Bytes);
        return ((NSArray)root["records"]).Cast<NSDictionary>().ToList();
    }
    static void CheckRestoredTransfers(string before,string after){
        static byte[]? Ledger(string path){
            using var zip=ZipFile.OpenRead(path);
            var settings=ReadSettings(zip);
            return settings?.GetValueOrDefault(ContractKey) is {} raw?((NSData)SalaryDesktop.Core.AccountingPlist.Parse(raw)).Bytes:null;
        }
        var old=Ledger(before);if(old==null)return;
        static Dictionary<string,(string Month,byte[] Payload)> Batches(byte[] ledger){
            var root=(NSDictionary)SalaryDesktop.Core.AccountingPlist.Parse(ledger);
            return ((NSArray)root["records"]).Cast<NSDictionary>().ToDictionary(r=>r["id"].ToString()!,
                r=>(r["month"].ToString()!,((NSData)r["compressed"]).Bytes),StringComparer.OrdinalIgnoreCase);
        }
        var saved=Batches(old);
        if(saved.Count==0)return;
        var next=Ledger(after);
        var recovered=next==null?new Dictionary<string,(string Month,byte[] Payload)>():Batches(next);
        foreach(var (id,batch) in saved){
            if(!recovered.TryGetValue(id,out var copy))
                throw new InvalidDataException($"النسخة المختارة تفتقد دفعة العقود المحفوظة لشهر {batch.Month}. أُوقفت العملية لحفظ الدفعة.");
            if(!copy.Payload.AsSpan().SequenceEqual(batch.Payload))
                throw new InvalidDataException($"تختلف بيانات دفعة العقود المحفوظة لشهر {batch.Month}. أُوقفت العملية لحفظ الدفعة.");
        }
        var dates=ContractDates.Values(next!).ToDictionary(pair=>(pair.Key.Item1.ToUpperInvariant(),pair.Key.Item2),pair=>pair.Value);
        foreach(var (key,value) in ContractDates.Values(old)){
            if(key.Item2=="reviewedImport" || dates.TryGetValue((key.Item1.ToUpperInvariant(),key.Item2),out var restored)&&restored==value)continue;
            var field=key.Item2 switch{
                "importedAt"=>"تاريخ استيراد الدفعة","cancelledAt"=>"تاريخ إلغائها",
                var k when k.StartsWith("prepared|")=>"تاريخ تجهيز "+k[9..],
                var k when k.StartsWith("confirmed|")=>"تاريخ تأكيد "+k[10..],_=>"حالة التنفيذ"};
            throw new InvalidDataException($"دفعة عقود {saved[key.Item1].Month} · {field} مفقود أو مختلف في النسخة المختارة. أُوقفت العملية لحفظ حالة الدفعة.");
        }
    }
    public sealed record CancelledContract(string Id,string Month,decimal Held,DateTime Cancelled,int Prepared,int Confirmed)
    {
        public string Amount=>Arabic.Money(Held);
        public string Date=>Cancelled.ToString("d");
    }
    static bool RemovedFromHistory(NSDictionary record)=>
        record.ContainsKey("removedFromHistory") && record["removedFromHistory"].Equals(new NSNumber(true));
    public static IReadOnlyList<CancelledContract> CancelledContracts(A.BackupSnapshot snapshot) =>
        ContractRecords(snapshot).Where(r=>r.ContainsKey("cancelledAt") && !RemovedFromHistory(r)).Select(r=>new CancelledContract(
            r["id"].ToString()!,r["month"].ToString()!,decimal.Parse(r["held"].ToString()!,System.Globalization.CultureInfo.InvariantCulture),
            ((NSDate)r["cancelledAt"]).Date.ToLocalTime(),((NSDictionary)r["prepared"]).Count,((NSDictionary)r["confirmed"]).Count))
            .OrderByDescending(row=>row.Cancelled).ToList();
    public static bool HasCancelledConfirmation(A.BackupSnapshot snapshot,string month)=>
        ContractRecords(snapshot).Any(r=>r.ContainsKey("cancelledAt") && r["month"].ToString()==month && ((NSDictionary)r["confirmed"]).Count>0);

    public void DeleteCancelledContract(A.BackupSnapshot snapshot,string id){
        var records=ContractRecords(snapshot);
        var item=records.SingleOrDefault(r=>string.Equals(r["id"].ToString(),id,StringComparison.OrdinalIgnoreCase));
        if(item==null || !item.ContainsKey("cancelledAt"))throw new InvalidDataException("اختر دفعة عقود ملغاة من السجل.");
        item["removedFromHistory"]=new NSNumber(true);
        SaveContractRecords(snapshot,records);
    }

    static NSDictionary? ActiveRecord(IEnumerable<NSDictionary> records,string month)=>records.SingleOrDefault(r=>r["month"].ToString()==month&&!r.ContainsKey("cancelledAt"));
    public static ContractBatch? ActiveBatch(A.BackupSnapshot s,string month){
        var r=ActiveRecord(ContractRecords(s),month);if(r==null)return null;
        var b=JsonSerializer.Deserialize<ContractBatch>(Packed(((NSData)r["compressed"]).Bytes,false),IosJson)??throw new InvalidDataException();
        if(b.Month!=month||b.Id!=r["id"].ToString()||b.Held!=decimal.Parse(r["held"].ToString()!,System.Globalization.CultureInfo.InvariantCulture))throw new InvalidDataException("دفعة العقود لا تطابق سجلها.");
        return b;
    }
    public static ContractBatch PrepareBatch(A.BackupSnapshot s,string month,bool allowEmpty=false){
        var t=A.TransferPreparation.Prepare(s,month);var bank=A.BankStatementCalculator.Calculate(s,month);
        if(!A.TransferPreparation.ValidIban(t.PayerAccount)||string.IsNullOrWhiteSpace(t.Payer)||bank.ContractOverrideStale||bank.MissingContractNominal>0&&bank.ManualContractOverride==null)throw new InvalidDataException("راجع الحساب الدافع واعتماد ضمان العقود.");
        if(t.SourceWarnings.Count>0)throw new InvalidDataException(string.Join("\n",t.SourceWarnings));
        if(!bank.ExecutionMatched||s.Employees.All(p=>p.Month!=month))throw new InvalidDataException("راجع تطابق استقطاعات المصارف مع جهات التنفيذ.");
        var employees=s.Employees.Where(p=>p.Month==month).ToLookup(p=>Arabic.Match(p.Name));
        static bool Contract(string rank,string person)=>A.RankOrder.IsDeferredContract(rank)
            ??throw new InvalidDataException($"راجع رتبة {person} قبل الفصل: {rank}");
        var cuts=s.Deductions.Where(d=>d.Month==month&&!A.PayrollAnalysis.IsInactive(d)).ToLookup(d=>d.Title);
        var parts=new List<SplitPart>();int serial=0;
        foreach(var e in t.Entries){
            if(e.Group==A.TransferGroup.Unresolved||A.TransferPreparation.Issues(e).Count>0)throw new InvalidDataException("راجع حساب ومبلغ "+e.Title);
            var current=new List<SplitRow>();var deferred=new List<SplitRow>();
            void Add(string name,string rank,string place,decimal? amount,string note){
                if(amount is null or <=0||amount!=decimal.Truncate(amount.Value))throw new InvalidDataException("راجع مبلغ "+name);
                (Contract(rank,name)?deferred:current).Add(new(++serial,name,rank,place,amount.Value,note,e.Title,Arabic.Match(name)));
            }
            string? recipient=e.Id.StartsWith("payroll|")?e.Id[8..]:null;
            if(recipient==null)foreach(var d in cuts[e.Title]){
                var matches=employees[Arabic.Match(d.Name)].ToArray();if(matches.Length>1)throw new InvalidDataException("هوية مكررة: "+d.Name);
                var p=matches.FirstOrDefault();string rank=string.IsNullOrWhiteSpace(d.Rank)?p?.Rank??"":d.Rank;
                if(!string.IsNullOrWhiteSpace(p?.Rank)&&Contract(rank,d.Name)!=Contract(p.Rank,d.Name))throw new InvalidDataException("تعارض رتبة "+d.Name);
                Add(d.Name,rank,p?.Workplace??"",d.Amount,d.Note);
            }
            if(recipient=="fundDonations")foreach(var p in s.Employees.Where(p=>p.Month==month)){
                var f=WorkReports.Fields(p);var aliases=new[]{"صندوق الشهداء","صندوق شهداء الشرطة"};
                var raw=aliases.Select(a=>f.GetValueOrDefault(Arabic.Key(a))).FirstOrDefault(x=>!string.IsNullOrWhiteSpace(x));
                var amount=raw==null?(p.Items==null?0:JsonSerializer.Deserialize<Dictionary<string,decimal>>(p.Items)!.Where(k=>aliases.Any(a=>Arabic.Key(a)==Arabic.Key(k.Key))).Select(k=>k.Value).FirstOrDefault()):A.PayrollSpreadsheet.ParseMoney(raw)??throw new InvalidDataException("مبلغ صندوق غير صالح.");
                if(amount!=0)Add(p.Name,p.Rank,p.Workplace,amount,"");
            }
            if((recipient==null||recipient=="fundDonations")&&current.Concat(deferred).Sum(r=>r.Amount)!=e.Amount)throw new InvalidDataException("مجموع الجزأين لا يطابق "+e.Title);
            var entity=new SplitEntity(new("deductions",month,e.Title,e.People,e.Amount),e.Account,JsonNamingPolicy.CamelCase.ConvertName(e.Group.ToString()),0,e.Beneficiary,recipient,e.DuplicateSource);
            parts.Add(new(entity,current.OrderBy(r=>r.Name,StringComparer.Create(new("ar-IQ"),false)).ToArray(),deferred.OrderBy(r=>r.Name,StringComparer.Create(new("ar-IQ"),false)).ToArray()));
        }
        var food=new A.FoodContractReport.Split(bank.Breakdown["شركة عراق الجوال"]);
        var figures=JsonSerializer.SerializeToNode(new{month,foodFund=food.Fund,foodTax=food.Tax,foodCompany=food.Company,healthcare=bank.Breakdown["الرعاية الصحية"],policeFundDonations=bank.Breakdown["صندوق شهداء الشرطة"],sports=bank.Breakdown["النشاط الرياضي"],incomeTax=bank.Breakdown["الضريبة"],socialProtection=bank.Breakdown["الحماية الاجتماعية"],contractNominalShare=bank.MissingContractNominal==0?(decimal?)bank.ContractNominalShare:null,contractRetirement=bank.ContractRetirement,payrollCash=bank.Cash,contractOverrideTotal=bank.ManualContractOverride?.Total,contractOverrideSnapshot=bank.ManualContractOverride,contractOverrideStale=false,missingContractNominal=bank.MissingContractNominal,availableContractNominalShare=bank.ContractNominalShare,contractNominalReviewed=bank.MissingContractNominal>0&&bank.ManualContractOverride!=null},IosJson)!.AsObject();
        var b=new ContractBatch(Guid.NewGuid().ToString().ToUpperInvariant(),month,s.Months.Single(m=>m.Name==month).ImportedAt,NowIos,figures,t.Payer,t.PayerAccount,
            s.SettingsPlists.TryGetValue("transferPayrollAccountLinks",out var links)?((NSData)SalaryDesktop.Core.AccountingPlist.Parse(links)).Bytes:[],parts.ToArray());
        if(!allowEmpty && b.Held<=0)throw new InvalidDataException("لا توجد استقطاعات عقود للتأجيل.");return b;
    }
    public static DateTime? PreparedDate(A.BackupSnapshot s,string month,string key){
        var record=ActiveRecord(ContractRecords(s),month);if(record==null)return null;
        var map=(NSDictionary)record["prepared"];return map.ContainsKey(key)?((NSDate)map[key]).Date.ToLocalTime():null;
    }
    static NSDictionary NewRecord(ContractBatch insert){
        var month=insert.Month;
            var rec=new NSDictionary();rec["month"]=new NSString(month);rec["id"]=new NSString(insert.Id);rec["held"]=new NSNumber((long)insert.Held);
            rec["importedAt"]=new NSDate(AppleEpoch.AddSeconds(insert.ImportedAt));rec["prepared"]=new NSDictionary();rec["confirmed"]=new NSDictionary();
            rec["compressed"]=new NSData(Packed(JsonSerializer.SerializeToUtf8Bytes(insert,IosJson),true));return rec;
    }

    // Called only in the isolated import store, once all files for the period have landed.
    public string RefreshImportedSplit(string month,bool requireValid=false){
        var s=Snapshot(month);
        var records=ContractRecords(s);
        var old=ActiveRecord(records,month);
        if(old==null)return "";
        var prepared=((NSDictionary)old["prepared"]).Count>0;
        if(((NSDictionary)old["confirmed"]).Count>0)
            return month+" · يوجد تنفيذ مؤكد. راجع الدفعات المؤجلة قبل إعادة الفصل لتجنب تكرار التحويل.";
        ContractBatch next;
        try{next=PrepareBatch(s,month,allowEmpty:true);}
        catch(InvalidDataException ex){
            if(requireValid)throw new InvalidDataException(month+" · تعذّر تحديث الفصل. راجع الدفعات المؤجلة أو ألغِ الفصل قبل تعديل الحساب. "+ex.Message);
            return month+" · توقّف تصدير الفصل السابق. "+ex.Message+" راجع بيانات الشهر والربط ثم أعد الاستيراد.";
        }
        if(prepared)old["cancelledAt"]=new NSDate(DateTime.UtcNow);
        else records.Remove(old);
        if(next.Held>0)records.Insert(0,NewRecord(next));
        SaveContractRecords(s,records,next.Held>0?next:null);
        return month+(next.Held>0?" · أُعيد فصل العقود تلقائياً. المؤجل "+next.Held.ToString("N0")+" د.ع":" · أُلغي الفصل لعدم بقاء مبالغ مؤجلة.")+
            (prepared?" لا تستخدم الملفات السابقة. أعد التصدير.":"");
    }

    public void UpdateBatch(A.BackupSnapshot s,string month,ContractBatch? insert=null,string? prepared=null,DateTime? date=null){
        if(prepared==null && MonthlyApproval.Read(s).Any(r=>r.Month==month && r.CancelledAt==null))
            throw new InvalidDataException("ألغِ اعتماد الدفعة الشاملة قبل تعديل فصل العقود.");
        var records=ContractRecords(s);var active=ActiveRecord(records,month);
        if(insert!=null){
            if(active!=null||insert.Month!=month)throw new InvalidDataException();
            records.Insert(0,NewRecord(insert));
        }else if(active==null)throw new InvalidDataException();
        else if(prepared!=null){var issued=(NSDictionary)active["prepared"];if(!issued.ContainsKey(prepared))issued[prepared]=new NSDate(date!.Value.ToUniversalTime());}
        else if(((NSDictionary)active["prepared"]).Count==0)records.Remove(active);
        else active["cancelledAt"]=new NSDate(DateTime.UtcNow);
        SaveContractRecords(s,records,insert);
    }

    void SaveContractRecords(A.BackupSnapshot s,List<NSDictionary> records,ContractBatch? insert=null){
        var data=new NSDictionary();data["version"]=new NSNumber(records.Any(r=>r.ContainsKey("cancelledAt"))?2:1);data["records"]=new NSArray(records.ToArray());
        var markers=new List<string>();
        foreach(var r in records){var id=r["id"].ToString();if(r.ContainsKey("cancelledAt"))markers.Add(id+"|cancelled");
            foreach(var k in ((NSDictionary)r["prepared"]).Keys)markers.Add(id+"|P|"+k);foreach(var k in ((NSDictionary)r["confirmed"]).Keys)markers.Add(id+"|C|"+k);}
        var ledger=Plist(data);
        var dates=s.SettingsPlists.TryGetValue(ContractKey,out var original)?ContractDates.Values(((NSData)SalaryDesktop.Core.AccountingPlist.Parse(original)).Bytes):new();
        if(insert!=null)dates[(insert.Id,"importedAt")]=BitConverter.DoubleToInt64Bits(insert.ImportedAt);
        ContractDates.Restore(ledger,dates);
        Rewrite(Path.GetDirectoryName(s.SourcePath),null,new Dictionary<string,byte[]>{{ContractKey,records.Count==0?[]:Plist(new NSData(ledger))}},m=>{
            m["contractBatchCount"]=records.Count;m["contractExecutionMarkers"]=JsonSerializer.SerializeToNode(markers.Order(StringComparer.Ordinal));if((int)m["version"]!<14)m["version"]=records.Count==0?12:13;});
    }
}
