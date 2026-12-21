using System.Globalization;
using System.Text.Json;
using Claunia.PropertyList;
using A=SalaryDesktop.Core;
using Person=SalaryDesktop.Core.BankStatementCalculator.ContributionRow;

namespace AnbarPayroll;

public sealed record ContractPayrollRow(string Name,string Rank,string Workplace,decimal? Nominal,decimal? Withheld);
public sealed class ContractArchive
{
    public static IReadOnlyList<int> ImportYears {get;} = Array.AsReadOnly(new[]{2025,2024,2023});
    public static int FirstMonth(int year)=>year==2023?11:1;
    internal static bool IsImportPeriod(int period)=>ImportYears.Contains(period/100) && period%100>=FirstMonth(period/100) && period%100<=12;
    public const string Key="contractPayrollArchiveV1";
    [System.Text.Json.Serialization.JsonRequired]
    public Dictionary<string,List<ContractPayrollRow>> Sources {get;init;}=new();
    [System.Text.Json.Serialization.JsonRequired]
    public Dictionary<string,List<ContractSettlement>> Approvals {get;init;}=new();
    static readonly JsonSerializerOptions Json=new(JsonSerializerDefaults.Web){RespectRequiredConstructorParameters=true};
    public static ContractArchive Read(byte[]? data)
    {
        if(data==null)return new();
        var book=JsonSerializer.Deserialize<ContractArchive>(PlistData.Unwrap(data),Json);
        if(book?.Sources==null || book.Approvals==null ||
            book.Sources.Any(p=>!IsImportPeriod(Arabic.Period(p.Key)) || p.Value==null ||
                p.Value.Any(r=>r==null || string.IsNullOrWhiteSpace(r.Name) || r.Rank==null || r.Workplace==null ||
                    r.Nominal is {} nominal && !ContractSettlement.SourceAmount(nominal) || r.Withheld is {} withheld && !ContractSettlement.SourceAmount(withheld))) ||
            book.Approvals.Any(p=>Arabic.Period(p.Key)==0 || p.Value==null || p.Value.Any(s=>s?.ApprovedRows==null || !s.Valid())))
            throw new InvalidDataException("تعذّرت قراءة أرشيف العقود.");
        return book;
    }
    public byte[] Encode()=>Store.Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(this,Json)));
    public bool Remember(string month,ContractSettlement? record)
    {
        if(record?.ApprovedRows==null)return false;
        if(!Approvals.TryGetValue(month,out var editions))Approvals[month]=editions=[];
        if(editions.Any(s=>s.ApprovedRows!.SequenceEqual(record.ApprovedRows)))return false;
        editions.Add(record);return true;
    }
    public static (A.BankSummary Bank,List<Person> People) List(A.BackupSnapshot snapshot,string month,ContractArchive? cached=null)
    {
        var archive=cached??Read(snapshot.SettingsPlists.GetValueOrDefault(Key));
        var rows=archive.Sources.FirstOrDefault(p=>Arabic.Period(p.Key)==Arabic.Period(month)).Value;
        if(rows==null && snapshot.Months.Any(m=>m.Name==month))return A.BankStatementCalculator.ContractList(snapshot,month);
        var people=rows?.Select(r=>new Person(r.Rank,r.Name,r.Workplace,r.Nominal,r.Withheld)).Where(p=>p.HasAmount).ToList()??[];
        var bank=new A.BankSummary(month,0,0,0,0,0,0,0,0,0,people.Sum(r=>r.Nominal)??0,
            people.Sum(r=>r.Retirement)??0,people.Count,people.Count(r=>r.Nominal==null),new Dictionary<string,decimal>(),new(0,0,0),[],[]);
        return(bank,people);
    }
    public static Dictionary<string,List<ContractPayrollRow>> Workbook(string path,int year)
    {
        if(!ImportYears.Contains(year))throw new InvalidDataException("اختر إحدى سنوات استيراد العقود.");
        int first=FirstMonth(year);
        string requirement=year==2023?"يلزم ملف 2023 بورقتي 11 و12 وبيانات عقود.":"يلزم ملف سنة كاملة بأوراق من 1 إلى 12 وبيانات عقود.";
        using var file=File.OpenRead(path);
        using var reader=A.PayrollSpreadsheet.OpenWorkbook(file);
        var months=new Dictionary<string,List<ContractPayrollRow>>();
        do {
            var title=Arabic.Digits(reader.Name.Trim());
            var number=title;
            foreach(var prefix in new[]{"ورقة","Sheet"})
                if(number.StartsWith(prefix,StringComparison.OrdinalIgnoreCase)){number=number[prefix.Length..].Trim();break;}
            if(!int.TryParse(number,NumberStyles.None,CultureInfo.InvariantCulture,out var n) || n<1 || n>12)
                throw new InvalidDataException("يجب تسمية أوراق السنة بالأرقام من 1 إلى 12. الورقة: "+title);
            if(n<first)throw new InvalidDataException(requirement);
            var rows=new List<ContractPayrollRow>();
            if(!months.TryAdd(Arabic.Months[n-1]+" "+year,rows))throw new InvalidDataException("شهر مكرر: "+title);
            int name=-1,nominal=-1,withheld=-1,rank=-1,work=-1,line=0;
            while(reader.Read()){
                line++;
                string Cell(int i)=>i<0?"":Convert.ToString(reader.GetValue(i),CultureInfo.InvariantCulture)?.Trim()??"";
                if(name<0){
                    var headers=Enumerable.Range(0,reader.FieldCount).Select(i=>Arabic.Key(Cell(i))).ToArray();
                    int Find(params string[] options)=>Array.FindIndex(headers,h=>options.Any(x=>Arabic.Key(x)==h));
                    name=Find("الاسم","الاسم الكامل","اسم المنتسب","اسم الموظف","اسم العقد","الاسم الرباعي","الاسم الثلاثي");
                    if(name<0)continue;
                    nominal=Find("الاسمي","الراتب الاسمي");withheld=Find("تقاعد 5 %","تقاعد 5%","تقاعد 5 ٪","تقاعد 5٪","توقيفات تقاعدية","التوقيفات التقاعدية","التوقيفات الفعلية","التوقيفات");
                    rank=Find("الرتبة","الرتبة والعنوان الوظيفي","العنوان الوظيفي");work=Find("محل العمل","مكان العمل","الوحدة","الفوج او المديرية");
                    if(nominal<0 || withheld<0)throw new InvalidDataException("راجع عمودي الاسمي والتوقيفات في الورقة "+title);
                    continue;
                }
                var person=Cell(name);
                if(Arabic.Key(person) is "المجموع" or "المجموع الكلي" or "الاجمالي" or "المجموع العام")continue;
                if(Cell(nominal)=="" && Cell(withheld)=="")continue;
                var salary=A.PayrollSpreadsheet.ParseMoney(Cell(nominal));
                var deduction=A.PayrollSpreadsheet.ParseMoney(Cell(withheld));
                if(person.Length==0 || salary==null && Cell(nominal)!="" || deduction==null && Cell(withheld)!="")
                    throw new InvalidDataException($"راجع الاسم والاسمي والتوقيفات في الورقة {title}، الصف {line}.");
                if((salary??0)==0 && (deduction??0)==0)continue;
                rows.Add(new(person,Cell(rank) is {Length:>0} r?r:"عقود",Cell(work),salary,deduction));
            }
            if(name<0)throw new InvalidDataException("لم توجد عناوين الرواتب في الورقة "+title);
        }while(reader.NextResult());
        if(months.Count!=12-first+1 || months.Values.All(r=>r.Count==0))throw new InvalidDataException(requirement);
        return months;
    }
}

public sealed partial class Store
{
    IEnumerable<(int Period,string Name,ContractSettlement Record)> ApprovedContractMonths(A.BackupSnapshot snapshot,int? year,IReadOnlySet<int>? selected=null,
        IReadOnlyDictionary<string,ContractSettlement>? prepared=null,CancellationToken token=default)
    {
        var ledger=prepared??ContractSettlement.Read(snapshot.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
        var months=ledger.Where(pair=>(year==null || Arabic.Period(pair.Key)/100==year) && pair.Value.ApprovedRows!=null)
            .OrderBy(pair=>Arabic.Period(pair.Key)).ToArray();
        var seen=new HashSet<int>();
        // نجمع الأشهر المطلوبة في مرور واحد على الأرشيف، مع بقاء مطابقة كل اعتماد مستقلة.
        var bankMonths=months.Where(p=>selected!=null && selected.Contains(Arabic.Period(p.Key)) &&
            ContractBankMonth.UsesBank(p.Key) && p.Value.BankManaged).Select(p=>p.Key).ToArray();
        ContractPaymentBook? verified=null;
        foreach(var (name,record) in months){
            token.ThrowIfCancellationRequested();
            int period=Arabic.Period(name);
            if(period<=0 || period%100 is <1 or >12)throw new InvalidDataException("فترة اعتماد العقود غير صالحة.");
            if(!seen.Add(period))throw new InvalidDataException("يوجد اعتمادان للشهر نفسه. راجع سجل الأشهر.");
            if(selected!=null && !selected.Contains(period))continue;
            if(ContractBankMonth.UsesBank(name) && record.BankManaged!=false){
                // نقرأ نسخة التحقق من الملف نفسه، ولا نعتمد على بيانات العرض المحفوظة.
                if(selected!=null)verified??=new ContractPaymentBook(ReadSnapshot(bankMonths,null,snapshot.SourcePath,token));
                var source=verified?.Source??ReadSnapshot([name],null,snapshot.SourcePath);
                var current=ContractBankMonth.Read(source,name,verified).Record?.ApprovedRows;
                var stored=record.ApprovedRows!;
                if(current==null || current.Count!=stored.Count || !stored.Zip(current).All(pair=>
                    pair.First.Name==pair.Second.Name && pair.First.Rank==pair.Second.Rank && pair.First.Amount==pair.Second.Amount && pair.First.PaidWithholding==pair.Second.PaidWithholding &&
                    (pair.First.Withheld==null || pair.First.Withheld==pair.Second.Withheld) &&
                    (pair.First.Nominal==null || pair.First.Nominal==pair.Second.Nominal)))
                    throw new InvalidDataException("تغيّرت مطابقة شهر "+name+"، راجع اعتماده قبل التصدير.");
            }
            yield return (period,name,record);
        }
    }

    public Statement ApprovedContractYear(A.BackupSnapshot snapshot,int year)
    {
        var sheets=new List<Sheet>();
        foreach(var (period,name,record) in ApprovedContractMonths(snapshot,year)){
            var label=Arabic.Months[period%100-1];
            var sheet=WorkReports.ArchivedContractList(snapshot,name,record).Sheets.Single();
            sheets.Add(sheet with {Name=label});
        }
        if(sheets.Count==0)throw new InvalidDataException("لا توجد أشهر معتمدة في هذه السنة.");
        return new(A.ReportSheet.HeaderFor(snapshot),sheets);
    }

    public void ImportContractYear(string? revision,string path,int year)
    {
        var incoming=ContractArchive.Workbook(path,year);
        if(revision!=Active)throw new IOException("تغيّرت البيانات. أعد فتح القسم.");
        var snapshot=revision==null?null:Snapshot();
        var archive=ContractArchive.Read(snapshot?.SettingsPlists.GetValueOrDefault(ContractArchive.Key));
        var settlements=ContractSettlement.Read(snapshot?.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
        foreach(var (month,rows) in incoming){
            var existing=archive.Sources.GetValueOrDefault(month);
            if(existing!=null && !existing.SequenceEqual(rows) && settlements.Keys.Any(k=>Arabic.Period(k)==Arabic.Period(month)))
                throw new InvalidDataException("للشهر "+month+" تسوية محفوظة تختلف بياناتها عن الملف.");
            archive.Sources[month]=rows;
        }
        foreach(var (month,record) in settlements)archive.Remember(month,record);
        Rewrite(revision,null,new Dictionary<string,byte[]>{{ContractArchive.Key,archive.Encode()}});
    }
}
