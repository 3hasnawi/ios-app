using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record ContractPaymentPerson(string Name,string Rank,string Workplace,string First,string Last,
    SortedDictionary<int,decimal> Payments,bool Ambiguous)
{
    public const string Title="كشف تسديدات ضمان العقود ١٧٪";
    public static string Label(int key)=>key==0?"—":Arabic.Months[key%100-1]+" "+key/100;
    public Statement StatementFor(string header,int start,int end)
    {
        if(Ambiguous)throw new InvalidDataException("يوجد أكثر من قيد بالاسم نفسه في شهر واحد. راجع تطابق الاسم قبل إصدار الكشف.");
        bool all=start==0 && end==0;
        if(all){start=Payments.Keys.First();end=Payments.Keys.Last();}
        if(start<100001 || end>999912 || start>end || start%100 is <1 or >12 || end%100 is <1 or >12 || end/100-start/100>=100)
            throw new InvalidDataException("راجع بداية الفترة ونهايتها.");
        var selected=Payments.Where(p=>p.Key>=start && p.Key<=end).ToDictionary();
        if(selected.Count==0)throw new InvalidDataException("لا توجد تسديدات معتمدة في هذه الفترة.");
        var sheets=new List<Sheet>();
        for(int year=start/100;year<=end/100;year++){
            var rows=new List<object?[]>();
            decimal total=0;
            for(int month=1;month<=12;month++){
                int key=year*100+month;
                object? value=null;
                if(selected.TryGetValue(key,out var amount)){value=amount;total+=amount;}
                else if(key>=start && key<=end)value="—";
                rows.Add([Arabic.Months[month-1],value]);
            }
            sheets.Add(new(year.ToString(),Title,["الشهر",year.ToString()],rows,1,total,true));
        }
        string span=all?"كل السنوات":"من "+Label(start)+" إلى "+Label(end);
        return new Statement(header,sheets,Name,Rank,PaidMonths:selected.Count){
            ContractInfo=new(Workplace,span,First,Last)
        };
    }
}

public sealed record ContractPaymentInfo(string Place,string Span,string First,string Last)
{
    public Dictionary<int,decimal> Five {get;}=new();
    public bool Detailed {get;init;}

    public Sheet Separate(Sheet source)
    {
        int year=int.Parse(source.Name);
        var rows=new List<object?[]>();
        for(int i=0;i<source.Rows.Count;i++){
            var row=source.Rows[i];
            object? five=row[1],twelve=row[1];
            if(row[1] is decimal paid){
                if(Five.TryGetValue(year*100+i+1,out var withheld)){
                    five=withheld;
                    twelve=paid-withheld;
                }else five=twelve="غير متوفر";
            }
            rows.Add([row[0],five,twelve,row[1]]);
        }
        return source with {Columns=["الشهر","٥٪","١٢٪","١٧٪"],Rows=rows,AmountColumn=3};
    }

    public static Sheet WorkbookPage(Sheet[] years)
    {
        var rows=new List<object?[]>();
        for(int month=0;month<12;month++){
            var row=new List<object?>{Arabic.Months[month]};
            foreach(var year in years)row.AddRange(year.Rows[month].Skip(1).Take(2));
            rows.Add(row.ToArray());
        }
        var totals=new List<object?>{"مجموع السنة"};
        foreach(var year in years){
            totals.Add(Subtotal(year,1));
            totals.Add(Subtotal(year,2));
        }
        rows.Add(totals.ToArray());
        var columns=new[]{"الشهر"}.Concat(years.SelectMany(y=>y.Columns.Skip(1).Take(2))).ToArray();
        return years[0] with {
            Name=years.Length==1?years[0].Name:years[0].Name+" - "+years[^1].Name,
            Columns=columns,Rows=rows,AmountColumn=1,ShowTotal=false,
            ComparisonYears=years.Select(y=>int.Parse(y.Name)).ToArray()
        };
    }

    public static object Subtotal(Sheet sheet,int column)
    {
        decimal sum=0;
        foreach(var row in sheet.Rows){
            if(row[3] is not decimal)continue;
            if(row[column] is not decimal value)return "غير متوفر";
            sum+=value;
        }
        return sum;
    }
}

// قراءة واحدة لسجل الصفحة. ينتهي عمره عند تغيير الشهر أو النسخة النشطة.
public sealed class ContractPaymentBook(A.BackupSnapshot source)
{
    public A.BackupSnapshot Source {get;}=source;
    public IReadOnlyDictionary<string,ContractSettlement> Ledger {get;}=
        ContractSettlement.Read(source.SettingsPlists.GetValueOrDefault(ContractSettlement.Key));
    public ContractArchive Archive {get;}=ContractArchive.Read(source.SettingsPlists.GetValueOrDefault(ContractArchive.Key));
    readonly Lazy<List<MonthlyApproval>> approvals=new(()=>MonthlyApproval.Read(source));
    internal IReadOnlyList<MonthlyApproval> Approvals=>approvals.Value;
}

public sealed partial class Store
{
    // Approval snapshots contain names and final individual amounts, but no employee IDs.
    // Only search is fuzzy. Do not merge distinct names or sum duplicate monthly entries.
    public List<ContractPaymentPerson> ContractPeople(A.BackupSnapshot snapshot)=>ContractPeople(new ContractPaymentBook(snapshot),null);

    public ContractPaymentPerson? ContractPerson(ContractPaymentBook book,string name,CancellationToken token=default)
        =>ContractPeople(book,name.Trim(),token).SingleOrDefault();

    List<ContractPaymentPerson> ContractPeople(ContractPaymentBook book,string? exact,CancellationToken token=default)
    {
        var ledger=book.Ledger;
        var history=book.Archive;
        var paid=new Dictionary<string,SortedDictionary<int,decimal>>();
        var ranks=new Dictionary<string,string>();
        var ambiguous=new HashSet<string>();
        var periods=new HashSet<int>();
        foreach(var (month,item) in ledger.OrderBy(p=>Arabic.Period(p.Key))){
            token.ThrowIfCancellationRequested();
            if(item.ApprovedRows==null)continue;
            int key=Arabic.Period(month);
            if(key<100001 || key>999912 || key%100 is <1 or >12 || !periods.Add(key))
                throw new InvalidDataException("راجع أشهر اعتماد العقود المكررة أو غير الصالحة.");
            foreach(var row in item.ApprovedRows){
                string name=row.Name.Trim();
                if(name.Length==0 || exact!=null && name!=exact)continue;
                if(!paid.TryGetValue(name,out var payments))paid[name]=payments=new();
                if(!payments.TryAdd(key,row.Amount))ambiguous.Add(name);
                ranks[name]=row.Rank;
            }
        }
        if(paid.Count==0)return [];
        var jobs=new Dictionary<string,SortedDictionary<int,string>>();
        void Salary(string name,int key,string place){
            name=name.Trim();
            if(key<=0 || key%100 is <1 or >12 || !paid.ContainsKey(name))return;
            if(!jobs.TryGetValue(name,out var months))jobs[name]=months=new();
            if(!months.TryAdd(key,place))ambiguous.Add(name);
        }
        var historical=new HashSet<int>();
        foreach(var (label,people) in history.Sources){
            token.ThrowIfCancellationRequested();
            int key=Arabic.Period(label);
            historical.Add(key);
            foreach(var row in people)
                if(exact==null || row.Name.Trim()==exact)Salary(row.Name,key,row.Workplace);
        }
        token.ThrowIfCancellationRequested();
        using var db=Connect(Path.GetDirectoryName(book.Source.SourcePath)!);
        using var cmd=db.CreateCommand();
        cmd.CommandText="SELECT p.person,m.key,p.info FROM people p JOIN months m ON m.name=p.month WHERE p.kind='راتب' AND p.info LIKE '%ع%ق%و%د%'";
        // الفهرس يضيّق البحث فقط. الدالة Salary تتحقق من الاسم الأصلي قبل احتساب الشهر.
        if(exact!=null){
            cmd.CommandText+=" AND profile_key(p.person)=$key";
            cmd.Parameters.AddWithValue("$key",A.PersonProfiles.Key(exact));
        }
        using var reader=cmd.ExecuteReader();
        while(reader.Read()){
            int key=reader.GetInt32(1);
            if(historical.Contains(key))continue;
            var parts=reader.GetString(2).Split(" · ",2);
            if(Arabic.Key(parts[0])=="عقود")Salary(reader.GetString(0),key,parts.ElementAtOrDefault(1)??"");
        }
        return paid.Select(p=>{
            var pay=jobs.GetValueOrDefault(p.Key);
            return new ContractPaymentPerson(p.Key,ranks[p.Key],pay?.Values.LastOrDefault(v=>!string.IsNullOrWhiteSpace(v))??"—",
                ContractPaymentPerson.Label(pay?.Keys.First()??0),ContractPaymentPerson.Label(pay?.Keys.Last()??0),
                p.Value,ambiguous.Contains(p.Key));
        }).OrderBy(p=>p.Name,StringComparer.Create(System.Globalization.CultureInfo.GetCultureInfo("ar-IQ"),false)).ToList();
    }

    public Statement ContractPersonReport(A.BackupSnapshot source,ContractPaymentPerson person,int start,int end)
        =>ContractPersonReport(new ContractPaymentBook(source),person,start,end);

    public Statement ContractPersonReport(ContractPaymentBook book,ContractPaymentPerson person,int start,int end,CancellationToken token=default)
    {
        var source=book.Source;
        var report=person.StatementFor(A.ReportSheet.HeaderFor(source),start,end);
        var periods=person.Payments.Keys.Where(k=>start==0 || (k>=start && k<=end)).ToHashSet();
        foreach(var (period,month,record) in ApprovedContractMonths(source,null,periods,book.Ledger,token)){
            var matches=record.ApprovedRows!.Where(r=>r.Name.Trim()==person.Name).ToList();
            if(matches.Count!=1 || matches[0].Amount!=person.Payments[period])throw new InvalidDataException("تغيّرت بيانات التسديد.");
            var row=matches[0];
            if(row.ReportedWithholding==null)
                row=WorkReports.ApprovedContractPeople(source,month,record,book.Archive).Single(r=>r.Name.Trim()==person.Name);
            if(row.ReportedWithholding is {} five && five>=0 && five<=row.Amount)
                report.ContractInfo!.Five.Add(period,five);
            periods.Remove(period);
        }
        if(periods.Count!=0)throw new InvalidDataException("تغيّرت اعتمادات العقود. أعد فتح الكشف.");
        return report;
    }
}
