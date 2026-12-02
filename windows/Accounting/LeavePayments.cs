using System.Globalization;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Claunia.PropertyList;

namespace SalaryDesktop.Core;

public sealed record LeavePayment(string Id,string Name,string Rank,long Amount,string Month,int Year,string Note)
{
    public static LeavePayment Create(string name,string rank,string amount,string month,string year,string note)
    {
        var money=PayrollSpreadsheet.ParseMoney(amount);
        if(!int.TryParse(ArabicDigits(year),out var y) || y is <1900 or >2200 || string.IsNullOrWhiteSpace(month) ||
           string.IsNullOrWhiteSpace(name) || money is null or <=0 or >999999999999999m || decimal.Truncate(money.Value)!=money)
            throw new InvalidDataException("راجع اسم المنتسب والمبلغ الصحيح بالدينار والشهر والسنة.");
        return new(Guid.NewGuid().ToString(),name.Trim(),rank.Trim(),(long)money.Value,month.Trim(),y,note.Trim());
    }
    static string ArabicDigits(string s)=>new(s.Select(c=>CharUnicodeInfo.GetDecimalDigitValue(c) is int n && n>=0?(char)('0'+n):c).ToArray());
}

public sealed record LeaveRegister(int Version,List<LeavePayment> Rows)
{
    public const string Key="accumulatedLeavePaymentsV1";
    public static readonly JsonSerializerOptions Json=new(JsonSerializerDefaults.Web){RespectRequiredConstructorParameters=true};
    public static LeaveRegister Read(byte[]? plist)
    {
        if(plist==null)return new(1,[]);
        if(PropertyListParser.Parse(plist) is not NSData data)throw new InvalidDataException("تعذّرت قراءة كشف الإجازات المتراكمة.");
        var ledger=JsonSerializer.Deserialize<LeaveRegister>(data.Bytes,Json)??throw new InvalidDataException();
        ledger.Validate();
        return ledger;
    }
    public void Validate()
    {
        if(Version!=1 || Rows==null || Rows.Count>100000 || Rows.Any(r=>r==null || string.IsNullOrWhiteSpace(r.Id) ||
            string.IsNullOrWhiteSpace(r.Name) || string.IsNullOrWhiteSpace(r.Month) || r.Note==null || r.Rank==null ||
            r.Year is <1900 or >2200 || r.Amount is <=0 or >999999999999999) || Rows.DistinctBy(r=>r.Id).Count()!=Rows.Count)
            throw new InvalidDataException("كشف الإجازات المتراكمة غير صالح.");
    }
    public static List<LeavePayment> Import(string path)
    {
        using var file=File.OpenRead(path);
        if(file.Length>32*1024*1024)throw new InvalidDataException("ملف Excel كبير جداً.");
        using(var zip=new ZipArchive(file,ZipArchiveMode.Read,true))
            if(zip.Entries.Sum(e=>e.Length)>128*1024*1024)throw new InvalidDataException("ملف Excel كبير جداً.");
        file.Position=0;
        using var reader=PayrollSpreadsheet.OpenWorkbook(file);
        var rows=new List<LeavePayment>();
        var copies=new Dictionary<string,int>();
        do{
            string Cell(int i)=>i<0 || i>=reader.FieldCount?"":Convert.ToString(reader.GetValue(i),CultureInfo.InvariantCulture)?.Trim()??"";
            int[]? columns=null;
            while(reader.Read()){
                if(columns==null){
                    var header=Enumerable.Range(0,reader.FieldCount).Select(i=>PayrollAnalysis.Normalize(Cell(i))).ToArray();
                    columns=new[]{"الاسم","الرتبة","المبلغ","الشهر","السنة","الملاحظات"}.Select(k=>Array.IndexOf(header,PayrollAnalysis.Normalize(k))).ToArray();
                    if(new[]{0,2,3,4}.Any(i=>columns[i]<0))columns=null;
                    continue;
                }
                var cells=columns.Select(Cell).ToArray();
                if(cells.All(string.IsNullOrEmpty))continue;
                try{
                    var row=LeavePayment.Create(cells[0],cells[1],cells[2],cells[3],cells[4],cells[5]);
                    string[] fields=[row.Name,row.Rank,row.Amount.ToString(CultureInfo.InvariantCulture),row.Month,row.Year.ToString(CultureInfo.InvariantCulture),row.Note];
                    string key=string.Concat(fields.Select(v=>Encoding.UTF8.GetByteCount(v).ToString(CultureInfo.InvariantCulture)+":"+v));
                    int occurrence=copies.GetValueOrDefault(key)+1;copies[key]=occurrence;
                    string id=Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(key+"#"+occurrence.ToString(CultureInfo.InvariantCulture))));
                    rows.Add(row with{Id=id});
                    if(rows.Count>100000)throw new InvalidDataException("تجاوز الملف عدد القيود المدعوم.");
                }catch(InvalidDataException e){throw new InvalidDataException($"ورقة {reader.Name}، الصف {reader.Depth+1}. {e.Message}",e);}
            }
        }while(reader.NextResult());
        if(rows.Count==0)throw new InvalidDataException("لم توجد دفعات تحت عناوين الاسم والمبلغ والشهر والسنة.");
        return rows;
    }
}
