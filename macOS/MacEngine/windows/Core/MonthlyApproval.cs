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
    public void ChangeApproval(A.BackupSnapshot source,MonthlyApproval record,bool cancel){
        var all=MonthlyApproval.Read(source);
        int index=all.FindIndex(r=>r.Period==record.Period && r.CancelledAt==null);
        if(cancel && index>=0 && all[index].Id==record.Id)all[index]=all[index] with{CancelledAt=DateTimeOffset.UtcNow.ToUnixTimeSeconds(),Files=[]};
        else if(!cancel && index<0){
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
