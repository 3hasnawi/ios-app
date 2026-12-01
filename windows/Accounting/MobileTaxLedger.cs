using System.Globalization;
using System.IO.Compression;
using System.Text.Json;
using Claunia.PropertyList;

namespace SalaryDesktop.Core;

public sealed record MobileTaxMonth(int Period, decimal Gross, decimal Fund, decimal Bank, decimal Tax,
    decimal Fiscal, decimal Judicial, decimal Company)
{
    public decimal[] Amounts() => [Gross, Fund, Bank, Tax, Fiscal, Judicial, Company];
}

public static class MobileTaxLedger
{
    public const string Field = "taxMonths";
    static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web){RespectRequiredConstructorParameters=true};

    public static MobileTaxMonth? FromFood(int period, decimal gross, decimal? judicial = null)
    {
        if (period < 202601 || period < 202607 && judicial == null) return null;
        var split = new FoodContractReport.Split(gross);
        decimal fiscal = period < 202607 ? Math.Round(split.AfterFund * 0.003m, MidpointRounding.AwayFromZero) : 0;
        decimal stamp = period < 202607 ? judicial!.Value : 0;
        return new(period, gross, split.Fund, split.AfterFund, split.Tax, fiscal, stamp, split.Company - fiscal - stamp);
    }

    public static SortedDictionary<int,MobileTaxMonth> Read(byte[]? plist)
    {
        var result = new SortedDictionary<int,MobileTaxMonth>();
        if (plist == null) return result;
        if (PropertyListParser.Parse(plist) is not NSData data) throw new InvalidDataException("بيانات كشف الأمانات الضريبية غير صالحة.");
        if(data.Bytes.Length==0)return result;
        using var document=JsonDocument.Parse(data.Bytes);
        if(!document.RootElement.TryGetProperty(Field,out var field))return result;
        var rows = field.Deserialize<MobileTaxMonth[]>(Json) ?? throw new InvalidDataException("كشف غير صالح.");
        foreach (var row in rows) Add(result,row);
        return result;
    }

    static void Add(SortedDictionary<int,MobileTaxMonth> rows, MobileTaxMonth row)
    {
        if (row.Period / 100 is < 1900 or > 2200 || row.Period % 100 is < 1 or > 12 ||
            row.Amounts().Any(v => v < 0 || v > 999999999999999m) ||
            row.Period >= 202607 && (row.Fiscal != 0 || row.Judicial != 0) || !rows.TryAdd(row.Period,row))
            throw new InvalidDataException($"راجع مبالغ الشهر {row.Period} وتأكد من عدم تكراره.");
    }

    public static System.Text.Json.Nodes.JsonNode? Encode(IEnumerable<MobileTaxMonth> rows)
    {
        var sorted = new SortedDictionary<int,MobileTaxMonth>();
        foreach (var row in rows) Add(sorted,row);
        return JsonSerializer.SerializeToNode(sorted.Values,Json);
    }

    public static byte[] WithRows(byte[]? existing, IEnumerable<MobileTaxMonth> rows)
    {
        var root = new System.Text.Json.Nodes.JsonObject { ["version"]=1, ["periods"]=new System.Text.Json.Nodes.JsonArray() };
        if(existing!=null && PropertyListParser.Parse(existing) is NSData {Bytes.Length:>0} data)
            root = System.Text.Json.Nodes.JsonNode.Parse(data.Bytes)!.AsObject();
        root[Field]=Encode(rows);
        using var stream=new MemoryStream();
        PropertyListParser.SaveAsBinary(new NSData(JsonSerializer.SerializeToUtf8Bytes(root)),stream);
        return stream.ToArray();
    }

    public static IReadOnlyList<MobileTaxMonth> Import(string path)
    {
        using var file = File.OpenRead(path);
        if (file.Length > 32*1024*1024) throw new InvalidDataException("ملف Excel كبير جداً.");
        using (var zip = new ZipArchive(file,ZipArchiveMode.Read,true))
            if(zip.Entries.Sum(x => x.Length) > 128*1024*1024) throw new InvalidDataException("ملف Excel كبير جداً.");
        file.Position=0;
        using var reader = PayrollSpreadsheet.OpenWorkbook(file);
        var rows = new SortedDictionary<int,MobileTaxMonth>();
        do {
            bool header = false;
            while (reader.Read()) {
                string Cell(int c) => c < reader.FieldCount ? Convert.ToString(reader.GetValue(c),CultureInfo.InvariantCulture)?.Trim() ?? "" : "";
                if (!header) {
                    header = Cell(1)=="الشهر" && Cell(2).Contains("المبلغ الكلي") && Cell(5).Contains("ضريب") && Cell(6).Contains("مالي") && Cell(7).Contains("عدلي");
                    continue;
                }
                if (Cell(0).Contains("المجموع") || Cell(1).Contains("مجموع")) break;
                if (Cell(1)=="" && Cell(2)=="") continue;
                int key=reader.GetValue(1) is DateTime d ? d.Year*100+d.Month : MonthNames.SortKey(Cell(1).Replace('/',' '));
                if(key>202611)throw new InvalidDataException("السجل السابق ينتهي في تشرين الثاني 2026. تعتمد الأشهر اللاحقة من مطابقة المصرف.");
                decimal Amount(int c) {
                    if(Cell(c)=="" && key>=202607 && c is 6 or 7)return 0;
                    if(reader.GetValue(c) is double n)return decimal.Parse(n.ToString("R",CultureInfo.InvariantCulture),NumberStyles.Float,CultureInfo.InvariantCulture);
                    return PayrollSpreadsheet.ParseMoney(Cell(c)) ?? throw new InvalidDataException($"مبلغ مفقود أو غير صالح في شهر {Cell(1)}.");
                }
                Add(rows,new(key,Amount(2),Amount(3),Amount(4),Amount(5),Amount(6),Amount(7),Amount(8)));
            }
        } while(reader.NextResult());
        if(rows.Count==0)throw new InvalidDataException("لم تُعثر على أشهر ضمن نموذج أمانات ضريبية.");
        return rows.Values.ToArray();
    }
}
