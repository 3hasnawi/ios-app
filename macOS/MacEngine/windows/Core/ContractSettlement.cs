using System.Text.Json;
using System.Text.Json.Serialization;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;
using Person=SalaryDesktop.Core.BankStatementCalculator.ContributionRow;

namespace AnbarPayroll;

public sealed record PersonSettlement(string Name,string Workplace,decimal Original,decimal Revised,
    [property:JsonIgnore(Condition=JsonIgnoreCondition.WhenWritingNull)] decimal? PaidWithholding=null);
public sealed record ApprovedContractRow(string Name,string Rank,decimal Amount,decimal? Withheld=null,decimal? Nominal=null,
    [property:JsonIgnore(Condition=JsonIgnoreCondition.WhenWritingNull)] decimal? PaidWithholding=null)
{
    [JsonIgnore] public decimal? ReportedWithholding => PaidWithholding ?? Withheld;
}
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
    static bool ValidPaid(decimal? paid,decimal amount)=>paid==null || Money(paid.Value) && paid<=amount;
    public bool Valid()=>Money(Actual) && SourceAmount(Basis) && SourceAmount(Math.Abs(General)) && Count>0 &&
        Entries!=null && Entries.All(e=>e!=null && !string.IsNullOrWhiteSpace(e.Name) && e.Workplace!=null && SourceAmount(e.Original) && Money(e.Revised) && ValidPaid(e.PaidWithholding,e.Revised)) &&
        Entries.Select(e=>(e.Name,e.Workplace)).Distinct().Count()==Entries.Count &&
        (ApprovedRows==null || (General==0 && NamesTotal==Actual && ApprovedRows.Count==Count &&
         ApprovedRows.All(p=>p!=null && !string.IsNullOrWhiteSpace(p.Name) && p.Rank!=null && SourceAmount(p.Amount) && ValidPaid(p.PaidWithholding,p.Amount) && (p.Withheld==null || SourceAmount(p.Withheld.Value)) && (p.Nominal==null || SourceAmount(p.Nominal.Value))) &&
         ApprovedRows.Sum(p=>p.Amount)==Actual));
    public static byte[] Encode(Dictionary<string,ContractSettlement> book) => JsonSerializer.SerializeToUtf8Bytes(book,Json);
    public bool Current(IReadOnlyList<Person> people)
    {
        return Matches(people,false) || (ApprovedRows!=null && Matches(people,true));
    }
    bool Matches(IReadOnlyList<Person> people,bool raw)
    {
        decimal? Amount(Person p)=>raw?p.RawTotal:p.Total;
        if(people.Count!=Count || people.Any(p=>Amount(p)==null) || people.Sum(Amount)!=Basis)return false;
        var groups=people.ToLookup(p=>(p.Name,p.Workplace));
        return Entries.All(e=>groups[(e.Name,e.Workplace)].Count()==1 && Amount(groups[(e.Name,e.Workplace)].First())==e.Original);
    }
    public bool MatchesLegacyApproval(IReadOnlyList<Person> people)
    {
        if(ApprovedRows==null || Matches(people,false) || !Matches(people,true))return false;
        var revised=Entries.ToDictionary(e=>(e.Name,e.Workplace),e=>e.Revised);
        var expected=people.Select(p=>new ApprovedContractRow(p.Name,p.Rank,
            revised.GetValueOrDefault((p.Name,p.Workplace),p.RawTotal!.Value),p.Retirement??0,p.Nominal));
        var counts=ApprovedRows.GroupBy(r=>r).ToDictionary(g=>g.Key,g=>g.Count());
        foreach(var row in expected){
            if(counts.GetValueOrDefault(row)==0)return false;
            counts[row]--;
        }
        return true;
    }
    public ContractSettlement AtCurrencyPrecision(IReadOnlyList<Person> people)
    {
        if(ApprovedRows!=null || Matches(people,false) || !Matches(people,true))return this;
        var amounts=people.ToLookup(p=>(p.Name,p.Workplace));
        var entries=Entries.Select(e=>e with {Original=amounts[(e.Name,e.Workplace)].Single().Total!.Value}).ToList();
        var next=this with {Basis=people.Sum(p=>p.Total)!.Value,Entries=entries};
        return next with {General=Actual-next.NamesTotal};
    }
    public static ContractSettlement Edit(IReadOnlyList<Person> people,ContractSettlement? previous,decimal actual,Person? person,decimal? revised,bool allocateGeneral=false)
    {
        if(previous?.ApprovedRows!=null)throw new InvalidDataException("ألغِ اعتماد القائمة قبل التعديل.");
        if(people.Count==0 || people.Any(p=>p.Total==null) || !Money(actual))
            throw new InvalidDataException("راجع بيانات العقود والمبلغ المحوّل.");
        previous=previous?.AtCurrencyPrecision(people);
        if(previous!=null && !previous.Current(people))throw new InvalidDataException("تغيّر أساس التسوية. ألغِ التسوية السابقة بعد مراجعتها.");
        var basis=people.Sum(p=>p.Total)??0;
        var entries=previous?.Entries.ToList()??[];
        decimal general=previous?.General??0;
        if(person==null)general=actual-basis-entries.Sum(e=>e.Revised-e.Original);
        else {
            var priorEntry=entries.Find(e=>e.Name==person.Name && e.Workplace==person.Workplace);
            if(person.Total is not {} original || revised is not {} amount || !Money(amount) || amount<(priorEntry?.PaidWithholding??person.Retirement??0) ||
                people.Count(p=>p.Name==person.Name && p.Workplace==person.Workplace)!=1 || !people.Contains(person))
                throw new InvalidDataException("اختر اسماً مميزاً ومبلغاً صالحاً بعد التسوية.");
            if(allocateGeneral){
                var prior=priorEntry?.Revised??original;
                var assigned=amount-prior;
                if(assigned==0 || Math.Sign(assigned)!=Math.Sign(general) || Math.Abs(assigned)>Math.Abs(general))
                    throw new InvalidDataException("تجاوز مبلغ الاسم الفرق العام المتبقي أو عاكس اتجاهه.");
                general-=assigned;
            }
            entries.RemoveAll(e=>e.Name==person.Name && e.Workplace==person.Workplace);
            if(amount!=original || priorEntry?.PaidWithholding!=null)entries.Add(new(person.Name,person.Workplace,original,amount,priorEntry?.PaidWithholding));
        }
        var next=new ContractSettlement(actual,general,basis,people.Count,entries){BankManaged=previous?.BankManaged==true};
        if(!next.Valid() || basis+general+entries.Sum(e=>e.Revised-e.Original)<0)throw new InvalidDataException("صافي التسوية غير صالح.");
        return next;
    }
    public sealed record Allocation(Person Person,decimal Before,decimal After, decimal? PaidWithholding=null, decimal? BeforeWithholding=null)
    {
        public decimal Adjustment=>After-Before;
    }
    public sealed record Suggestion(IReadOnlyList<Allocation> Lines,decimal Remaining,decimal? WithholdingTarget=null)
    {
        public decimal Adjustment=>Lines.Sum(line=>line.Adjustment);
    }

    // Allocate whole dinars by largest remainder in each column. The source payroll stays exact.
    static decimal[]? AllocateColumn(decimal[] values,decimal target,IReadOnlyList<Person> people)
    {
        var result=values.Select(decimal.Floor).ToArray();
        var candidates=Enumerable.Range(0,values.Length).Where(i=>values[i]!=result[i])
            .OrderByDescending(i=>values[i]-result[i]).ThenBy(i=>people[i].Name,StringComparer.Ordinal)
            .ThenBy(i=>people[i].Workplace,StringComparer.Ordinal).ToArray();
        var rises=target-result.Sum();
        if(rises<0 || rises>candidates.Length)return null;
        foreach(var index in candidates.Take((int)rises))result[index]++;
        return result;
    }

    Suggestion? ComponentSuggestion(IReadOnlyList<Person> people)
    {
        if(Actual!=decimal.Floor(Actual) || Math.Abs(Actual-Basis)>=1 ||
            Entries.Any(e=>Math.Abs(e.Revised-e.Original)>=1))return null;
        var deductions=people.Select(p=>decimal.Round(p.Retirement??0,3,MidpointRounding.AwayFromZero)).ToArray();
        var shares=people.Select(p=>decimal.Round(p.Share??0,3,MidpointRounding.AwayFromZero)).ToArray();
        var deductionTarget=decimal.Round(deductions.Sum(),0,MidpointRounding.AwayFromZero);
        var paid=AllocateColumn(deductions,deductionTarget,people);
        var employer=AllocateColumn(shares,Actual-deductionTarget,people);
        if(paid==null || employer==null)return null;
        var edits=Entries.ToDictionary(e=>(e.Name,e.Workplace));
        var counts=people.ToLookup(p=>(p.Name,p.Workplace));
        var lines=new List<Allocation>();
        for(int i=0;i<people.Count;i++){
            var p=people[i];
            var key=(p.Name,p.Workplace);
            var edit=edits.GetValueOrDefault(key);
            decimal before=edit?.Revised??p.Total!.Value, beforeWithheld=edit?.PaidWithholding??p.Retirement??0;
            decimal after=paid[i]+employer[i];
            if(after==before && paid[i]==beforeWithheld)continue;
            if(counts[key].Count()!=1 || !Money(after))return null;
            lines.Add(new(p,before,after,paid[i],beforeWithheld));
        }
        return lines.Count==0?null:new(lines,0,deductionTarget);
    }

    ContractSettlement? ProposalDraft(IReadOnlyList<Person> people)
    {
        if(ApprovedRows==null)return this;
        var draft=this with {ApprovedRows=null};
        if(!MatchesLegacyApproval(people)){
            if(!draft.Current(people))return null;
            var rows=draft.Approve(people).ApprovedRows!;
            var counts=ApprovedRows.GroupBy(r=>r).ToDictionary(g=>g.Key,g=>g.Count());
            if(!rows.GroupBy(r=>r).All(g=>counts.GetValueOrDefault(g.Key)==g.Count()))return null;
        }
        return draft.AtCurrencyPrecision(people);
    }

    public Suggestion? Suggest(string month,IReadOnlyList<Person> people)
    {
        decimal difference=Actual-NamesTotal;
        if(A.MonthNames.SortKey(month)<=0 || !Current(people))return null;
        if(Actual==decimal.Floor(Actual) && people.Any(p=>(p.Retirement??0)!=decimal.Floor(p.Retirement??0) || (p.Share??0)!=decimal.Floor(p.Share??0)) &&
            ProposalDraft(people)?.ComponentSuggestion(people) is {} components)return components;
        if(ApprovedRows!=null || difference==0)return null;
        var edits=Entries.ToDictionary(e=>(e.Name,e.Workplace));
        var offers=new List<Allocation>();
        foreach(var group in people.GroupBy(p=>(p.Name,p.Workplace))){
            if(group.Count()!=1 || string.IsNullOrWhiteSpace(group.Key.Name))continue;
            var person=group.First();
            var edit=edits.GetValueOrDefault(group.Key);
            decimal before=edit?.Revised??person.Total!.Value;
            decimal floor=decimal.Ceiling((edit?.PaidWithholding??person.Retirement??0)*1000)/1000;
            decimal after=Math.Clamp(before+difference,floor,9_007_199_254_740_991m);
            if(before>0 && before!=after && Money(after))offers.Add(new(person,before,after));
        }
        var ranked=offers.OrderBy(o=>Math.Abs(difference-o.Adjustment))
            .ThenBy(o=>decimal.Truncate(o.After)==o.After?0:1)
            .ThenBy(o=>decimal.Truncate(o.Before)==o.Before && Math.Abs(difference)<1?1:0)
            .ThenBy(o=>Math.Abs(o.After-decimal.Round(o.After)))
            .ThenBy(o=>Math.Abs((difference<0?o.Before-(o.Person.Retirement??0):o.Before)-Math.Abs(difference)))
            .ThenBy(o=>o.Person.Name,StringComparer.Ordinal).ThenBy(o=>o.Person.Workplace,StringComparer.Ordinal).ToList();
        if(ranked.FirstOrDefault() is not {} first)return null;
        if(first.Adjustment==difference && decimal.Truncate(first.After)==first.After)return new([first],0);

        // Largest remainder: start at the lower whole dinar, then round the largest fractions up.
        var fractions=ranked.Where(o=>decimal.Truncate(o.Before)!=o.Before)
            .OrderByDescending(o=>o.Before-decimal.Floor(o.Before))
            .ThenBy(o=>o.Person.Name,StringComparer.Ordinal).ThenBy(o=>o.Person.Workplace,StringComparer.Ordinal).ToList();
        if(Math.Abs(difference)<1 && fractions.Count>1){
            // Subset sums modulo one dinar. Each reachable fils value keeps its predecessor.
            int target=(1000-(int)(difference*1000))%1000;
            var reached=new List<int>{0};
            var path=new Dictionary<int,(int Previous,Allocation Line)>();
            foreach(var line in fractions){
                if(decimal.Floor(line.Before)<(edits.GetValueOrDefault((line.Person.Name,line.Person.Workplace))?.PaidWithholding??line.Person.Retirement??0))continue;
                int fils=(int)((line.Before%1)*1000);
                for(int i=reached.Count-1;i>=0;i--){
                    int previous=reached[i], next=(previous+fils)%1000;
                    if(next!=0 && path.TryAdd(next,(previous,line)))reached.Add(next);
                }
                if(path.ContainsKey(target))break;
            }
            if(path.ContainsKey(target)){
                var selected=new HashSet<Person>();
                for(int key=target;key!=0;key=path[key].Previous)selected.Add(path[key].Line.Person);
                fractions.RemoveAll(o=>!selected.Contains(o.Person));
            }
        }
        var rounded=fractions.Select(o=>o with {After=Math.Max(decimal.Floor(o.Before),decimal.Ceiling(edits.GetValueOrDefault((o.Person.Name,o.Person.Workplace))?.PaidWithholding??o.Person.Retirement??0))}).ToArray();
        decimal rises=difference-rounded.Sum(o=>o.Adjustment);
        if(rounded.Length>0 && rises>=0 && rises==decimal.Truncate(rises) && rises<=rounded.Count(o=>o.After<o.Before)){
            for(int i=0;i<rounded.Length && rises>0;i++){
                if(rounded[i].After>=rounded[i].Before)continue;
                rounded[i]=rounded[i] with {After=rounded[i].After+1};
                rises--;
            }
            if(rounded.All(o=>Money(o.After)))return new(rounded,0);
        }

        var lines=new List<Allocation>();
        decimal remaining=difference;
        foreach(var offer in ranked){
            var part=Math.Sign(remaining)*Math.Min(Math.Abs(remaining),Math.Abs(offer.Adjustment));
            lines.Add(offer with {After=offer.Before+part});
            remaining-=part;
            if(remaining==0)break;
        }
        return new(lines,remaining);
    }

    public ContractSettlement Accept(string month,IReadOnlyList<Person> people,Suggestion suggestion)
    {
        var current=Suggest(month,people);
        if(current==null || current.Remaining!=suggestion.Remaining || current.WithholdingTarget!=suggestion.WithholdingTarget || !current.Lines.SequenceEqual(suggestion.Lines))
            throw new InvalidDataException("تغيّرت بيانات الاقتراح. أعد فتح الشهر.");
        var draft=ProposalDraft(people)??throw new InvalidDataException("تغيّرت بيانات الشهر.");
        var entries=draft.Entries.ToDictionary(e=>(e.Name,e.Workplace));
        foreach(var line in current.Lines){
            var p=line.Person;
            var paid=line.PaidWithholding ?? entries.GetValueOrDefault((p.Name,p.Workplace))?.PaidWithholding;
            if(paid==(p.Retirement??0))paid=null;
            if(line.After==p.Total && paid==null)entries.Remove((p.Name,p.Workplace));
            else entries[(p.Name,p.Workplace)]=new(p.Name,p.Workplace,p.Total!.Value,line.After,paid);
        }
        var next=draft with {General=current.Remaining,Entries=entries.Values.ToList()};
        if(!next.Valid() || Actual-next.NamesTotal!=current.Remaining)throw new InvalidDataException("تعذّرت مطابقة توزيع الفرق.");
        return next.CanApprove ? next.Approve(people) : next;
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
        var edited=Entries.ToDictionary(e=>(e.Name,e.Workplace));
        var rows=people.OrderBy(p=>p.Name,StringComparer.Create(new System.Globalization.CultureInfo("ar-IQ"),false))
            .Select(p=>new ApprovedContractRow(p.Name,p.Rank,edited.GetValueOrDefault((p.Name,p.Workplace))?.Revised??p.Total!.Value,p.Retirement??0m,p.Nominal,edited.GetValueOrDefault((p.Name,p.Workplace))?.PaidWithholding)).ToList();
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
