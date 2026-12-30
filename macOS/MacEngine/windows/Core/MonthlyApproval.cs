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
    // Called inside Rewrite, so a failed payroll/deductions import cannot cancel the previous batch.
    public void ConfirmDeductionName(A.BackupSnapshot source,string month,string token){
        int period=Arabic.Period(month);
        if(MonthlyApproval.Read(source).Any(x=>x.Period==period && x.CancelledAt==null) ||
            !A.ApprovalChecks.Inspect(source,month).Reviews.Any(x=>!x.Confirmed && x.Token==token))
            throw new InvalidDataException("تغيّرت المطابقة أو سبق تأكيدها. راجع الشهر مجدداً.");
        var key=A.ApprovalChecks.ReviewKey;
        var values=A.ApprovalChecks.Decisions(source.SettingsPlists.GetValueOrDefault(key));
        string label=period.ToString(System.Globalization.CultureInfo.InvariantCulture);
        if(!values.TryGetValue(label,out var set))values[label]=set=[];
        set.Add(token);
        SaveUnindexedSettings(source,new Dictionary<string,byte[]>{{key,Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(values)))}});
    }

    static void CancelImportedApproval(Dictionary<string,byte[]> settings,string month)
    {
        int period=Arabic.Period(month);
        var reviewKey=A.ApprovalChecks.ReviewKey;
        var reviews=A.ApprovalChecks.Decisions(settings.GetValueOrDefault(reviewKey));
        if(reviews.Remove(period.ToString(System.Globalization.CultureInfo.InvariantCulture))){
            if(reviews.Count==0)settings.Remove(reviewKey);
            else settings[reviewKey]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(reviews)));
        }
        var history=MonthlyApproval.FromPlist(settings.GetValueOrDefault(MonthlyApproval.Key));
        int i=history.FindIndex(r=>r.Period==period && r.CancelledAt==null);
        if(i<0)return;
        var prior=history[i];
        history[i]=prior with {CancelledAt=DateTimeOffset.UtcNow.ToUnixTimeSeconds(),Files=[]};
        settings[MonthlyApproval.Key]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(history,MonthlyApproval.Json)));
        if(period>202611 && settings.TryGetValue(A.BankReconciliation.SettingsKey,out var bank)){
            var taxes=A.MobileTaxLedger.Read(bank);
            if(taxes.Remove(period))settings[A.BankReconciliation.SettingsKey]=A.MobileTaxLedger.WithRows(bank,taxes.Values);
        }
        var book=ContractSettlement.Read(settings.GetValueOrDefault(ContractSettlement.Key));
        if(book.TryGetValue(prior.Month,out var old) && old.BankManaged && old.ApprovedRows!=null){
            var archive=ContractArchive.Read(settings.GetValueOrDefault(ContractArchive.Key));
            if(archive.Remember(prior.Month,old))settings[ContractArchive.Key]=archive.Encode();
            book[prior.Month]=old with {ApprovedRows=null};
            settings[ContractSettlement.Key]=Plist(new NSData(ContractSettlement.Encode(book)));
        }
    }

    public void ChangeApproval(A.BackupSnapshot source,MonthlyApproval record,bool cancel){
        var all=MonthlyApproval.Read(source);
        int index=all.FindIndex(r=>r.Period==record.Period && r.CancelledAt==null);
        if(cancel && index>=0 && all[index].Id==record.Id)all[index]=all[index] with{CancelledAt=DateTimeOffset.UtcNow.ToUnixTimeSeconds(),Files=[]};
        else if(!cancel && index<0){
            if(A.TransferPreparation.AccountConflict(record.Entries.Select(e=>(e.Title,e.Account))) is {} conflict)
                throw new InvalidDataException(conflict);
            foreach(var entry in record.Entries)
                if(entry.Account is { Iban.Length:>0, Swift.Length:>0 } a && !A.TransferPreparation.SwiftMatchesIban(a.Iban,a.Swift))
                    throw new InvalidDataException(entry.Title+" · رمز SWIFT لا يطابق مصرف الآيبان.");
            foreach(var file in record.Files)
                if(string.Equals(file.Ext,"csv",StringComparison.OrdinalIgnoreCase))A.TransferPreparation.CheckSavedCsv(file.Data);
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
