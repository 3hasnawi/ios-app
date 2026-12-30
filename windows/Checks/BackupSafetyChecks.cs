using AnbarPayroll;
using A=SalaryDesktop.Core;

internal static class BackupSafetyChecks
{
    sealed class Interrupted : IProgress<double>
    {
        public void Report(double value)=>throw new IOException("interrupted copy");
    }

    public static void Run(string fixtures,Action<bool,string> check)
    {
        var root=Directory.CreateTempSubdirectory("payroll-safety-");
        string PathIn(string name)=>Path.Combine(root.FullName,name);
        string Fixture(string name)=>Path.Combine(fixtures,name+".zip");
        Store Load(string name,string source="valid"){
            var store=new Store(PathIn(name));
            store.Import(Fixture(source));
            return store;
        }
        void Reject(Action action,string label){
            try{action();}
            catch(InvalidDataException){check(true,label);return;}
            throw new Exception(label);
        }
        void CheckPayouts(){
            foreach(var variant in new[]{"embedded-trust","separate-trust","approved-with-trust","split-approval-trust","segmented-trust"}){
                var store=Load("payout-"+variant,variant);
                var source=store.Snapshot();
                var entry=A.SalaryTrust.ReadFromBackup(source).Entries.Single();
                var key=A.PersonProfiles.Key(entry.Name);
                void Pay()=>store.PayTrustMonths(source,key,new Dictionary<string,long>{{entry.Id,1800}});
                if(variant=="split-approval-trust"){
                    var revision=store.Active;
                    // Interrupt publication after the staged archive and profile index have changed.
                    if(OperatingSystem.IsWindows()){
                        using(var locked=File.OpenRead(Path.Combine(store.Root,"current"))){
                            try{Pay();throw new Exception("replaced locked revision");}
                            catch(Exception e) when(e is IOException or UnauthorizedAccessException){}
                        }
                        check(store.Active==revision && store.EmployeeDetails(entry.Name).Trust.Entries.Single().Payments.Count==0 &&
                            A.SalaryTrust.ReadFromBackup(store.Snapshot()).Entries.Single().Payments.Count==0,
                            "interrupted payout leaves both the live index and archive untouched");
                    }
                }
                Pay();
                try{Pay();throw new Exception("replayed payout");}catch(IOException){}
                var paid=store.EmployeeDetails(entry.Name).Trust.Entries.Single();
                check(A.SalaryTrust.Remaining(paid)==3000 && store.SearchPeople(entry.Name).Any(h=>h.TrustPaid==1800 && h.OutstandingTrust==3000),
                    "profile and search agree after partial payout · "+variant);
                var note=new A.SalaryTrustPayment(Guid.NewGuid().ToString(),3000,"123","2026-11-29","صرف");
                store.EditTrust(store.Snapshot(),paid with {Payments=[..paid.Payments,note]});
                var export=PathIn("paid-"+variant+".zip");
                var stamp=store.ExportBackup(export);
                using(var stream=File.OpenRead(export))store.VerifyUpload(stream,stamp);
                var receiver=new Store(PathIn("receiver-"+variant));
                using(var ready=receiver.PrepareWorkspace(export,true))receiver.ApplyWorkspace(export,receiver.WorkspaceStamp,ready);
                var restored=receiver.EmployeeDetails(entry.Name).Trust.Entries.Single();
                check(restored.Payments.SequenceEqual(paid.Payments.Append(note)) && A.SalaryTrust.Remaining(restored)==0 &&
                    restored.BookIds!.SequenceEqual(entry.BookIds!) && restored.LocallyManaged==true &&
                    MonthlyApproval.Read(receiver.Snapshot()).Count==MonthlyApproval.Read(source).Count,
                    "payout history, reference, book links and approvals survive restore · "+variant);
                if(variant=="split-approval-trust"){
                    using var zip=System.IO.Compression.ZipFile.OpenRead(export);
                    check(zip.GetEntry("ledger-part-0-0.bin")!=null,"payout keeps the existing segmented approval");
                }
            }
        }
        try{
            CheckPayouts();
            const string november="تشرين الثاني 2026";
            var protectedStore=Load("protected-restore","refunds");
            var beforeRestore=protectedStore.Active;
            var beforeBytes=File.ReadAllBytes(protectedStore.Archive);
            foreach(var bad in new[]{"bad-iban","bad-local","missing-rows","invalid-date","bad-person"}){
                Reject(()=>protectedStore.Import(Fixture(bad)),"reject malformed payload with valid digest · "+bad);
                check(beforeRestore==protectedStore.Active && beforeBytes.SequenceEqual(File.ReadAllBytes(protectedStore.Archive)) &&
                    protectedStore.Refunds().Count==2,"failed import preserves prior archive and draft · "+bad);
            }
            foreach(var bad in new[]{"bad-iban","missing-rows"}){
                // Simulate an old installation that already accepted the bad archive.
                var prior=Load("prior-"+bad);
                var priorExport=PathIn("safe-"+bad+".zip");
                var originalBytes=File.ReadAllBytes(prior.Archive);
                File.WriteAllBytes(priorExport,originalBytes);
                var invalid=File.ReadAllBytes(Fixture(bad));
                File.WriteAllBytes(prior.Archive,invalid);
                File.WriteAllText(Path.Combine(prior.Active!,"archive.sha256"),Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(invalid)));
                Reject(()=>prior.ExportBackup(priorExport),"export preflight rejects malformed legacy contents · "+bad);
                Reject(()=>prior.OpenWiFiExport(out _).Dispose(),"Wi-Fi preflight rejects malformed legacy contents · "+bad);
                check(File.ReadAllBytes(priorExport).SequenceEqual(originalBytes),"rejected export preserves good backup · "+bad);
            }
            check(Load("local-account","local-only").Snapshot().Accounts.Single().LocalAccount=="000000000000001",
                "legacy local-only account remains readable");
            // Simulate a previously installed revision, not a new import. Only
            // unindexed manual settings differ from valid.zip.
            Reject(()=>protectedStore.Import(Fixture("fractional-bank")),"incoming fractional leave cannot replace the active archive");
            var legacy=Load("legacy-fraction");
            File.Copy(Fixture("fractional-bank"),legacy.Archive,true);
            File.WriteAllText(Path.Combine(legacy.Active!,"archive.sha256"),Convert.ToHexString(
                System.Security.Cryptography.SHA256.HashData(File.ReadAllBytes(legacy.Archive))));
            var legacySnapshot=legacy.Snapshot(november);
            var originalAmounts=A.BankStatementCalculator.Manual(legacySnapshot,november);
            var originalRevision=legacy.Active;
            var protectedExport=PathIn("previous.zip");
            File.Copy(Fixture("valid"),protectedExport);
            try{legacy.ExportBackup(protectedExport);throw new Exception("exported a fractional bank entry");}
            catch(InvalidDataException ex) when(ex.Message.Contains(november)){}
            check(originalAmounts.AccumulatedLeave==12.5m && legacy.Active==originalRevision &&
                File.ReadAllBytes(protectedExport).SequenceEqual(File.ReadAllBytes(Fixture("valid"))),
                "legacy fractional amount remains readable and cannot replace a good backup");
            Reject(()=>legacy.OpenWiFiExport(out _).Dispose(),"incompatible legacy month blocked on Wi-Fi");
            var expired=legacySnapshot with{Months=[]};
            var pending=A.BankStatementCalculator.FindCorrection(expired.SettingsPlists[A.BankStatementCalculator.ManualSettingsKey]);
            check(pending?.Month==november && pending.Amounts.AccumulatedLeave==12.5m &&
                A.BankStatementCalculator.UpdatedManualJson(expired,november,new(13,0,0)).Length>0,
                "legacy invalid month remains correctable after payroll retention");
            Reject(()=>A.BankStatementCalculator.UpdatedManualJson(expired,"شهر غير موجود",new(13,0,0)),
                "cannot add manual amounts to an absent month");
            var payer=A.TransferPreparation.Payer(legacySnapshot);
            legacy.SaveBankStatementSettings(legacySnapshot,november,originalAmounts with{AccumulatedLeave=13},payer.Name,payer.Iban);
            legacy.ExportBackup(protectedExport);
            var corrected=new Store(PathIn("corrected"));
            corrected.Import(protectedExport);
            check(A.BankStatementCalculator.Manual(corrected.Snapshot(november),november).AccumulatedLeave==13,
                "explicitly corrected amount survives transfer");

            var split=Load("split","split-approval");
            var before=split.Active;
            var frozen=MonthlyApproval.Read(split.Snapshot(november)).Single();
            bool Original(MonthlyApproval a)=>a.Id==frozen.Id && a.CancelledAt==null &&
                a.Files.Single(x=>x.Ext=="pdf").Data.SequenceEqual(File.ReadAllBytes(Path.Combine(fixtures,"original-book.pdf"))) &&
                a.Files.Single(x=>x.Ext=="csv").Data.SequenceEqual("test,100\r\n"u8.ToArray());
            check(Original(frozen) && split.Active==before && File.ReadAllBytes(split.Archive).SequenceEqual(File.ReadAllBytes(Fixture("split-approval"))),
                "v17 segmented approval reads original PDF and CSV without rewriting the archive");
            const string october="تشرين الأول 2026";
            var another=frozen with{Id=Guid.NewGuid(),Period=202610,Month=october};
            split.PersistApproval(split.Snapshot(),another,false);
            var reopened=new Store(split.Root);
            reopened.ChangeApproval(reopened.Snapshot(),another,true);
            var returned=new Store(PathIn("split-return"));
            split.ExportBackup(protectedExport);
            returned.Import(protectedExport);
            var both=MonthlyApproval.Read(returned.Snapshot());
            check(both.Count==2 && Original(both.Single(x=>x.Month==november)) &&
                both.Single(x=>x.Month==october).CancelledAt!=null && returned.Summary(new(Year:2026,Month:11)).Total==580000,
                "approval and cancellation keep unrelated original files and totals after reopen");

            var source=Load("source");
            var destination=PathIn("backup.zip");
            source.ExportBackup(destination);
            var bytes=File.ReadAllBytes(destination);
            using(var upload=File.OpenRead(destination)){
                var digest=source.VerifyUpload(upload,source.WorkspaceStamp);
                check(digest==Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(bytes)),
                    "resume identity is the verified export hash rather than the Windows workspace stamp");
                try{using var writer=File.OpenWrite(destination);throw new Exception("export changed during upload");}
                catch(IOException){check(true,"upload read lease prevents modification");}
            }
            using(var wrong=File.OpenRead(Fixture("damaged")))
                Reject(()=>source.VerifyUpload(wrong,source.WorkspaceStamp),"cannot resume from a different or damaged export");
            try{source.ExportBackup(destination,new Interrupted());throw new Exception("ignored interruption");}
            catch(IOException e) when(e.Message=="interrupted copy"){}
            var revision=source.Active;
            File.Copy(Fixture("damaged"),source.Archive,true);
            Reject(source.UpgradeIndex,"startup rejects a changed archive even with a usable index");
            Reject(()=>source.ExportBackup(destination),"direct export rejects damaged source");
            Reject(()=>source.ExportBackup(destination,new Progress<double>()),"progress export rejects damaged source");
            Reject(()=>source.OpenWiFiExport(out _).Dispose(),"Wi-Fi rejects damaged source");
            Reject(()=>source.ValidateWorkspace(source.Archive),"cloud validation rejects damaged source");
            const string month="كانون الأول 2026";
            var salary=new A.PayrollImportPreview(month,[new A.Employee(month,"اختبار","موظف","قسم",5000,null,TrustCashChecks.Card,null)],[],[]);
            Reject(()=>source.ApplyExcel(salary,revision),"payroll import cannot re-sign previously damaged deductions");
            check(source.Active==revision && bytes.SequenceEqual(File.ReadAllBytes(destination)) &&
                  !Directory.EnumerateFiles(root.FullName,"*.tmp").Any(),"failed exports preserve the last good backup without temporary files");
            var clean=new Store(PathIn("clean"));
            clean.Import(destination);
            clean.ApplyExcel(salary,clean.Active);
            clean.ExportBackup(destination);
            var reader=new Store(PathIn("reader"));
            reader.Import(destination);
            check(reader.Find(new Filters()).Sum(x=>x.Amount)==2260000,"clean payroll addition preserves all previous deductions after restore");

            var lost=Load("lost","refunds");
            var old=lost.Archive;
            File.Delete(Path.Combine(lost.Root,"current"));
            Reject(lost.UpgradeIndex,"missing pointer with existing revisions is not an empty workspace");
            Reject(()=>lost.Import(Fixture("valid")),"ordinary import cannot collect an unidentified revision");
            lost.RestoreAtStartup(Fixture("valid"));
            lost.ApplyExcel(salary,lost.Active);
            check(File.ReadAllBytes(old).SequenceEqual(File.ReadAllBytes(Fixture("refunds"))),"unidentified original survives explicit recovery and later writes");
            var broken=Load("broken");
            var index=Path.Combine(broken.Active!,"lookup.db");
            File.WriteAllBytes(index,[1,2,3]);
            broken.UpgradeIndex();
            check(broken.Months().Count==4 && File.ReadAllBytes(broken.Archive).SequenceEqual(bytes),"index is rebuilt from intact archive");
            var original=broken.Archive;
            File.WriteAllBytes(original,[1,2,3]);
            File.WriteAllBytes(Path.Combine(broken.Active!,"lookup.db"),[1,2,3]);
            Reject(()=>broken.RestoreAtStartup(Fixture("damaged")),"emergency recovery still verifies the replacement");
            check(broken.Archive==original,"failed recovery does not switch revisions");
            broken.RestoreAtStartup(Fixture("valid"));
            check(broken.Months().Count==4 && File.Exists(original),"recovery isolates an unreadable archive and index");
            var normal=Load("normal","refunds");
            var previous=normal.Active!;
            using(var prepared=normal.PrepareWorkspace(destination,true)){
                var stamp=normal.WorkspaceStamp;
                Reject(()=>normal.ApplyWorkspace(Fixture("approved"),stamp,prepared),"changed file cannot replace a verified restore");
                check(normal.Active==previous,"rejected restore keeps current revision");
                normal.ApplyWorkspace(destination,stamp,prepared);
                check(normal.Active!=previous && !Directory.Exists(previous),"ordinary replacement creates no additional local rollback copy");
            }

            var bank=new Store(PathIn("bank"));
            var tid=Guid.NewGuid().ToString();
            bank.ImportTrust(new(2,[new A.SalaryTrustEntry(tid,"أمانة تجريبية","موظف","قسم",2026,11,4800,"","","",false,false,[])],true),null);
            var day=new DateOnly(2026,11,1);
            var movement=new A.BankMovement(Guid.NewGuid(),day,"حركة تجريبية",55000,A.MovementDirection.Credit);
            var period=new A.BankPeriod(Guid.NewGuid(),"تشرين الثاني 2026",day,day.AddDays(29),0,"أ","ب",null,null,[movement]);
            bank.SaveBank(bank.BankSnapshot(),[period]);
            bank.DeleteTrustEntry(bank.Snapshot(),tid);
            bank.ExportBackup(destination);
            bank.ValidateWorkspace(destination);
            var restored=new Store(PathIn("restored"));
            using(var ready=restored.PrepareWorkspace(destination,true))
                restored.ApplyWorkspace(destination,restored.WorkspaceStamp,ready);
            var actual=A.BankReconciliation.ReadFromBackup(restored.BankSnapshot()).Single();
            var entry=actual.Movements.Single();
            check(actual.Id==period.Id && entry.Id==movement.Id && entry.Amount==55000 && entry.Direction==movement.Direction &&
                  entry.Date==day,"bank-only backup restores period and movement after deleting last trust entry");
            var safe=File.ReadAllBytes(destination);
            bank.SaveBank(bank.BankSnapshot(),[]);
            Reject(()=>bank.ExportBackup(destination),"empty local ledger cannot replace an existing backup");
            Reject(()=>bank.ValidateWorkspace(bank.Archive),"matching local hash alone is insufficient for cloud upload");
            Reject(()=>bank.OpenWiFiExport(out _).Dispose(),"empty local ledger cannot be sent over Wi-Fi");
            check(safe.SequenceEqual(File.ReadAllBytes(destination)),"bank-only backup survives rejected empty export");

            var from=Load("sender");
            var to=Load("receiver");
            var person=new RefundPayee("اختبار","موظف","قسم",period.Month,AccountingTests.Iban("RAFB",2),"الرافدين","RAFBIQBA123",100000);
            var id=Guid.NewGuid();
            var batch=new RefundBatch(id.ToString().ToUpperInvariant(),"اختبار",day,"اختبار",AccountingTests.Iban("RAFB",1),[person]);
            from.SaveRefund(batch,from.Active);
            var json=from.ReadSharedRefund(id);
            to.ApplySharedRefund(id,json,"");
            var draft=batch with{Id=id.ToString(),ArchiveId="draft",People=[person with{Amount=145000}]};
            to.SaveRefund(draft,to.Active,asDraft:true);
            var saved=to.SaveRefundRecord(to.Refunds(draftOnly:true).Single(),to.Active);
            var created=to.Refunds(archiveId:saved.ArchiveId).Single();
            check(Guid.Parse(created.Id)!=id && created.People.Single().Amount==145000 && to.ReadSharedRefund(id)==json,
                "finishing a draft with the same logical ID preserves the synced record and selects the new one");
            to.ExportBackup(destination);
            reader.Import(destination);
            var batches=reader.Refunds();
            check(batches.Count==2 && batches.Select(b=>Guid.Parse(b.Id)).Distinct().Count()==2 &&
                  batches.Sum(b=>b.People.Sum(p=>p.Amount))==245000 && reader.ReadSharedRefund(id)==json,
                "both logical refund identities and amounts survive export and import");
        }finally{root.Delete(true);}
    }
}
