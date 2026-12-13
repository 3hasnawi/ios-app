using System.Text.Json;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;
public sealed partial class Store
{
    public void SaveLeavePayments(A.BackupSnapshot? source,IReadOnlyList<A.LeavePayment> incoming,bool replace = false)
    {
        var ledger=A.LeaveRegister.Read(source?.SettingsPlists.GetValueOrDefault(A.LeaveRegister.Key));
        var revision=source==null?null:Path.GetDirectoryName(source.SourcePath);
        if(Active!=revision)throw new IOException("تغيّرت البيانات. أعد فتح الكشف.");
        if(incoming.Count==0 && !replace)throw new InvalidDataException("الملف لا يحتوي على دفعات.");
        if(replace){
            if(ledger.Rows.SequenceEqual(incoming))return;
            ledger=new A.LeaveRegister(1,incoming.ToList());
        }else{
            var ids=ledger.Rows.Select(r=>r.Id).ToHashSet();
            var additions=incoming.Where(r=>ids.Add(r.Id)).ToList();
            if(additions.Count==0)return;
            ledger.Rows.AddRange(additions);
        }
        ledger.Validate();
        Rewrite(revision,null,new Dictionary<string,byte[]>{{A.LeaveRegister.Key,Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(ledger,A.LeaveRegister.Json)))}},
            manifest=>manifest["leavePayments"]=ledger.Rows.Count);
    }
}
