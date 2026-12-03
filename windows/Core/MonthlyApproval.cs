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
        else if(!cancel && index<0)all.Add(record);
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
        SaveUnindexedSettings(source,changes,m=>{m["approvalCount"]=all.Count;if(count.HasValue)m["taxDepositMonths"]=count.Value;});
    }
}
