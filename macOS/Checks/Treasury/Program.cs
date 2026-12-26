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
        var settings = JsonSerializer.SerializeToUtf8Bytes(new { common = new { }, individual = new { treasury_guarantee = new { letterTemplate = template } } }, LetterTemplate.Json);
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
