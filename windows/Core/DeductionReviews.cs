using System.Text.Json;
using System.Text.Json.Nodes;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;
public sealed partial class Store
{
    const string ReviewKey="deductionNameReviewsV1";
    static Dictionary<string,string[]> Reviews(IReadOnlyDictionary<string,byte[]> settings)=>
        settings.TryGetValue(ReviewKey,out var data)
        ?JsonSerializer.Deserialize<Dictionary<string,string[]>>(PlistData.Unwrap(data))??throw new InvalidDataException("تأكيدات الأسماء غير صالحة."):new();
    static byte[] EncodeReviews(Dictionary<string,string[]> data)=>Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(data)));
    public static A.PersonBankAudit[] PendingNames(A.BackupSnapshot s,string month){
        var previous=Reviews(s.SettingsPlists).GetValueOrDefault(Arabic.Period(month).ToString())??[];
        return A.PersonBankAudit.Check(s,month).Where(x=>x.Fingerprint==null||!previous.Contains(x.Fingerprint)).ToArray();
    }
    public void ConfirmDeductionName(A.BackupSnapshot source,string month,string fingerprint){
        var fresh=ReadSnapshot([month],null,source.SourcePath);
        if(string.IsNullOrEmpty(fingerprint)||!PendingNames(fresh,month).Any(x=>x.Fingerprint==fingerprint))
            throw new InvalidDataException("تغيّرت مطابقة الاسم. أعد المراجعة.");
        var reviews=Reviews(fresh.SettingsPlists);
        string key=Arabic.Period(month).ToString();
        reviews[key]=[..reviews.GetValueOrDefault(key)??[],fingerprint];
        SaveUnindexedSettings(source,new Dictionary<string,byte[]>{{ReviewKey,EncodeReviews(reviews)}});
    }

    static void RevokeImportedMonth(Dictionary<string,byte[]> settings,int period){
        var reviews=Reviews(settings);
        if(reviews.Remove(period.ToString()))settings[ReviewKey]=EncodeReviews(reviews);
        if(!settings.TryGetValue(MonthlyApproval.Key,out var bytes))return;
        var records=MonthlyApproval.FromPlist(bytes);
        int index=records.FindIndex(r=>r.Period==period && r.CancelledAt==null);
        if(index<0)return;
        var json=JsonNode.Parse(PlistData.Unwrap(bytes))!.AsArray();
        var record=json[index]!.AsObject();
        void Set(string key,JsonNode value)=>record[record.Select(p=>p.Key).FirstOrDefault(k=>k.Equals(key,StringComparison.OrdinalIgnoreCase))??key]=value;
        Set("cancelledAt",DateTimeOffset.UtcNow.ToUnixTimeSeconds());
        Set("files",new JsonArray());
        settings[MonthlyApproval.Key]=Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(json)));
        // Archive the linked approved list before revoking its monthly source.
        if(settings.TryGetValue(ContractSettlement.Key,out var raw)){
            var book=ContractSettlement.Read(raw);
            if(book.TryGetValue(records[index].Month,out var prior) && prior.BankManaged && prior.ApprovedRows!=null){
                var history=ContractArchive.Read(settings.GetValueOrDefault(ContractArchive.Key));
                if(history.Remember(records[index].Month,prior))settings[ContractArchive.Key]=history.Encode();
                book[records[index].Month]=prior with{ApprovedRows=null};
                settings[ContractSettlement.Key]=Plist(new NSData(ContractSettlement.Encode(book)));
            }
        }
        if(period>202611 && settings.TryGetValue(A.BankReconciliation.SettingsKey,out var ledger)){
            var months=A.MobileTaxLedger.Read(ledger);
            if(months.Remove(period))settings[A.BankReconciliation.SettingsKey]=A.MobileTaxLedger.WithRows(ledger,months.Values);
        }
    }
}