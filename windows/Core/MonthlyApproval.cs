using System.Text.Json;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record ApprovalLine(string Id,string Title,decimal Expected,decimal Current,decimal Deferred,string[] Books,string[] Notes,string? Category=null)
{
    public decimal Difference=>Expected-Current-Deferred;
}
public sealed record ApprovalEntry(string Title,string? Beneficiary,A.ExecutionAccount? Account,decimal Amount,string Category);
public sealed record ApprovalFile(string Title,string Ext,byte[] Data);
public sealed record MonthlyApproval(Guid Id,int Period,string Month,long ApprovedAt,long? CancelledAt,decimal Required,
    ApprovalLine[] Rows,string[] Warnings,string Payer,string PayerAccount,ApprovalEntry[] Entries,A.MobileTaxMonth? Tax,ApprovalFile[] Files)
{
    public const string Key="monthlyTransferApprovalsV1";
    internal static readonly JsonSerializerOptions Json=new(JsonSerializerDefaults.Web);
    public static List<MonthlyApproval> Read(A.BackupSnapshot? source)=>FromPlist(source?.SettingsPlists.GetValueOrDefault(Key));
    public static List<MonthlyApproval> FromPlist(byte[]? plist){
        if(plist==null)return [];
        var data=PlistData.Unwrap(plist);
        if(data.Length==0)return [];
        var records=JsonSerializer.Deserialize<List<MonthlyApproval>>(data,Json)
            ?? throw new InvalidDataException("تعذّرت قراءة اعتمادات الدفعات.");
        if(records.DistinctBy(x=>x.Id).Count()!=records.Count || records.Where(x=>x.CancelledAt==null).GroupBy(x=>x.Period).Any(g=>g.Count()>1))
            throw new InvalidDataException("تعارض في سجل الاعتمادات.");
        return records;
    }
    public decimal Covered=>Rows.Sum(r=>r.Current+r.Deferred);
}
public sealed partial class Store
{
    public static string? CashWarning(A.BackupSnapshot source,string month){
        int period=Arabic.Period(month);
        if(period<A.SalaryTrust.FirstCashMonth)return null;
        var expected=A.SalaryTrust.AddPayrollCash(A.SalaryTrust.Empty,period,source.Employees.Where(e=>e.Month==month));
        var stored=A.SalaryTrust.ReadFromBackup(source);
        static (string Name,long Amount)[] Values(A.SalaryTrustLedger ledger,int key)=>A.SalaryTrust.StatementRows(ledger,key)
            .Select(e=>(A.PersonProfiles.Key(e.Name),e.Amount)).Order().ToArray();
        var a=Values(expected,period);var b=Values(stored,period);
        return a.SequenceEqual(b)?null:$"اختلاف أسماء أو مبالغ الكاش عن قائمة الأمانات. الرواتب {a.Sum(x=>x.Amount)} والقائمة {b.Sum(x=>x.Amount)}. لا تتغيّر الأمانات بالاعتماد.";
    }
    public void ChangeApproval(A.BackupSnapshot source,MonthlyApproval record,bool cancel){
        if(cancel){PersistApproval(source,record,true);return;}
        foreach(var item in record.Entries)A.TransferPreparation.RequireMatchingBank(item.Account,item.Title);
        string month=record.Month;
        if(Active!=Path.GetDirectoryName(source.SourcePath))throw new IOException("تغيّرت بيانات الشهر بعد المراجعة.");
        var fresh=ReadSnapshot([month],null,source.SourcePath);
        var full=A.TransferPreparation.Prepare(fresh,month);
        A.TransferPreparation.RequireGroup(full);
        var split=ActiveBatch(fresh,month);
        var current=split?.Plan(false)??full;
        var bank=A.BankStatementCalculator.Calculate(fresh,month);
        if(split==null)foreach(var item in full.Entries)RequireExclusive(fresh,item,full);
        var entries=current.Entries.Select(e=>new ApprovalEntry(e.Title,e.Beneficiary,e.Account,e.Amount,JsonNamingPolicy.CamelCase.ConvertName(e.Group.ToString())));
        string? cash=CashWarning(fresh,month);
        if(!record.Entries.SequenceEqual(entries) || !record.Warnings.SequenceEqual(cash==null?[]:new[]{cash}) ||
            current.Payer!=full.Payer || current.PayerAccount!=full.PayerAccount)
            throw new InvalidDataException("تغيّرت تفاصيل الدفعة. أعد فحص الشهر.");
        if(split!=null && fresh.Months.Single(m=>m.Name==month).ImportedAt!=split.ImportedAt ||
            full.SourceWarnings.Count>0 || !bank.ExecutionMatched || bank.Treasury.Error!=null ||
            bank.MissingNet!=0 || bank.UnclassifiedCount!=0 || PendingNames(fresh,month).Length>0 ||
            record.Payer!=full.Payer || record.PayerAccount!=full.PayerAccount || record.Period!=Arabic.Period(month) ||
            record.Required<=0 || record.Required!=record.Covered || record.Rows.Length==0 ||
            record.Rows.Any(r=>r.Difference!=0 || r.Notes.Length!=0 || r.Books.Length==0) ||
            record.Rows.DistinctBy(r=>r.Id).Count()!=record.Rows.Length ||
            record.Required!=bank.BankTotal-bank.Card-bank.Manual.Total+record.Rows.Where(x=>x.Id.StartsWith("treasury_schools|")).Sum(x=>x.Expected))
            throw new InvalidDataException("تعذّر اعتماد الدفعة. راجع مطابقة المصادر وتغطية الكتب.");
        foreach(var e in full.Entries){
            var row=record.Rows.SingleOrDefault(r=>r.Id==e.Id);
            if(row==null || row.Expected!=e.Amount || row.Current!=current.Entries.Where(x=>x.Id==e.Id).Sum(x=>x.Amount))
                throw new InvalidDataException("راجع مبلغ وتوزيع "+e.Title);
        }
        if(record.Files.Length==0 || record.Files.Any(f=>f.Ext=="pdf"?!f.Data.AsSpan().StartsWith("%PDF-"u8):f.Ext!="csv") ||
            record.Rows.Where(r=>r.Current>0).SelectMany(r=>r.Books).Any(name=>!record.Files.Any(f=>f.Ext=="pdf"&&f.Title==name)))
            throw new InvalidDataException("ملفات الاعتماد ناقصة. راجع معاينة الكتب.");
        var csv=record.Files.Where(f=>f.Ext=="csv").ToList();
        var day=A.BankReconciliation.BaghdadDay(DateTimeOffset.FromUnixTimeSeconds(record.ApprovedAt));
        foreach(var group in new[]{A.TransferGroup.Rafidain,A.TransferGroup.OtherBanks}){
            if(!current.Entries.Any(e=>e.Group==group))continue;
            var expected=A.TransferPreparation.MakeCsv(current,group,day);
            if(csv.RemoveAll(f=>f.Data.SequenceEqual(expected))!=1)throw new InvalidDataException("راجع مطابقة ملف التحويل مع المجموعة.");
        }
        if(csv.Count!=0)throw new InvalidDataException("ملف تحويل زائد.");
        foreach(var file in record.Files.Where(f=>f.Ext=="pdf")){
            using var document=UglyToad.PdfPig.PdfDocument.Open(file.Data);
            if(document.NumberOfPages<1)throw new InvalidDataException("ملف الكتاب فارغ.");
        }
        PersistApproval(fresh,record,false);
    }

    internal void PersistApproval(A.BackupSnapshot source,MonthlyApproval record,bool cancel){
        var all=MonthlyApproval.Read(source);
        int index=all.FindIndex(r=>r.Period==record.Period && r.CancelledAt==null);
        if(cancel && index>=0 && all[index].Id==record.Id)all[index]=all[index] with{CancelledAt=DateTimeOffset.UtcNow.ToUnixTimeSeconds(),Files=[]};
        else if(!cancel && index<0){
            foreach(var entry in record.Entries)A.TransferPreparation.RequireMatchingBank(entry.Account,entry.Title);
            all.Add(record);
        }
        else throw new InvalidDataException("تغيّر اعتماد الشهر. أعد فتح الدفعة.");
        var changes=new Dictionary<string,byte[]>{{MonthlyApproval.Key,Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(all,MonthlyApproval.Json)))}};
        int? count=null;
        if(record.Period>202611){
            var key=A.BankReconciliation.SettingsKey;
            var previous=source.SettingsPlists.GetValueOrDefault(key);
            var months=A.MobileTaxLedger.Read(previous);
            months.Remove(record.Period);
            if(!cancel && record.Tax is {} tax)months.Add(record.Period,tax);
            changes[key]=A.MobileTaxLedger.WithRows(previous,months.Values);
            count=months.Count;
        }
        RefreshContractLists(source,all,changes,record.Period,record.Period);
        SaveUnindexedSettings(source,changes,m=>{m["approvalCount"]=all.Count;if(count.HasValue)m["taxDepositMonths"]=count.Value;});
    }

    void RefreshContractLists(A.BackupSnapshot source,List<MonthlyApproval> approvals,Dictionary<string,byte[]> changes,int first,int last,CancellationToken token=default)
    {
        var ledger=ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
        var relevant=approvals.Select(a=>a.Period).Concat(ledger.Where(p=>p.Value.BankManaged).Select(p=>A.MonthNames.SortKey(p.Key))).ToHashSet();
        foreach(var month in source.Months.Where(m=>m.EmployeeCount>0)){
            token.ThrowIfCancellationRequested();
            int period=A.MonthNames.SortKey(month.Name);
            if(period<202610 || period<first || period>last || !relevant.Contains(period))continue;
            var snapshot=source.Employees.Any(e=>e.Month==month.Name)?source:ReadSnapshot([month.Name],null,source.SourcePath,token);
            var (bank,people)=A.BankStatementCalculator.ContractList(snapshot,month.Name);
            UpdateContractRoster(snapshot,bank,people,approvals,changes);
        }
    }

    public A.BackupSnapshot ContractYearSnapshot(string month,CancellationToken token=default)
    {
        var source=Snapshot(token,month);
        int year=A.MonthNames.SortKey(month)/100;
        if(year<2026)return source;
        var changes=new Dictionary<string,byte[]>();
        RefreshContractLists(source,MonthlyApproval.Read(source),changes,year*100+1,year*100+12,token);
        token.ThrowIfCancellationRequested();
        if(changes.Count==0)return source;
        SaveUnindexedSettings(source,changes,m=>m["contentVersion"]=14);
        return Snapshot(token,month);
    }
}
