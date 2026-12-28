using System.IO.Compression;
using System.Security.Cryptography;
using AnbarPayroll;
using A=SalaryDesktop.Core;

internal static class SectionStorageChecks
{
    sealed class StopExport:IProgress<double>{public void Report(double progress){if(progress>=.5)throw new IOException("cancel");}}

    sealed class SwapExport(string source,string destination):IProgress<double>{
        public bool Replaced {get;private set;}
        public void Report(double progress){
            if(progress!=.5)return;
            var staged=Directory.GetFiles(Path.GetDirectoryName(destination)!,Path.GetFileName(destination)+".*.tmp").Single();
            File.Copy(source,staged,true);
            Replaced=true;
        }
    }

    internal static void Run(string fixtures,Action<bool,string> check){
        var dir=Directory.CreateTempSubdirectory("accounting-sections-");
        string At(string name)=>Path.Combine(dir.FullName,name);
        string Fixture(string name)=>Path.Combine(fixtures,name+".zip");
        static string Digest(string file){using var f=File.OpenRead(file);return Convert.ToHexString(SHA256.HashData(f));}
        static string[] Contents(string path){
            using var zip=ZipFile.OpenRead(path);
            return zip.Entries.OrderBy(e=>e.FullName,StringComparer.Ordinal).Select(e=>{
                using var stream=e.Open();return e.FullName+" "+Convert.ToHexString(SHA256.HashData(stream));
            }).ToArray();
        }
        static void Reject(Action operation){
            try{operation();throw new Exception("unexpected success");}
            catch(Exception e) when(e is IOException or InvalidDataException or UnauthorizedAccessException){}
        }
        try{
            var old=new Store(At("live"));
            old.Import(Fixture("split-approval-trust"));
            old.SaveWorkPreferences(old.Active!,new(){["appAppearance"]="dark"});
            var original=old.Archive;
            var before=Digest(original);
            var store=new Store(old.Root,localSections:true);
            if(OperatingSystem.IsWindows()){
                using(var guard=File.OpenRead(Path.Combine(old.Root,"current")))Reject(store.UpgradeIndex);
                check(store.Active==old.Active && Digest(original)==before,"interrupted migration keeps the original ZIP");
            }
            store.UpgradeIndex();
            string FileIn(string name)=>Path.Combine(store.Active!,name);
            check(File.Exists(FileIn("workspace.json")) && !File.Exists(FileIn(Store.BackupName)) &&
                File.Exists(FileIn("payroll.part")) && File.Exists(FileIn("deductions.part")) &&
                File.Exists(FileIn("trust.part")) && File.Exists(FileIn("books.part")) &&
                store.ReadWorkPreferences()["appAppearance"]=="dark","migration separates local data and keeps device preferences");
            var first=At("first.zip");
            store.ExportBackup(first);
            check(Contents(first).SequenceEqual(Contents(Fixture("split-approval-trust"))),"migration retains every portable entry byte for byte");
            // نقيس ضغط كل ملف في العينة الصغيرة، ونقارن المحتوى المفكوك مستقلاً عن الحجم.
            using(var portable=ZipFile.OpenRead(first)){
                static long Compressed(ZipArchiveEntry entry,CompressionLevel level){
                    if(entry.Length==0 || level==CompressionLevel.NoCompression)return entry.Length;
                    using var output=new MemoryStream();
                    using(var compressed=new DeflateStream(output,level,true))
                    using(var input=entry.Open())input.CopyTo(compressed);
                    return output.Length;
                }
                long localSize=0,portableSize=0;
                foreach(var file in Directory.GetFiles(store.Active!,"*.part")){
                    using var part=ZipFile.OpenRead(file);
                    foreach(var entry in part.Entries){
                        var packed=portable.GetEntry(entry.FullName)!;
                        var localLevel=entry.FullName.EndsWith(".pdf",StringComparison.OrdinalIgnoreCase)
                            ?CompressionLevel.NoCompression:CompressionLevel.Fastest;
                        if(entry.CompressedLength!=Compressed(entry,localLevel) ||
                           packed.CompressedLength!=Compressed(entry,CompressionLevel.Optimal))
                            throw new Exception("Unexpected compression for "+entry.FullName);
                        localSize+=entry.CompressedLength;portableSize+=packed.CompressedLength;
                    }
                }
                check(portableSize<localSize,"portable ZIP uses optimal compression while local sections retain fast writes");
            }
            var person=A.SalaryTrust.ReadFromBackup(store.Snapshot()).Entries.Single();
            var name=person.Name;
            var snap=store.Snapshot();
            var prior=store.Active;
            var payroll=Digest(FileIn("payroll.part"));
            var unchanged=Directory.GetFiles(store.Active!,"*.part").Where(p=>!p.EndsWith("trust.part") && !p.EndsWith("manifest.part"))
                .ToDictionary(p=>Path.GetFileName(p),p=>(Digest(p),File.GetLastWriteTimeUtc(p)));
            var stamp=store.WorkspaceStamp;
            using(var prepared=store.PrepareWorkspace(first,true)){
                void Pay()=>store.PayTrustMonths(snap,A.PersonProfiles.Key(name),new Dictionary<string,long>{{person.Id,1800}});
                if(OperatingSystem.IsWindows()){
                    using(var guard=File.OpenRead(Path.Combine(store.Root,"current")))Reject(Pay);
                    check(prior==store.Active && store.EmployeeDetails(name).Trust.Entries.Single().Payments.Count==0,"interrupted section save leaves the active search index unchanged");
                }
                Pay();
                Reject(Pay);
                Reject(()=>store.ApplyWorkspace(first,stamp,prepared));
                check(unchanged.All(p=>p.Value==(Digest(FileIn(p.Key)),File.GetLastWriteTimeUtc(FileIn(p.Key)))),"payout preserves unrelated sections without rewriting");
                check(A.SalaryTrust.Remaining(store.EmployeeDetails(name).Trust.Entries.Single())==3000 && MonthlyApproval.Read(store.Snapshot()).Count==1,
                    "stale edit and in-flight restore cannot erase a payment");
            }
            var output=At("portable.zip");
            var current=store.ExportBackup(output);
            var expected=Digest(output);
            using(var file=File.OpenRead(output))check(store.VerifyUpload(file,current)==expected.ToLowerInvariant(),"upload matches the exact verified export");
            using(var wrong=File.OpenRead(first))Reject(()=>store.VerifyUpload(wrong,current));
            Reject(()=>store.ExportBackup(output,new StopExport()));
            check(Digest(output)==expected,"interrupted export retains the last good destination");
            var swap=new SwapExport(first,output);
            Reject(()=>store.ExportBackup(output,swap));
            check(swap.Replaced && Digest(output)==expected,"a valid but stale ZIP substituted during assembly is rejected");
            if(OperatingSystem.IsWindows()){
                using(var busy=File.OpenRead(output))Reject(()=>store.ExportBackup(output));
                check(Digest(output)==expected && !Directory.GetFiles(dir.FullName,"*.tmp").Any(),
                    "locked destination keeps the previous backup and removes staging files");
            }
            using(var stop=new CancellationTokenSource()){
                stop.Cancel();
                try{store.OpenWiFiExport(out _,stop.Token,At("cancel.zip")).Dispose();throw new Exception("cancelled transfer opened");}
                catch(OperationCanceledException){}
                check(!File.Exists(At("cancel.zip")) && !File.Exists(At("supporting-hashes.json")),
                    "cancelled Wi-Fi preparation leaves no transfer or index in the destination");
            }
            var receiver=new Store(At("restore"),true);
            using(var transfer=store.OpenWiFiExport(out var wifi,default,At("wifi-sender.zip"))){
                var path=At("wifi.zip");
                using(var file=File.Create(path))transfer.CopyTo(file);
                check(wifi==current && Digest(path)==expected && Contents(path).SequenceEqual(Contents(output)),"Wi-Fi sends the same data as the verified local backup");
                using var ready=receiver.PrepareWorkspace(path,true);
                receiver.ApplyWorkspace(path,receiver.WorkspaceStamp,ready);
            }
            File.WriteAllBytes(Path.Combine(receiver.Active!,"lookup.db"),[1,2,3]);
            receiver.UpgradeIndex();
            check(receiver.SearchPeople(name).Any(h=>h.TrustPaid==1800 && h.OutstandingTrust==3000) &&
                A.SalaryTrust.ReadFromBackup(receiver.Snapshot()).Entries.Single().BookIds!.SequenceEqual(person.BookIds!),
                "verified restore and index recovery preserve payment, balance and book links");
            var reopened=new Store(store.Root,true);
            reopened.UpgradeIndex();
            check(reopened.Active==store.Active && reopened.EmployeeDetails(name).Trust.Entries.Single().Payments.Single().Amount==1800,
                "restart reopens existing sections without repeat migration");
            Reject(()=>reopened.ExportBackup(FileIn("workspace.json")));
            check(reopened.EmployeeDetails(name).Trust.Entries.Count==1,"export cannot overwrite an active section");
            var section=FileIn("deductions.part");
            var bytes=File.ReadAllBytes(section);
            var date=File.GetLastWriteTimeUtc(section);
            try{
                var modified=bytes.ToArray();modified[modified.Length/2]^=1;
                File.WriteAllBytes(section,modified);File.SetLastWriteTimeUtc(section,date);
                Reject(reopened.UpgradeIndex);
                Reject(()=>reopened.ExportBackup(output));
                check(Digest(output)==expected,"same-size section corruption cannot replace the backup");
            }finally{File.WriteAllBytes(section,bytes);File.SetLastWriteTimeUtc(section,date);}
            File.Delete(section);
            Reject(reopened.UpgradeIndex);
            Reject(()=>reopened.ExportBackup(output));
            Reject(()=>reopened.DeleteTrustEntry(reopened.Snapshot(),person.Id));
            check(Digest(output)==expected && Digest(FileIn("payroll.part"))==payroll,"missing section blocks startup, writes and export");
            reopened.RestoreAtStartup(output);
            check(reopened.EmployeeDetails(name).Trust.Entries.Single().Payments.Single().Amount==1800,"explicit recovery from a missing section restores all entries");
            var local=new A.SalaryTrustEntry(Guid.NewGuid().ToString(),"أمانة محلية تجريبية","","",2026,12,65000,"","","",false,false,[]);
            var start=reopened.Snapshot();
            reopened.AppendLocalTrust(start,local);
            var added=reopened.Snapshot();
            var active=reopened.Active;
            Reject(()=>reopened.AppendLocalTrust(added,local with{Id=Guid.NewGuid().ToString()}));
            Reject(()=>reopened.AppendLocalTrust(start,local with{Id=Guid.NewGuid().ToString(),Month=11}));
            check(reopened.Active==active,"duplicate and stale manual trust additions are blocked");
            reopened.PayTrustMonths(added,A.PersonProfiles.Key(local.Name),new Dictionary<string,long>{{local.Id,25000}});
            reopened.ExportBackup(At("manual.zip"));
            var again=new Store(At("manual"),true);
            again.Import(At("manual.zip"));
            var paid=A.SalaryTrust.ReadFromBackup(again.Snapshot()).Entries.Single(e=>e.Id==local.Id);
            check(paid.LocallyManaged==true && A.SalaryTrust.Paid(paid)==25000 && A.SalaryTrust.Remaining(paid)==40000 &&
                again.EmployeeDetails(name).Trust.Entries.Single().Payments.Single().Amount==1800,
                "manual trust addition and partial payment round-trip alongside previous balances");
        }finally{dir.Delete(true);}
    }
}
