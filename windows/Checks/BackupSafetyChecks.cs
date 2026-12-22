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
        try{
            var source=Load("source");
            var destination=PathIn("backup.zip");
            source.ExportBackup(destination);
            var bytes=File.ReadAllBytes(destination);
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
            var salary=new A.PayrollImportPreview(month,[new A.Employee(month,"اختبار","موظف","قسم",5000,null,null,null)],[],[]);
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
