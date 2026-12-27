using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using AnbarPayroll;

internal static class WindowsUpdateChecks
{
    sealed class ProgressLog : IProgress<int>{
        public readonly List<int> Values=[];
        public void Report(int value)=>Values.Add(value);
    }
    sealed class Handler(Func<HttpRequestMessage,HttpResponseMessage> reply):HttpMessageHandler{
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken token)=>Task.FromResult(reply(request));
    }
    public static async Task Run(string dir,Action<bool,string> check){
        byte[] original="synthetic installer"u8.ToArray();
        byte[] responseBytes=original;
        string tag="windows-v1.0.0",baseUrl="https://github.com/3hasnawi/ios-app/releases/download/";
        string digest="sha256:"+Convert.ToHexString(SHA256.HashData(original));
        string assetUrl=baseUrl+tag+"/"+WindowsRelease.FileName;
        HttpResponseMessage Json(object value)=>new(HttpStatusCode.OK){Content=new StringContent(JsonSerializer.Serialize(value))};
        bool fail=false;
        using var client=new HttpClient(new Handler(request=>{
            var path=request.RequestUri!.AbsolutePath;
            if(fail)return new(HttpStatusCode.ServiceUnavailable);
            if(path.Contains("matching-refs"))return Json(new[]{"build-140",tag,"windows-v0.9.0","windows-v0.12.0-beta","windows-v1.1.0","windows-v3.0.0"}.Select(t=>new{ @ref="refs/tags/"+t}));
            if(path.EndsWith("windows-v3.0.0"))return new(HttpStatusCode.NotFound);
            if(path.EndsWith("windows-v1.1.0"))return Json(new{tag_name="windows-v1.1.0",draft=false,prerelease=true});
            if(path.EndsWith(tag))return Json(new{tag_name=tag,draft=false,prerelease=false,body="تعديل تجريبي",assets=new[]{new{name=WindowsRelease.FileName,state="uploaded",digest,size=original.Length,browser_download_url=assetUrl}}});
            if(request.RequestUri.AbsoluteUri==baseUrl+tag+"/"+WindowsRelease.FileName)return new(HttpStatusCode.OK){Content=new ByteArrayContent(responseBytes)};
            throw new Exception("Unexpected update request "+path);
        }));
        var api=new WindowsUpdates(client);
        var update=await api.LatestAfter(new(0,3,4),default);
        check(WindowsRelease.DisplayVersion(new(1,0,0))=="1.0" && WindowsRelease.DisplayVersion(new(1,1,0))=="1.1" && WindowsRelease.DisplayVersion(new(0,3,4))=="0.3.4","new Windows numbering and legacy versions display correctly");
        check(update?.Version==new Version(1,0,0)&&update.Notes=="تعديل تجريبي","newest published Windows release by numeric version; beta, tags without releases and iPhone tags ignored");
        check(await api.LatestAfter(new(1,0,0),default)==null,"no update for the installed version");
        var folder=Path.Combine(dir,"updates");
        var progress=new ProgressLog();
        string saved=await api.Download(update!,folder,progress,default);
        check(progress.Values.Count>1 && progress.Values[^1]==100 && progress.Values[..^1].All(p=>p<100),"progress reaches 100 only after verification");
        check(File.ReadAllBytes(saved).SequenceEqual(original),"verified installer downloads from the release asset");
        using(var verified=await WindowsUpdates.OpenVerifiedInstaller(update!,saved,default))
            check(verified.Length==original.Length,"staged installer verified again before installation");
        await File.WriteAllBytesAsync(saved,original.Reverse().ToArray());
        try{using var bad=await WindowsUpdates.OpenVerifiedInstaller(update!,saved,default);throw new Exception("changed installer launched");}
        catch(InvalidDataException){check(true,"changed installer rejected before launch");}
        await File.WriteAllBytesAsync(saved,original);
        using(var cancel=new CancellationTokenSource()){
            cancel.Cancel();
            try{await api.Download(update!,folder,null,cancel.Token);throw new Exception("cancelled download continued");}
            catch(OperationCanceledException){check(true,"download cancellation honoured");}
        }
        responseBytes=original.Reverse().ToArray();
        progress.Values.Clear();
        try{await api.Download(update!,folder,progress,default);throw new Exception("tampered installer accepted");}catch(InvalidDataException){}
        check(!progress.Values.Contains(100),"tampered download never reports completion");
        responseBytes=original[..^1];
        try{await api.Download(update!,folder,null,default);throw new Exception("partial installer accepted");}catch(InvalidDataException){}
        check(File.ReadAllBytes(saved).SequenceEqual(original)&&!Directory.EnumerateFiles(folder,"*.part").Any(),"failed downloads preserve the verified file and discard partial contents");
        var installed=new Version(8,23,0);
        check(WindowsRelease.DisplayVersion(installed)=="8.23","previous Windows release keeps its display version");
        foreach(var (channel,label) in new[]{(new Version(9,0,0),"1.0"),(new Version(9,1,0),"1.1")}){
            tag="windows-v"+channel;
            assetUrl=baseUrl+tag+"/"+WindowsRelease.FileName;
            var next=await api.LatestAfter(installed,default);
            check(next?.Version==channel && WindowsRelease.DisplayVersion(next.Version)==label &&
                next.Installer.AbsoluteUri==assetUrl && await api.LatestAfter(channel,default)==null,
                $"Windows {installed} discovers {label} through {tag} without offering a downgrade");
            installed=channel;
        }
        assetUrl="https://example.org/untrusted.exe";
        try{await api.LatestAfter(new(0,1,0),default);throw new Exception("external URL accepted");}catch(InvalidDataException){}
        fail=true;
        try{await api.LatestAfter(new(0,1,0),default);throw new Exception("offline reported as current");}catch(HttpRequestException){check(true,"offline checks and invalid asset URLs never start installation");}
    }
}
