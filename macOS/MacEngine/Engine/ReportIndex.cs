using AnbarPayroll;
using System.Security.Cryptography;

// Only the read-only report worker uses this cache. The parent has already
// verified the staged ZIP against the immutable local revision.
static class ReportIndex {
    static string Hash(string path){
        using var stream=File.OpenRead(path);
        return Convert.ToHexString(SHA256.HashData(stream));
    }
    public static void Open(Store store,string zip){
        var cache=Environment.GetEnvironmentVariable("MAHASIBI_REPORT_INDEX");
        var digest=Environment.GetEnvironmentVariable("MAHASIBI_REPORT_SHA");
        if(string.IsNullOrEmpty(cache)||string.IsNullOrEmpty(digest)){
            store.ImportForReports(zip);
            return;
        }
        string tag=typeof(Store).Module.ModuleVersionId+" "+typeof(ReportIndex).Module.ModuleVersionId+" "+digest+" ";
        var receipt=cache+".stamp";
        var id=Guid.NewGuid().ToString("N");
        var folder=Path.Combine(store.Root,id);
        var db=Path.Combine(folder,"lookup.db");
        try{
            if(File.Exists(receipt)&&File.Exists(cache)){
                var marker=File.ReadAllText(receipt);
                if(marker.StartsWith(tag,StringComparison.Ordinal)){
                    Directory.CreateDirectory(folder);
                    File.Copy(cache,db);
                    if(marker==tag+Hash(db)){
                        File.WriteAllText(Path.Combine(folder,"archive.sha256"),digest.ToUpperInvariant());
                        File.WriteAllText(Path.Combine(store.Root,"current"),id);
                        File.Move(zip,Path.Combine(folder,Store.BackupName));
                        return;
                    }
                }
            }
        }catch(Exception e) when(e is IOException or UnauthorizedAccessException){}
        if(Directory.Exists(folder)){
            File.Delete(Path.Combine(store.Root,"current"));
            Directory.Delete(folder,true);
        }
        store.ImportForReports(zip);
        // Publish only a closed, standalone index. A partial or obsolete
        // pair is a cache miss, never a reason to skip the ZIP import.
        string source=Path.Combine(store.Active!,"lookup.db");
        if(File.Exists(source+"-wal")||File.Exists(source+"-journal"))return;
        string temp=cache+"."+id;
        try{
            File.Copy(source,temp);
            string marker=tag+Hash(temp);
            File.Move(temp,cache,true);
            File.WriteAllText(temp,marker);
            File.Move(temp,receipt,true);
        }catch(Exception e) when(e is IOException or UnauthorizedAccessException){}
        finally{try{File.Delete(temp);}catch(IOException){}catch(UnauthorizedAccessException){}}
    }
}
