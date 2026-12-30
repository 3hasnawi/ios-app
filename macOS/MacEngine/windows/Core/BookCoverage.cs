using A=SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed class BookCoverage
{
    public sealed class Line(string key,string title)
    {
        public string Key {get;}=key;
        public string Title {get;}=title;
        public decimal Expected,Current,Deferred;
        public decimal Covered=>Current+Deferred;
        public decimal Difference=>Expected-Covered;
        public List<string> Books {get;}=[];
        public List<string> Notes {get;}=[];
        public bool NeedsReview=>Difference!=0 || Notes.Count>0;
    }

    readonly Dictionary<string,Line> lines=new(StringComparer.Ordinal);
    Line Get(string key,string title){
        if(!lines.TryGetValue(key,out var line))lines[key]=line=new(key,title);
        return line;
    }
    public IReadOnlyList<Line> Rows=>lines.Values.Where(r=>r.Expected!=0 || r.Covered!=0 || r.Notes.Count>0).ToArray();
    public decimal Required {get;private set;}
    public decimal TreasurySupplement {get;private set;}
    public decimal Covered=>Rows.Sum(r=>r.Covered);
    public decimal Missing=>Rows.Sum(r=>Math.Max(0,r.Difference));
    public decimal Excess=>Rows.Sum(r=>Math.Max(0,-r.Difference));
    public List<string> Warnings {get;}=[];
    public bool Complete=>Warnings.Count==0 && Rows.All(r=>!r.NeedsReview) && Required==Covered;

    public static Dictionary<A.TransferGroup,decimal> Distribution(IEnumerable<ApprovalLine> rows)
    {
        var totals=Enum.GetValues<A.TransferGroup>().ToDictionary(k=>k,_=>0m);
        foreach(var row in rows.Where(r=>r.Id!="bank-difference" && r.Expected>0)){
            var group=Enum.TryParse<A.TransferGroup>(row.Category,true,out var value) ? value : A.TransferGroup.Anbar;
            if(row.Difference!=0 || row.Notes.Length>0 || row.Books.Length==0)group=A.TransferGroup.Unresolved;
            totals[group]+=row.Expected;
        }
        return totals;
    }

    public void AddTreasuryItem(string bookId,string book,string source,decimal amount){
        var line=Get(bookId+"|"+source,source);
        if(line.Books.Count>0){line.Notes.Add("بند خزينة مكرر");return;}
        line.Expected=amount;
        TreasurySupplement+=amount;
        Required+=amount;
        line.Books.Add(book);
        line.Current+=amount;
    }

    public static BookCoverage Calculate(A.BankSummary bank,A.TransferSnapshot live,ContractBatch? batch,bool hasPayroll,bool staleSplit,
        IReadOnlyDictionary<string,string[]> individualBooks)
    {
        var report=new BookCoverage{Required=bank.BankTotal-bank.Card-bank.Manual.Total};
        report.Warnings.AddRange(live.SourceWarnings);
        if(!hasPayroll)report.Warnings.Add("لا توجد رواتب للمطابقة.");
        if(bank.MissingNet>0 || bank.UnclassifiedCount>0)report.Warnings.Add("راجع صافي الرواتب وطريقة الدفع.");
        if(staleSplit)
            report.Warnings.Add("تغيّر استيراد الشهر بعد اعتماد الفصل.");
        if(bank.ContractOverrideStale || (bank.MissingContractNominal>0 && bank.ManualContractOverride==null))
            report.Warnings.Add("راجع مبلغ ضمان العقود.");
        var execution=live.Entries.Where(e=>e.Id.StartsWith("deduction|")).ToArray();
        foreach(var entry in execution)report.Get(entry.Id,entry.Title).Expected+=entry.Amount;
        var sourceDifference=bank.BankDeductions+bank.Treasury.Total-execution.Sum(e=>e.Amount);
        if(sourceDifference!=0){
            var row=report.Get("bank-difference","فرق استقطاعات المصارف وملف الجهات");
            row.Expected=sourceDifference;row.Notes.Add("راجع مصادر الشهر");
        }
        void Expect(string id,string name,decimal amount)=>report.Get(id,name).Expected=amount;
        var food=new A.FoodContractReport.Split(bank.Breakdown["شركة عراق الجوال"]);
        Expect("payroll|health","الرعاية الصحية",bank.Breakdown["الرعاية الصحية"]);
        Expect("payroll|sports","النشاط الرياضي",bank.Breakdown["النشاط الرياضي"]);
        Expect("payroll|fundDonations","صندوق شهداء الشرطة · تبرعات",bank.Breakdown["صندوق شهداء الشرطة"]);
        Expect("payroll|fundFood","صندوق شهداء الشرطة · عقد الإطعام",food.Fund);
        Expect("cash_salary","رواتب الكاش",bank.Cash);
        Expect("unclassified","رواتب غير مصنفة",bank.Unclassified);
        Expect("food_company","حصة شركة عراق الجوال",food.Company);
        Expect("food_tax","ضريبة عقد الإطعام",food.Tax);
        Expect("incomeTax","الضريبة",bank.Breakdown["الضريبة"]);
        Expect("social","الحماية الاجتماعية",bank.Breakdown["الحماية الاجتماعية"]);
        Expect("contracts","ضمان العقود",bank.ContractContribution);

        void Allocate(Line row,string book,decimal amount,bool held){
            if(!row.Books.Contains(book))row.Books.Add(book);
            if(held)row.Deferred+=amount;else row.Current+=amount;
        }
        void Phase(A.TransferSnapshot plan,bool held){
            var seen=new HashSet<string>();
            foreach(var entry in plan.Entries){
                var row=report.Get(entry.Id,entry.Title);
                if(!seen.Add(entry.Id))row.Notes.Add("تكرر البند في الدفعة نفسها");
                string[] books=entry.Group switch{
                    A.TransferGroup.Rafidain=>["مجموعة الرافدين",..individualBooks.GetValueOrDefault(entry.Id,[])],
                    A.TransferGroup.OtherBanks=>["مجموعة الرشيد والمصارف الأخرى",..individualBooks.GetValueOrDefault(entry.Id,[])],
                    A.TransferGroup.Anbar when batch!=null && entry.Id.StartsWith("deduction|")=>[entry.Title],
                    A.TransferGroup.Anbar=>individualBooks.GetValueOrDefault(entry.Id)??[],
                    _=>[]};
                var notes=A.TransferPreparation.Issues(entry).ToList();
                if(entry.Account!=null && live.Entries.Any(other=>other.Id!=entry.Id && other.Account!=null &&
                    A.TransferPreparation.SameAccount(entry.Account,other.Account) && A.TransferPreparation.Conflict([entry,other])!=null))
                    notes.Add("الحساب مستخدم لجهة أخرى. راجع ربط حساب IBAN.");
                foreach(var note in notes)if(!row.Notes.Contains(note))row.Notes.Add(note);
                if(books.Length==0)row.Notes.Add(entry.Group==A.TransferGroup.Unresolved?"تحتاج الجهة إلى تصنيف":"بلا كتاب مرتبط");
                if(books.Length>1)row.Notes.Add("الجهة مرتبطة بأكثر من كتاب");
                if(notes.Count==0)foreach(var book in books)Allocate(row,book,entry.Amount,held);
            }
        }
        Phase(batch?.Plan(false)??live,false);
        if(batch!=null)Phase(batch.Plan(true),true);
        void Fixed(string key,string bookId,string name){
            var row=report.lines[key];
            if(row.Expected==0 && !(key=="contracts" && batch?.Guarantee>0))return;
            try{
                var amount=key=="contracts" && batch!=null?batch.Guarantee:
                    A.IndividualLetterPreparation.PayrollFigures(bookId,bank).Total;
                Allocate(row,name,amount,key=="contracts" && batch!=null);
            }catch(InvalidDataException ex){row.Notes.Add(ex.Message);}
        }
        Fixed("cash_salary","cash_salary","أمانات رواتب");
        Fixed("food_company","food_company","شركة عراق الجوال");
        Fixed("food_tax","food_tax","ضريبة عقد الإطعام");
        Fixed("contracts","contracts","ضمان العقود");
        try{
            var fiscal=A.IndividualLetterPreparation.PayrollFigures("tax_social",bank).Lines;
            Allocate(report.lines["social"],"الضريبة والحماية الاجتماعية",fiscal[0].Amount,false);
            Allocate(report.lines["incomeTax"],"الضريبة والحماية الاجتماعية",fiscal[1].Amount,false);
        }catch(InvalidDataException ex){report.Warnings.Add(ex.Message);}
        if(report.Rows.Sum(r=>r.Expected)!=report.Required)report.Warnings.Add("تفصيل البنود لا يطابق أساس كشف البنك.");
        return report;
    }
}
