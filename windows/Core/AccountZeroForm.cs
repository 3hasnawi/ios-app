using System.Globalization;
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
    public static AccountZeroForm Blank(string month) => new("قيادة شرطة محافظة الانبار",month,
        [Enumerable.Repeat("",Fields.Length).ToArray()]);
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
    public static AccountZeroForm Open(A.BackupSnapshot? source,string month) =>
        source?.SettingsPlists.GetValueOrDefault(Key) is {} bytes ? Read(bytes) : Blank(month);
    internal byte[] Encode(){Validate();return JsonSerializer.SerializeToUtf8Bytes(this,Json);}
    public Statement Report() => new Statement(Name,[
        new Sheet(Name,string.Join(" / ",new[]{Title, Month}.Where(x=>x.Length>0)),Fields,Accounts.Select(r=>r.Cast<object?>().ToArray()).ToList(),10,0,ShowTotal:false)
    ]){WideTable=true};

    public static AccountZeroForm Import(string path)
    {
        using var file=File.OpenRead(path);
        using var reader=A.PayrollSpreadsheet.OpenWorkbook(file);
        string title="";
        List<string[]> accounts=[];
        int offset=-1;
        while(reader.Read()){
            string Cell(int i)=>i>=reader.FieldCount?"":reader.GetValue(i) switch {
                DateTime date=>date.ToString("yyyy/MM/dd",CultureInfo.InvariantCulture),
                double number=>number.ToString("0.################",CultureInfo.InvariantCulture),
                var value=>Convert.ToString(value,CultureInfo.InvariantCulture)?.Trim()??""};
            if(offset<0){
                var first=Enumerable.Range(0,reader.FieldCount).FirstOrDefault(i=>Cell(i).Length>0,-1);
                if(first<0)continue;
                if(Fields.Select((label,i)=>A.PayrollAnalysis.Normalize(Cell(first+i))==A.PayrollAnalysis.Normalize(label)).All(ok=>ok))
                    offset=first;
                else title=Cell(first);
            }else{
                var row=Enumerable.Range(offset,Fields.Length).Select(Cell).ToArray();
                if(row.Any(s=>s.Length>0))accounts.Add(row);
            }
        }
        if(offset<0)throw new InvalidDataException("عناوين الورقة الأولى لا تطابق نموذج تصفير حساب.");
        int separator=title.LastIndexOf(" / ",StringComparison.Ordinal);
        var doc=separator<0 ? new AccountZeroForm(title,"",accounts) : new AccountZeroForm(title[..separator].Trim(),title[(separator+3)..].Trim(),accounts);
        doc.Validate();return doc;
    }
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
