using System.Text.Json;
using System.Text.Json.Serialization;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;
using Person=SalaryDesktop.Core.BankStatementCalculator.ContributionRow;

namespace AnbarPayroll;

public sealed record PersonSettlement(string Name,string Workplace,decimal Original,decimal Revised);
public sealed record ContractSettlement(decimal Actual,decimal General,decimal Basis,int Count,List<PersonSettlement> Entries)
{
    public const string Key="contractGuaranteeSettlementsV1";
    static readonly JsonSerializerOptions Json=new(JsonSerializerDefaults.Web){RespectRequiredConstructorParameters=true};
    internal static bool Money(decimal n)=>n>=0 && n<=9_007_199_254_740_991m && decimal.Round(n,3)==n;
    public static Dictionary<string,ContractSettlement> Read(byte[]? plist)
    {
        if(plist==null)return new();
        var ledger=JsonSerializer.Deserialize<Dictionary<string,ContractSettlement>>(PlistData.Unwrap(plist),Json);
        if(ledger==null || ledger.Any(kv=>string.IsNullOrWhiteSpace(kv.Key)||kv.Value==null||!kv.Value.Valid()))
            throw new InvalidDataException("تعذّرت قراءة تسويات ضمان العقود.");
        return ledger;
    }
    public bool Valid()=>Money(Actual) && Money(Basis) && Money(Math.Abs(General)) && Count>0 &&
        Entries!=null && Entries.All(e=>e!=null && !string.IsNullOrWhiteSpace(e.Name) && e.Workplace!=null && Money(e.Original) && Money(e.Revised)) &&
        Entries.Select(e=>(e.Name,e.Workplace)).Distinct().Count()==Entries.Count;
    public static byte[] Encode(Dictionary<string,ContractSettlement> book) => JsonSerializer.SerializeToUtf8Bytes(book,Json);
    public bool Current(IReadOnlyList<Person> people)
    {
        if(people.Count!=Count || people.Any(p=>p.Nominal is null or <0 || p.Retirement is null or <0) || people.Sum(p=>p.Total)!=Basis)return false;
        var groups=people.ToLookup(p=>(p.Name,p.Workplace));
        return Entries.All(e=>groups[(e.Name,e.Workplace)].Count()==1 && groups[(e.Name,e.Workplace)].First().Total==e.Original);
    }
    public static ContractSettlement Edit(IReadOnlyList<Person> people,ContractSettlement? previous,decimal actual,Person? person,decimal? revised)
    {
        if(people.Count==0 || people.Any(p=>p.Nominal is null or <0 || p.Retirement is null or <0) || !Money(actual))
            throw new InvalidDataException("راجع بيانات العقود والمبلغ المحوّل.");
        if(previous!=null && !previous.Current(people))throw new InvalidDataException("تغيّر أساس التسوية. ألغِ التسوية السابقة بعد مراجعتها.");
        var basis=people.Sum(p=>p.Total)??0;
        var entries=previous?.Entries.ToList()??[];
        decimal general=previous?.General??0;
        if(person==null)general=actual-basis-entries.Sum(e=>e.Revised-e.Original);
        else {
            if(person.Total is not {} original || revised is not {} amount || !Money(amount) ||
                people.Count(p=>p.Name==person.Name && p.Workplace==person.Workplace)!=1 || !people.Contains(person))
                throw new InvalidDataException("اختر اسماً مميزاً ومبلغاً صالحاً بعد التسوية.");
            entries.RemoveAll(e=>e.Name==person.Name && e.Workplace==person.Workplace);
            if(amount!=original)entries.Add(new(person.Name,person.Workplace,original,amount));
        }
        var next=new ContractSettlement(actual,general,basis,people.Count,entries);
        if(!next.Valid() || basis+general+entries.Sum(e=>e.Revised-e.Original)<0)throw new InvalidDataException("صافي التسوية غير صالح.");
        return next;
    }
}

public sealed partial class Store
{
    public void SaveContractSettlement(A.BackupSnapshot source,string month,ContractSettlement? value)
    {
        var book=ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
        if(value==null)book.Remove(month);
        else {
            if(!value.Valid() || !value.Current(A.BankStatementCalculator.ContractList(source,month).People))throw new InvalidDataException("تغيّرت بيانات العقود.");
            book[month]=value;
        }
        // يحفظ المصدر المفتوح تحت قفل النسخة؛ الكتابة في دفتر التسويات وحده.
        SaveUnindexedSettings(source,new Dictionary<string,byte[]>{
            [ContractSettlement.Key]=Plist(new NSData(ContractSettlement.Encode(book)))},m=>m["contentVersion"]=14);
    }
}
