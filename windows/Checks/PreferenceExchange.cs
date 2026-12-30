using AnbarPayroll;
using A=SalaryDesktop.Core;

internal static class PreferenceExchange
{
    public static void CheckLegacy(string input)
    {
        var folder=Directory.CreateTempSubdirectory("device-preferences-");
        try{
            var device=new Store(folder.FullName);
            device.Import(input);
            if(device.ReadWorkPreferences().Count!=0)throw new Exception("Imported another device's preferences");

            // نحاكي الترقية من إصدار يخزّن الترتيب داخل الأرشيف وتعديلاته الأحدث بجانبه.
            File.Delete(Path.Combine(device.Root,"device-preferences.json"));
            var pending=new Dictionary<string,byte[]>{{"homePinnedWorkItems",
                PropertyListBytes("health|bankStatement")}};
            File.WriteAllBytes(Path.Combine(device.Active!,"portable-settings.json"),System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(pending));
            var output=Path.Combine(folder.FullName,"export.zip");
            device.ExportBackup(output);
            var settings=device.ReadWorkPreferences();
            if(settings["homePinnedWorkItems"]!="health|bankStatement" || settings["appAppearance"]!="dark")
                throw new Exception("Upgrade lost the device's most recent preferences");
            using(var zip=System.IO.Compression.ZipFile.OpenRead(output))
            using(var stream=zip.GetEntry("settings.json")!.Open())
            using(var metadata=System.Text.Json.JsonDocument.Parse(stream)){
                foreach(var key in new[]{"homePinnedWorkItems","homeTileLayout","bankStatementMonth","windowsContentTextLevel","appAppearance","appNumerals","appTextSize"})
                    if(metadata.RootElement.TryGetProperty(key,out _))throw new Exception("Exported device setting "+key);
                using var source=System.IO.Compression.ZipFile.OpenRead(input);
                using var originalStream=source.GetEntry("settings.json")!.Open();
                using var original=System.Text.Json.JsonDocument.Parse(originalStream);
                foreach(var key in new[]{A.BankReconciliation.SettingsKey,BankCsvLibrary.Key,"reportHeader"})
                    if(original.RootElement.TryGetProperty(key,out var value) &&
                        value.GetString()!=metadata.RootElement.GetProperty(key).GetString())
                        throw new Exception("Export changed accounting setting "+key);
            }
            device.Import(input);
            if(new Store(device.Root).ReadWorkPreferences()["homePinnedWorkItems"]!="health|bankStatement")
                throw new Exception("Legacy restore overwrote local pin order");
        }finally{folder.Delete(true);}
    }

    static byte[] PropertyListBytes(string value)
    {
        using var buffer=new MemoryStream();
        Claunia.PropertyList.PropertyListParser.SaveAsBinary(new Claunia.PropertyList.NSString(value),buffer);
        return buffer.ToArray();
    }

    public static void Run(string mode,string file)
    {
        string root=Path.Combine(Path.GetTempPath(),"preference-check-"+Guid.NewGuid().ToString("N"));
        try {
            var store=new Store(root,localSections:true);
            const string month="تشرين الثاني 2026";
            const string refundId="ABC00000-0000-4000-8000-000000000001";
            const string appleId="ABC00000-0000-4000-8000-000000000002";
            var payee=new RefundPayee("اسم تجريبي","موظف","قسم تجريبي",month,AccountingTests.Iban("RSHD",1),"مصرف الرشيد","RSHDIQBA123",1500);
            if(mode=="--write-preference-archive"){
                LedgerGrowthChecks.Run();
                var details=System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{
                    ["طريقة الدفع"]="بطاقة",["IBAN"]=payee.Iban,["توطين المصرف"]=payee.Bank,["الرفرنس"]=payee.Bic});
                A.Employee row=new(month,"اسم تجريبي","موظف","قسم تجريبي",15000,null,details,null);
                A.Deduction deduction=new(month,row.Name,"جهة تجريبية",250,"١ / ٢٠٢٦",row.Rank);
                var items=System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,int>{{"الاسمي",500002},{"توقيفات تقاعدية",25000}});
                var contract=new A.Employee(month,"عقد تجريبي للنسخ","عقود","اختبار",0,items,TrustCashChecks.Card,null);
                store.ApplyExcel(new(month,[row,contract],[deduction],[]),null);
                var rosterSource=store.Snapshot(month);
                var people=ContractArchive.List(rosterSource,month).People;
                var approved=ContractSettlement.Edit(people,null,85000,people.Single(),85000).Approve(people);
                store.SaveContractSettlement(rosterSource,month,approved);
                var trust=new A.SalaryTrustEntry(Guid.NewGuid().ToString(),"منتسب أمانة تجريبي","موظف","قسم",2026,11,3600,"","ملاحظة","غير مصروف",false,false,[],null,"2026/11/12");
                var october=trust with {Id=Guid.NewGuid().ToString(),Month=10,Amount=800,ImportedPaymentDate=null};
                var key=A.PersonProfiles.Key(trust.Name);
                store.ImportTrust(new(2,[trust,october],true),store.Active);
                var snapshot=store.Snapshot();
                try { store.PayTrustMonths(snapshot,key,new Dictionary<string,long>{{trust.Id,1200},{october.Id,801}});throw new Exception("Accepted invalid monthly allocation"); }
                catch(InvalidDataException){ if(store.Snapshot().SourcePath!=snapshot.SourcePath)throw new Exception("Partial payout was saved"); }
                store.PayTrustMonths(snapshot,key,new Dictionary<string,long>{{trust.Id,1200},{october.Id,200}});
                try { store.PayTrustMonths(snapshot,key,new Dictionary<string,long>{{trust.Id,100}});throw new Exception("Replayed stale payout"); }
                catch(IOException){}
                var ledger=A.SalaryTrust.ReadFromBackup(store.Snapshot());
                var report=A.SalaryTrustReports.Sheet(ledger,ledger.Entries,"اختبار","كل الأشهر","كل الحالات","");
                var fileBytes=A.SalaryTrustReports.Excel(report,ledger.Entries,true);
                using(var wb=new ClosedXML.Excel.XLWorkbook(new MemoryStream(fileBytes))){
                    var detailsSheet=wb.Worksheet("تفاصيل القيود والصرف");
                    if(detailsSheet.LastRowUsed()?.RowNumber()!=3 || detailsSheet.Cell(2,10).GetValue<long>()!=1200 ||
                        detailsSheet.Cell(3,10).GetValue<long>()!=200)throw new InvalidDataException("Missing monthly payment details in Excel.");
                }
                store.SaveRefund(new RefundBatch(refundId,"جهة تجريبية",new(2026,11,1),"قسم الحسابات",AccountingTests.Iban("RAFB",9),[payee]),store.Active);
                var draft=new RefundBatch(Guid.NewGuid().ToString(),"جهة تجريبية",new(2026,11,1),"","",[]);
                var candidate=RefundBatch.Employee(row);
                draft=draft.SetSearchAmount(candidate,1200);
                store.SaveRefund(draft,store.Active,asDraft:true);
                var restored=store.Refunds().Single(b=>b.ArchiveId=="draft");
                store.SaveRefund(restored.SetSearchAmount(candidate,RefundBatch.ParseAmount("١٬٧٥٠")),store.Active,asDraft:true);
                var csv=new BankCsvBatch(Guid.NewGuid(),"دفعة من ويندوز","sample.xlsx","دافع تجريبي",AccountingTests.Iban("RAFB",9),
                    "وصف تجريبي",[new("مستفيد تجريبي",1200,"مصرف تجريبي","TESTIQBA",AccountingTests.Iban("TEST",1))]);
                store.SaveCsvBatch(store.Snapshot(),csv.Id,csv);
                store.SaveWorkPreferences(store.Active!,new(){["homePinnedWorkItems"]="salaryTrust|bankStatement",["appAppearance"]="dark",["appNumerals"]="arabicIndic",["appTextSize"]="4",["windowsContentTextLevel"]="2"});
                store.ExportBackup(file);
                using var outgoing=store.OpenWiFiExport(out var stamp);
                using var exported=File.OpenRead(file);
                if(stamp!=store.WorkspaceStamp || outgoing.Position!=0 ||
                    !System.Security.Cryptography.SHA256.HashData(outgoing).SequenceEqual(System.Security.Cryptography.SHA256.HashData(exported)))
                    throw new InvalidDataException("WiFi did not send the verified portable revision");
                if(!store.SearchPeople(row.Name).Any(hit=>hit.Name==row.Name && hit.Payroll && hit.Deductions))
                    throw new InvalidDataException("Search lost a matching source in the portable revision");
                Console.WriteLine("PASS WiFi snapshot equals manual export and unified search retains both sources");
            }else{
                store.Import(file);
                if(store.ReadWorkPreferences().Count!=0)throw new InvalidDataException("Fresh device inherited preferences.");
                store.SaveWorkPreferences(store.Active!,new(){["homePinnedWorkItems"]="bankStatement|salaryTrust",["appAppearance"]="light"});
                store.Import(file);
                var back=store.Snapshot(month);
                var restoredMonth=ContractSettlement.Read(back.SettingsPlists[ContractSettlement.Key])[month];
                if(restoredMonth.Actual!=85000 || restoredMonth.ApprovedRows?.Single().Nominal!=500002 ||
                    ContractArchive.Read(back.SettingsPlists[ContractArchive.Key]).Approvals[month].Single().ApprovedRows?.Single().Withheld!=25000)
                    throw new InvalidDataException("Monthly contract history changed during Apple exchange.");
                var csvBack=BankCsvLibrary.Read(store.Snapshot().SettingsPlists[BankCsvLibrary.Key]).Batches.Single();
                if(csvBack.Name!="دفعة معدلة على الآيفون" || csvBack.Rows.Single().Amount!=2200 || csvBack.Account!=AccountingTests.Iban("RAFB",9))
                    throw new InvalidDataException("CSV batch edits did not survive the iPhone backup.");

                var ledger=A.SalaryTrust.ReadFromBackup(store.Snapshot());
                if(ledger.Entries.Count!=2 || ledger.Entries[0].Amount!=3600 || ledger.Entries[0].ImportedPaymentDate!="2026/11/12" ||
                    ledger.Entries[0].LocallyManaged!=true || !ledger.Entries[0].Payments.Select(p=>p.Amount).SequenceEqual(new long[]{1200,2400}) ||
                    A.SalaryTrust.Remaining(ledger.Entries[0])!=0 || ledger.Entries[1].Month!=10 || A.SalaryTrust.Remaining(ledger.Entries[1])!=500 ||
                    !ledger.Entries[1].Payments.Select(p=>p.Amount).SequenceEqual(new long[]{200,100}) || BackupDetails.Read(store.Active!).Trust is not >0)throw new InvalidDataException("لم يُسترجع ملف الأمانات المستقل.");
                var history=store.Refunds();
                var draft=history.Single(b=>b.ArchiveId=="draft");
                if(draft.People.Single().Amount!=2100||draft.People[0].Bic!=payee.Bic||draft.Account!="")
                    throw new InvalidDataException("لم تصل تعديلات مسودة البحث من الآيفون.");
                var batches=history.Where(b=>b.ArchiveId!="draft").ToDictionary(b=>b.Id);
                if(batches.Count!=2 || batches[refundId].People.Single().Amount!=1500 ||
                    batches[appleId].People.Single().Amount!=2450 || batches.Values.Any(b=>
                        b.People.Single().Iban!=payee.Iban || b.Groups().Single().Code!="RSHD" || b.People.Single().Bic!=payee.Bic))
                    throw new InvalidDataException("لم تنتقل الدفعتان بمبالغهما وحساباتهما.");
                var prefs=store.ReadWorkPreferences();
                if(prefs.Count!=2 || prefs["appAppearance"]!="light" || prefs["homePinnedWorkItems"]!="bankStatement|salaryTrust"
                    || store.Summary(new()).Total!=250 || back.Employees.Count!=2 || back.Employees.Single(e=>e.Name==payee.Name).Net!=15000)
                    throw new InvalidDataException("تعذّر استرجاع تعديلات الآيفون أو تغيرت المبالغ.");
            }
            Console.WriteLine("PASS "+mode);
        }finally{if(Directory.Exists(root))Directory.Delete(root,true);}
    }
}
