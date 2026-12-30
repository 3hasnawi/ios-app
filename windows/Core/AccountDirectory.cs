using System.Text.Json;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public static class AccountDirectory
{
    public static A.ExecutionAccount Account(string entity,string branch,string iban,string swift,string local)
    {
        string key=A.TransferPreparation.NormalizeAccount(iban);
        string code=A.TransferPreparation.NormalizeAccount(swift);
        string number=A.TransferPreparation.NormalizeAccount(local);
        var account=new A.ExecutionAccount(entity.Trim(),key,branch.Trim(),code,number.Length==0?null:number);
        if(account.Entity.Length==0 || account.Entity.IndexOfAny(['|','"','\r','\n'])>=0)
            throw new InvalidDataException("أدخل اسم الجهة المستفيدة.");
        if(key.Length==0 && number.Length==0)throw new InvalidDataException("أدخل الآيبان أو رقم الحساب المحلي.");
        if(key.Length>0 && !A.TransferPreparation.ValidIban(key))throw new InvalidDataException("راجع رقم IBAN العراقي وأرقام التحقق.");
        if(number.Length>0 && A.TransferPreparation.LocalAccount(account)==null)throw new InvalidDataException("راجع الحساب المحلي ذي ١٥ رقماً ومطابقته للآيبان.");
        if(code.Length>0 && !A.TransferPreparation.ValidSwift(code))throw new InvalidDataException("راجع رمز SWIFT.");
        if(key.Length>0 && code.Length>0 && !A.TransferPreparation.SwiftMatchesIban(key,code))throw new InvalidDataException("رمز SWIFT لا يطابق مصرف الآيبان.");
        return account;
    }

    public static (string Branch,string Swift)? RecognizeBranch(string value,IEnumerable<A.ExecutionAccount> accounts)
    {
        var iban=A.TransferPreparation.NormalizeAccount(value);
        bool IraqiFormat(string n)=>n.Length==23 && n[2..4].All(char.IsAsciiDigit) && n[4..8].All(char.IsAsciiLetter)
            && n[8..].All(char.IsAsciiDigit) && A.TransferPreparation.ValidIban(n);
        if(!IraqiFormat(iban))return null;
        var bankAndBranch=iban[4..11];
        string branch="",swift="";
        foreach(var account in accounts){
            var known=A.TransferPreparation.NormalizeAccount(account.Iban);
            if(!IraqiFormat(known) || known[4..11]!=bankAndBranch)continue;
            var label=account.Branch.Trim();
            var bic=A.TransferPreparation.NormalizeAccount(account.Swift);
            if(label.Length>0){
                if(branch.Length>0 && Arabic.Key(label)!=Arabic.Key(branch))return null;
                branch=label;
            }
            if(bic.Length>0){
                if(!A.TransferPreparation.SwiftMatchesIban(iban,bic)
                    || swift.Length>0 && swift!=bic)return null;
                swift=bic;
            }
        }
        return branch.Length==0 && swift.Length==0?null:(branch,swift);
    }

    public static byte[] Excel(IReadOnlyList<A.ExecutionAccount> accounts,string header)
    {
        var sheet=new A.ReportSheet(header,"دليل الحسابات المصرفية",
            [new("ت",6,A.ReportColumnKind.Serial),new("الجهة المستفيدة",34,A.ReportColumnKind.Text),
             new("المصرف والفرع",34,A.ReportColumnKind.Text),new("IBAN",32,A.ReportColumnKind.Text),
             new("SWIFT",18,A.ReportColumnKind.Text),new("الحساب المحلي",22,A.ReportColumnKind.Text)],
            accounts.Select(a=>new[]{"",a.Entity,a.Branch,a.Iban,a.Swift,a.LocalAccount??""}).ToList(),[],ShowTotal:false);
        return A.XlsxReport.Generate(sheet);
    }
}

public sealed partial class Store
{
    public void SaveDirectoryAccount(A.BackupSnapshot? snapshot,A.ExecutionAccount? original,A.ExecutionAccount account)
    {
        SaveAccountEdits(snapshot,[new(original,account)]);
    }
}
