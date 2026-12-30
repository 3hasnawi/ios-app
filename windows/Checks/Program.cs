using System.Security.Cryptography;
using AnbarPayroll;
using ClosedXML.Excel;

if(args is ["--stop-before-activation"]){UnifiedChecks.Interrupt();return;}
if(args is ["--unified"]){UnifiedChecks.Run(Check);return;}
if(args is ["--trust-month",var periodFixtures]){TrustMonthChecks.Run(periodFixtures,Check);return;}
if(args is ["--trust-cash"]){TrustCashChecks.Run(Check);return;}
if(args is ["--identity-trust",var idFixtures]){IdentityTrustChecks.Run(idFixtures,Check);return;}
if(args is ["--local-sections",var localFixtures]){SectionStorageChecks.Run(localFixtures,Check);return;}
if(args is ["--portable-stress"]){AccountingTests.PortableStress();return;}
if(args is ["--bank-save",var syntheticArchive]){
    var folder=Directory.CreateTempSubdirectory("bank-save-");
    try{
        var local=new Store(folder.FullName);
        local.Import(syntheticArchive);
        AccountingTests.BankSave(local);
    }finally{folder.Delete(true);}
    return;
}
if(args is ["--custom-letter-save"]){CustomLetterSaveChecks.Run();return;}
if(args is ["--transfer-safety",var transferFixtures]){TransferSafetyChecks.Run(transferFixtures,Check);return;}
if(args is ["--backup-safety",var backupFixtures]){BackupSafetyChecks.Run(backupFixtures,Check);return;}
if(args is ["--windows-update"]){
    var folder=Directory.CreateTempSubdirectory();
    try{await WindowsUpdateChecks.Run(folder.FullName,Check);}finally{folder.Delete(true);}
    return;
}
if(args is ["--ledger-growth"]){LedgerGrowthChecks.Run();return;}
if(args is ["--contract-guarantee"]){ContractGuaranteeChecks.Run();return;}
if(args is ["--mobile-tax",var taxDir]){MobileTaxChecks.Run(taxDir);return;}
if(args is ["--read-contract-history",var mergedHistory,var missingHistory]){
    var root=Directory.CreateTempSubdirectory();
    try{
        var storeHistory=new Store(root.FullName);
        storeHistory.Import(mergedHistory);
        var cancelled=Store.CancelledContracts(storeHistory.Snapshot()).Single();
        if(cancelled.Held!=1250 || cancelled.Prepared!=1 || cancelled.Confirmed!=1)
            throw new InvalidDataException("Cancelled contract audit was not displayed intact");
        storeHistory.ApplyWorkspace(mergedHistory,storeHistory.WorkspaceStamp);
        var before=storeHistory.Active;
        try{storeHistory.ApplyWorkspace(missingHistory,storeHistory.WorkspaceStamp);throw new Exception("accepted missing contract");}
        catch(InvalidDataException ex) when(ex.Message.Contains(cancelled.Month)){}
        if(before!=storeHistory.Active)throw new Exception("missing history replaced the device data");
        storeHistory.DeleteCancelledContract(storeHistory.Snapshot(),cancelled.Id);
        var deleted=storeHistory.Snapshot();
        if(Store.CancelledContracts(deleted).Count!=0 || !Store.HasCancelledConfirmation(deleted,cancelled.Month))
            throw new Exception("Deleting a cancelled contract lost its confirmation or kept it in the list");
        Console.WriteLine("PASS removed cancelled contract, retained evidence and rejected missing history");
    }finally{root.Delete(true);}
    return;
}
if(args is ["--check-device-preferences",var legacyPreferences]){
    PreferenceExchange.CheckLegacy(legacyPreferences);
    Console.WriteLine("PASS legacy preference migration, sanitized export and local restore");
    return;
}
if(args is ["--read-workspace",var workspaceArchive]){
    var root=Directory.CreateTempSubdirectory();
    try{
        var target=new Store(root.FullName);target.ValidateWorkspace(workspaceArchive);
        using var verified=target.PrepareWorkspace(workspaceArchive,true);
        var stamp=target.ApplyWorkspace(workspaceArchive,target.WorkspaceStamp,verified:verified);
        if(stamp!=target.WorkspaceStamp || target.Months().Count!=4 || target.Refunds().Count!=2)throw new InvalidDataException("Merged portable archive mismatch");
        target.SaveWorkPreferences(target.Active!,new(){["appAppearance"]="dark"});
        if(target.WorkspaceStamp!=stamp)throw new InvalidDataException("Theme-only edit changed sync stamp");
        string backup=Path.Combine(root.FullName,"theme-backup.zip");
        target.ExportBackup(backup);
        target.SaveWorkPreferences(target.Active!,new(){["appAppearance"]="light"});
        stamp=target.ApplyWorkspace(backup,target.WorkspaceStamp);
        if(stamp!=target.WorkspaceStamp || target.ReadWorkPreferences()["appAppearance"]!="light")
            throw new InvalidDataException("Legacy cloud theme replaced device theme");
        target.ApplyWorkspace(workspaceArchive,stamp);
        if(target.ReadWorkPreferences()["appAppearance"]!="light")throw new InvalidDataException("Sync removed local theme");
        using var local=target.PrepareWorkspace(backup,true);
        var beforeEdit=target.WorkspaceStamp;
        target.SaveWorkPreferences(target.Active!,new(){["windowsContentTextLevel"]="2"});
        if(target.WorkspaceStamp!=beforeEdit)throw new InvalidDataException("Device preferences changed the data revision");
        target.ApplyWorkspace(backup,beforeEdit,verified:local);
        var preferences=target.ReadWorkPreferences();
        if(preferences["appAppearance"]!="light" || preferences["windowsContentTextLevel"]!="2")
            throw new InvalidDataException("Restoring a backup changed local preferences");
    }finally{root.Delete(true);}
    return;
}
if(args is ["--check-accounting-exchange",var exchangeFolder]){
    Directory.CreateDirectory(exchangeFolder);AccountingTests.Run(exchangeFolder,Check);return;
}
if(args is ["--check-refund-layout",var pdfFolder]){RefundLayoutChecks.Run(pdfFolder);return;}
if(args is [("--write-preference-archive" or "--read-preference-archive"), var archivePath]) { PreferenceExchange.Run(args[0],archivePath); return; }
if(args is ["--group-agency-report",var groupOutput]){GroupAgencyReportChecks.Run(groupOutput);return;}
FoodContractChecks.Run();
if(args is ["--food-contract"])return;
var path=args.Single();PreferenceExchange.CheckLegacy(Path.Combine(path,"legacy-preferences.zip"));LeavePaymentChecks.Run(path,Check);MobileTaxChecks.Run(path);ArchiveBookChecks.Run(path,Check);GroupAgencyReportChecks.Run(path);var store=new Store(Path.Combine(path,"store"));
void Check(bool condition,string name){if(!condition)throw new Exception(name);Console.WriteLine("PASS "+name);}
UnifiedChecks.Run(Check);
TrustCashChecks.Run(Check);
TrustMonthChecks.Run(path,Check);
IdentityTrustChecks.Run(path,Check);
SectionStorageChecks.Run(path,Check);
BackupSafetyChecks.Run(path,Check);
TransferSafetyChecks.Run(path,Check);
var trustStore=new Store(Path.Combine(path,"trust-storage"));
trustStore.Import(Path.Combine(path,"embedded-trust.zip"));
var originalTrust=trustStore.Snapshot().SettingsPlists[SalaryDesktop.Core.SalaryTrust.SettingsKey];
var migrated=Path.Combine(path,"exported-trust.zip");
trustStore.ExportBackup(migrated);
using(var migratedZip=System.IO.Compression.ZipFile.OpenRead(migrated)){
    using var trust=migratedZip.GetEntry("salary-trust.plist")!.Open();
    using var ledgerBytes=new MemoryStream();trust.CopyTo(ledgerBytes);
    using var settings=migratedZip.GetEntry("settings.json")!.Open();
    using var keys=System.Text.Json.JsonDocument.Parse(settings);
    Check(originalTrust.SequenceEqual(ledgerBytes.ToArray()) && !keys.RootElement.TryGetProperty(SalaryDesktop.Core.SalaryTrust.SettingsKey,out _),"legacy trust export stored exactly once and byte-identical");
}
trustStore.Import(Path.Combine(path,"separate-trust.zip"));
var trustRevision=trustStore.Active!;
var splitDetails=BackupDetails.Read(trustRevision);
Check(splitDetails.Trust>0 && splitDetails.TrustBeforeCompression==0 && trustStore.EmployeeDetails("اسم أمانة تجريبي").Trust.Entries.Single().Amount==4800,
    "independent compressed trust size and indexed trust amount");
foreach(string damagedTrust in new[]{"duplicate-trust","missing-trust","wrong-trust-count"}){
    try{trustStore.Import(Path.Combine(path,damagedTrust+".zip"));throw new Exception("accepted "+damagedTrust);}catch(InvalidDataException){}
    Check(trustStore.Active==trustRevision,"rejected "+damagedTrust+" before replacement");
}
string source=Path.Combine(path,"valid.zip");
for(int i=0;i<3;i++)store.Import(source);
Check(Directory.GetDirectories(store.Root).Length==1,"repeated import retains one snapshot");
Check(SHA256.HashData(File.ReadAllBytes(source)).SequenceEqual(SHA256.HashData(File.ReadAllBytes(store.Archive))),"same compact ZIP bytes");
var backupInfo=BackupDetails.Read(store.Active!);
Check(backupInfo.Total==new FileInfo(source).Length && backupInfo.Imported!=null &&
      backupInfo.Total==backupInfo.Payroll+backupInfo.Deductions+backupInfo.Staff+backupInfo.Books+backupInfo.Accounts+
          backupInfo.Refunds+backupInfo.Months+backupInfo.Settings+backupInfo.Other,"backup storage totals and import time");
Check(backupInfo.TrustBeforeCompression==(store.Snapshot().SettingsPlists.GetValueOrDefault(SalaryDesktop.Core.SalaryTrust.SettingsKey)?.Length ?? 0),
      "nested trust size agrees with the backup and is counted only in settings");
var active=store.Active;try{store.Import(Path.Combine(path,"damaged.zip"));throw new Exception("accepted changed content");}catch(InvalidDataException){}
Check(active==store.Active,"corrupt replacement is rolled back");
var months=store.Months();Check(months.Count==4&&months[0].Key==202611,"canonical Iraqi periods");
Check(store.Reviews(months[0]).Count==2,"new and absent agency alerts");
var f=new Filters(Search:"ادم",Month:11,Year:2026);var one=store.Find(f).Single();
Check(one.Amount==13000&&store.Summary(f)==(1,13000m),"combined filters / precise amount");
Check(store.Find(f with{Search="موظف ١٣٬٠٠٠ تشرين الربيع"}).Single()==one,"one ledger search spans rank, amount, period and agency on old indexes");
Check(store.DeductionTotals(new())==(40,store.Summary(new()).Total,10),"filtered ledger counts unique employees independently from rows");
Deduction[] scattered=[one,one with{Period=202502,Reference=Arabic.CaseKey(one.Reference)},one with{Period=202509,Reference="إضبارة ثانية"},
    one with{Period=202510,Agency="جهة ثانية"},one with{Period=202601,Name="منتسب آخر"}];
Check(Statement.EmployeeRows(scattered,one.Name,one.Agency,one.Reference).Select(d=>d.Period).Order().SequenceEqual(new[]{202502,202611}),
    "employee case month choices exclude intervening months, other agencies, other cases and other people");
{
    const string bank="مصرف تجريبي",name="منتسب بمبلغين",oct="تشرين الأول 2026",nov="تشرين الثاني 2026";
    SalaryDesktop.Core.Deduction Cut(string month,int value,string agency=bank)=>new(month,name,agency,value,"","مفوض");
    var dual=new Store(Path.Combine(path,"two-bank-deductions"));
    dual.ApplyExcel(new(oct,[],[Cut(oct,25000),Cut(oct,50000),Cut(oct,25000,"مصرف آخر")],[]),null);
    dual.ApplyExcel(new(nov,[],[Cut(nov,25000),Cut(nov,25000)],[]),dual.Active);
    var revision=dual.Active;
    Statement Report(decimal? value)=>dual.PersonStatement(name,bank,"",202610,202611,"قسم تجريبي",value);
    var all=Report(null);var low=Report(25000);var high=Report(50000);
    Check(all.Sheets.Single().Total==125000 && low.Sheets.Single().Total==75000 && high.Sheets.Single().Total==50000 &&
        high.PaidMonths==1 && low.PaidMonths==2 && low.Reference=="" && !low.Partial && dual.Active==revision,
        "employee bank with no case: all, exact amount, repeated deductions and distinct paid months");
    Check(high.Html().Contains("مبلغ الاستقطاع") && high.Html().Contains("50,000") && !high.Html().Contains("25,000") &&
        !all.Html().Contains("مبلغ الاستقطاع"),"employee statement shows selected amount only in filtered preview");
    using var selectedBook=new XLWorkbook(new MemoryStream(high.ExcelBytes()));
    var sheet=selectedBook.Worksheet(1);
    Check(sheet.Cell("A4").GetString().Contains("50,000") && sheet.Cell("B15").GetDouble()==50000 &&
        sheet.Cell("B16").GetString()=="—" && sheet.Cell("B18").GetDouble()==50000,
        "employee amount selection and totals survive Excel export");
    var same=one with{Reference="قيد أ",Amount=25.50m};
    Check(Statement.EmployeeRows([same,same with{Reference="قيد ب"},same with{Amount=25.51m},same with{Amount=null,Status="موقوف"}],
        same.Name,same.Agency,same.Reference,25.5m).Single()==same,"employee amount matches exact decimals within the chosen case");
}
var employeeSearch=f with{SearchField=DeductionSearchField.Employee};
Check(store.Find(employeeSearch).Single()==one&&store.Summary(employeeSearch)==(1,13000m),"employee search returns only that employee's deductions for the selected month");
Check(!store.Find(employeeSearch with{Search="مديرية"}).Any(),"employee search excludes matches in unrelated fields");
var agencySearch=new Filters(Agency:"مديرية تنفيذ الربيع",Year:2026,Month:11,Category:"مديريات التنفيذ");
var scopedRows=store.Find(agencySearch).ToArray();
var scopedSheet=Statement.Entities(scopedRows,"قسم الحسابات",true).Sheets.Single();
Check(scopedRows.Length==4&&scopedRows.All(r=>r.Period==202611&&r.Agency=="مديرية تنفيذ الربيع")&&store.Summary(agencySearch).Total==scopedSheet.Total&&scopedSheet.Total==232000,"agency search, grid, and export share the selected directorate and month");
Check(store.Find(new(Reference:"١٧٠/٢٠٢٤")).Count()==4,"combined case and date, digit-normalized");
Check(store.Metadata("bank").Contains("movements"),"binary plist bank settings");
var entity=Statement.Entities(store.Find(new(Year:2026,Month:11)),store.Metadata("header"),true);
Check(entity.Sheets[0].Total==580000,"total equals all grouped details");
var review=store.ReviewDeductionEntries(months[0],months[1]);
Check(!review.Blocked && review.Rows["الاستقطاعات الجديدة"].Count==4 && review.Rows["الاستقطاعات المتوقفة"].Count==4
    && review.Rows["تغيّر مبلغ الاستقطاع (نفس الجهة والإضبارة)"].Count==6,"review cards count started, stopped and changed case files independently");
string xlsx=Path.Combine(path,"agency.xlsx");entity.Excel(xlsx);
using(var wb=new XLWorkbook(xlsx)){
    var summary=wb.Worksheet(1);
    var detail=wb.Worksheet(2);
    Check(new[]{summary,detail}.All(sheet=>sheet.Cell("A1").GetString()=="قيادة شرطة محافظة الانبار / قسم الحسابات" && sheet.Row(1).Height==15 && sheet.Row(4).Height==15),"compact single-line execution rows and organization");
    var detailSheet=entity.Sheets[1];
    var detailPreview=(entity with {Sheets=[detailSheet]}).Html();
    Check(detail.Cell("D3").GetString()=="المبلغ" && detail.Cell(detailSheet.Rows.Count+4,5).IsEmpty()
          && detail.Cell(detailSheet.Rows.Count+4,4).GetDouble()==(double)detailSheet.Total
          && detailPreview.Contains("مجموع الاستقطاعات") && !detailPreview.Contains(" قيود</td>") && !detailPreview.Contains("(د.ع)"),
          "agency list exports show the amount and total without a currency suffix or footer count");
    Check(summary.Cell("D3").GetString()=="المجموع" && !entity.Html().Contains("د.ع"),"summary workbook and preview omit the currency suffix");
    Check(summary.RightToLeft && summary.Cell(6,4).GetDouble()==580000,"reopen workbook and total formula");
    Check(detail.Cell("A2").GetString().StartsWith("قائمة استقطاعات ") && detail.Cell(2,detailSheet.Columns.Length).GetString()==detailSheet.ExecutionMonth &&
          summary.Cell("A3").Style.Fill.BackgroundColor==XLColor.FromHtml("#E4EEE9") && detail.Cell("D4").Style.NumberFormat.Format=="#,##0" &&
          summary.Cell(6,3).GetDouble()==entity.Sheets.Skip(1).Sum(s=>s.Rows.Count),"compact execution Excel titles, colors, count and whole dinars");
}
var auditReport=AuditStatements.Payroll("رأس تجريبي","تدقيق الرواتب",[
    new("مخصصات الأطفال","منتسب تجريبي","السابق 60000 — الجديد 30000",null,null){ComparedField=("٦٠٬٠٠٠","٣٠٬٠٠٠")},
    new("تغيّر الحساب","منتسب ثان","بيانات حساب",null,null){ComparedField=("00120","00121")}]);
string auditPath=Path.Combine(path,"audit-comparison.xlsx");auditReport.Excel(auditPath);
using(var wb=new XLWorkbook(auditPath)){
    var sheet=wb.Worksheet(1);
    Check(sheet.Cell("D3").GetString()=="السابق" && sheet.Cell("E3").GetString()=="الجديد" &&
          sheet.Cell("D4").GetDouble()==60000 && sheet.Cell("E4").GetDouble()==30000 &&
          sheet.Cell("D5").GetString()=="00120" && sheet.Cell("E5").GetString()=="00121" &&
          !auditReport.Html().Contains("السابق 60000"),"audit workbook separates numeric changes and preserves account text");
}
{
    var bankChangeSheet=AuditStatements.Payroll("رأس","تغيّر الحساب المصرفي",[
        new("تغيّر الحساب","اسم وهمي","",null,null){ComparedField=("مصرف أول\nIQ00123","مصرف ثان\nIQ00456")}],showStatus:false);
    Check(!bankChangeSheet.Landscape && bankChangeSheet.Sheets[0].Columns.Length==4 &&
          bankChangeSheet.Html().Contains("<bdi dir='ltr'") && !bankChangeSheet.Html().Contains(">الحالة<"),
          "portrait bank audit with stacked identifiers");
    SalaryDesktop.Core.SalaryReviewRow SharedRow(string name,string printed) =>
        new("رقم مكرر",name,"",null,null){DuplicateKey=("الرقم الموحد",SalaryDesktop.Core.SalaryReview.Identifier(printed)),ComparedField=("",printed)};
    SalaryDesktop.Core.SalaryReviewRow[] duplicateFixture=[
        SharedRow("زيد مثال","00123"),SharedRow("علي مثال","٠٠١٢٣"),
        SharedRow("اسم ثالث","١٢٣"),SharedRow("اسم رابع","123")];
    var foundNumbers=AuditStatements.SharedNumbers(duplicateFixture,"علي");
    Check(AuditStatements.SharedNumbers(duplicateFixture,"١٢٣").Length==2 &&
        foundNumbers.Length==1 && foundNumbers[0].Names.Length==2,"shared number search keeps peers and separates leading zeros");
    var sharedSheet=AuditStatements.SharedNumberReport("رأس","الأرقام",foundNumbers);
    Check(!sharedSheet.Landscape && sharedSheet.Html().Contains("<br>") && sharedSheet.Html().Contains("00123"),"shared names and original zeros");
    var auditFile=Path.Combine(path,"bank-audit.xlsx");
    var fullBank=AuditStatements.Payroll("تجريبي","تغيّر الحساب المصرفي",[
        new("تغيّر الحساب","اسم طويل تجريبي لاختبار وضوح كشف الحساب المصرفي","",null,null)
            {ComparedField=("","مصرف تجريبي\nIQ001234567890123456789")}],showStatus:false);
    fullBank.Excel(auditFile);
    using(var excel=new XLWorkbook(auditFile)){
        var sheet=excel.Worksheet(1);
        Check(sheet.PageSetup.PaperSize==XLPaperSize.A4Paper && sheet.PageSetup.PageOrientation==XLPageOrientation.Portrait &&
            sheet.CellsUsed().Any(c=>c.GetString().Contains("IQ001234567890123456789")) &&
            sheet.CellsUsed().Any(c=>c.GetString()=="—"),"portrait A4 Excel audit retains complete IBAN and missing account");
    }
    var sharedFile=Path.Combine(path,"shared-numbers.xlsx");
    sharedSheet.Excel(sharedFile);
    using(var excel=new XLWorkbook(sharedFile)){
        var cells=excel.Worksheet(1).CellsUsed().Select(c=>c.GetString()).ToList();
        Check(cells.Any(v=>v.Contains("00123")) && cells.Any(v=>v.Contains("علي مثال") && v.Contains("زيد مثال")),
            "shared number Excel preserves leading zeros and all peers");
    }
}
var deductionCase=AuditStatements.Deductions("رأس","اختبار",[
    new("اسم أول","جهة","001",500,0),new("اسم ثان","جهة","002",null,200,2)]);
Check(deductionCase.Sheets[0].Rows[0][6] is -500m && deductionCase.Sheets[0].Rows[1][6] is "—" &&
      deductionCase.Sheets[0].Rows[1][7] is 2,"audit keeps stopped deductions, unknown comparisons and duplicate counts distinct");
var employee=Statement.Employee(store.Find(new(Person:one.Name)),months,one.Name,one.Agency,one.Reference,202502,202611,"بيانات وهمية");
Check(employee.Partial&&employee.PaidMonths==1&&employee.Sheets.Sum(y=>y.Total)==13000,"multi-year statement, exact case, incomplete months marked");
Check(entity.Html().Contains("580,000")&&employee.Html().Contains("13,000"),"preview values");
Check(Arabic.Period("رواتب تشرين٢_٢٠٢٦ تجريبي")==202611,"iPhone short month labels");
Check(store.Summary(new(Year:2026,Month:11,Category:"مديريات التنفيذ")).Total==232000,"exact group scope shared by grid and export");
var archived=store.Books().Single();var copy=Path.Combine(path,"book.pdf");store.SaveBook(archived,copy);
Check(store.ReadBook(archived).SequenceEqual(File.ReadAllBytes(copy)) && File.ReadAllBytes(copy).SequenceEqual(File.ReadAllBytes(Path.Combine(path,"original-book.pdf"))),"archived iPhone PDF is byte-identical");
Check(store.PersonStatement(one.Name.Replace("آ","ا").Replace(" ",""),one.Agency,one.Reference,202611,202611,"").Sheets.Single().Total==13000,"iPhone employee-name normalization");
try{
    Statement.Employee([one],[months[0],months[0]],one.Name,one.Agency,one.Reference,202611,202611,"");
    throw new Exception("ambiguous period allowed");
}catch(InvalidDataException){Console.WriteLine("PASS duplicate periods cannot produce a statement");}
var alternative=new Store(Path.Combine(path,"variants"));
alternative.Import(Path.Combine(path,"duplicate.zip"));
try{
    alternative.PersonStatement(one.Name,one.Agency,one.Reference,202611,202611,"");
    throw new Exception("ambiguous employee allowed");
}catch(InvalidDataException){Console.WriteLine("PASS duplicate payroll identity cannot issue a statement");}
alternative.Import(Path.Combine(path,"refunds.zip"));
Check(alternative.Metadata("refunds")=="1"&&File.ReadAllBytes(alternative.Archive).SequenceEqual(File.ReadAllBytes(Path.Combine(path,"refunds.zip"))),"v14 draft, batch and binary supporting data survive intact");
if(OperatingSystem.IsWindows())AccessImportCheck.Run(path,Check);
await WindowsUpdateChecks.Run(path,Check);
AccountingTests.Run(path,Check);

PrintChecks.Run(path,Check);
AccountingTests.Volume(path,Check);
