using System.Security.Cryptography;
using System.Text;
using AnbarPayroll;
using A=SalaryDesktop.Core;

internal static class TransferSafetyChecks
{
    const string Month="تشرين الثاني 2026";
    const string Payer="IQ34RAFB123000000000001",Receiver="IQ96RDBA123000000000001";

    public static void Run(string fixtures,Action<bool,string> check)
    {
        var root=Directory.CreateTempSubdirectory("transfer-safety-");
        string Local(string name)=>Path.Combine(root.FullName,name);
        string Fixture(string label)=>Path.Combine(fixtures,"apple-"+label+".zip");
        bool Reject(Action action,params string[] details){
            try{action();return false;}
            catch(InvalidDataException e){return details.All(d=>e.Message.Contains(d,StringComparison.Ordinal));}
        }
        try{
            var store=new Store(Local("restore"));
            foreach(var label in new[]{"absent-local","empty-local","null-local","empty-draft","whole-reward"}){
                var source=Fixture(label);
                var stamp=store.WorkspaceStamp;
                using(var ready=store.PrepareWorkspace(source,true))store.ApplyWorkspace(source,stamp,ready);
                var destination=Local(label+".zip");
                var revision=store.ExportBackup(destination);
                using var upload=File.OpenRead(destination);
                var expected=File.ReadAllBytes(source);
                var digest=Convert.ToHexStringLower(SHA256.HashData(expected));
                var copy=new Store(Local(label));
                copy.Import(destination);
                var snapshot=copy.Snapshot(Month);
                var batch=copy.Refunds().Single(b=>b.ArchiveId!="draft");
                var draft=copy.Refunds(true);
                check(store.VerifyUpload(upload,revision)==digest && expected.SequenceEqual(File.ReadAllBytes(copy.Archive)) &&
                    snapshot.Accounts.Single().Iban==Receiver && batch.Groups().Single().Total==25000 &&
                    (label is "empty-draft" or "whole-reward"?draft.Single().People.Count==0:draft.Count==0) &&
                    A.BankStatementCalculator.Manual(snapshot,Month).EmployeeRewards==(label=="empty-draft"?0:13),
                    "Apple valid restore, verified upload and exact return · "+label);
            }
            var before=store.Active;
            var prior=File.ReadAllBytes(store.Archive);
            var originalDraft=store.Refunds(true).Single().ArchiveDigest;
            var good=Local("last-good.zip");
            File.WriteAllBytes(good,prior);
            foreach(var label in new[]{"numeric-iban","numeric-local","no-saved-rows","no-draft-rows","bad-date",
                                       "missing-name","unknown-bic","no-heading","fractional-reward"}){
                var path=Fixture(label);
                string[] fields=label=="fractional-reward"?[Month,"مكافآت المنتسبين"]:[];
                check(Reject(()=>store.ValidateWorkspace(path),fields) && Reject(()=>store.Import(path),fields) &&
                    Reject(()=>store.RestoreAtStartup(path),fields) && store.Active==before &&
                    File.ReadAllBytes(store.Archive).SequenceEqual(prior) && store.Refunds(true).Single().ArchiveDigest==originalDraft,
                    "Apple invalid archive blocked before activation, previous bytes and draft intact · "+label);
                // Simulate a legacy installation with an authentic receipt for a malformed payload.
                var old=new Store(Local("old-"+label));
                old.Import(Fixture("whole-reward"));
                var invalid=File.ReadAllBytes(path);
                File.WriteAllBytes(old.Archive,invalid);
                File.WriteAllText(Path.Combine(old.Active!,"archive.sha256"),Convert.ToHexString(SHA256.HashData(invalid)));
                using(var file=File.OpenRead(old.Archive)){
                    check(Reject(()=>old.VerifyUpload(file,old.WorkspaceStamp),fields) &&
                        Reject(()=>old.OpenWiFiExport(out _).Dispose(),fields) && Reject(()=>old.ExportBackup(good),fields) &&
                        prior.SequenceEqual(File.ReadAllBytes(good)) && invalid.SequenceEqual(File.ReadAllBytes(old.Archive)),
                        "Apple invalid archive blocked for upload, Wi-Fi and replacement · "+label);
                }
            }

            var history=new Store(Local("legacy-approval"));
            var historical=Path.Combine(fixtures,"legacy-conflict.zip");
            history.Import(historical);
            var frozen=MonthlyApproval.Read(history.Snapshot()).Single();
            check(frozen.Entries.Single().Account?.Swift=="RAFBIQBA" &&
                File.ReadAllBytes(historical).SequenceEqual(File.ReadAllBytes(history.Archive)),
                "historical approval with bank conflict is readable and unchanged");
            history.ChangeApproval(history.Snapshot(),frozen,true);
            check(MonthlyApproval.Read(history.Snapshot()).Single().CancelledAt!=null,
                "legacy conflict does not block explicit cancellation");

            var other=new A.ExecutionAccount("مصرف تجريبي",Receiver,"مصرف الرشيد","RDBAIQBA",null);
            var first=new A.ExecutionAccount("الرافدين",AccountingTests.Iban("RAFB",14),"الرافدين / فرع آخر","RAFBIQBA",null);
            var date=new DateOnly(2026,11,12);
            A.TransferEntry Entry(A.ExecutionAccount a,A.TransferGroup group)=>new(a.Entity,Month,a.Entity,25000,1,0,a,group,null,false);
            var plan=new A.TransferSnapshot(Month,"دافع تجريبي",Payer,
                [Entry(first,A.TransferGroup.Rafidain),Entry(other,A.TransferGroup.OtherBanks)],[]);
            var firstFile=A.GroupLetterPreparation.Prepare(plan,A.TransferGroup.Rafidain,date).Csv;
            var secondFile=A.GroupLetterPreparation.Prepare(plan,A.TransferGroup.OtherBanks,date).Csv;
            var record=new MonthlyApproval(Guid.NewGuid(),202611,Month,1,null,50000,[],["تنبيه آخر"],plan.Payer,Payer,
                [new(first.Entity,null,first,25000,"rafidain"),new(other.Entity,null,other,25000,"otherBanks")],null,
                [new("الأولى","csv",firstFile),new("الثانية","csv",secondFile)]);
            foreach(var code in new[]{"RAFBIQBA","RAFBIQBA123"}){
                var bad=other with{Swift=code};
                var pending=record with{Entries=[record.Entries[0],record.Entries[1] with{Account=bad}],Files=[record.Files[0]]};
                check(Reject(()=>store.ChangeApproval(store.Snapshot(Month),pending,false),other.Entity,"SWIFT") &&
                    store.Active==before && MonthlyApproval.Read(store.Snapshot()).Count==0 && prior.SequenceEqual(File.ReadAllBytes(store.Archive)),
                    "approval with warnings cannot bypass second bank conflict · "+code);
            }
            foreach(var code in new[]{"RDBAIQBA","RDBAIQBA123"}){
                var updated=other with{Swift=code};
                var matching=plan with{Entries=[plan.Entries[0],Entry(updated,A.TransferGroup.OtherBanks)]};
                var actualCsv=A.GroupLetterPreparation.Prepare(matching,A.TransferGroup.OtherBanks,date).Csv;
                var approved=record with{Id=Guid.NewGuid(),Entries=[record.Entries[0],record.Entries[1] with{Account=updated}],
                    Files=[record.Files[0],record.Files[1] with{Data=actualCsv}]};
                store.PersistApproval(store.Snapshot(Month),approved,false);
                var saved=MonthlyApproval.Read(store.Snapshot()).Single(a=>a.CancelledAt==null);
                check(saved.Files[0].Data.SequenceEqual(firstFile) && saved.Files[1].Data.SequenceEqual(actualCsv) &&
                    saved.Warnings.Single()=="تنبيه آخر" && saved.Entries.Sum(e=>e.Amount)==50000,
                    "ordinary warnings and valid approval preserved · "+code);
                store.ChangeApproval(store.Snapshot(Month),saved,true);
            }
            var local=other with{Iban="",Swift="",LocalAccount="000000000000001"};
            var localOnly=record with{Entries=[new(local.Entity,null,local,25000,"anbar")],Required=25000,Files=[]};
            store.PersistApproval(store.Snapshot(Month),localOnly,false);
            store.ChangeApproval(store.Snapshot(Month),localOnly,true);
            check(MonthlyApproval.Read(store.Snapshot()).All(a=>a.CancelledAt!=null),"local-only approval and cancellation remain available");

            var text=Encoding.UTF8.GetString(firstFile)+"\r\n"+Encoding.UTF8.GetString(secondFile).Split("\r\n")[1];
            var target=Local("saved.csv");
            var original=Encoding.UTF8.GetBytes(text);
            File.WriteAllBytes(target,original);
            foreach(var (index,value) in new[]{(3,"IQ00"+Payer[4..]),(4,"0"),(4,"-1"),(4,"12.5"),(4,"1e3"),(4,""),(5,"USD"),
                                                (6,"RAFBIQBA"),(6,"RAFBIQBA123"),(8,"IQ00"+Receiver[4..]),(10,"SHAR")}){
                var rows=text.Split("\r\n");
                var fields=rows[2].Split('|');
                fields[index]=value;
                rows[2]=string.Join('|',fields);
                var modified=Encoding.UTF8.GetBytes(string.Join("\r\n",rows));
                check(Reject(()=>A.ReportFiles.Save(A.TransferPreparation.CheckSavedCsv(modified),target,".csv"),"الصف 3") &&
                    original.SequenceEqual(File.ReadAllBytes(target)),"blocked row 3, kept existing file · "+index+"="+value);
            }
            foreach(var valid in new[]{text,"\uFEFF"+text.Replace("RDBAIQBA","RDBAIQBA123").Replace("\r\n","\n")+"\n"}){
                var bytes=Encoding.UTF8.GetBytes(valid);
                A.ReportFiles.Save(A.TransferPreparation.CheckSavedCsv(bytes),target,".csv");
                check(bytes.SequenceEqual(File.ReadAllBytes(target)),"saved CSV preserves names, references, amounts and original bytes");
            }
        }finally{root.Delete(true);}
    }
}
