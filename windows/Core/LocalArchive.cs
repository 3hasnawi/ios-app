using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace AnbarPayroll;

// Portable archives are ordinary ZIPs. A local revision owns immutable, separately
// verifiable sections. Only the revision pointer is ever replaced in the live store.
internal sealed class LocalArchive : IDisposable
{
    internal const string Catalog="workspace.json";
    internal sealed record Section(string Name,long Length,long Modified,string Digest);
    sealed record DirectoryData(int Version,Section[] Sections);
    readonly List<ZipArchive> opened=[];
    readonly Dictionary<string,ZipArchiveEntry> entries=new(StringComparer.Ordinal);
    readonly Dictionary<string,Section> parts=new(StringComparer.Ordinal);
    readonly string directory;
    internal bool Split {get;}
    internal long Length {get;private set;}
    internal IReadOnlyCollection<ZipArchiveEntry> Entries=>entries.Values;
    internal ZipArchiveEntry? GetEntry(string name)=>entries.GetValueOrDefault(name);
    internal static bool IsLocal(string path)=>Path.GetFileName(path)==Catalog;
    internal static string SectionName(string entry)=>entry switch {
        "manifest.json"=>"manifest", "months.jsonl"=>"months",
        "employees.jsonl"=>"payroll", "payroll-headers.json"=>"headers",
        "deductions.jsonl"=>"deductions", "accounts.jsonl"=>"accounts",
        "staff.jsonl"=>"staff", "refunds.jsonl"=>"refunds",
        "books/index.json"=>"books", BackupReader.TrustFile=>"trust",
        "settings.json"=>"settings", BackupSettings.Index=>"ledgers",
        // Bound the number of open handles even for many thousands of books.
        _ when entry.StartsWith("books/",StringComparison.Ordinal)=>Bucket("pdf",entry),
        _ when entry.StartsWith(BackupSettings.Prefix,StringComparison.Ordinal)=>Bucket("ledger",entry),
        _=>"other"
    };
    static string Bucket(string group,string name)=>group+(SHA256.HashData(Encoding.UTF8.GetBytes(name))[0]%32).ToString("x2");
    static InvalidDataException Invalid()=>new("تعذّر التحقق من أحد أقسام البيانات المحلية. لم يتم استبدال البيانات.");
    static string Part(string dir,string section)=>Path.Combine(dir,section+".part");
    internal static string Hash(string file,CancellationToken token=default){
        using var stream=new FileStream(file,FileMode.Open,FileAccess.Read,FileShare.Read,262144,FileOptions.SequentialScan);
        return Digest(stream,token);
    }
    static string Digest(Stream stream,CancellationToken token){
        using var hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var buffer=System.Buffers.ArrayPool<byte>.Shared.Rent(262144);
        try{
            int n;
            while((n=stream.Read(buffer,0,buffer.Length))>0){token.ThrowIfCancellationRequested();hash.AppendData(buffer,0,n);}
            return Convert.ToHexString(hash.GetHashAndReset());
        }finally{System.Buffers.ArrayPool<byte>.Shared.Return(buffer,true);}
    }
    internal static void Durable(string path,byte[] bytes){
        using var stream=new FileStream(path,FileMode.Create,FileAccess.Write,FileShare.None);
        stream.Write(bytes);stream.Flush(true);
    }
    internal static LocalArchive Open(string path,bool verify=false,CancellationToken token=default)=>new(path,verify,token);
    LocalArchive(string path,bool verify,CancellationToken token){
        directory=Path.GetDirectoryName(Path.GetFullPath(path))!;
        Split=IsLocal(path);
        void Read(string file,string? section){
            var zip=ZipFile.OpenRead(file);
            opened.Add(zip);
            foreach(var e in zip.Entries)
                if(!entries.TryAdd(e.FullName,e) || section!=null && SectionName(e.FullName)!=section)throw Invalid();
        }
        try{
            if(!Split){
                Read(path,null);
                Length=new FileInfo(path).Length;
                return;
            }
            var bytes=File.ReadAllBytes(path);
            if(Convert.ToHexString(SHA256.HashData(bytes))!=File.ReadAllText(Path.Combine(directory,"archive.sha256")))throw Invalid();
            var data=JsonSerializer.Deserialize<DirectoryData>(bytes);
            if(data is not {Version:1,Sections:{Length:>0 and <=96}})throw Invalid();
            Length=bytes.Length;
            foreach(var part in data.Sections){
                token.ThrowIfCancellationRequested();
                if(part==null || string.IsNullOrEmpty(part.Name) || !part.Name.All(char.IsAsciiLetterOrDigit) ||
                    !parts.TryAdd(part.Name,part) || part.Digest?.Length!=64)throw Invalid();
                var file=Part(directory,part.Name);
                var info=new FileInfo(file);
                if(!info.Exists || info.Length!=part.Length || info.Attributes.HasFlag(FileAttributes.ReparsePoint))throw Invalid();
                Read(file,part.Name);
                if((verify || info.LastWriteTimeUtc.Ticks!=part.Modified) && Hash(file,token)!=part.Digest)throw Invalid();
                Length+=info.Length;
            }
            if(!parts.ContainsKey("manifest") || !entries.ContainsKey("manifest.json"))throw Invalid();
        }catch{Dispose();throw;}
    }
    public void Dispose(){foreach(var zip in opened)zip.Dispose();}
    internal (string File,string Digest)? StaffSource=>parts.TryGetValue("staff",out var s)?(Part(directory,s.Name),s.Digest):null;

    // Keep the hash and file identity of every unchanged section. Never open a
    // hard-linked file for writing; a replacement is always created separately.
    internal void CloneTo(string stage){
        if(!Split)throw Invalid();
        foreach(var s in parts.Values)Store.LinkOrCopy(Part(directory,s.Name),Part(stage,s.Name),s.Digest);
        File.Copy(Path.Combine(directory,Catalog),Path.Combine(stage,Catalog));
        File.Copy(Path.Combine(directory,"archive.sha256"),Path.Combine(stage,"archive.sha256"));
    }
    static void CatalogFor(string stage,IEnumerable<Section> sections){
        var bytes=JsonSerializer.SerializeToUtf8Bytes(new DirectoryData(1,sections.OrderBy(s=>s.Name,StringComparer.Ordinal).ToArray()));
        Durable(Path.Combine(stage,Catalog),bytes);
        Durable(Path.Combine(stage,"archive.sha256"),Encoding.ASCII.GetBytes(Convert.ToHexString(SHA256.HashData(bytes))));
    }
    static Section Describe(string file,string name){
        var info=new FileInfo(file);
        return new(name,info.Length,info.LastWriteTimeUtc.Ticks,Hash(file));
    }
    static CompressionLevel LocalLevel(string name)=>name.EndsWith(".pdf",StringComparison.OrdinalIgnoreCase)
        ?CompressionLevel.NoCompression:CompressionLevel.Fastest;
    static void Copy(ZipArchiveEntry entry,ZipArchive target,CompressionLevel level,CancellationToken token){
        using var src=entry.Open();
        // Preserve the member time so two exports of one revision are byte-identical.
        var member=target.CreateEntry(entry.FullName,level);
        member.LastWriteTime=entry.LastWriteTime;
        using var dest=member.Open();
        var buffer=System.Buffers.ArrayPool<byte>.Shared.Rent(131072);
        try{
            long total=0;int count;
            while((count=src.Read(buffer,0,buffer.Length))>0){
                token.ThrowIfCancellationRequested();dest.Write(buffer,0,count);total+=count;
            }
            if(total!=entry.Length)throw Invalid();
        }finally{System.Buffers.ArrayPool<byte>.Shared.Return(buffer,true);}
    }
    internal void Pack(string file,CancellationToken token){
        token.ThrowIfCancellationRequested();
        using var output=new FileStream(file,new FileStreamOptions{
            Mode=FileMode.CreateNew,Access=FileAccess.Write,Share=FileShare.None,
            Options=FileOptions.SequentialScan,BufferSize=131072
        });
        using(var zip=new ZipArchive(output,ZipArchiveMode.Create,true))
            // الضغط الأقوى للنسخة المحمولة فقط. تبقى كتابة الأقسام المحلية سريعة.
            foreach(var entry in Entries)Copy(entry,zip,CompressionLevel.Optimal,token);
        output.Flush(true);
    }
    internal void CompareContents(LocalArchive other,CancellationToken token){
        if(entries.Count!=other.entries.Count)throw Invalid();
        var left=new byte[131072];var right=new byte[left.Length];
        foreach(var (key,entry) in entries){
            var copy=other.GetEntry(key);
            if(copy==null || copy.Length!=entry.Length)throw Invalid();
            using var a=entry.Open();using var b=copy.Open();
            for(long remaining=entry.Length;remaining>0;){
                token.ThrowIfCancellationRequested();
                int n=(int)Math.Min(left.Length,remaining);
                a.ReadExactly(left,0,n);b.ReadExactly(right,0,n);
                if(!left.AsSpan(0,n).SequenceEqual(right.AsSpan(0,n)))throw Invalid();
                remaining-=n;
            }
            if(a.ReadByte()!=-1 || b.ReadByte()!=-1)throw Invalid();
        }
    }
    internal static void Separate(string file,CancellationToken token){
        var dir=Path.GetDirectoryName(file)!;
        using(var source=Open(file)){
            var sections=new List<Section>();
            foreach(var group in source.Entries.GroupBy(e=>SectionName(e.FullName))){
                var path=Part(dir,group.Key);
                using(var output=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
                    using(var zip=new ZipArchive(output,ZipArchiveMode.Create,true))
                        foreach(var e in group)Copy(e,zip,LocalLevel(e.FullName),token);
                    output.Flush(true);
                }
                sections.Add(Describe(path,group.Key));
            }
            CatalogFor(dir,sections);
            using var result=Open(Path.Combine(dir,Catalog));
            source.CompareContents(result,token);
        }
        File.Delete(file);
    }
    internal static void Patch(string path,IReadOnlyDictionary<string,byte[]> updates,List<string> removed){
        Replace(path,updates.ToDictionary(p=>p.Key,p=>(Func<Stream>)(()=>new MemoryStream(p.Value,false)),StringComparer.Ordinal),removed);
    }
    // A full logical rewrite can still retain the physical sections that were
    // not touched. The delta is internal, never accepted from an import.
    internal sealed record Delta(string File,Dictionary<string,byte[]> Kept){
        internal void Apply(string path){
            using var changes=Open(File);
            var replacements=changes.Entries.ToDictionary(e=>e.FullName,e=>(Func<Stream>)e.Open,StringComparer.Ordinal);
            List<string> removed;
            using(var source=Open(path)){
                removed=source.entries.Keys.Where(k=>!replacements.ContainsKey(k) && !Kept.ContainsKey(k)).ToList();
                if(Kept.Keys.Any(k=>replacements.ContainsKey(k) || !source.entries.ContainsKey(k)))throw Invalid();
            }
            Replace(path,replacements,removed);
        }
    }
    static void Replace(string path,Dictionary<string,Func<Stream>> updates,List<string> removed){
        var dir=Path.GetDirectoryName(path)!;
        var changed=updates.Keys.Concat(removed).GroupBy(SectionName).ToArray();
        var exclusions=removed.ToHashSet(StringComparer.Ordinal);
        Dictionary<string,Section> sections;
        using(var source=Open(path)){
            sections=new(source.parts,StringComparer.Ordinal);
            var preserved=source.Entries.Where(e=>!updates.ContainsKey(e.FullName) && !exclusions.Contains(e.FullName))
                .ToLookup(e=>SectionName(e.FullName),StringComparer.Ordinal);
            foreach(var group in changed){
                var old=Part(dir,group.Key);
                if(sections.TryGetValue(group.Key,out var prior) && Hash(old)!=prior.Digest)throw Invalid();
                var temp=old+".next";
                using var file=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None);
                using(var target=new ZipArchive(file,ZipArchiveMode.Create,true)){
                    foreach(var entry in preserved[group.Key])
                        Copy(entry,target,LocalLevel(entry.FullName),default);
                    foreach(var name in group){
                        if(!updates.TryGetValue(name,out var open))continue;
                        using var input=open();
                        using var stream=target.CreateEntry(name,LocalLevel(name)).Open();
                        input.CopyTo(stream);
                    }
                }
                file.Flush(true);
            }
        }
        foreach(var group in changed){
            var old=Part(dir,group.Key);
            var temp=old+".next";
            bool empty;
            using(var zip=ZipFile.OpenRead(temp)){
                empty=zip.Entries.Count==0;
                foreach(var name in group){
                    if(!updates.TryGetValue(name,out var open))continue;
                    using var input=open();
                    var entry=zip.GetEntry(name)??throw Invalid();
                    using var stream=entry.Open();
                    if(Digest(stream,default)!=Digest(input,default))throw Invalid();
                }
            }
            if(empty){File.Delete(temp);File.Delete(old);sections.Remove(group.Key);}
            else{File.Move(temp,old,true);sections[group.Key]=Describe(old,group.Key);}
        }
        CatalogFor(dir,sections.Values);
    }
}
