using System.Text.Json;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record AccountZeroForm(string Title, string Month, List<string[]> Accounts)
{
    public const string Key="accountZeroFormV1";
    public const string Name="تصفير حساب";
    public static readonly string[] Fields=["ت","اسم الوزارة","اسم الدائرة","اسم المصرف","رقم الحساب","اسم الفرع","رقم الفرع","الايبان","نوع التمويل","نوع الحساب","الرصيد","نوع العملة","طبيعة الحساب","تاريخ فتح الحساب","أول إيداع","آخر عملية سحب"];
    internal static readonly int[] ColumnWidths=[16,45,61,39,77,36,27,118,33,53,46,29,35,57,57,57];
    static readonly JsonSerializerOptions Json=new(JsonSerializerDefaults.Web);
    public void Validate()
    {
        if(string.IsNullOrWhiteSpace(Title)||Month==null||Accounts==null||Accounts.Count==0||
           Accounts.Any(row=>row?.Length!=Fields.Length || row.Any(x=>x==null)))
            throw new InvalidDataException("راجع عنوان الكشف وبيانات الحساب.");
    }
    internal static AccountZeroForm Read(byte[] data)
    {
        var doc=JsonSerializer.Deserialize<AccountZeroForm>(PlistData.Unwrap(data),Json)??throw new InvalidDataException();
        doc.Validate();return doc;
    }
    public static AccountZeroForm Open(A.BackupSnapshot? source,string month)
    {
        if(source?.SettingsPlists.GetValueOrDefault(Key) is {} saved)return Read(saved);
        using var file=typeof(AccountZeroForm).Assembly.GetManifestResourceStream("AccountZeroTemplate.json")
            ??throw new InvalidDataException("تعذّر فتح نموذج تصفير حساب المضمّن.");
        var form=JsonSerializer.Deserialize<AccountZeroForm>(file,Json)??throw new InvalidDataException();
        form.Validate();
        if(source!=null){
            var payer=A.TransferPreparation.Payer(source);
            var iban=A.TransferPreparation.NormalizeAccount(payer.Iban);
            string NameKey(string value)=>A.PayrollAnalysis.Normalize(value).Replace("محافظه ","",StringComparison.Ordinal);
            var row=form.Accounts[0];
            if(NameKey(payer.Name)==NameKey(row[2]) && A.TransferPreparation.ValidIban(iban) &&
               iban[4..].StartsWith("RAFB"+row[6],StringComparison.Ordinal) && iban[^15..].All(char.IsAsciiDigit)){
                row[4]=iban[^15..];
                row[7]=iban;
            }
        }
        return form with {Month=month};
    }
    internal byte[] Encode(){Validate();return JsonSerializer.SerializeToUtf8Bytes(this,Json);}
    public Statement Report() => new Statement(Name,[
        new Sheet(Name,string.Join(" / ",new[]{Title, Month}.Where(x=>x.Length>0)),Fields,Accounts.Select(r=>r.Cast<object?>().ToArray()).ToList(),10,0,ShowTotal:false)
    ]){WideTable=true};

}

public sealed partial class Store
{
    public A.BackupSnapshot SaveAccountZero(A.BackupSnapshot? source,AccountZeroForm document)
    {
        var revision=SaveUnindexedSettings(source,new Dictionary<string,byte[]>{{AccountZeroForm.Key,Plist(new NSData(document.Encode()))}},
            manifest=>manifest["hasAccountZeroForm"]=true);
        return ReadSnapshot([],null,Path.Combine(revision,BackupName));
    }
}
