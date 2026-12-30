using System.Diagnostics;
using System.IO.Compression;
using System.Numerics;
using System.Text.Json;
using AnbarPayroll;
using ClosedXML.Excel;
using A=SalaryDesktop.Core;

static class AccountingTests
{
    internal static string Iban(string code,int number){
            var bban=code+number.ToString("D15");
            var decimalText=string.Concat((bban+"IQ00").Select(c=>char.IsAsciiLetter(c)?(c-'A'+10).ToString():c.ToString()));
            return "IQ"+(98-(int)(BigInteger.Parse(decimalText)%97)).ToString("D2")+bban;
        }
    static void CheckExport(string dir,string source,Action<bool,string> check){
        const string month="تشرين الثاني 2026",marker="current|group|otherBanks";
        var store=new Store(Path.Combine(dir,"export-record"),localSections:true);
        store.Import(source);
        var snapshot=store.Snapshot(month);
        var plan=Store.ActiveBatch(snapshot,month)!.Plan(false);
        var day=new DateOnly(2026,11,20);
        var group=A.TransferGroup.OtherBanks;
        var csv=A.GroupLetterPreparation.Prepare(plan,group,day).Csv;
        var target=Path.Combine(dir,"locked.csv");
        File.WriteAllText(target,"prior");
        var prev=store.Active;
        void Record(){
            if(!File.ReadAllBytes(target).SequenceEqual(csv))throw new Exception("premature record");
            store.UpdateBatch(snapshot,month,prepared:marker,date:day.ToDateTime(TimeOnly.MinValue));
        }
        using(var held=File.OpenRead(target)){
            try{A.ReportFiles.Save(csv,target,".csv",Record);throw new Exception("expected lock");}
            catch(Exception ex) when(ex is IOException or UnauthorizedAccessException){}
        }
        var backup=Path.Combine(dir,"after-lock.zip");
        store.ExportBackup(backup);
        var restored=new Store(Path.Combine(dir,"export-reload"));
        restored.Import(backup);
        check(File.ReadAllText(target)=="prior" && store.Active==prev && !Store.PreparedDate(restored.Snapshot(month),month,marker).HasValue,
            "locked CSV leaves previous file, revision and restored prepared flag unchanged");
        restored.Import(source);
        foreach(var file in new[]{target,Path.Combine(dir,"fresh.csv")}){
            try{A.ReportFiles.Save(csv,file,".csv",()=>throw new IOException("stale"));throw new Exception("expected stale revision");}
            catch(IOException ex) when(ex.Message=="stale"){}
            check(file==target?File.ReadAllText(file)=="prior":!File.Exists(file),"failed recording rolls back export · "+Path.GetFileName(file));
        }
        A.ReportFiles.Save(csv,target,".csv",Record);
        check(Store.PreparedDate(store.Snapshot(month),month,marker).HasValue && A.TransferPreparation.CheckSavedCsv(File.ReadAllBytes(target)).SequenceEqual(csv),
            "successful publication records prepared flag and preserves CSV");
        var entry=plan.Entries.First(e=>e.Group==group && e.Account!=null);
        var a=entry.Account!;
        var wrong=a.Iban[4..8]=="RAFB"?"RDBAIQB1":"RAFBIQBA";
        var modified=entry with{Account=a with{Swift=wrong}};
        void Reject(Action action,string label){
            try{action();throw new Exception(label);}catch(InvalidDataException){check(true,label);}
        }
        Reject(()=>AccountDirectory.Account(entry.Title,a.Branch,a.Iban,wrong,a.LocalAccount??""),"deny conflicting directory bank");
        check(A.TransferPreparation.Issues(modified).Count>0,"mark legacy conflicting payment for correction");
        Reject(()=>A.GroupLetterPreparation.Prepare(plan with{Entries=[modified]},group,day),"block group letter and CSV for inconsistent bank");
        Reject(()=>A.BankCsvWorkbook.Files([new(entry.Title,1,a.Branch,wrong,a.Iban)],plan.Payer,plan.PayerAccount,"اختبار",day),"block inconsistent manual CSV");
        var utf8=System.Text.Encoding.UTF8;
        Reject(()=>A.TransferPreparation.CheckSavedCsv(utf8.GetBytes(utf8.GetString(csv).Replace(a.Swift,wrong))),"block conflicting cached CSV");
    }
    public static void Volume(string dir,Action<bool,string> check){
        string[] headers=Enumerable.Range(0,72).Select(i=>"بند حسابي تجريبي "+i).ToArray();
        string[] vals=Enumerable.Repeat("0",headers.Length).ToArray();
        var raw=JsonSerializer.SerializeToUtf8Bytes(new{headers,values=vals});
        const int count=20_000;var clock=Stopwatch.StartNew();
        var store=new Store(Path.Combine(dir,"volume"),localSections:true);
        foreach(var month in new[]{"أيلول 2026","تشرين الأول 2026"}){
            var rows=Enumerable.Range(1,count).Select(i=>new A.Employee(month,"اسم اختباري "+i,"موظف","قسم تجريبي",i,null,null,raw)).ToList();
            var cuts=Enumerable.Range(1,count).Select(i=>new A.Deduction(month,"اسم اختباري "+i,"جهة تجريبية",i,"إضبارة طويلة رقم "+i,"موظف")).ToList();
            store.ApplyExcel(new(month,rows,cuts,[]),store.Active);
        }
        using var zip=ZipFile.OpenRead(store.Archive);
        using var schemas=JsonDocument.Parse(zip.GetEntry("payroll-headers.json")!.Open());
        long size=new FileInfo(store.Archive).Length;
        check(schemas.RootElement.GetArrayLength()==1&&size<(long)raw.Length*count/10&&store.Summary(new(Year:2026)).Total==(decimal)count*(count+1),"40,000 payroll + 40,000 deductions, one schema, all amounts verified");
        var found=store.SearchPeople("اختباري");
        check(found.Count==301&&found.DistinctBy(p=>p.Name).Count()==301&&found.All(p=>p.Payroll&&p.Deductions),"limit applies to people rather than monthly records");
        var elapsed=Stopwatch.StartNew();
        var profile=store.EmployeeDetails("اسم اختباري 10");
        check(profile.Months.Length==2&&profile.Deductions.Count==2&&profile.Deductions.All(d=>d.Name=="اسم اختباري 10"),"indexed detail reads only the selected employee across 80,000 rows");
        Console.WriteLine($"Indexed person lookup: {elapsed.Elapsed.TotalMilliseconds:F1} ms");
        Console.WriteLine($"Fictional stress archive {size:N0} bytes; {clock.Elapsed.TotalSeconds:F1} seconds");
    }
    public static void PortableStress(){
        var dir=Directory.CreateTempSubdirectory("portable-stress-");
        try{
            string FileIn(string name)=>Path.Combine(dir.FullName,name);
            var seed=new Store(FileIn("seed"));
            const string month="تشرين الثاني 2026";
            const int count=60_000;
            var raw=JsonSerializer.SerializeToUtf8Bytes(new{headers=Enumerable.Range(0,72).Select(i=>"بند "+i),values=Enumerable.Repeat("0",72)});
            seed.ApplyExcel(new(month,
                Enumerable.Range(1,count).Select(i=>new A.Employee(month,"موظف "+i,"موظف","اختبار",i,null,TrustCashChecks.Card,raw)).ToList(),
                Enumerable.Range(1,count).Select(i=>new A.Deduction(month,"موظف "+i,"تجربة",i,"","موظف")).ToList(),[]),null);
            seed.ImportStaff(Enumerable.Range(1,15000).Select(i=>new A.StaffMember("موظف "+i,"",""+i,"","موظف","","اختبار","{}"u8.ToArray())).ToArray(),"test",seed.Active);
            void Measure(string phase,Action action){
                var timer=Stopwatch.StartNew();
                long start=Environment.WorkingSet,peak=start;
                using var done=new ManualResetEventSlim();
                var monitor=Task.Run(()=>{while(!done.Wait(40))peak=Math.Max(peak,Environment.WorkingSet);});
                try{action();}finally{done.Set();monitor.Wait();}
                Console.WriteLine($"{phase}: start={start>>20} peak={Math.Max(peak,Environment.WorkingSet)>>20} end={Environment.WorkingSet>>20} MiB, {timer.Elapsed.TotalSeconds:F1}s");
            }
            var path=seed.Archive;
            for(int i=1;i<=2;i++){
                var store=new Store(FileIn("copy"+i));
                Measure("import "+i,()=>store.Import(path));
                var summary=store.Snapshot();
                if(summary.StaffCount!=15000 || summary.Months.Single().EmployeeCount!=count ||
                    summary.Months.Single().DeductionCount!=count || store.Summary(new(Year:2026)).Total!=count*(count+1m)/2 ||
                    store.EmployeeDetails("موظف 10").Deductions.Count!=1)throw new Exception("stress import mismatch");
                var destination=FileIn($"export-{i}.zip");
                Measure("prepare "+i,()=>{
                    var stamp=store.ExportBackup(destination);
                    using var file=File.OpenRead(destination);
                    var sha=store.VerifyUpload(file,stamp);
                    using var original=File.OpenRead(path);
                    if(sha!=Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(original)))
                        throw new Exception("different export");
                });
                path=destination;
            }
            Console.WriteLine("PASS two imports, two verified exports, 60000 payroll and deductions, 15000 staff, totals, lookup and hashes");
        }finally{dir.Delete(true);}
    }
    public static void BankSave(Store store){
        var day=new DateOnly(2026,10,1);
        var period=new A.BankPeriod(Guid.NewGuid(),"تشرين الأول 2026",day,day.AddDays(30),0,"أ","ب",null,null,[]);
        var watch=Stopwatch.StartNew();
        var source=store.BankSnapshot();
        var before=A.BankReconciliation.ReadFromBackup(source);
        Console.WriteLine($"Read periods: {watch.Elapsed.TotalMilliseconds:F1} ms");
        var initial=source;
        for(int i=0;i<=4;i++){
            if(i>0)period=period with{Movements=[..period.Movements,new A.BankMovement(Guid.NewGuid(),day,"حركة تجريبية "+i,1000*i,A.MovementDirection.Credit)]};
            watch.Restart();
            store.SaveBank(source,[..before,period]);
            var saved=watch.Elapsed.TotalMilliseconds;
            watch.Restart();
            source=store.BankSnapshot();
            var reopened=A.BankReconciliation.ReadFromBackup(source).Single(p=>p.Id==period.Id);
            Console.WriteLine($"Movements {i}: save {saved:F1} ms, reopen {watch.Elapsed.TotalMilliseconds:F1} ms");
            if(reopened.Movements.Count!=i || A.BankReconciliation.Calculate(reopened).Balance!=500*i*(i+1))
                throw new InvalidDataException("Reconciliation round trip");
        }
        var revision=store.Active;
        try{store.SaveBank(initial,before);throw new Exception("Accepted stale period");}catch(IOException){}
        if(store.Active!=revision || !store.Metadata("bank").Contains(period.Id.ToString(),StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Stale reconciliation metadata");
        var restored=new Store(Path.Combine(store.Root,"restored"));
        restored.Import(store.Archive);
        if(!restored.Snapshot().SettingsPlists[A.BankReconciliation.SettingsKey].SequenceEqual(source.SettingsPlists[A.BankReconciliation.SettingsKey]))
            throw new InvalidDataException("Reimport lost bank ledger");
        Console.WriteLine("PASS period, repeated movements, stale save rejection, metadata and restore");
    }
    static void TrustCashCycle(string dir,Action<bool,string> check) {
        var store=new Store(Path.Combine(dir,"trust-cash-cycle"),localSections:true);
        const string october="تشرين الأول 2026", november="تشرين الثاني 2026";
        var prior=new A.SalaryTrustEntry(Guid.NewGuid().ToString(),"اسم تجريبي","رتبة","قسم",2026,10,2000,"","","غير مصروف",false,false,[]);
        store.ImportTrust(new(2,[prior],true),null);
        A.Employee Person(string month,string method,string name)=>new(month,name,"رتبة","قسم",1000,null,
            JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{{"طريقة الدفع",method}}),null);
        A.PayrollImportPreview Payroll(string month)=>new(month,[Person(month,"كاش","اسم تجريبي"),Person(month,"بطاقة","اسم آخر")],[],[]);
        store.ApplyExcel(Payroll(october),store.Active);
        check(A.SalaryTrust.ReadFromBackup(store.Snapshot()).Entries.Single().Id==prior.Id,"October payroll leaves existing trust intact");
        store.ApplyExcel(Payroll(november),store.Active);
        var snapshot=store.Snapshot(); var rows=A.SalaryTrust.ReadFromBackup(snapshot).Entries;
        var cash=rows.Single(e=>e.Month==11);
        check(rows.Count==2 && cash.Name=="اسم تجريبي" && cash.Amount==1000,"November adds only cash net");
        var payment=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),300,"","2026-11-29","اختبار");
        store.EditTrust(snapshot,cash with {Payments=[payment],Note="اختبار"});
        store.ApplyExcel(Payroll(november),store.Active);
        check(store.AddSavedTrustCash(store.Snapshot(),november)==0,"manual recovery and payroll reimport are idempotent");
        store.ImportTrust(new(2,[prior],true),store.Active);
        var reopened=new Store(Path.Combine(dir,"trust-cash-portable"),localSections:true);reopened.Import(store.Archive);
        var recovered=A.SalaryTrust.ReadFromBackup(reopened.Snapshot()).Entries.Single(e=>e.Month==11);
        check(recovered.Id==cash.Id && recovered.Payments.Single()==payment && A.SalaryTrust.Remaining(recovered)==700,"partial payment survives Excel and backup round trip");
        var unpaid=recovered with{Id=Guid.NewGuid().ToString(),Name="اسم ثانٍ غير مصروف",Payments=[],Amount=2000};
        A.SalaryTrustEntry[] trustItems=[recovered,unpaid];
        var report=A.SalaryTrustReports.Sheet(new(2,trustItems,true),trustItems,"اختبار","الكل","الكل","");
        using(var workbook=new XLWorkbook(new MemoryStream(A.SalaryTrustReports.Excel(report,trustItems,true)))){
            var sheet=workbook.Worksheet(1);
            check(sheet.Cell("F4").GetDouble()==1000 && sheet.Cell("G4").GetDouble()==300 &&
                sheet.Cell("H4").GetDouble()==700 && sheet.Cell("H5").GetDouble()==2000 &&
                sheet.Cell("H6").GetDouble()==2700 && sheet.Cell("H6").Style.NumberFormat.Format=="#,##0",
                "partial and unpaid trust balances and numeric formats in Excel");
            check(sheet.Cell("A2").Style.Fill.BackgroundColor==XLColor.FromHtml("#193C32") &&
                sheet.Cell("A3").Style.Fill.BackgroundColor==XLColor.FromHtml("#E4EEE9") &&
                sheet.Cell("H4").Style.Border.LeftBorderColor==XLColor.FromHtml("#4A6259"),
                "trust workbook uses current title, header and border colors");
        }
        var rest=payment with {Id=Guid.NewGuid().ToString(),Amount=700};
        reopened.EditTrust(reopened.Snapshot(),recovered with {Payments=[payment,rest]});
        check(A.SalaryTrust.Remaining(A.SalaryTrust.ReadFromBackup(reopened.Snapshot()).Entries.Single(e=>e.Month==11))==0,"second payment settles the balance");
        var revision=reopened.Active;
        try { reopened.EditTrust(reopened.Snapshot(),recovered with {Payments=[payment,rest with {Amount=701}]});throw new Exception("overpayment accepted"); }
        catch(InvalidDataException){check(reopened.Active==revision,"overpayment rejected atomically");}
        var beforeDelete=reopened.Snapshot();
        try{reopened.DeleteTrustEntry(beforeDelete,cash.Id);throw new Exception("paid deletion accepted");}
        catch(InvalidDataException){check(reopened.Active==revision,"paid deletion refused");}
        reopened.CancelTrustPayment(beforeDelete,cash.Id,payment.Id,"تصحيح");
        try{reopened.DeleteTrustEntry(beforeDelete,prior.Id);throw new Exception("stale deletion accepted");}
        catch(IOException){check(A.SalaryTrust.ReadFromBackup(reopened.Snapshot()).Entries.Any(e=>e.Id==prior.Id),"stale deletion leaves current ledger intact");}
        var solo=new Store(Path.Combine(dir,"trust-only-delete"),localSections:true);
        solo.ImportTrust(new(2,[prior],true),null);
        var pending=prior with{Id=Guid.NewGuid().ToString(),Month=9,Amount=450,ImportedStatus="تدقيق",ReviewPending=true};
        var paid=prior with{LegacyPaid=true,ImportedStatus="مصروف"};
        solo.ImportTrust(new(2,[paid,pending],true),solo.Active);
        check(solo.SearchPeople(prior.Name) is [{Payroll:false,Staff:false,Trust:true,TrustMonths:2,OutstandingTrust:0,TrustPaid:2000,TrustForReview:450} review]
            && !review.TrustText.Contains("مصروفة بالكامل"),"trust-only search separates review amounts from settled payments");
        solo.ImportTrust(new(2,[paid],true),solo.Active);
        check(solo.SearchPeople(prior.Name).Single().TrustText=="مصروفة بالكامل"
            && store.SearchPeople("اسم آخر").Single().OutstandingTrust==null,"fully settled and absent salary trusts have distinct search presentations");
        solo.CancelTrustPayment(solo.Snapshot(),prior.Id,null,"اختبار");
        solo.DeleteTrustEntry(solo.Snapshot(),prior.Id);
        check(A.SalaryTrust.ReadFromBackup(new Store(solo.Root).Snapshot()).Entries.Count==0,"can delete the last local trust with no other accounting data");
    }
    public static void PayrollRetention(string dir, Action<bool,string> check)
    {
        var store = new Store(Path.Combine(dir, "payroll-year"));
        var year = Arabic.Months.Select(name => name + " 2025").ToArray();
        const string nextMonth = "كانون الثاني 2026";
        void Import(string month, decimal net, bool includeDeduction)
        {
            store.ApplyExcel(new(month, [new(month,"اسم تجريبي","موظف","قسم تجريبي",net,null,null,null)],
                includeDeduction ? [new(month,"اسم تجريبي","جهة تجريبية",10,"","موظف")] : [], []), store.Active);
        }
        foreach (var month in year.Reverse()) Import(month, 100, true);
        Import(year[4], 125, false);
        var full = store.Snapshot(year);
        check(full.Employees.Count == 12 && full.Employees.Single(e => e.Month == year[4]).Net == 125
            && full.Deductions.Count == 12, "backfill and replace within twelve payroll months");
        Import(nextMonth, 150, true);
        var revision = store.Active;
        try { Import(year[0], 200, false); throw new Exception("Accepted an expired salary month"); }
        catch (InvalidDataException) { check(store.Active == revision, "older payroll rejected atomically"); }
        var recovered = new Store(Path.Combine(dir, "restored-payroll-year"));
        recovered.Import(store.Archive);
        var restored = recovered.Snapshot([.. year, nextMonth]);
        check(restored.Employees.Count == 12 && restored.Employees.Select(e => e.Month).ToHashSet().SetEquals(year.Skip(1).Append(nextMonth))
            && restored.Deductions.Count == 13 && restored.Deductions.Any(e => e.Month == year[0]),
            "thirteenth month evicts only oldest payroll and preserves deductions through backup restore");
    }

    static void CaseReferenceCycle(string dir,Action<bool,string> check)
    {
        const string sep="أيلول 2026", oct="تشرين الأول 2026", name="منتسب تجريبي", agency="جهة تجريبية";
        var store=new Store(Path.Combine(dir,"case-reference"),localSections:true);
        A.Deduction Cut(string month,string person,string entity,string note,decimal? amount=125)
            =>new(month,person,entity,amount,note,"رتبة");
        store.ApplyExcel(new(sep,[],[
            Cut(sep,name,agency,"١٢ / ٢٠٢٥"),Cut(sep,"منتسب آخر",agency,"12/2025"),
            Cut(sep,name,"جهة أخرى","12/2025"),Cut(sep,name,agency,"12/2026"),
            Cut(sep,name,agency,""),Cut(sep,name,agency,"34/2025")],[]),null);
        store.ApplyExcel(new(oct,[],[Cut(oct,name,agency,"⟦حالة الاستقطاع:موقوف⟧ 12/2025",null)],[]),store.Active);
        var before=store.Find(new()).ToArray();
        var selected=before.Single(r=>r.Reference=="١٢ / ٢٠٢٥");
        var original=store.Active!;
        store.UnifyCaseReference(original,selected,"34/2025");
        var restored=new Store(Path.Combine(dir,"case-reference-restored"));
        restored.Import(store.Archive);
        var after=restored.Find(new()).ToArray();
        check(after.Length==before.Length && after.Sum(r=>r.Amount)==before.Sum(r=>r.Amount) &&
            after.Count(r=>r.Name==name && r.Agency==agency && r.Reference=="34/2025")==3 &&
            after.Single(r=>r.Month==oct) is {Status:"موقوف",Reference:"34/2025",Amount:null},
            "case unification spans months, preserves payment and status rows and survives backup restore");
        foreach(var row in before.Where(r=>r.Name!=name || r.Agency!=agency || Arabic.CaseKey(r.Reference)!="12/2025"))
            check(after.Contains(row),"other employee, agency and unrelated or blank case remain unchanged");
        var saved=store.Active!;
        try{store.UnifyCaseReference(original,selected,"99");throw new Exception("Accepted stale case edit");}
        catch(IOException){check(store.Active==saved,"stale case edit preserves saved revision");}
        try{store.UnifyCaseReference(saved,selected,"99");throw new Exception("Accepted missing case");}
        catch(InvalidDataException){check(store.Active==saved,"missing source reference cannot change any rows");}
    }

    static void CheckCsvBatches(string dir,List<A.BankCsvPayment> rows,Action<bool,string> check){
        var csvStore=new Store(Path.Combine(dir,"csv-only"));
        var batch=new BankCsvBatch(Guid.NewGuid(),"دفعة تجريبية","transfers.xlsx","دافع تجريبي",Iban("TEST",9),"بيان تجريبي",rows);
        var original=csvStore.SaveCsvBatch(null,batch.Id,batch);
        var revision=csvStore.Active;
        var conflict=batch with{Rows=[rows[0] with{Bic="RAFBIQBA"}]};
        conflict.Validate();
        try{csvStore.SaveCsvBatch(original,batch.Id,conflict);throw new Exception("bad CSV saved");}
        catch(InvalidDataException){check(csvStore.Active==revision,"legacy CSV remains readable but conflicting new save leaves prior revision intact");}
        var batchCopy=batch with{ Name="اسم آخر",Rows=[rows[0] with{ Amount=123 },..rows.Skip(1)] };
        var revised=csvStore.SaveCsvBatch(original,batch.Id,batchCopy);
        var restored=new Store(Path.Combine(dir,"csv-restored"));
        restored.Import(revised.SourcePath);
        var saved=BankCsvLibrary.Read(restored.Snapshot().SettingsPlists[BankCsvLibrary.Key]).Batches.Single();
        var nextFiles=A.BankCsvWorkbook.Files(saved.Rows,saved.Payer,saved.Account,saved.Information,new DateOnly(2026,12,3));
        check(saved.Name==batchCopy.Name && saved.Rows.SequenceEqual(batchCopy.Rows) && saved.Id==batch.Id &&
            System.Text.Encoding.UTF8.GetString(nextFiles["مصرف تجريبي - TEST.csv"]).Contains("20261203200001|20261203|"),
            "named CSV batch survives backup with edited amounts and a new export day and reference");
        var report=BankCsvLibrary.PaymentReport(saved.Rows,"قسم تجريبي",saved.Name);
        var sums=report.Sheets;
        check(sums.Count==3 && sums[0].Name.EndsWith("RAFB") && sums[0].Total==101 &&
            sums[1].Name.EndsWith("TEST") && sums[1].Rows.Select(r=>(decimal)r[2]!).SequenceEqual([123m,102m]) &&
            sums[1].Total==225 && sums[2].Total==326 && Equals(sums[2].Rows[1][1],2),
            "CSV preview groups edited transfers by bank code, preserving duplicate names and matching batch totals");
        foreach(var (file,bytes) in nextFiles){
            var bankCode=Path.GetFileNameWithoutExtension(file).Split(" - ")[^1];
            var sheet=sums.Single(s=>s.Name.EndsWith(" · "+bankCode,StringComparison.Ordinal));
            var records=System.Text.Encoding.UTF8.GetString(bytes).Split("\r\n").Skip(1).Select(line=>line.Split('|')).ToList();
            check(records.Select(r=>r[7]).SequenceEqual(sheet.Rows.Select(r=>r[1])) &&
                records.Sum(r=>decimal.Parse(r[4],System.Globalization.CultureInfo.InvariantCulture))==sheet.Total,
                "exported CSV names and amounts match the preview for "+bankCode);
        }
        var one=BankCsvLibrary.PaymentReport([saved.Rows[0]],"قسم تجريبي",saved.Name);
        check(one.Sheets.Count==1 && one.Sheets[0].Total==123 && one.Sheets[0].Title.Contains(saved.Name),
            "single bank preview includes its batch name and subtotal");
        var deleted=restored.SaveCsvBatch(restored.Snapshot(),saved.Id,null);
        csvStore.Import(deleted.SourcePath);
        check(BankCsvLibrary.Read(csvStore.Snapshot().SettingsPlists[BankCsvLibrary.Key]).Batches.Count==0,
            "deleting the final CSV batch transfers as an explicit empty library");
    }

    public static void Run(string dir, Action<bool,string> check){
        var startupStore=new Store(Path.Combine(dir,"startup-recovery"));
        var validBackup=Path.Combine(dir,"valid.zip");
        startupStore.Import(validBackup);
        var oldArchive=startupStore.Archive;
        var pointer=Path.Combine(startupStore.Root,"current");
        File.WriteAllText(pointer,"incomplete");
        try{startupStore.RestoreAtStartup(Path.Combine(dir,"damaged.zip"));throw new Exception("accepted damaged recovery");}
        catch(InvalidDataException){check(File.ReadAllText(pointer)=="incomplete" && File.Exists(oldArchive),"failed startup recovery preserves the previous pointer and files");}
        startupStore.RestoreAtStartup(validBackup);
        startupStore.UpgradeIndex();
        check(startupStore.Months().Count>0 && startupStore.Archive!=oldArchive && File.Exists(oldArchive),"valid backup recovers an unreadable pointer and preserves original data");
        var recoveredRevision=startupStore.Active!;
        File.Delete(Path.Combine(recoveredRevision,"archive.sha256"));
        startupStore.UpgradeIndex();
        check(startupStore.Active!=recoveredRevision && startupStore.Months().Count==4 && File.Exists(oldArchive),
            "index upgrade retains all periods and preserves the original recovery archive");
        using(var obsoleteRead=new CancellationTokenSource()){
            obsoleteRead.Cancel();
            try{startupStore.Snapshot(obsoleteRead.Token,"month");throw new Exception("obsolete read completed");}
            catch(OperationCanceledException){check(startupStore.Snapshot().Months.Count>0,"obsolete read stops and a new snapshot still opens");}
        }
        ContractGuaranteeChecks.Run();
        AccountZeroChecks.Run(dir,check);
        {
            var path=Path.Combine(dir,"sample-transfers.xlsx");
            using var workbook=new XLWorkbook();
            var sheet=workbook.Worksheets.Add("القوائم");
            string[] headings=["ت","اسم المستلم","المبلغ المدفوع","المصرف","سوفت كود","رقم الايبان"];
            for(int i=0;i<headings.Length;i++)sheet.Cell(2,i+1).Value=headings[i];
            for(int i=0;i<3;i++){
                int r=i+3;string code=i==1?"RAFB":"TEST";
                sheet.Cell(r,1).Value=i+1;sheet.Cell(r,2).Value="مستفيد تجريبي";sheet.Cell(r,3).Value=100+i;
                sheet.Cell(r,4).Value="مصرف تجريبي / فرع "+i;sheet.Cell(r,5).Value=code+"IQBA";sheet.Cell(r,6).Value=Iban(code,i+1);
            }
            sheet.Cell(7,1).Value="المجموع";sheet.Cell(7,3).Value=303;workbook.SaveAs(path);
            var rows=A.BankCsvWorkbook.Read(path);
            var files=A.BankCsvWorkbook.Files(rows,"دافع تجريبي",Iban("TEST",9),"بيان تجريبي",new DateOnly(2026,12,2));
            var text=System.Text.Encoding.UTF8.GetString(files["مصرف تجريبي - TEST.csv"]);
            check(rows.Count==3 && files.Count==2 && text.Split("\r\n").Length==3 &&
                text.Contains("20261202200003|20261202|دافع تجريبي|") && text.EndsWith("|بيان تجريبي|SLEV"),
                "Excel bank transfers preserve rows, bank grouping, references and remittance text");
            CheckCsvBatches(dir,rows,check);
            sheet.Cell(7,3).Value=302;workbook.Save();
            bool rejected=false;try{A.BankCsvWorkbook.Read(path);}catch(InvalidDataException){rejected=true;}
            check(rejected,"mismatched workbook total prevents a partial bank export");
            sheet.Cell(7,3).Value=303;
            foreach(var (row,col,value,detail) in new[] {
                (3,5,"","خانة السويفت"),(3,5,"BAD","صيغة السويفت"),(3,5,"RAFBIQBA","لا يطابق"),(3,6,"","خانة الآيبان"),
                (3,6,Iban("TEST",1)[..^1],"22"),(3,6,"IQ00"+Iban("TEST",1)[4..],"الآيبان غير صالح"),
                (2,5,"","مفقود")
            }){
                string original=sheet.Cell(row,col).GetString();
                sheet.Cell(row,col).Value=value;workbook.Save();
                string? error=null;try{A.BankCsvWorkbook.Read(path);}catch(InvalidDataException e){error=e.Message;}
                check(error!=null && error.Contains("القوائم") && error.Contains("الصف "+row) && error.Contains(detail),
                      "bank workbook identifies invalid or missing field at row "+row+" column "+col);
                sheet.Cell(row,col).Value=original;
            }

        }
        PayrollRetention(dir,check);
        BookCoverageChecks.Run(check);
        CaseReferenceCycle(dir,check);
        TrustCashCycle(dir,check);
        string[] periods=["أيلول 2026","تشرين الأول 2026","تشرين الثاني 2026"];

        {
            var directory=new Store(Path.Combine(dir,"account-directory"),localSections:true);
            var account=AccountDirectory.Account("جهة تجريبية","الرافدين / فرع الأنبار",Iban("RAFB",31),"","000000000000031");
            directory.SaveDirectoryAccount(null,null,account);
            var original=directory.Snapshot();
            check(original.Accounts.Single()==account && original.Months.Count==0,"create beneficiary directory before importing a payroll month");
            var known=account with{Swift="RAFBIQBA031"};
            var otherIban=Iban("RAFB",32);
            check(AccountDirectory.RecognizeBranch(otherIban,[known])==(known.Branch,known.Swift) &&
                AccountDirectory.RecognizeBranch(otherIban,[known, known with{Swift="RAFBIQBA032"}])==null &&
                AccountDirectory.RecognizeBranch(otherIban,[known, known with{Branch="فرع مختلف"}])==null &&
                AccountDirectory.RecognizeBranch(Iban("RDBA",32),[known])==null &&
                AccountDirectory.RecognizeBranch(otherIban,[known with{Swift="RDBAIQBA031"}])==null &&
                AccountDirectory.RecognizeBranch(otherIban[..^1],[known])==null,
                "recognize a known bank and branch only from a valid IBAN with consistent directory records");
            var entry=new A.TransferEntry("deduction|تجريبي","تشرين الثاني 2026","تجريبي",10,1,0,account,A.TransferGroup.Anbar,null,false);
            var housing=entry with {Id="deduction|صندوق الإسكان/فرع تجريبي",Title="صندوق الإسكان/فرع تجريبي"};
            var otherBranch=housing with {Id="deduction|فرع آخر",Title="فرع آخر"};
            string? Reference()=>account.LocalAccount;
            check(A.IndividualLetterLinks.Resolve(original,"housing",[housing],Reference)==housing,
                "individual letter resolves actual monthly source by unique reference account");
            check(A.IndividualLetterLinks.Resolve(original,"housing",[housing,otherBranch],Reference)==null &&
                A.IndividualLetterLinks.Resolve(original,"housing",[housing],()=>"000000000000099")==null,
                "ambiguous account or similar title never selects a beneficiary");
            foreach(var candidates in new[]{new[]{housing with{Account=null}},new[]{housing,housing with{Id="deduction|تكرار"}}}){
                var before=directory.Active;
                try{directory.LinkIndividual(original,"housing",candidates[0],candidates);throw new Exception("accepted an unusable link");}
                catch(InvalidDataException){check(directory.Active==before,"unresolvable manual choice leaves saved links intact");}
            }
            var savedRevision=directory.LinkIndividual(original,"housing",entry,[entry,otherBranch]);
            var linked=directory.Snapshot();
            var linkedSnapshot=new Store(Path.Combine(dir,"account-directory"),localSections:true).Snapshot();
            check(Path.GetDirectoryName(linkedSnapshot.SourcePath)==savedRevision &&
                A.IndividualLetterLinks.Resolve(linkedSnapshot,"housing",[otherBranch,entry])?.Id==entry.Id,
                "manual choice rereads the selected housing entry from its committed revision");
            check(A.IndividualLetterLinks.Resolve(linked,"housing",[otherBranch],Reference)==null,
                "missing saved beneficiary cannot silently switch to another source sharing its account");
            var updated=account with{Entity="اسم محدث",Iban=Iban("RAFB",32),LocalAccount="000000000000032"};
            directory.SaveDirectoryAccount(linked,account,updated);
            var after=directory.Snapshot();
            check(after.Accounts.Single()==updated &&
                A.TransferPreparation.SettingDictionary(after,"transferPayrollAccountLinks")["deduction|"+A.PayrollAnalysis.Normalize(account.Entity)]==A.PayrollAnalysis.Normalize(updated.Entity) &&
                A.IndividualLetterLinks.Resolve(after,"housing",[entry with{Account=updated}])!=null,"renaming a directory entry updates beneficiary and individual-letter references atomically");
            try{directory.SaveDirectoryAccount(after,null,updated);throw new Exception("duplicate directory entry accepted");}catch(InvalidDataException){}
            check(directory.Snapshot().Accounts.SequenceEqual(after.Accounts),"duplicate beneficiary leaves the archive intact");
            var lookup=File.ReadAllBytes(Path.Combine(directory.Active!,"lookup.db"));
            directory.SaveWorkPreferences(directory.Active!,new(){{"appNumerals","latin"}});
            directory.SaveDirectoryAccount(after,null,known with{Entity="جهة ثانية تجريبية"});
            var directoryAfterAdd=new Store(directory.Root);
            check(directoryAfterAdd.Snapshot().Accounts.Count==2 && directoryAfterAdd.ReadWorkPreferences()["appNumerals"]=="latin" &&
                lookup.SequenceEqual(File.ReadAllBytes(Path.Combine(directoryAfterAdd.Active!,"lookup.db"))),
                "adding a beneficiary preserves the complete search index and pending preferences");
            var restoredAccounts=new Store(Path.Combine(dir,"account-add-restore"));
            restoredAccounts.Import(directory.Archive);
            check(restoredAccounts.Snapshot().Accounts.SequenceEqual(directoryAfterAdd.Snapshot().Accounts),
                "fast directory addition survives a verified backup restore");
            try{directory.SaveDirectoryAccount(after,null,known with{Entity="إضافة قديمة"});throw new Exception("stale add accepted");}
            catch(Exception e) when(e is IOException or InvalidOperationException){
                check(directoryAfterAdd.Snapshot().Accounts.Count==2,"stale account additions cannot overwrite another save");
            }
            using var excel=new XLWorkbook(new MemoryStream(AccountDirectory.Excel(after.Accounts,A.ReportSheet.DefaultHeader)));
            check(excel.Worksheet(1).Cell("D4").GetString()==updated.Iban && excel.Worksheet(1).Cell("F4").DataType==XLDataType.Text &&
                excel.Worksheet(1).Cell("F4").GetString()==updated.LocalAccount,"XLSX preserves IBAN and leading zeros in local accounts");
        }
        {
            string folder=Path.Combine(dir,"monthly-letter-link"), linkMonth=periods[^1];
            var store=new Store(folder);
            var account=AccountDirectory.Account("صندوق الإسكان/فرع تجريبي","الرافدين / فرع الأنبار",Iban("RAFB",31),"","000000000000031");
            store.SaveDirectoryAccount(null,null,account);
            store.ApplyExcel(new(linkMonth,[],[new(linkMonth,"اسم تجريبي",account.Entity,125000,"","موظف")],[]),store.Active);
            var source=store.Snapshot(linkMonth);
            var entries=A.TransferPreparation.Prepare(source,linkMonth).Entries;
            var housing=entries.Single(e=>e.Title==account.Entity);
            store.LinkIndividual(source,"housing",housing,entries);
            var fresh=new Store(folder).Snapshot(linkMonth);
            var refreshed=A.TransferPreparation.Prepare(fresh,linkMonth).Entries;
            var resolved=A.IndividualLetterLinks.Resolve(fresh,"housing",refreshed);
            check(resolved==refreshed.Single(e=>e.Id==housing.Id) && resolved.Title==account.Entity && resolved.Amount==125000,
                "monthly housing transfer resolves its saved book after reopening and rebuilding from payroll data");
            var unused=AccountDirectory.Account("جهة تجريبية بلا مبلغ","الرافدين / فرع آخر",Iban("RAFB",76),"RAFBIQBA222","");
            var linkKey=A.TransferPreparation.AccountLinkKey(housing);
            var wrongAccount=A.PayrollAnalysis.Normalize(unused.Entity);
            store.SaveAccounts(fresh,"جهة دافعة تجريبية",Iban("RAFB",77),[account,unused],new Dictionary<string,string>{{linkKey,wrongAccount}});
            var mislinked=store.Snapshot(linkMonth);
            var routed=A.TransferPreparation.Prepare(mislinked,linkMonth).Entries.Single(e=>e.Id==housing.Id);
            check(routed.Account==unused && routed.Amount==125000 && routed.Group==A.TransferGroup.Rafidain,
                "explicit mapping changes the recipient but never the source amount");
            store.UnlinkTransferAccount(mislinked,routed,wrongAccount);
            var corrected=new Store(folder).Snapshot(linkMonth);
            var rerouted=A.TransferPreparation.Prepare(corrected,linkMonth).Entries;
            check(corrected.Accounts.Contains(unused) && rerouted.Single(e=>e.Id==housing.Id).Account==account &&
                !rerouted.Any(e=>e.Title==unused.Entity) && A.IndividualLetterLinks.Resolve(corrected,"housing",rerouted)?.Amount==125000,
                "unlink keeps the unused account in the directory and restores the original Anbar book");

        }
        var bank="مصرف الرشيد / فرع تجريبي";var other="مديرية تنفيذ تجريبية";
        string[] names=["أول مثال","ثاني مثال","ثالث مثال"];string[] ranks=["عقود","عقد","ر.ع"];
        string[] bankCodes=["RDBA","RDBA","RAFB"];string[] bics=["RDBAIQBA111","RDBAIQBA222","RAFBIQBA111"];
        string xlsx=Path.Combine(dir,"monthly.xlsx");
        using(var w=new XLWorkbook()){
            var p=w.AddWorksheet("الرواتب");string[] heads=["الاسم","الرتبة","محل العمل","صافي الراتب","IBAN","الرفرنس","توطين المصرف","طريقة الدفع","الاسمي","توقيفات تقاعدية","مجموع استقطاعات المصارف","صندوق الشهداء","الرعاية الصحية","نشاط رياضي","الضريبة","حماية الاجتماعية","عراق الجوال","مبلغ الاستقطاع 2","اسم الاستقطاع 2","تضمين","رسم طابع"];
            for(int c=0;c<heads.Length;c++)p.Cell(1,c+1).Value=heads[c];
            for(int i=0;i<3;i++){
                string[] values=[names[i],ranks[i],"قسم تجريبي","5000",Iban(bankCodes[i],i+1),bics[i],i==2?"مصرف الرافدين":bank,"بطاقة",i==0?"178723001":"10000",i==0?"50":"0",i==0?"300":"100","0","0","0","0","0","0","15","بند ثانٍ","9","11"];
                for(int c=0;c<values.Length;c++)p.Cell(i+2,c+1).Value=values[c];
            }
            var d=w.AddWorksheet("الاستقطاعات");string[] cols=["الرتبة","الاسم","الفرع","المبلغ","الملاحظات"];
            for(int c=0;c<cols.Length;c++)d.Cell(1,c+1).Value=cols[c];
            for(int i=0;i<5;i++){int person=i==1?0:i==0?0:Math.Min(i-1,2);
                string[] row=[ranks[person],names[person],i==1?other:bank,i==4?"0":i==0?"200":"100","٠٠١ / ٢٠٢٥ في ١٢/٣"];
                for(int c=0;c<row.Length;c++)d.Cell(i+2,c+1).Value=row[c];
            }
            w.SaveAs(xlsx);
        }
        ImportWorkbook Inspect(string path){using var input=File.OpenRead(path);return ImportWorkbook.Inspect(input);}
        check(Inspect(xlsx).Kind==(ImportData.Salaries|ImportData.Deductions),"identify payroll and deductions together by worksheet columns");
        check(Arabic.Period("رواتب ايلول",2026)==202609 && Arabic.Period("رواتب (أيلول_٢٠٢٥)",2026)==202509 &&
            Arabic.Period("رواتب تشرين الثاني",2027)==202711 && Arabic.Period("رواتب نسخة 2",2026)==0 &&
            Arabic.Period("أيلول تشرين الأول",2026)==0,"recognize the filename month and use the current year only when missing");
        var selective=new Store(Path.Combine(dir,"selective"),localSections:true);
        const string selectedPeriod="أيلول 2026";
        selective.ApplyExcel(new(selectedPeriod,[new(selectedPeriod,"راتب سابق","","",19,null,null,null)],
            [new(selectedPeriod,"استقطاع سابق","جهة سابقة",7,"","")],[]),selective.Active);
        var salaries=selective.PreviewExcel(xlsx,selectedPeriod,ImportData.Salaries);
        selective.ApplyExcel(salaries,selective.Active);
        var afterSalaries=selective.Snapshot(selectedPeriod);
        check(salaries.Deductions.Count==0 && afterSalaries.Employees.Count==3 && afterSalaries.Deductions.Single().Amount==7,
            "salary-only import from a mixed workbook preserves stored deductions");
        var cuts=selective.PreviewExcel(xlsx,selectedPeriod,ImportData.Deductions);
        selective.ApplyExcel(cuts,selective.Active);
        var afterCuts=selective.Snapshot(selectedPeriod);
        check(cuts.Employees.Count==0 && afterCuts.Deductions.Count==4 && afterCuts.Employees.Select(e=>e.Net).SequenceEqual(afterSalaries.Employees.Select(e=>e.Net)),
            "deductions-only import preserves the saved payroll");
        using(var invalid=new XLWorkbook(xlsx)){
            invalid.Worksheet("الرواتب").Cell(2,4).Value="قيمة غير رقمية";
            var path=Path.Combine(dir,"mixed-invalid.xlsx");
            invalid.SaveAs(path);
            var previous=selective.Active;
            try{selective.PreviewExcel(path,selectedPeriod);throw new Exception("accepted invalid salary");}
            catch(InvalidDataException error){
                check(error.Message.Contains("الرواتب") && error.Message.Contains("الصف 2") && error.Message.Contains("صافي الراتب") &&
                    selective.Active==previous,"invalid selected worksheet reports the sheet, row and reason before saving");
            }
            check(selective.PreviewExcel(path,selectedPeriod,ImportData.Deductions).Deductions.Count==4,
                "an invalid salary row does not block a deductions-only import");
        }
        using(var single=new XLWorkbook(xlsx)){
            single.Worksheet("الرواتب").Delete();
            string path=Path.Combine(dir,"arbitrary.xlsx");single.SaveAs(path);
            check(Inspect(path).Kind==ImportData.Deductions,"identify deductions without relying on the filename");
        }
        using(var salaryBook=new XLWorkbook(xlsx)){
            salaryBook.Worksheet("الاستقطاعات").Delete();
            string path=Path.Combine(dir,"salary-only.xlsx");salaryBook.SaveAs(path);
            check(Inspect(path).Kind==ImportData.Salaries,"salary columns take precedence over embedded deduction columns");
        }
        using(var staffBook=new XLWorkbook()){
            var tab=staffBook.AddWorksheet("ورقة 1");
            tab.Cell(1,1).Value="عنوان تجريبي";tab.Cell(3,1).Value="الاسم الكامل";tab.Cell(3,2).Value="الرقم الإحصائي";
            tab.Cell(4,1).Value="منتسب تجريبي";tab.Cell(4,2).Value="00021";
            string path=Path.Combine(dir,"roster.xlsx");staffBook.SaveAs(path);
            var staffPreview=Inspect(path);
            check(staffPreview.Kind==ImportData.Staff&&staffPreview.Members.Single().Stat=="00021","recognize roster and preserve text identifiers");
            var trust=staffBook.AddWorksheet("ورقة 2");string[] headers=["الاسم","المبلغ","الشهر","السنة","حالة الصرف"];
            for(int i=0;i<headers.Length;i++)trust.Cell(1,i+1).Value=headers[i];
            staffBook.SaveAs(path);
            try{Inspect(path);throw new Exception("unsafe mixed replacement");}catch(InvalidDataException){check(true,"reject mixed independent replacements");}
            tab.Delete();staffBook.SaveAs(path);
            check(Inspect(path).Kind==ImportData.Trust,"recognize trusts before requesting a payroll month");
        }
        var s=new Store(Path.Combine(dir,"work"),localSections:true);foreach(var m in periods){var preview=s.PreviewExcel(xlsx,m);check(preview.Employees.Count==3&&preview.Deductions.Count==4,"mixed Excel with zero-value rows skipped "+m);s.ApplyExcel(preview,s.Active);}
        string month=periods[^1];var snapshot=s.Snapshot(periods);
        check(snapshot.Employees.Count==9&&snapshot.Deductions.Count==12,"third payroll preserves all salaries and deductions");
        var employee=snapshot.Employees[0];var items=JsonSerializer.Deserialize<Dictionary<string,decimal>>(employee.Items!)!;
        check(items["بند ثانٍ"]==15&&items["تضمين"]==9&&items["رسم طابع"]==11,"paired and named deduction columns retain actual values");
        using(var zip=ZipFile.OpenRead(s.Archive)){using var schemas=JsonDocument.Parse(zip.GetEntry("payroll-headers.json")!.Open());check(schemas.RootElement.GetArrayLength()==1,"one shared header for all payroll months");}
        var payer=Iban("RAFB",42);s.SaveAccounts(snapshot,"جهة دافعة تجريبية",payer,[new(bank,Iban("RDBA",31),bank,"RDBAIQBA111",null),new(other,Iban("RAFB",32),"مصرف الرافدين / فرع تجريبي","RAFBIQBA111",null)]);
        var snap=s.Snapshot(month);
        var guarantors=snap.Employees.Select(e=>new A.Deduction(month,e.Name,"تضمين",9,"",e.Rank)).ToArray();
        var treasury=snap with{Deductions=[..snap.Deductions,..guarantors,
            new(month,"موقوف","تضمين",null,"⟦حالة الاستقطاع:موقوف⟧","عقود")]};
        var baseline=A.BankStatementCalculator.Calculate(snap,month);
        var reconciled=A.BankStatementCalculator.Calculate(treasury,month);
        check(reconciled.ExecutionMatched && reconciled.BankDeductions==baseline.BankDeductions &&
            reconciled.Treasury.Total==27 && reconciled.Treasury.Rows.Count==3 && reconciled.BankTotal==baseline.BankTotal+27 &&
            reconciled.BankExecution==baseline.ExecutionDeductions && WorkReports.FundingData(treasury,month).Rows.Sum(r=>r.Amount)==reconciled.BankTotal,
            "treasury deductions reconcile to payroll and enter bank and funding totals once");
        var bankSheet=A.MonthlyBankReport.Sheet(treasury,reconciled);
        check(bankSheet.Rows.Count(r=>r[1]=="التضمين")==1 && bankSheet.Amounts!.Last()==reconciled.BankTotal,
            "bank report shows separate guarantee and reconciled total");
        var mismatch=treasury with{Deductions=[..snap.Deductions,guarantors[0] with{Amount=8},guarantors[1] with{Amount=10},guarantors[2]]};
        var bad=A.BankStatementCalculator.Calculate(mismatch,month);
        check(!bad.ExecutionMatched && bad.Treasury.Error!=null && bad.Treasury.Total==0 &&
            A.TransferPreparation.Prepare(mismatch,month).SourceWarnings.Contains(bad.Treasury.Error),
            "matching totals with different individual guarantees cannot clear review");
        var unrelated=treasury with{Deductions=[..treasury.Deductions,new(month,"مثال","تضمين آخر",7,"","عقود")]};
        var remaining=A.BankStatementCalculator.Calculate(unrelated,month);
        check(!remaining.ExecutionMatched && remaining.ExecutionDifference==-7 && remaining.Treasury.Total==27,
            "non-treasury imbalance remains visible for similar agency names");
        var missing=treasury with{Deductions=[..snap.Deductions,guarantors[0] with{Amount=null},..guarantors.Skip(1)]};
        check(A.BankStatementCalculator.Calculate(missing,month).Treasury.Error!=null,"missing guarantee deduction blocks issue");
        var included=treasury with{Deductions=treasury.Deductions.Select((d,i)=>i==0?d with{Amount=d.Amount-9}:d).ToArray()};
        var duplicateBank=A.BankStatementCalculator.Calculate(included,month);
        check(duplicateBank.Treasury.Error!=null && duplicateBank.Treasury.Total==0 && !duplicateBank.ExecutionMatched,
            "a bank amount already including a guarantee is not counted twice");
        check(new[]{"ر.ع","ر . ع","ر ع","ع.م","ن.ع","ش١.م","عقد"}.All(rank=>A.RankOrder.IsDeferredContract(rank)==false)
            && A.RankOrder.IsDeferredContract("عقود")==true && A.RankOrder.IsDeferredContract("رتبة للمراجعة")==null,
            "contract classification matches the iPhone rank abbreviations and flags unknown ranks");
        var batch=Store.PrepareBatch(snap,month);
        check(batch.Parts.SelectMany(p=>p.Current).Any(r=>r.Rank=="ر.ع") && !batch.Parts.SelectMany(p=>p.Deferred).Any(r=>r.Rank=="ر.ع"),"abbreviated rank stays in current deductions");
        var impacts=ContractLetterImpact.For(batch);
        check(impacts.Sum(i=>i.Deferred)==batch.Held && impacts.All(i=>i.Current+i.Deferred==i.Before),
            "all affected letters reconcile deferred shares including the guarantee");
        var seed=batch.Parts.First(p=>p.Entity.PayrollRecipient==null && p.Deferred.Length!=0);
        SplitPart LetterPart(string title,string category,decimal current,decimal deferred){
            var entity=seed.Entity with{Category=category,Group=seed.Entity.Group with{Title=title,Total=current+deferred}};
            var row=seed.Deferred[0];
            return new(entity,current==0?[]:[row with{Amount=current}],deferred==0?[]:[row with{Amount=deferred}]);
        }
        var mixedLetters=ContractLetterImpact.For(batch with{Parts=[
            LetterPart("جهة أولى","rafidain",70,30),LetterPart("جهة ثانية","rafidain",50,0),
            LetterPart("جهة ثالثة","anbar",25,5),LetterPart("جهة رابعة","anbar",80,0)]});
        var combined=mixedLetters.Single(i=>i.Recipients.Any(e=>e.Group==A.TransferGroup.Rafidain));
        var individual=mixedLetters.Single(i=>i.Recipients.Any(e=>e.Group==A.TransferGroup.Anbar));
        check(combined.Before==150 && combined.Current==120 && combined.Deferred==30 && combined.Recipients.Count==1 &&
            individual.Before==30 && individual.Current==25 && individual.Deferred==5 && mixedLetters.Count==3,
            "grouped bank letter includes unaffected recipients while individual Anbar letters stay separate");
        check(batch.Guarantee==21446761m+50&&batch.Held==batch.Guarantee+300,"ceiling of total nominal share, guarantee plus two deferred agencies");
        check(batch.Plan(false).Entries.Sum(x=>x.Amount)==200&&batch.Plan(true).Entries.Sum(x=>x.Amount)==300,"rank عقد remains current, عقود deferred");
        s.UpdateBatch(snap,month,batch);snap=s.Snapshot(month);
        var saved=Store.ActiveBatch(snap,month)!;check(saved.Id==batch.Id&&saved.Held==batch.Held,"frozen split survives plist + LZFSE + archive replacement");
        var day=new DateOnly(2026,11,20);var inclusive=A.TransferPreparation.Prepare(snap,month);
        var refs=new HashSet<string>();foreach(var plan in new[]{inclusive,saved.Plan(false),saved.Plan(true)}){
            var file=A.GroupLetterPreparation.Prepare(plan,A.TransferGroup.OtherBanks,day);var rows=System.Text.Encoding.UTF8.GetString(file.Csv).Split("\r\n").Skip(1).Select(r=>r.Split('|')).ToArray();
            check(rows.All(r=>refs.Add(r[0]))&&rows.Sum(r=>long.Parse(r[4]))==file.Total,"phase reference and letter equal CSV "+plan.ReferenceScope);
        }
        {
            var splitStore=new Store(Path.Combine(dir,"split-refresh"),true);
            splitStore.Import(s.Archive);
            var cutRows=snap.Deductions.Where(d=>d.Month==month).ToArray();
            var salaryRows=snap.Employees.Where(d=>d.Month==month).ToArray();
            const string exported="current|group|otherBanks";
            splitStore.UpdateBatch(splitStore.Snapshot(month),month,prepared:exported,date:DateTime.UtcNow);
            splitStore.ApplyExcel(new(month,[],cutRows.Skip(1).ToArray(),[]),splitStore.Active);
            var blocked=splitStore.Snapshot(month);
            check(Store.ActiveBatch(blocked,month)!.Id==saved.Id && splitStore.SplitNotice!=null &&
                blocked.Months.Single(m=>m.Name==month).ImportedAt!=saved.ImportedAt,"unmatched first file locks old split for retry");
            splitStore.ApplyImportBatch(splitStore.Active,[
                tmp=>tmp.ApplyExcel(new(month,salaryRows,[],[]),tmp.Active),
                tmp=>tmp.ApplyExcel(new(month,[],cutRows,[]),tmp.Active)]);
            var rebuilt=splitStore.Snapshot(month);
            var active=Store.ActiveBatch(rebuilt,month)!;
            check(active.Id!=saved.Id && active.Held==saved.Held && Store.PreparedDate(rebuilt,month,exported)==null &&
                Store.CancelledContracts(rebuilt).Single(r=>r.Id==saved.Id).Prepared==1,"one rebuilt split after both files preserves previous preparation in archive");
        }
        var expenseStatement=WorkReports.Expenses(snap,month);
        var expenses=expenseStatement.Sheets.Single();
        check(expenses.Name=="المصروفات" && expenses.Total==WorkReports.FundingData(snap,month).BankTotal &&
            expenses.Rows.Sum(r=>(decimal)r[2]!)==expenses.Total,"single expense sheet itemizes the bank total");
        FundingSnapshot Example(string period,params (string Title,decimal Amount)[] amounts)=>new(period,
            amounts.Select((r,i)=>new FundingRow(i,r.Title,r.Amount)).ToList(),amounts.Sum(r=>r.Amount),0,true,0,0,0,false);
        var priorExpenses=Example("تشرين الأول 2026",("الرعاية الصحية",4000000),("الإجازات المتراكمة",1200000),("جهة تنفيذ: جهة تجريبية ب",80000),("بند ثابت",10));
        var currentExpenses=Example("تشرين الثاني 2026",("الرعاية الصحية",4500000),("الإجازات المتراكمة",850000),("جهة تنفيذ: جهة تجريبية أ",180000),("بند ثابت",10));
        var variance=priorExpenses.Compare(currentExpenses,"ترويسة تجريبية",false);
        var comparison=variance.Sheets.Single();
        check(comparison.Rows.Select(r=>r[4]).SequenceEqual(new[]{"زيادة","انخفاض","ظهرت","توقفت",""}) &&
            comparison.Rows.Select(r=>(decimal)r[3]!).SequenceEqual(new decimal[]{500000,-350000,180000,-80000,250000}),"ordered expense variances and net change");
        check(priorExpenses.Compare(currentExpenses,"",true).Sheets.Single().Rows[^2][4] as string=="ثابت" &&
            priorExpenses.Compare(priorExpenses,"",false).Sheets.Single().Rows.Count==1,"unchanged expense toggle and zero difference");
        var incomplete=priorExpenses.Compare(currentExpenses with {MissingNet=1},"",false).Sheets.Single();
        check(incomplete.Title.Contains(currentExpenses.Month) && incomplete.Rows.Take(4).All(r=>Equals(r[4],"للمراجعة")) &&
            Equals(incomplete.Rows[^1][4],"حسب المتوفر"),"incomplete month cannot label an expense as stopped");
        var varianceFile=Path.Combine(dir,"expense-variance.xlsx");
        variance.Excel(varianceFile);
        using(var book=new XLWorkbook(varianceFile)){
            var tab=book.Worksheets.Single();
            check(tab.Cell(4,2).GetValue<decimal>()==4000000 && tab.Cell(5,4).GetValue<decimal>()==-350000 &&
                tab.Cell(8,4).GetValue<decimal>()==250000 && tab.Cell(6,2).GetString()=="—","comparison workbook preserves amounts, absences and total");
        }
        File.WriteAllText(Path.Combine(dir,"expense-variance.html"),variance.Html());
        var expenseFile=Path.Combine(dir,"expenses.xlsx");
        expenseStatement.Excel(expenseFile);
        using(var workbook=new XLWorkbook(expenseFile)){
            var sheet=workbook.Worksheets.Single();
            check(sheet.Name==expenses.Name && expenses.Rows.Select((row,i)=>sheet.Cell(i+4,2).GetString()==(string)row[1]! &&
                sheet.Cell(i+4,3).GetValue<decimal>()==(decimal)row[2]!).All(matches=>matches),"expenses workbook matches all preview rows");
        }
        File.WriteAllText(Path.Combine(dir,"expenses.html"),expenseStatement.Html());
        var commandReport=WorkReports.Command(snap,month);
        check(commandReport.Sheets[0].Rows.Count==3,"three command deductions from same period");
        var commandHtml=commandReport.Html();
        check(commandReport.Landscape && commandHtml.Contains("<table class='execution'>") && commandHtml.Contains("<td colspan='4'>"),"compact landscape command report keeps the family rate across four categories");
        var duplicate=JsonSerializer.SerializeToUtf8Bytes(new{headers=new[]{"صندوق الشهداء","صندوق الشهداء","نشاط رياضي","رعاية صحية"},values=new[]{"10","20","0","0"}});
        try{WorkReports.Command(snap with{Employees=[snap.Employees[0] with{RawColumns=duplicate}]},month);throw new Exception("conflicting command columns");}catch(InvalidDataException){check(true,"command report rejects conflicting duplicate payroll columns");}
        var refund=new RefundBatch(Guid.NewGuid().ToString().ToUpperInvariant(),"جهة تجريبية",day,"جهة دافعة تجريبية",payer,snap.Employees.Select((e,i)=>RefundBatch.Employee(e) with{Amount=1000+i}).ToList());
        s.SaveRefund(refund,s.Active);snap=s.Snapshot(month);var returned=s.Refunds().Single();var groups=returned.Groups();
        check(groups.Count==2&&groups.Sum(g=>g.Total)==3003&&groups.Single(g=>g.Code=="RAFB").Bic=="RAFBIQB1098","refund archive preserves names, individual amounts and letter BIC");
        var csv=System.Text.Encoding.UTF8.GetString(returned.Csv(groups.Single(g=>g.Code=="RDBA"),returned.Date));check(csv.Contains(bics[0])&&csv.Contains(bics[1])&&csv.Contains("اعادة مبالغ تنفيذ"),"per-person payroll BIC remains in bank CSV");
        var refundMovement=new A.BankMovement(Guid.NewGuid(),day,"مبلغ مسترجع",200,A.MovementDirection.Credit,IsRefund:true,Matched:true);
        var movements=new[]{new A.BankMovement(Guid.NewGuid(),day,"تمويل",1000,A.MovementDirection.Credit,IsFunding:true,Matched:true),refundMovement,new(Guid.NewGuid(),day,"صرف",1000,A.MovementDirection.Debit,Matched:true),new(Guid.NewGuid(),day,"صرف مبلغ مسترجع",200,A.MovementDirection.Debit,RefundOf:refundMovement.Id,Matched:true)};
        var period=new A.BankPeriod(Guid.NewGuid(),month,day,day.AddDays(10),0,"أول تجريبي","ثانٍ تجريبي",null,null,movements);
        var approved=A.BankReconciliation.Confirm(period,new DateTime(2026,11,30,21,5,0,DateTimeKind.Utc));s.SaveBank(snap,[approved]);snap=s.Snapshot(month);
        var reopened=A.BankReconciliation.ReadFromBackup(snap).Single();var totals=A.BankReconciliation.Calculate(reopened);check(reopened.IsConfirmed&&totals.Balance==0&&totals.OutstandingRefunds.Count==0,"approved reconciliation with linked refund survives Windows edit");
        var january=new DateTimeOffset(2026,12,31,21,5,0,TimeSpan.Zero);
        check(A.BankReconciliation.SignatureDay(reopened,january)==new DateOnly(2026,12,1) &&
            A.BankReconciliation.SignatureDay(A.BankReconciliation.Unconfirm(reopened),january)==new DateOnly(2027,1,1),
            "restored reconciliation keeps Baghdad approval month until reopened");
        try{s.SaveBank(snap,[reopened with{OpeningBalance=1}]);throw new Exception("modified locked ledger");}catch(InvalidDataException){check(true,"approved period rejects editing");}
        MonthlyCycleTests.Run(dir,s,returned,period,check);
        string exchange=Path.Combine(dir,"exchange");Directory.CreateDirectory(exchange);
        File.Copy(s.Archive,Path.Combine(exchange,"windows-exchange.zip"),true);
        CheckExport(dir,Path.Combine(exchange,"windows-exchange.zip"),check);
        using(var zip=ZipFile.OpenRead(s.Archive)){
            using var line=new StreamReader(zip.GetEntry("refunds.jsonl")!.Open());using var doc=JsonDocument.Parse(line.ReadLine()!);
            File.WriteAllBytes(Path.Combine(exchange,"refund.json"),doc.RootElement.GetProperty("contents").GetBytesFromBase64());
        }
        foreach(var group in groups)File.WriteAllBytes(Path.Combine(exchange,group.Code+".csv"),returned.Csv(group,returned.Date));
        var rev=s.Active;s.UpdateBatch(snap,month,prepared:"current|group|otherBanks",date:day.ToDateTime(TimeOnly.MinValue));snap=s.Snapshot(month);s.UpdateBatch(snap,month);
        check(Store.ActiveBatch(s.Snapshot(),month)==null&&A.TransferPreparation.Prepare(s.Snapshot(month),month).Entries.Sum(e=>e.Amount)==500,"cancel a prepared split restores full amounts");
        try{s.SaveRefund(returned,rev,true);throw new Exception("stale writer");}catch(IOException){check(true,"concurrent stale changes blocked");}
        var cancelled=s.Active;
        try{s.Import(Path.Combine(exchange,"windows-exchange.zip"));throw new Exception("rolled back a prepared batch");}catch(InvalidDataException){check(s.Active==cancelled,"restore cannot erase a prepared or cancelled payment");}
        try{s.RestoreAtStartup(Path.Combine(exchange,"windows-exchange.zip"));throw new Exception("emergency restore bypassed contract history");}
        catch(InvalidDataException ex){check(s.Active==cancelled && ex.Message.Contains("عقود",StringComparison.Ordinal),"emergency recovery still protects readable contract evidence");}
        var firstSize=new FileInfo(s.Archive).Length;for(int i=0;i<2;i++)s.ApplyExcel(s.PreviewExcel(xlsx,month),s.Active);
        check(Math.Abs(new FileInfo(s.Archive).Length-firstSize)<400&&s.Refunds().Count==1,"reimport does not inflate archive or discard saved refund");
        check(s.SearchPeople("ثاني").Where(h=>h.Name==names[1]).ToArray() is [{Payroll:true,Deductions:true}],"one name across payroll and deductions");
        s.SaveRefund(returned with{People=returned.People.Select(p=>p with{Amount=p.Amount+10}).ToList()},s.Active);
        check(s.Refunds().Single().People.Sum(p=>p.Amount)==3033,"saved refund can be edited without duplication");
        var style=new A.GroupLetterSettings("ترويسة","", "توقيع تجريبي","","","",null,null,10,null);
        var edited=s.Refunds().Single().WithLetter(false,style);
        s.SaveRefund(edited,s.Active);
        check(s.Refunds().Single().LetterStyle(false,style with{First=""}).First==style.First,"edited refund letter signature survives archive");
        s.ApproveContract(s.Snapshot(month),month,12345);
        check(A.BankStatementCalculator.Calculate(s.Snapshot(month),month).ContractContribution==12345,"approved contract amount survives archive");
        var bankSource=s.Snapshot(month);
        var monthly=A.BankStatementCalculator.Calculate(bankSource,month);
        var pendingContract = monthly with { ContractCount = 2, ContractNominal = 1000, ContractRetirement = 20, MissingContractNominal = 1, ManualContractOverride = null };
        var approvedContract = pendingContract with { ManualContractOverride = new A.ContractOverride(0, 1000, 20, 2, 1) };
        var changedContract = approvedContract with { ContractRetirement = 21 };
        check(pendingContract.UnreviewedContractNominal == 1 && A.IndividualLetterPreparation.PayrollFigures("contracts", pendingContract, true).Notices.Count == 1,
            "a one-letter exception keeps the monthly guarantee pending");
        check(approvedContract.UnreviewedContractNominal == 0 && approvedContract.MissingContractNominal == 1 && approvedContract.ContractContribution == 0 &&
            A.IndividualLetterPreparation.PayrollFigures("contracts", approvedContract).Notices.Count == 0,
            "a matching guarantee approval, including zero, hides review notices while retaining the underlying count");
        check(changedContract.ContractOverrideStale && changedContract.UnreviewedContractNominal == 1 && changedContract.ApprovedContractTotal is null,
            "a changed payroll basis reopens guarantee review");
        var monthlySheet=A.MonthlyBankReport.Sheet(bankSource,monthly);
        monthlySheet.Validate();
        check(!monthlySheet.ShowTotal && monthlySheet.Amounts.Last()==monthly.Net+monthly.BankDeductions+monthly.Breakdown.Values.Sum()+12345+monthly.Manual.Total
            && monthlySheet.Title.Contains(month),"monthly bank report includes approved contracts once and excludes execution comparison and subtotals");
        var partial=new A.ContractOverride(770,0,20,2,2);
        var encoded=A.ContractOverrides.Set(null,month,partial);
        check(A.ContractOverrides.Read(snap with{SettingsPlists=new Dictionary<string,byte[]>{{A.ContractOverrides.SettingsKey,encoded}}},month)==partial,"iPhone approval with two missing nominal salaries is readable");
        var custom=new A.LetterTemplate{Title="كتاب اختبار",OpeningText="افتتاحية تجريبية",ClosingText="",Source="payroll",SourceName="تضمين",Body="مبلغ ({{المبلغ}})",OutgoingDate="٤/١٢/٢٠٢٦",FirstSigner="صفة\nاسم\nمنصب",CommitteeDate="۲۹/٢/2024",BodyBold=true,BodyKashida="high",FontSizes=new(){{"body",13}},SignatureHorizontalOffset=-10};
        snap=s.Snapshot(month);
        var lookupBeforeTemplate=File.ReadAllBytes(Path.Combine(s.Active!,"lookup.db"));
        // تمثيل تثبيت قديم لم يحفظ بصمات الملفات المحلية مسبقاً.
        File.Delete(Path.Combine(s.Active!,"supporting-hashes.json"));
        var editedSnapshot=s.SaveLetterTemplate(snap,null,custom);
        check(ReferenceEquals(editedSnapshot.Employees,snap.Employees) && ReferenceEquals(editedSnapshot.Deductions,snap.Deductions) &&
            lookupBeforeTemplate.SequenceEqual(File.ReadAllBytes(Path.Combine(s.Active!,"lookup.db"))),
            "template edits retain loaded monthly rows and the verified search index");
        var librarySource=s.Snapshot();
        check(ReferenceEquals(Store.CustomBookData(librarySource,month,"manual"),librarySource) &&
            ReferenceEquals(Store.CustomBookData(librarySource,month,"payroll"),librarySource) &&
            Store.CustomBookData(librarySource,month,"execution").Deductions.SequenceEqual(snap.Deductions),
            "manual letters and saved payroll summaries need no monthly scan; linked letters read the selected deductions");
        try{s.SaveLetterTemplate(snap,null,custom);throw new Exception("stale template write");}catch(IOException){check(true,"concurrent template edits preserve archive");}
        snap=s.Snapshot(month);var savedTemplate=Store.LetterLibrary(snap).Single();
        check(savedTemplate.OpeningText==custom.OpeningText && savedTemplate.ClosingText=="","portable letter phrases preserve an intentionally empty closing");
        var december=new DateTimeOffset(2026,11,30,21,5,0,TimeSpan.Zero);
        var automatic=new A.LetterTemplate().Style();
        check(A.LetterDates.Resolve(automatic,december)==new A.LetterDates(" / ١٢ / ٢٠٢٦"," / ١٢ / ٢٠٢٦") && A.LetterDates.BodyKey("تشرين الثاني 2026",null)==202611,"Baghdad December issue for November data");
        check(A.LetterDates.Resolve(savedTemplate.Style(),december)==new A.LetterDates("٤ / ١٢ / ٢٠٢٦","٢٩ / ٢ / ٢٠٢٤") && A.LetterDates.BodyKey("تشرين الثاني 2026","١/٢٠٢٧")==202701,"independent printed dates and saved overrides");
        check(savedTemplate.Id==custom.Id&&savedTemplate.FontSizes!["body"]==13&&A.AdaptiveLetterPdf.SignatureCells(savedTemplate.Style()," / ١ / ٢٠٢٦")[2].StartsWith("صفة"),"saved custom layout and left single signature");
        check(A.AdaptiveLetterPdf.SignatureCells(savedTemplate.Style()," / ١ / ٢٠٢٦")[2].EndsWith("\n / ٢ / ٢٠٢٤"),"single first signer keeps the numeric month with a blank day");
        var thirdOnly=custom with{ThirdSigner=custom.FirstSigner,FirstSigner=""};
        check(A.AdaptiveLetterPdf.SignatureCells(thirdOnly.Style(),"")[2].EndsWith("\n / شباط / ٢٠٢٤"),"third signer alone has a named month");
        var allSigners=thirdOnly with{FirstSigner="أول",SecondSigner="ثان",CommitteeDate="28/11/2026"};
        var cellsForMonth=A.AdaptiveLetterPdf.SignatureCells(allSigners.Style(),"");
        check(cellsForMonth.Take(2).All(x=>x.EndsWith(" / ١١ / ٢٠٢٦"))&&cellsForMonth[2].EndsWith(" / تشرين الثاني / ٢٠٢٦"),"committee date by signer");
        check(Store.CustomLetterHeading(snap,custom with{Header="ترويسة خاصة"}).Header=="ترويسة خاصة","preserve manual headers");
        check((custom with{CommitteeDate="١٢/٢٠٢٦"}).SignatureDate("")==" / ١٢ / ٢٠٢٦","blank signing day");
        try{(custom with{CommitteeDate="29/2/2025"}).Validate(false);throw new Exception("invalid signing day accepted");}catch(InvalidDataException){}
        var linkPlan=s.LetterTransfers(snap,month);
        var beneficiary=linkPlan.Entries.First(e=>e.Account!=null && e.Group!=A.TransferGroup.Unresolved && A.TransferPreparation.Issues(e).Count==0);
        var linkedLetter=custom with{Id=Guid.NewGuid(),Account=beneficiary.Account!.Iban,TransferLink=new(beneficiary.Account.Entity,beneficiary.Account.Branch,beneficiary.Id)};
        check(A.TemplateLetterPdf.LinkedEntry(linkedLetter,month,linkPlan)==beneficiary,"linked letter reads the transfer plan entry for this period");
        try{A.TemplateLetterPdf.LinkedEntry(linkedLetter,month,linkPlan with{Entries=[beneficiary,beneficiary]});throw new Exception("ambiguous source accepted");}catch(InvalidDataException){}
        var built=custom with{Title="كتاب المجموعة",Source="none",SourceName="",Body=A.GroupLetterPdf.DefaultBodyTemplate};
        s.SaveLetterTemplate(snap,"rafidain_group",built);snap=s.Snapshot(month);
        check(A.GroupLetterSettingsReader.Read(snap,"rafidain_group").Template?.BodyKashida=="high"&&Store.LetterLibrary(snap).Single().Id==custom.Id,"group edit preserves custom library");
        File.Copy(s.Archive,Path.Combine(exchange,"windows-templates.zip"),true);
        s.SaveLetterTemplate(snap,null,custom with{CommitteeDate=null});
        snap=s.Snapshot(month);
        check(Store.LetterLibrary(snap).Single().SignatureDate(" / ١ / ٢٠٢٦")==" / ١ / ٢٠٢٦","clearing the saved date restores the default");
        s.SaveLetterTemplate(snap,null,custom,true);check(Store.LetterLibrary(s.Snapshot(month)).Count==0,"delete only the selected custom book");
        s.SaveRefund(s.Refunds().Single(),s.Active,true);check(s.Refunds().Count==0,"delete selected refund only");
        CheckBankSettings(s,dir,periods[1],month,check);
    }

    static void CheckBankSettings(Store store,string dir,string previousMonth,string month,Action<bool,string> check)
    {
        var before=store.Snapshot(previousMonth,month);
        var payer=A.TransferPreparation.Payer(before);
        var previous=new A.BankManualAmounts(1000,500,200);
        store.SaveBankStatementSettings(before,previousMonth,previous,payer.Name,payer.Iban);
        var source=store.Snapshot(month);
        var original=A.BankStatementCalculator.Calculate(source,month);
        var changed=new A.BankManualAmounts(4200,600,85);
        var iban=Iban("RAFB",433);
        store.SaveBankStatementSettings(source,month,changed,"دائرة اختبار",iban);
        var saved=store.Snapshot(month);
        var summary=A.BankStatementCalculator.Calculate(saved,month);
        check(summary.Manual==changed && summary.BankTotal==original.BankTotal-original.Manual.Total+changed.Total,
            "monthly additions update the bank total exactly once");
        var previousView=store.Snapshot(previousMonth);
        check(A.BankStatementCalculator.Manual(previousView,previousMonth)==previous &&
            A.TransferPreparation.Payer(previousView)==("دائرة اختبار",iban) && saved.Accounts.SequenceEqual(before.Accounts),
            "other months retain their amounts and share the payer without changing beneficiaries");
        string exported=Path.Combine(dir,"exchange","windows-bank-settings.zip");
        store.ExportBackup(exported);
        var restoredStore=new Store(Path.Combine(dir,"restored-bank-settings"));
        restoredStore.Import(exported);
        var restored=restoredStore.Snapshot(month);
        check(A.BankStatementCalculator.Calculate(restored,month).BankTotal==summary.BankTotal &&
            A.BankStatementCalculator.Manual(restored,month)==changed &&
            A.BankStatementCalculator.Manual(restored,previousMonth)==previous &&
            A.TransferPreparation.Payer(restored)==("دائرة اختبار",iban),"full backup restores both months and payer details");
        var revision=store.Active;
        store.SaveBankStatementSettings(saved,month,changed,"دائرة اختبار",iban);
        check(store.Active==revision,"saving unchanged bank settings preserves the revision");
        try{store.SaveBankStatementSettings(saved,month,changed with{SingleList=-1},"اسم تجريبي",iban);throw new Exception("accepted a negative monthly amount");}
        catch(InvalidDataException){check(store.Active==revision,"invalid amount cannot partially update the payer");}
        try{store.SaveBankStatementSettings(saved,month,changed,"اسم تجريبي","invalid");throw new Exception("accepted invalid payer IBAN");}
        catch(InvalidDataException){check(store.Active==revision,"invalid IBAN cannot partially update the payer");}

        var old=summary.Additions.Single();
        check(old.Id==A.BankAddition.LegacyId && old.Amount==85 && old.SourceKey=="single","preserve legacy manual amount and posted source");
        var first=new A.BankAddition(Guid.NewGuid(),"نقل",1200,"خدمات");
        var second=new A.BankAddition(Guid.NewGuid(),"قائمة مفردة",345);
        A.BankAddition[] items=[old,first,second];
        var aggregate=changed with{SingleList=A.BankStatementCalculator.AdditionTotal(items)};
        var committee=new A.GroupLetterSettingsReader.Committee("تجريبي\nأول","ثان","ثالث");
        store.SaveBankStatementSettings(saved,month,aggregate,"دائرة اختبار",iban,committee,items);
        var next=store.Snapshot(month);
        var result=A.BankStatementCalculator.Calculate(next,month);
        var sheet=A.MonthlyBankReport.Sheet(next,result);
        sheet.Validate();
        check(result.Additions.SequenceEqual(items) && result.BankTotal==summary.BankTotal+1545 &&
            result.ExecutionDifference==summary.ExecutionDifference && result.BankTotal-result.Manual.Total==summary.BankTotal-changed.Total &&
            sheet.Rows.Where((r,i)=>r[0]=="خدمات" && r[1]=="نقل" && sheet.Amounts[i]==1200).Count()==1 &&
            sheet.Amounts.Last()==result.BankTotal && WorkReports.MonthlyBank(sheet).Sheets[0].Total==result.BankTotal,
            "classified additions appear once in statement, preserve comparison and book basis");
        using(var book=new XLWorkbook(new MemoryStream(A.XlsxReport.Generate(sheet)))){
            var cells=book.Worksheet(1).CellsUsed().ToList();
            var cell=cells.Single(c=>c.GetString()==first.Title);
            check(cell.CellLeft().GetString()==first.Category && cell.CellRight().GetValue<decimal>()==first.Amount,
                "Excel bank statement includes category, title and numeric amount");
        }
        if(OperatingSystem.IsWindows()){
            var fonts=Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
            var assets=new A.ReportAssets(File.ReadAllBytes(Path.Combine(fonts,"arial.ttf")),File.ReadAllBytes(Path.Combine(fonts,"arialbd.ttf")),null);
            var bytes=A.ReportPdf.Generate([sheet],assets,DateTime.Now);
            using var pdf=UglyToad.PdfPig.PdfDocument.Open(bytes);
            check(pdf.NumberOfPages>0 && pdf.GetPage(1).Letters.Count>0,"bank statement PDF with multiple custom additions opens");
        }
        var funding=WorkReports.FundingData(next,month);
        check(funding.Rows.Single(x=>x.Title==first.Label).Amount==1200 &&
            funding.Rows.Sum(r=>r.Amount)-WorkReports.FundingData(saved,month).Rows.Sum(r=>r.Amount)==1545,
            "funding itemization uses detail instead of double counting the legacy aggregate");
        var d=new DateOnly(2026,12,1);
        var period=new A.BankPeriod(Guid.NewGuid(),month,d,d.AddDays(1),0,"أ","ب",null,null,[]);
        var suggestions=BankSuggestions.For(next,period);
        check(items.All(i=>suggestions.Count(row=>row.Id==month+"|"+i.SourceKey && row.Amount==i.Amount)==1),
            "independent bank suggestions retain stable monthly IDs");
        string detailed=Path.Combine(dir,"bank-additions.zip");
        store.ExportBackup(detailed);
        var separate=new Store(Path.Combine(dir,"restored-detailed-additions"));
        separate.Import(detailed);
        var copy=separate.Snapshot(month);
        check(A.BankStatementCalculator.Calculate(copy,month).Additions.SequenceEqual(items) &&
            A.BankStatementCalculator.Manual(copy,month)==aggregate && A.BankStatementCalculator.Manual(copy,previousMonth)==previous &&
            A.GroupLetterSettingsReader.BankCommittee(copy)==committee,"restore custom rows, aggregate, signatures and prior month");
        var rev=store.Active;
        foreach(var bad in new[]{new A.BankManualAmounts(12.5m,0,0),new(0,1.1m,0),new(0,0,0.5m),new(A.SalaryTrust.Maximum,1,0)}){
            try{store.SaveBankStatementSettings(next,month,bad,"تعديل",iban);throw new Exception("accepted incompatible manual amount");}
            catch(InvalidDataException){check(store.Active==rev,"invalid manual bank values leave the full revision unchanged");}
        }
        separate.SaveBankStatementSettings(copy,month,aggregate with{EmployeeRewards=25},"دائرة اختبار",iban);
        var edited=separate.Snapshot(month);
        check(A.BankStatementCalculator.Calculate(edited,month).Additions.SequenceEqual(items) &&
            A.BankStatementCalculator.Manual(edited,month)==(aggregate with{EmployeeRewards=25}) &&
            A.BankStatementCalculator.Manual(edited,previousMonth)==previous &&
            A.GroupLetterSettingsReader.BankCommittee(edited)==committee,"editing one reward preserves item identities, previous month and committee");
        foreach(var invalid in new[]{first with{Amount=0},first with{Amount=-1},first with{Title="  "},first with{Amount=1.5m},first with{Category="bad\nvalue"}}){
            try{store.SaveBankStatementSettings(next,month,aggregate,"تعديل",iban,items:[invalid]);throw new Exception("accepted invalid addition");}
            catch(InvalidDataException){}
        }
        try{store.SaveBankStatementSettings(next,month,aggregate,"تعديل",iban,items:[first,first]);throw new Exception("accepted duplicate ID");}
        catch(InvalidDataException){}
        try{store.SaveBankStatementSettings(next,month,changed,"تعديل",iban,items:items);throw new Exception("accepted inconsistent amount");}
        catch(InvalidDataException){}
        check(rev==store.Active,"invalid manual edits never partially change settings");
        var renamed=first with{Title="أجور النقل"};
        store.SaveBankStatementSettings(next,month,aggregate,"دائرة اختبار",iban,items:[old,renamed,second]);
        var reread=store.Snapshot(month);
        check(A.BankStatementCalculator.Calculate(reread,month).Additions[1]==renamed,"title-only edit with identical total persists");
        var posted=suggestions.Single(x=>x.Id==month+"|"+first.SourceKey);
        var movement=new A.BankMovement(Guid.NewGuid(),period.Start,posted.Title,posted.Amount,A.MovementDirection.Debit,posted.Id,posted.Lines);
        var remaining=BankSuggestions.For(reread,period with{Movements=[movement]});
        check(!remaining.Any(x=>x.Id==posted.Id || x.Title==renamed.Label) &&
            remaining.Count(x=>x.Id==month+"|"+second.SourceKey)==1,"renaming a posted bank item cannot suggest it again or hide its peer");
        store.SaveBankStatementSettings(reread,month,changed with{SingleList=0},"دائرة اختبار",iban,items:[]);
        var cleared=store.Snapshot(month);
        var afterRemove=A.BankStatementCalculator.Calculate(cleared,month);
        check(afterRemove.Additions.Count==0 && afterRemove.BankTotal==summary.BankTotal-85 &&
            !A.MonthlyBankReport.Sheet(cleared,afterRemove).Rows.Any(r=>r[1]=="قائمة مفردة") &&
            A.GroupLetterSettingsReader.BankCommittee(cleared)==committee,"removing all optional rows leaves no fixed single-list line or signature change");
    }
}
