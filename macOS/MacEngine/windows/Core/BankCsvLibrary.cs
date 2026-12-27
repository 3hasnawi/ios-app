using System.Text.Json;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record BankCsvBatch(Guid Id,string Name,string Filename,string Payer,string Account,string Information,List<A.BankCsvPayment> Rows)
{
    public void Validate(bool forTransfer=false){
        if(Id==Guid.Empty || string.IsNullOrWhiteSpace(Name) || Filename==null || Rows==null || Rows.Count is 0 or >100000)
            throw new InvalidDataException("راجع اسم الدفعة وحوالاتها.");
        A.BankCsvWorkbook.ValidatePayer(Payer,Account,Information);
        // Existing archives must remain available for correction.
        for(int i=0;i<Rows.Count;i++){
            try { if(forTransfer)Rows[i].ValidateForTransfer();else Rows[i].Validate(); }
            catch(InvalidDataException e){throw new InvalidDataException($"السجل {i+1} · {e.Message}",e);}
        }
    }
}
public sealed record BankCsvLibrary(int Version,List<BankCsvBatch> Batches)
{
    public const string Key="bankCSVNamedBatchesV1";
    static readonly JsonSerializerOptions Json=new(){PropertyNamingPolicy=JsonNamingPolicy.CamelCase,
        Encoder=System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping};
    public static BankCsvLibrary Read(byte[]? plist){
        if(plist==null)return new(1,[]);
        var result=JsonSerializer.Deserialize<BankCsvLibrary>(PlistData.Unwrap(plist),Json);
        if(result?.Version!=1 || result.Batches==null || result.Batches.Select(b=>b.Id).Distinct().Count()!=result.Batches.Count)
            throw new InvalidDataException("تعذّرت قراءة دفعات CSV المحفوظة.");
        foreach(var batch in result.Batches)batch.Validate();
        return result;
    }
    public static Statement PaymentReport(IReadOnlyList<A.BankCsvPayment> payments, string header, string batchName)
    {
        var sheets = new List<Sheet>();
        var summary = new List<object?[]>();
        string title = string.IsNullOrWhiteSpace(batchName) ? "قائمة الحوالات" : "قائمة الحوالات · " + batchName;
        decimal total = 0;
        foreach (var bank in payments.GroupBy(p => p.BankCode).OrderBy(g => g.Key, StringComparer.Ordinal)) {
            string label = bank.First().Bank.Split('/')[0].Trim() + " · " + bank.Key;
            var lines = bank.Select((p, index) => new object?[] { index + 1, p.Beneficiary, (decimal)p.Amount }).ToList();
            decimal subtotal = bank.Sum(p => (decimal)p.Amount);
            sheets.Add(new Sheet(label, title + " · " + label, ["ت", "اسم المستفيد", "المبلغ"], lines, 2, subtotal));
            summary.Add([label, lines.Count, subtotal]);
            total += subtotal;
        }
        if (sheets.Count > 1)
            sheets.Add(new Sheet("ملخص المصارف", title + " · ملخص المصارف", ["المصرف", "عدد الحوالات", "المبلغ"], summary, 2, total));
        return new Statement(header, sheets) { WholeDinarAmounts = true };
    }
    public byte[] Encode()=>JsonSerializer.SerializeToUtf8Bytes(this,Json);
}

public sealed partial class Store
{
    public A.BackupSnapshot SaveCsvBatch(A.BackupSnapshot? source,Guid id,BankCsvBatch? batch){
        var library=BankCsvLibrary.Read(source?.SettingsPlists.GetValueOrDefault(BankCsvLibrary.Key));
        var index=library.Batches.FindIndex(b=>b.Id==id);
        if(batch==null){
            if(index<0)throw new InvalidDataException("الدفعة غير موجودة.");
            library.Batches.RemoveAt(index);
        }else{
            batch.Validate(forTransfer:true);
            if(batch.Id!=id)throw new InvalidDataException("تغيّر معرّف الدفعة.");
            if(index<0)library.Batches.Add(batch);else library.Batches[index]=batch;
        }
        var revision=SaveUnindexedSettings(source,new Dictionary<string,byte[]>{{BankCsvLibrary.Key,Plist(new NSData(library.Encode()))}},
            m=>{m["contentVersion"]=13;m["csvBatchCount"]=library.Batches.Count;});
        return ReadSnapshot([],null,Path.Combine(revision,BackupName));
    }
}
