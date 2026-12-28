using System.IO.Compression;
using System.Text.Json;
using System.Text.Json.Nodes;
using Claunia.PropertyList;

namespace AnbarPayroll;

// File indexes are local to one archive. User-controlled names never become paths.
internal static class BackupSettings
{
    internal const int Version=17, Chunk=8_000_000;
    internal const string Prefix="ledger-part-", Index="ledger-parts.json";
    internal sealed record Part(string Kind,string Key,int Size);
    static readonly JsonSerializerOptions Json=new(JsonSerializerDefaults.Web){RespectRequiredConstructorParameters=true};
    internal static string Name(int i,int j)=>FormattableString.Invariant($"{Prefix}{i}-{j}.bin");
    static int Chunks(int bytes)=>1+(bytes-1)/Chunk;
    static byte[] Wrap<T>(T value)=>Store.Plist(new NSData(JsonSerializer.SerializeToUtf8Bytes(value,Json)));
    static InvalidDataException Invalid()=>new("فهرس ملفات الدفاتر أو أحد أجزائه غير صالح.");

    // Fast edits reuse the payroll index. Check the staged ZIP before the
    // previous revision can be retired, without inflating large ledgers again.
    internal static IReadOnlyList<Part> VerifyPartLayout(LocalArchive zip,JsonElement manifest){
        var index=zip.GetEntry(Index);
        var members=zip.Entries.Where(e=>e.FullName.StartsWith(Prefix,StringComparison.Ordinal))
            .ToDictionary(e=>e.FullName,StringComparer.Ordinal);
        if(manifest.GetProperty("version").GetInt32()!=Version){
            if(index!=null || members.Count!=0)throw Invalid();
            return [];
        }
        if(index==null || (index.Length>32_000_000 && index.Length>Math.Max(1L,members.Count)*8192L))throw Invalid();
        using var stream=index.Open();
        var parts=JsonSerializer.Deserialize<List<Part>>(stream,Json)??throw Invalid();
        for(int i=0;i<parts.Count;i++){
            int size=parts[i].Size;
            if(size<=0 || Chunks(size)>members.Count)throw Invalid();
            for(int j=0;j<Chunks(size);j++)
                if(!members.Remove(Name(i,j),out var entry) || entry.Length!=Math.Min(Chunk,size-j*Chunk))throw Invalid();
        }
        if(members.Count!=0)throw Invalid();
        return parts;
    }

    // Keep segmented data byte-for-byte when only an inline template changed.
    // Any split template, device preference or capacity change uses the full writer.
    internal static byte[]? InlineBook(LocalArchive zip,IReadOnlyDictionary<string,byte[]> changes,ISet<string> deviceKeys){
        var entry=zip.GetEntry(Index);
        if(entry==null || entry.Length>32_000_000)return null;
        using var stream=entry.Open();
        var parts=JsonSerializer.Deserialize<List<Part>>(stream,Json)??throw Invalid();
        if(parts.Any(p=>p.Kind=="setting" && (changes.ContainsKey(p.Key)||deviceKeys.Contains(p.Key))))return null;
        using var data=zip.GetEntry("settings.json")!.Open();
        var settings=JsonSerializer.Deserialize<Dictionary<string,byte[]>>(data)??throw Invalid();
        foreach(var key in deviceKeys)settings.Remove(key);
        foreach(var (key,value) in changes)settings[key]=value;
        if(settings.Values.Sum(b=>(long)b.Length)>40_000_000)return null;
        var bytes=JsonSerializer.SerializeToUtf8Bytes(settings,Json);
        return bytes.Length<=64_000_000 ? bytes:null;
    }

    internal static byte[] Write(Dictionary<string,byte[]> settings,JsonObject manifest,Action<string,byte[]> write)
    {
        var parts=new List<Part>();
        void Add(string kind,string key,byte[] data){
            int i=parts.Count;
            parts.Add(new(kind,key,data.Length));
            for(int offset=0,j=0;offset<data.Length;j++){
                int count=Math.Min(Chunk,data.Length-offset);
                write(Name(i,j),offset==0 && count==data.Length?data:data.AsSpan(offset,count).ToArray());
                offset+=count;
            }
        }
        if(settings.TryGetValue(ContractSettlement.Key,out var settlements)){
            var book=ContractSettlement.Read(settlements);
            foreach(var (month,row) in book.OrderBy(p=>p.Key,StringComparer.Ordinal))
                Add("settlement",month,JsonSerializer.SerializeToUtf8Bytes(row,Json));
            settings[ContractSettlement.Key]=Wrap(new Dictionary<string,ContractSettlement>());
        }
        if(settings.TryGetValue(ContractArchive.Key,out var archive)){
            var book=ContractArchive.Read(archive);
            foreach(var (month,rows) in book.Sources.OrderBy(p=>p.Key,StringComparer.Ordinal))
                Add("payroll",month,JsonSerializer.SerializeToUtf8Bytes(rows,Json));
            foreach(var (month,rows) in book.Approvals.OrderBy(p=>p.Key,StringComparer.Ordinal))
                Add("history",month,JsonSerializer.SerializeToUtf8Bytes(rows,Json));
            settings[ContractArchive.Key]=new ContractArchive().Encode();
        }
        long remaining=settings.Values.Sum(b=>(long)b.Length);
        foreach(var pair in settings.OrderByDescending(p=>p.Value.Length).ThenBy(p=>p.Key,StringComparer.Ordinal).ToList()){
            if(remaining<=40_000_000)break;
            if(pair.Key is ContractArchive.Key or ContractSettlement.Key)continue;
            Add("setting",pair.Key,pair.Value);
            remaining-=pair.Value.Length;
            settings.Remove(pair.Key);
        }
        var inline=JsonSerializer.SerializeToUtf8Bytes(settings,Json);
        if(inline.Length>64_000_000){
            foreach(var (key,data) in settings.ToArray()){
                if(key is ContractArchive.Key or ContractSettlement.Key)continue;
                Add("setting",key,data);
                settings.Remove(key);
            }
            inline=JsonSerializer.SerializeToUtf8Bytes(settings,Json);
        }
        if(parts.Count>0 || (int?)manifest["version"]==Version){
            var index=JsonSerializer.SerializeToUtf8Bytes(parts,Json);
            write(Index,index);
            manifest["version"]=Version;
        }
        return inline;
    }

    static Dictionary<string,byte[]> ReadInline(LocalArchive zip){
        var entry=zip.GetEntry("settings.json")??throw Invalid();
        if(entry.Length>64_000_000)throw Invalid();
        using var stream=entry.Open();
        return JsonSerializer.Deserialize<Dictionary<string,byte[]>>(stream)??throw Invalid();
    }
    internal static Dictionary<string,byte[]> ReadBankSettings(LocalArchive zip,JsonElement manifest,CancellationToken token=default){
        token.ThrowIfCancellationRequested();
        // لا نفكّ دفاتر العقود لمعاينة المصرف. عند تجزئة إعداد نعود إلى القارئ الكامل.
        if(manifest.GetProperty("version").GetInt32()!=Version ||
           VerifyPartLayout(zip,manifest).Any(p=>p.Kind is not ("payroll" or "history" or "settlement")))
            return Read(zip,manifest,token);
        var settings=ReadInline(zip);
        settings.Remove(ContractArchive.Key);
        settings.Remove(ContractSettlement.Key);
        token.ThrowIfCancellationRequested();
        return settings;
    }
    internal static Dictionary<string,byte[]> Read(LocalArchive zip,JsonElement manifest,CancellationToken token=default){
        token.ThrowIfCancellationRequested();
        var settings=ReadInline(zip);
        token.ThrowIfCancellationRequested();
        bool indexed=manifest.GetProperty("version").GetInt32()==Version;
        var index=zip.GetEntry(Index);
        if(indexed!=(index!=null))throw Invalid();
        var members=zip.Entries.Where(e=>e.FullName.StartsWith(Prefix,StringComparison.Ordinal)).ToDictionary(e=>e.FullName,StringComparer.Ordinal);
        if(!indexed){if(members.Count!=0)throw Invalid();return settings;}
        if(settings.ContainsKey(SalaryDesktop.Core.SalaryTrust.SettingsKey))throw Invalid();
        if(index!.Length>32_000_000 && index.Length>Math.Max(1L,members.Count)*8192L)throw Invalid();
        using var indexStream=index.Open();
        var parts=JsonSerializer.Deserialize<List<Part>>(indexStream,Json)??throw Invalid();
        var settlements=new Dictionary<string,ContractSettlement>();
        var archive=new ContractArchive();
        bool hasSettlements=settings.TryGetValue(ContractSettlement.Key,out var ledger);
        bool hasArchive=settings.TryGetValue(ContractArchive.Key,out var raw);
        if(hasSettlements && ContractSettlement.Read(ledger).Count!=0)throw Invalid();
        if(hasArchive){
            var embedded=ContractArchive.Read(raw);
            if(embedded.Sources.Count!=0 || embedded.Approvals.Count!=0)throw Invalid();
        }
        for(int i=0;i<parts.Count;i++){
            var p=parts[i];
            if(p.Size<=0 || string.IsNullOrEmpty(p.Key) || Chunks(p.Size)>members.Count)throw Invalid();
            using var data=new MemoryStream();
            for(int j=0;j<Chunks(p.Size);j++){
                token.ThrowIfCancellationRequested();
                if(!members.Remove(Name(i,j),out var member) || member.Length!=Math.Min(Chunk,p.Size-j*Chunk))throw Invalid();
                using var input=member.Open();
                var buffer=new byte[(int)member.Length];
                input.ReadExactly(buffer);
                if(input.ReadByte()!=-1)throw Invalid();
                data.Write(buffer);
            }
            data.Position=0;
            bool accepted=p.Kind switch {
                "setting" when p.Key is not (ContractSettlement.Key or ContractArchive.Key)=>settings.TryAdd(p.Key,data.ToArray()),
                "settlement" when hasSettlements=>settlements.TryAdd(p.Key,JsonSerializer.Deserialize<ContractSettlement>(data,Json)??throw Invalid()),
                "payroll" when hasArchive=>archive.Sources.TryAdd(p.Key,JsonSerializer.Deserialize<List<ContractPayrollRow>>(data,Json)??throw Invalid()),
                "history" when hasArchive=>archive.Approvals.TryAdd(p.Key,JsonSerializer.Deserialize<List<ContractSettlement>>(data,Json)??throw Invalid()),
                _=>false
            };
            if(!accepted)throw Invalid();
        }
        token.ThrowIfCancellationRequested();
        if(members.Count!=0)throw Invalid();
        if(hasSettlements)settings[ContractSettlement.Key]=Wrap(settlements);
        if(hasArchive)settings[ContractArchive.Key]=archive.Encode();
        return settings;
    }
}
