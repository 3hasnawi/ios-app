// Run on macOS with DYLD_LIBRARY_PATH set to the absolute path of macOS/LedgerBuild.
// All records, account checksums and signature fields are synthetic.
using SalaryDesktop.Core;
using System.Text.Json;
using AnbarPayroll;
string month = "آذار 2031";
for (int test = 0; test < 10; test++)
{
    List<Employee> employees = []; List<SalaryDesktop.Core.Deduction> deductions = [];
    foreach (var i in Enumerable.Range(0, 3))
    {
        var name = "تجربة " + "أبج"[i];
        employees.Add(new(month, name, "ملازم", "مختبر", 1000, JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string, int> { { "تضمين", 9 } }),
           JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string, string> { { "تضمين", test == 6 ? "8" : test == 8 ? "٩" : "9" }, { "مجموع استقطاعات المصارف", test == 3 ? "59" : "50" } }), null));
        deductions.Add(new(month, name, "مصرف", 50, "", "ملازم"));
        if (test != 0 && !(test == 9 && i == 2)) deductions.Add(new(month, name, test == 7 && i == 1 ? "التضمين" : "تضمين", test == 1 ? 8 + i : test == 2 ? null : 9, "", "ملازم"));
    }
    if (test == 4) deductions.Add(new(month, "آخر", "مصرف", 7, "", ""));
    deductions.Add(new("آذار 2030", "آخر", "تضمين", 99, "", ""));
    deductions.Add(new(month, "متوقف", "تضمين", null, "⟦حالة الاستقطاع:موقوف⟧", ""));
    var source = new BackupSnapshot("", "", 17, [new(month, 3, deductions.Count)], employees, deductions, 0, [], [], new Dictionary<string, byte[]>());
    var b = BankStatementCalculator.Calculate(source, month);
    if (test == 0)
    {
        // Round only the monthly share. Two fractional shares can add up to whole dinars.
        foreach (var (second, expected) in new[] { (124m, 135m), (125m, 136m), (123m, 135m) })
        {
            var contracts = new[] { 1001m, second }.Select((nominal, i) =>
                new Employee(month, $"تجربة {i}", "عقود", "مختبر", 0,
                    JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string, decimal>
                        { ["الاسمي"] = nominal, ["توقيفات تقاعدية"] = 20m }), null, null)).ToList();
            var bank = BankStatementCalculator.Calculate(source with {
                Months = [new(month, 2, 0)], Employees = contracts, Deductions = []
            }, month);
            if (bank.ContractNominalShare != expected || bank.ContractContribution != expected + 40m)
                throw new Exception($"Monthly contract share: {bank.ContractNominalShare}, expected {expected}");
        }
    }
    bool ok = test is 4 or 5 or 8;
    if (b.Treasury.Total != (ok ? 27 : 0) || b.BankDeductions != (test == 3 ? 177 : 150) || b.ExecutionMatched != (test is 0 or 5 or 8) ||
        (b.Treasury.Error != null) != (test is 1 or 2 or 3 or 6 or 7 or 9) || b.BankTotal != 3000 + b.BankDeductions + b.Treasury.Total ||
        (test == 4 && b.ExecutionDifference != -7)) throw new Exception($"case {test} {b.BankTotal} {b.ExecutionDifference} {b.Treasury.Error}");
    var sheet = MonthlyBankReport.Sheet(source, b);
    if (sheet.Rows.Count(r => r[1] == "التضمين") != (ok ? 1 : 0) || sheet.Amounts.Last() != b.BankTotal) throw new Exception("bank sheet");
    if (b.ExecutionMatched && WorkReports.FundingData(source, month).Rows.Sum(x => x.Amount) != b.BankTotal) throw new Exception("funding");
    var plan = TransferPreparation.Prepare(source, month);
    if (b.Treasury.Error != null && !plan.SourceWarnings.Contains(b.Treasury.Error)) throw new Exception("suppressed warning");
    if (ok)
    {
        var coverage = BookCoverage.Calculate(b, plan, null, true, false, new Dictionary<string, string[]>());
        if (coverage.Rows.Any(x => x.Key == "bank-difference") != (test == 4)) throw new Exception("coverage");
    }
    if (test == 5)
    {
        static byte[] Encode(Claunia.PropertyList.NSObject obj)
        {
            using var stream = new MemoryStream();
            Claunia.PropertyList.PropertyListParser.SaveAsBinary(obj, stream);
            return stream.ToArray();
        }
        static string Iban(string suffix) => Enumerable.Range(2, 97).Select(i => $"IQ{i:00}RAFB00000000000000{suffix}").First(TransferPreparation.ValidIban);
        var template = new LetterTemplate
        {
            Title = "كتاب التضمين",
            Body = IndividualLetterBody.Default("treasury_guarantee"),
            Account = Iban("1"),
            FirstSigner = "عضو\r\nأول\r\nمدير",
            SecondSigner = "عضو\nثان\nمدير",
            ThirdSigner = "عضو\nثالث\nمدير",
            Subject = "تحويل",
            Recipient = "خزينة الأنبار"
        };
        byte[] Settings(string first) => JsonSerializer.SerializeToUtf8Bytes(new {
            common = new { }, bankCommittee = new { first, second = "", third = "" },
            individual = new { treasury_guarantee = new { manualCommittee = true, letterTemplate = template } }
        }, LetterTemplate.Json);
        var settings = Settings("عضو\r\nجديد\r\nمدير");
        var fixture = source with
        {
            Accounts = [new SalaryDesktop.Core.ExecutionAccount("تضمين", Iban("1"), "الرافدين / فرع الأنبار", "RAFBIQBA111", null)],
            SettingsPlists = new Dictionary<string, byte[]>
            {
                ["bankStatementIBAN"] = Encode(new Claunia.PropertyList.NSString(Iban("2"))),
                ["transferLetterCustomizations"] = Encode(new Claunia.PropertyList.NSData(settings))
            }
        };
        BackupSnapshot WithManual(byte[] json) => source with {
            SettingsPlists = new Dictionary<string,byte[]> {
                [BankStatementCalculator.ManualSettingsKey] = Encode(new Claunia.PropertyList.NSData(json))
            }
        };
        var item = new BankAddition(Guid.NewGuid(), "أول", 3000, "مخصص");
        var second = new BankAddition(Guid.NewGuid(), "ثان", 10000);
        var added = WithManual(BankStatementCalculator.UpdatedManualJson(source, month, new(0,0,13000), [item,second]));
        var updated = WithManual(BankStatementCalculator.UpdatedManualJson(added, month, new(0,0,13000), [item with {Title="تعديل"},second]));
        var detailed = BankStatementCalculator.Calculate(updated, month);
        var funding = WorkReports.FundingData(updated, month);
        if (detailed.BankTotal != b.BankTotal + 13000 || detailed.Additions.First().SourceKey != item.SourceKey ||
            funding.BankTotal != detailed.BankTotal || funding.Rows.Count(r => r.Title == "مخصص · تعديل" && r.Amount == 3000) != 1 ||
            !MonthlyBankReport.Sheet(updated,detailed).Rows.Any(row => row.Contains("مخصص") && row.Contains("تعديل")))
            throw new Exception("manual item accounting");
        try {
            BankStatementCalculator.UpdatedManualJson(updated,month,new(0,0,3001),[item]);
            throw new Exception("mismatched aggregate accepted");
        } catch (InvalidDataException) {}
        var cleared = WithManual(BankStatementCalculator.UpdatedManualJson(updated,month,new(0,0,0),[]));
        if (BankStatementCalculator.Calculate(cleared,month).BankTotal != b.BankTotal) throw new Exception("manual deletion");
        Console.WriteLine("pass monthly items, statement, funding, rename, invalid total, removal");
        var render = System.Reflection.Assembly.Load("MacLedger").GetType("MacLetters").GetMethod("TreasuryDocument", System.Reflection.BindingFlags.Static | System.Reflection.BindingFlags.NonPublic);
        var resolved = GroupLetterSettingsReader.Read(fixture, "treasury_guarantee");
        if (resolved.Template?.FirstSigner != "عضو\nجديد\nمدير" || resolved.Second != "" || resolved.Third != "") throw new Exception("stale committee");
        var clearedCommittee = fixture with { SettingsPlists = new Dictionary<string,byte[]>(fixture.SettingsPlists) {
            ["transferLetterCustomizations"] = Encode(new Claunia.PropertyList.NSData(Settings("")))
        }};
        try {
            render.Invoke(null, [clearedCommittee, month, "treasury_guarantee", "تضمين", ""]);
            throw new Exception("unsigned issue");
        } catch (System.Reflection.TargetInvocationException ex) when (ex.InnerException is InvalidDataException issue && issue.Message.Contains("توقيع")) {}
        Console.WriteLine("PASS old committee ignored and unsigned issue rejected");
        var wrong = fixture with { Accounts = [fixture.Accounts[0] with { Iban = Iban("3") }] };
        try {
            render.Invoke(null, [wrong, month, "treasury_guarantee", "تضمين", ""]);
            throw new Exception("wrong account accepted");
        } catch (System.Reflection.TargetInvocationException ex) when (ex.InnerException is InvalidDataException issue && issue.Message.Contains("حساب الكتاب")) { }
        var pdf = (byte[])render.Invoke(null, [fixture, month, "treasury_guarantee", "تضمين", ""]);
        using var doc = UglyToad.PdfPig.PdfDocument.Open(pdf);
        if (doc.NumberOfPages != 1 || doc.GetPage(1).Letters.Count < 50) throw new Exception("PDF");
        Console.WriteLine("pass treasury PDF: one page");
        var entry = new ContractOverride(0, 1000, 20, 2, 1);
        var data = ContractOverrides.Set(null, month, entry);
        var saved = source with { SettingsPlists = new Dictionary<string, byte[]> { { ContractOverrides.SettingsKey, data } } };
        var basis = b with { ContractNominal = 1000, ContractRetirement = 20, ContractCount = 2, MissingContractNominal = 1, ManualContractOverride = ContractOverrides.Read(saved, month) };
        if (basis.ApprovedContractTotal != 0 || ContractOverrides.Read(saved, "آذار 2030") != null ||
            (basis with { ContractCount = 3 }).ApprovedContractTotal != null ||
            !(basis with { ContractRetirement = 21 }).ContractOverrideStale) throw new Exception("contract approval");
    }
    Console.WriteLine($"pass {test} total={b.BankTotal} matched={b.ExecutionMatched}");
}

static void ExpectRejection(Action action)
{
    try { action(); }
    catch (InvalidDataException) { return; }
    throw new Exception("Unsafe transfer accepted");
}

{
    const string iban = "IQ96RDBA123000000000001", payer = "IQ34RAFB123000000000001";
    var day = new DateOnly(2026,12,1);
    AccountDirectory.Account("محلي","فرع الانبار","","","123456789012345");
    foreach (var code in new[]{"RDBAIQBA","RDBAIQBA123"})
    {
        var account = AccountDirectory.Account("جهة تجريبية","مصرف الرشيد",iban,code,"");
        var bad = code.Replace("RDBA","RAFB");
        ExpectRejection(() => AccountDirectory.Account(account.Entity,account.Branch,iban,bad,""));
        var entry = new TransferEntry("1",month,account.Entity,25000,1,0,account,TransferGroup.OtherBanks,null,false);
        var snapshot = new TransferSnapshot(month,"دافع تجريبي",payer,[entry],[]);
        var csv = TransferPreparation.MakeCsv(snapshot,entry.Group,day);
        TransferPreparation.CheckSavedCsv(csv);
        var changed = System.Text.Encoding.UTF8.GetString(csv).Replace(code,bad);
        ExpectRejection(() => TransferPreparation.CheckSavedCsv(System.Text.Encoding.UTF8.GetBytes(changed)));
        var wrong = entry with { Account=account with { Swift=bad } };
        ExpectRejection(() => TransferPreparation.MakeCsv(snapshot with {Entries=[wrong]},entry.Group,day));
        var zero = System.Text.Encoding.UTF8.GetString(csv).Replace("|25000|","|0|");
        ExpectRejection(() => TransferPreparation.CheckSavedCsv(System.Text.Encoding.UTF8.GetBytes(zero)));
        var root = Directory.CreateTempSubdirectory("approval-safety");
        try {
            var store = new Store(root.FullName);
            var source = new BackupSnapshot("", "", 17, [], [], [], 0, [], [], new Dictionary<string,byte[]>());
            var approval = new MonthlyApproval(Guid.NewGuid(),202603,month,1,null,25000,[],[],snapshot.Payer,payer,
                [new ApprovalEntry(entry.Title,null,wrong.Account,entry.Amount,"otherBanks")],null,[]);
            ExpectRejection(() => store.ChangeApproval(source,approval,false));
            var invalidFile = new ApprovalFile("اختبار","csv",System.Text.Encoding.UTF8.GetBytes(changed));
            ExpectRejection(() => store.ChangeApproval(source,approval with {Entries=[],Files=[invalidFile]},false));
            if(store.Active!=null)throw new Exception("An invalid approval was persisted");
        } finally {root.Delete(true);}
        var payment = new BankCsvPayment("اختبار",25000,account.Branch,code,iban);
        var conflict = payment with { Bic=bad };
        conflict.Validate();
        ExpectRejection(conflict.ValidateForTransfer);
        ExpectRejection(() => BankCsvWorkbook.Files([payment,conflict],snapshot.Payer,payer,month,day));
        var path = Path.Combine(Path.GetTempPath(),Guid.NewGuid()+".xlsx");
        try {
            using var book = new ClosedXML.Excel.XLWorkbook();
            var sheet = book.AddWorksheet("اختبار");
            sheet.Cell(1,1).InsertData(new string[][] {
                ["اسم المستفيد","المبلغ","المصرف","SWIFT","IBAN"],
                [payment.Beneficiary,"25000",payment.Bank,code,iban],
                [payment.Beneficiary,"25000",payment.Bank,bad,iban]
            });
            book.SaveAs(path);
            ExpectRejection(() => BankCsvWorkbook.Read(path));
            sheet.Cell(3,4).Value=code;
            book.Save();
            var files = BankCsvWorkbook.Files(BankCsvWorkbook.Read(path),snapshot.Payer,payer,month,day);
            var text=System.Text.Encoding.UTF8.GetString(TransferPreparation.CheckSavedCsv(files.Single().Value));
            if(text.Split("|25000|").Length!=3)throw new Exception("Amount changed");
        } finally { File.Delete(path); }
    }
    Console.WriteLine("PASS IBAN/SWIFT directory, group, saved CSV, Excel and legacy edits");
}

{
    const string person = "منتسب تجريبي", agency = "مصرف تجريبي";
    AnbarPayroll.Deduction Line(int period, decimal value, string file="", string title=agency) =>
        new("",period,person,"",title,file,value,"");
    var lines = new[]{Line(202609,25000),Line(202609,50000),Line(202610,25000),Line(202610,25000,"","آخر")};
    MonthInfo[] periods = [new("",202609,2,2),new("",202610,2,2)];
    Statement Filter(decimal? value) => Statement.Employee(lines,periods,person,agency,"",202609,202610,"",value);
    var small=Filter(25000);
    var large=Filter(50000);
    if(Filter(null).Sheets.Single().Total!=100000 || small.Sheets.Single().Total!=50000 || small.PaidMonths!=2 ||
        large.Sheets.Single().Total!=50000 || large.PaidMonths!=1 || !small.Html().Contains("25,000") || !small.Html().Contains("مبلغ الاستقطاع"))
        throw new Exception("Amount selection ignored or mislabeled");
    var repeated=Statement.Employee([Line(202609,10.25m,"12"),Line(202609,10.25m,"12"),Line(202609,10.26m,"12"),Line(202609,10.25m,"13")],
        periods,person,agency,"12",202609,202609,"",10.25m);
    if(repeated.Sheets.Single().Total!=20.5m || !repeated.Html().Contains("10.25")) throw new Exception("Repeated amount or case");
    Console.WriteLine("PASS employee amount filter, months, repeated rows, case, HTML");
}
