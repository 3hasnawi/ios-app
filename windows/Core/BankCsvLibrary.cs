using System.Text.Json;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record BankCsvBatch(Guid Id,string Name,string Filename,string Payer,string Account,string Information,List<A.BankCsvPayment> Rows)
{
    public void Validate(){
        if(Id==Guid.Empty || string.IsNullOrWhiteSpace(Name) || Filename==null || Rows==null || Rows.Count is 0 or >100000)
            throw new InvalidDataException("راجع اسم الدفعة وحوالاتها.");
        A.BankCsvWorkbook.ValidatePayer(Payer,Account,Information);
        foreach(var row in Rows)row.Validate();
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
            batch.Validate();
            if(batch.Id!=id)throw new InvalidDataException("تغيّر معرّف الدفعة.");
            if(index<0)library.Batches.Add(batch);else library.Batches[index]=batch;
        }
        var revision=SaveUnindexedSettings(source,new Dictionary<string,byte[]>{{BankCsvLibrary.Key,Plist(new NSData(library.Encode()))}},
            m=>{m["contentVersion"]=13;m["csvBatchCount"]=library.Batches.Count;});
        return ReadSnapshot([],null,Path.Combine(revision,BackupName));
    }
}
