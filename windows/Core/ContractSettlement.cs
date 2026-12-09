using System.Text.Json;
using System.Text.Json.Serialization;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;
using Person=SalaryDesktop.Core.BankStatementCalculator.ContributionRow;

namespace AnbarPayroll;

public sealed record PersonSettlement(string Name,string Workplace,decimal Original,decimal Revised);
public sealed record ApprovedContractRow(string Name,string Rank,decimal Amount,decimal? Withheld=null,decimal? Nominal=null);
public sealed record ContractSettlement(decimal Actual,decimal General,decimal Basis,int Count,List<PersonSettlement> Entries)
{
    public bool BankManaged { get; init; }
    public List<ApprovedContractRow>? ApprovedRows { get; init; }
    [JsonIgnore] public decimal NamesTotal => Basis + Entries.Sum(e=>e.Revised-e.Original);
    [JsonIgnore] public bool CanApprove => ApprovedRows==null && General==0 && NamesTotal==Actual;
    public const string Key="contractGuaranteeSettlementsV1";
    static readonly JsonSerializerOptions Json=new(JsonSerializerDefaults.Web){RespectRequiredConstructorParameters=true};
    internal static bool SourceAmount(decimal n)=>n>=0 && n<=9_007_199_254_740_991m;
    internal static bool Money(decimal n)=>SourceAmount(n) && decimal.Round(n,3)==n;
    public static Dictionary<string,ContractSettlement> Read(byte[]? plist)
    {
        if(plist==null)return new();
        var ledger=JsonSerializer.Deserialize<Dictionary<string,ContractSettlement>>(PlistData.Unwrap(plist),Json);
        if(ledger==null || ledger.Any(kv=>string.IsNullOrWhiteSpace(kv.Key)||kv.Value==null||!kv.Value.Valid()))
            throw new InvalidDataException("تعذّرت قراءة تسويات ضمان العقود.");
        return ledger;
    }
    public bool Valid()=>Money(Actual) && SourceAmount(Basis) && SourceAmount(Math.Abs(General)) && Count>0 &&
        Entries!=null && Entries.All(e=>e!=null && !string.IsNullOrWhiteSpace(e.Name) && e.Workplace!=null && SourceAmount(e.Original) && Money(e.Revised)) &&
        Entries.Select(e=>(e.Name,e.Workplace)).Distinct().Count()==Entries.Count &&
        (ApprovedRows==null || (General==0 && NamesTotal==Actual && ApprovedRows.Count==Count &&
         ApprovedRows.All(p=>p!=null && !string.IsNullOrWhiteSpace(p.Name) && p.Rank!=null && SourceAmount(p.Amount) && (p.Withheld==null || SourceAmount(p.Withheld.Value)) && (p.Nominal==null || SourceAmount(p.Nominal.Value))) &&
         ApprovedRows.Sum(p=>p.Amount)==Actual));
    public static byte[] Encode(Dictionary<string,ContractSettlement> book) => JsonSerializer.SerializeToUtf8Bytes(book,Json);
    public bool Current(IReadOnlyList<Person> people)
    {
        if(people.Count!=Count || people.Any(p=>p.Nominal is null or <0 || p.Retirement is null or <0) || people.Sum(p=>p.Total)!=Basis)return false;
        var groups=people.ToLookup(p=>(p.Name,p.Workplace));
        return Entries.All(e=>groups[(e.Name,e.Workplace)].Count()==1 && groups[(e.Name,e.Workplace)].First().Total==e.Original);
    }
    public static ContractSettlement Edit(IReadOnlyList<Person> people,ContractSettlement? previous,decimal actual,Person? person,decimal? revised,bool allocateGeneral=false)
    {
        if(previous?.ApprovedRows!=null)throw new InvalidDataException("ألغِ اعتماد القائمة قبل التعديل.");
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
            if(allocateGeneral){
                var prior=entries.Find(e=>e.Name==person.Name && e.Workplace==person.Workplace)?.Revised??original;
                var assigned=amount-prior;
                if(assigned==0 || Math.Sign(assigned)!=Math.Sign(general) || Math.Abs(assigned)>Math.Abs(general))
                    throw new InvalidDataException("تجاوز مبلغ الاسم الفرق العام المتبقي أو عاكس اتجاهه.");
                general-=assigned;
            }
            entries.RemoveAll(e=>e.Name==person.Name && e.Workplace==person.Workplace);
            if(amount!=original)entries.Add(new(person.Name,person.Workplace,original,amount));
        }
        var next=new ContractSettlement(actual,general,basis,people.Count,entries){BankManaged=previous?.BankManaged==true};
        if(!next.Valid() || basis+general+entries.Sum(e=>e.Revised-e.Original)<0)throw new InvalidDataException("صافي التسوية غير صالح.");
        return next;
    }
    public sealed record Suggestion(Person Person,decimal Before,decimal After,decimal Remaining)
    {
        public decimal Adjustment=>After-Before;
    }

    public Suggestion? Suggest(string month,IReadOnlyList<Person> people)
    {
        int period=A.MonthNames.SortKey(month);
        decimal difference=Actual-NamesTotal;
        if(period<=0 || BankManaged || ApprovedRows!=null || difference==0 || !Current(people))return null;
        var revised=Entries.ToDictionary(e=>(e.Name,e.Workplace),e=>e.Revised);
        var candidates=people.GroupBy(p=>(p.Name,p.Workplace)).Where(g=>g.Count()==1 && !string.IsNullOrWhiteSpace(g.Key.Name))
            .Select(g=>(Person:g.First(),Before:revised.GetValueOrDefault(g.Key,g.First().Total!.Value)))
            .OrderByDescending(p=>p.Before).ThenBy(p=>p.Person.Name,StringComparer.Ordinal).ThenBy(p=>p.Person.Workplace,StringComparer.Ordinal);
        foreach(var (person,before) in candidates){
            decimal after=Math.Max(0,before+difference);
            if(before>0 && Money(after))return new(person,before,after,difference-(after-before));
        }
        return null;
    }

    public ContractSettlement Accept(string month,IReadOnlyList<Person> people,Suggestion suggestion)
    {
        if(Suggest(month,people)!=suggestion)throw new InvalidDataException("تغيّرت بيانات الاقتراح. أعد فتح الشهر.");
        var draft=Edit(people,this,Actual,null,null);
        return Settle(people,draft,Actual,suggestion.Person,suggestion.After,true,true);
    }
    public static ContractSettlement ChooseSource(IReadOnlyList<Person> people,ContractSettlement? previous,decimal amount,bool fromLetter)
    {
        var draft=previous is null ? null : previous with {ApprovedRows=null,BankManaged=fromLetter};
        if(draft?.Entries.Count==0)draft=null;
        var next=Edit(people,draft,amount,null,null) with {BankManaged=fromLetter};
        return next.CanApprove ? next.Approve(people) : next;
    }
    public static ContractSettlement Settle(IReadOnlyList<Person> people,ContractSettlement? previous,decimal actual,
        Person? person,decimal? revised,bool allocate,bool approveWhenMatched)
    {
        var next=Edit(people,previous,actual,person,revised,allocate);
        if(person!=null && !allocate)next=Edit(people,next,actual,null,null);
        return approveWhenMatched && next.CanApprove ? next.Approve(people) : next;
    }
    public ContractSettlement Approve(IReadOnlyList<Person> people)
    {
        if(!CanApprove || !Current(people))throw new InvalidDataException("وزّع الفرق على الأسماء وطابق مجموعها مع المحوّل قبل الاعتماد.");
        var edited=Entries.ToDictionary(e=>(e.Name,e.Workplace),e=>e.Revised);
        var rows=people.OrderBy(p=>p.Name,StringComparer.Create(new System.Globalization.CultureInfo("ar-IQ"),false))
            .Select(p=>new ApprovedContractRow(p.Name,p.Rank,edited.GetValueOrDefault((p.Name,p.Workplace),p.Total!.Value),p.Retirement,p.Nominal)).ToList();
        var result=this with {ApprovedRows=rows};
        if(!result.Valid())throw new InvalidDataException("راجع مبالغ القائمة قبل الاعتماد.");
        return result;
    }
}

public sealed partial class Store
{
    public void WaitForContractLetter(A.BackupSnapshot source,string month)
    {
        var book=ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
        if(!ContractBankMonth.UsesBank(month) || book.GetValueOrDefault(month) is not {BankManaged:false} manual ||
            ContractBankMonth.LetterAmount(month,MonthlyApproval.Read(source))!=null)
            throw new InvalidDataException("تغيّر مصدر مبلغ الشهر. أعد فتح القسم.");
        book[month]=manual with {ApprovedRows=null,BankManaged=true};
        var changes=new Dictionary<string,byte[]>{{ContractSettlement.Key,Plist(new NSData(ContractSettlement.Encode(book)))}};
        PreserveContractApproval(source,month,manual,null,changes);
        SaveUnindexedSettings(source,changes);
    }

    public void SaveContractSettlement(A.BackupSnapshot source,string month,ContractSettlement? value)
    {
        var book=ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
        var previous=book.GetValueOrDefault(month);
        if(value==null)book.Remove(month);
        else {
            var reopening=book.TryGetValue(month,out var saved) && saved.ApprovedRows!=null && value.ApprovedRows==null &&
                value.Actual==saved.Actual && value.General==saved.General && value.Basis==saved.Basis && value.Count==saved.Count && value.Entries.SequenceEqual(saved.Entries);
            if(!value.Valid() || (!reopening && !value.Current(ContractArchive.List(source,month).People)))throw new InvalidDataException("تغيّرت بيانات العقود.");
            if(value.BankManaged && ContractBankMonth.UsesBank(month)){
                var (bank,people)=A.BankStatementCalculator.ContractList(source,month);
                var linked=ContractBankMonth.Resolve(month,people,MonthlyApproval.Read(source),value);
                if(linked.Transferred!=value.Actual || linked.Record==null)throw new InvalidDataException("تغيّر قيد ضمان العقود. أعد فتح الشهر.");
                value=linked.Record;
            }
            book[month]=value;
        }
        // يحفظ المصدر المفتوح تحت قفل النسخة؛ الكتابة في دفتر التسويات وحده.
        var changes=new Dictionary<string,byte[]>{
            [ContractSettlement.Key]=Plist(new NSData(ContractSettlement.Encode(book)))};
        PreserveContractApproval(source,month,previous,value,changes);
        SaveUnindexedSettings(source,changes,m=>m["contentVersion"]=14);
    }
}
