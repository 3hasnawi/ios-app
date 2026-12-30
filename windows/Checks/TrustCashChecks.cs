using System.Text.Json;
using AnbarPayroll;
using ClosedXML.Excel;
using UglyToad.PdfPig;
using A=SalaryDesktop.Core;

static class TrustCashChecks
{
    internal static readonly byte[] Card=JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{"طريقة الدفع","بطاقة"}});
    const string Nov="تشرين الثاني 2026", Dec="كانون الأول 2026";
    static A.Employee Pay(string m,string name,string method="كاش",decimal? net=1000)=>
        new(m,name,"رئيس عرفاء","قسم تجريبي",net,null,JsonSerializer.SerializeToUtf8Bytes(
            new Dictionary<string,string>{{"طريقة الدفع",method}}),null);
    static bool Blocked(Action action){
        try{action();return false;}catch(InvalidDataException){return true;}
    }

    public static void Run(Action<bool,string> check){
        var root=Directory.CreateTempSubdirectory("trust-cash-");
        try{
            string At(string name)=>Path.Combine(root.FullName,name);
            var store=new Store(At("win"),localSections:true);
            void Import(string m,params A.Employee[] pay)=>store.ApplyExcel(new(m,pay,[],[]),store.Active);
            A.SalaryTrustLedger Read()=>A.SalaryTrust.ReadFromBackup(store.Snapshot());
            string Saved()=>JsonSerializer.Serialize(Read());
            var first=Pay(Nov,"منتسب أول");var second=Pay(Nov,"منتسب ثاني");
            Import(Nov,first,Pay(Nov,"منتسب صفر","كاش",0),Pay(Nov,"منتسب بطاقة","بطاقة"));
            var entry=Read().Entries.Single();
            Import(Nov,first);
            check(entry.AutomaticCash==true && Read().Entries.Single().Id==entry.Id,"cash once, repeat same month, zero and card excluded");
            Import(Nov,second);
            check(Read().Entries.Single().Name==second.Name,"cash swap at unchanged ledger count");
            Import(Nov,Pay(Nov,second.Name,"بطاقة"));
            check(Read().Entries.Count==0,"cash to card removes last clean automatic entitlement");
            Import(Nov,first);
            var id=Read().Entries.Single().Id;
            Import(Nov,Pay(Nov,first.Name,"نقدي",1200));
            check(Read().Entries.Single().Id==id && Read().Entries.Single().Amount==1200,
                "cash update maintains identity");
            store.ApplyExcel(new(Nov,[],[new(Nov,first.Name,"اختبار",50,"","")],[]),store.Active);
            check(Read().Entries.Single().Id==id,"deductions-only import cannot reconcile cash");
            var revision=store.Active;
            check(Blocked(()=>Import(Nov,first with{Details=null})) && Blocked(()=>Import(Nov,first,first)) && Blocked(()=>Import(Nov,first,Pay(Nov,first.Name,"بطاقة"))) &&
                Blocked(()=>Import(Nov,Pay(Nov,first.Name,"كاش وبطاقة"))) && Blocked(()=>Import(Nov,Pay(Nov,first.Name,"كاش",null))) &&
                Blocked(()=>Import(Nov,Pay(Nov,first.Name,"كاش",0.5m))) && Blocked(()=>Import(Nov,Pay(Nov,first.Name,"كاش",-1))) &&
                store.Active==revision,"reject ambiguous cash and invalid net atomically");
            foreach(var keep in new[]{entry with{AutomaticCash=null},entry with{AutomaticCash=false},entry with{Note="يبقى"},
                entry with{CaseStatus="مراجعة"},entry with{ReviewPending=true},entry with{LegacyPaid=true},
                entry with{BookIds=[Guid.NewGuid().ToString()]}}){
                A.SalaryTrustLedger ledger=new(1,[keep],false);
                check(A.SalaryTrust.AddPayrollCash(ledger,202611,[Pay(Nov,first.Name,"بطاقة")]).Entries.Single()==(keep with{CashDetached=true}) &&
                    ReferenceEquals(ledger,A.SalaryTrust.AddPayrollCash(ledger,202611,[])) &&
                    ReferenceEquals(ledger,A.SalaryTrust.AddPayrollCash(ledger,202610,[first])),
                    "keep protected or historical trust "+keep.AutomaticCash);
            }
            Import(Dec,Pay(Dec,first.Name),Pay(Dec,second.Name));
            var payment=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),350,"كتاب ١","2027-01-23","صرف لاحق");
            store.EditTrust(store.Snapshot(),Read().Entries.Single(e=>e.Month==11) with{Payments=[payment]});
            var paid=Read().Entries.Single(e=>e.Month==11);
            check(paid.AutomaticCash==false && Blocked(()=>store.EditTrust(store.Snapshot(),paid with{Payments=[]})),
                "manual edit retains payment and rejects dropping it");
            foreach(var row in Read().Entries.Where(e=>e.Month==12))
                store.PayTrustMonths(store.Snapshot(),A.PersonProfiles.Key(row.Name),new Dictionary<string,long>{{row.Id,row.Name==first.Name?1000:300}});
            var original=Saved();
            Import(Nov,Pay(Nov,first.Name,"بطاقة"));
            Import(Dec,Pay(Dec,first.Name,"بطاقة"),Pay(Dec,second.Name,"بطاقة"));
            check(Read().Entries.All(e=>e.CashDetached==true && A.SalaryTrust.Remaining(e)==0) &&
                Read().Entries.Single(e=>e.Month==11).Payments.Single()==payment,
                "later year payment, full and partial automatic payments survive card reimport");
            original=Saved();
            var snap=store.Snapshot();
            var empty=store.TrustStatement(snap,2026,11);
            check(empty.Notices.Count==1 && empty.Sheets.Single().Sheet.Rows.Count==0 && Saved()==original,
                "zero cash statement warns without changing ledger");
            Import(Dec,Pay(Dec,first.Name,"كاش",800));
            check(Read().Entries.Single(e=>e.Month==12 && e.Name==first.Name).CashDetached==true,"reduced cash below paid stays detached");
            Import(Dec,Pay(Dec,"منتسب بديل","كاش",177699996));
            check(JsonSerializer.Serialize(Read().Entries.Where(e=>e.Payments.Count!=0))==JsonSerializer.Serialize(
                JsonSerializer.Deserialize<A.SalaryTrustLedger>(original)!.Entries),"replacement cash does not change existing payments");
            original=Saved();
            var month=store.TrustStatement(store.Snapshot(),2026,12);
            var year=store.TrustStatement(store.Snapshot(),2026);
            check(month.Notices.Count==2 && year.Notices.Count==3 && month.Sheets.Single().Sheet.Amounts.Single()==177699996 &&
                year.Sheets[11].Sheet.Amounts.Single()==177699996 && Saved()==original,"monthly and annual payroll match despite protected ledger differences");
            using(var book=new XLWorkbook(new MemoryStream(year.Excel()))){
                var sheet=book.Worksheet(12);
                check(book.Worksheets.Select(w=>w.Name).SequenceEqual(A.EmployeeDeductions.MonthTitles) &&
                    sheet.Cell("D4").GetDouble()==177699996 && sheet.Cell("D5").FormulaA1=="SUM(D4:D4)" &&
                    book.Worksheet(1).Cell("D4").FormulaA1=="0","annual numeric original amount, SUM and empty month");
            }
            store.ExportBackup(At("win.zip"));
            var restored=new Store(At("receiver"),localSections:true);
            restored.Import(At("win.zip"));
            check(JsonSerializer.Serialize(A.SalaryTrust.ReadFromBackup(restored.Snapshot()))==original &&
                restored.TrustStatement(restored.Snapshot(),2026).Notices.SequenceEqual(year.Notices),
                "export restore preserves complete trust, payments and cash discrepancies");
            var file=Path.Combine(restored.Active!,"lookup.db");
            void Index(string sql){
                using var db=new Microsoft.Data.Sqlite.SqliteConnection($"Data Source={file};Pooling=false");
                db.Open();
                using var cmd=db.CreateCommand();cmd.CommandText=sql;cmd.ExecuteNonQuery();
            }
            var source=restored.Snapshot();
            Index("DROP TABLE trustcash; PRAGMA user_version=4");
            check(restored.TrustStatement(source,2026,12).Sheets.Single().Sheet.Amounts.Single()==177699996 &&
                JsonSerializer.Serialize(A.SalaryTrust.ReadFromBackup(restored.Snapshot()))==original,"upgrade old cash index without ledger changes");
            Index("DELETE FROM payidentity WHERE period=202612");
            check(restored.TrustStatement(source,2026).Sheets[11].Sheet.Amounts.Single()==177699996 &&
                restored.TrustStatement(source,2026,11).Sheets.Count==1,"saved list independent of payroll index");
            // Same six cases as salary_trust_import_test on iPhone, including a payment in a later year.
            var late=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),1,"QA-12","2027-01-12","");
            foreach(var keep in new[]{entry with{Payments=[late]},entry with{Payments=[late with{Amount=entry.Amount}]},
                entry with{LegacyPaid=true},entry with{Note="يدوي"},entry with{BookIds=[Guid.NewGuid().ToString()]},
                entry with{AutomaticCash=false}}){
                var bytes=A.SalaryTrust.Encode(new(1,[keep],false));
                var decoded=A.SalaryTrust.Decode(bytes);
                var replay=A.SalaryTrust.AddPayrollCash(decoded,202611,[Pay(Nov,first.Name,"بطاقة")]);
                var audit=store.CheckTrust(replay,[new(Nov,1,0)]);
                check(JsonSerializer.Serialize(replay.Entries.Single())==JsonSerializer.Serialize(keep with{CashDetached=true}) && audit.Excluded.Count==0 &&
                    audit.Warnings.Count==1 && audit.Report.Entries.Count==0,"iPhone protected cash replay "+A.SalaryTrust.Paid(keep));
            }
            foreach(var title in new[]{"صافي الراتب","طريقة الدفع"}){
                using var excel=new XLWorkbook();
                var tab=excel.AddWorksheet("رواتب");
                var header=new[]{"الاسم الكامل","صافي الراتب","طريقة الدفع",title};
                for(int c=1;c<=4;c++)tab.Cell(1,c).Value=header[c-1];
                tab.Cell(2,1).Value="اختبار";tab.Cell(2,2).Value=120;tab.Cell(2,3).Value="كاش";tab.Cell(2,4).Value=130;
                var path=At(title+".xlsx");excel.SaveAs(path);
                check(A.PayrollSpreadsheet.Read(path,Nov).Problems.Any(),"ambiguous payroll column "+title);
            }
            if(OperatingSystem.IsWindows())Print(check);
        }finally{root.Delete(true);}
    }
    static void Print(Action<bool,string> check){
        string fonts=Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
        var assets=new A.ReportAssets(File.ReadAllBytes(Path.Combine(fonts,"arial.ttf")),File.ReadAllBytes(Path.Combine(fonts,"arialbd.ttf")),null);
        foreach(int n in new[]{90,1200}){
            var rows=Enumerable.Range(1,n).Select(i=>new A.SalaryTrustEntry(Guid.NewGuid().ToString(),
                "المنتسب صاحب الاسم الطويل جداً لاختبار ملاءمة النص في كشف الأمانات "+i,"رئيس عرفاء",
                "مديرية شؤون المنتسبين والشؤون الإدارية والمالية قسم الرواتب والمخصصات الفرع الثاني",2026,12,100000+i,
                "","","",false,false,[],LocallyManaged:true)).ToArray();
            var sheet=A.SalaryTrustReports.MonthlySheet(new(2,rows,true),2026,12,"قسم الحسابات");
            var bytes=A.ReportPdf.Generate([sheet],assets,DateTime.Now);
            using var doc=PdfDocument.Open(bytes);
            check((n==90?doc.NumberOfPages==2:doc.NumberOfPages>2) && sheet.Amounts.Sum()==(n==90?9004095:120720600) &&
                doc.GetPages().All(p=>p.Letters.Count>0),"trust PDF "+n+" rows, "+doc.NumberOfPages+" pages, "+sheet.Amounts.Sum());
        }
    }
}
