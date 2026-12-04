using System.IO.Compression;
using System.Text.Json;
using Claunia.PropertyList;

namespace AnbarPayroll;

public sealed partial class Store
{
    const string PendingFile = "portable-settings.json";
    static readonly string[] PreferenceKeys = ["homePinnedWorkItems", "homeHiddenWorkReports", "appAppearance", "appNumerals", "appTextSize", "windowsContentTextLevel"];

    static byte[]? PendingSettings(string? revision)
    {
        if (revision == null) return null;
        var path = Path.Combine(revision, PendingFile);
        return File.Exists(path) ? File.ReadAllBytes(path) : null;
    }

    static Dictionary<string, byte[]> Changes(byte[]? data) => data == null ? new() :
        JsonSerializer.Deserialize<Dictionary<string, byte[]>>(data) ?? throw new InvalidDataException("تعذرت قراءة إعدادات النسخة.");

    public Dictionary<string, string> ReadWorkPreferences()
    {
        var revision = Active;
        if (revision == null) return new();
        using var zip = ZipFile.OpenRead(Path.Combine(revision, BackupName));
        var stored = ReadJson<Dictionary<string, byte[]>>(zip, "settings.json") ?? new();
        var changes = Changes(PendingSettings(revision));
        var result = new Dictionary<string, string>();
        foreach (string key in PreferenceKeys) {
            if (!changes.TryGetValue(key, out var data) && !stored.TryGetValue(key, out data)) continue;
            var value = PropertyListParser.Parse(data);
            if (value is NSString text) result[key] = text.Content;
            if (value is NSNumber number) result[key] = number.ToString();
        }
        return result;
    }

    public void SaveWorkPreferences(string revision, Dictionary<string, string> values)
    {
        using var lease = new FileStream(Path.Combine(Root, "import.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        if (Active != revision) throw new IOException("تغيّرت النسخة. أعد فتح الإعدادات.");
        var changes = Changes(PendingSettings(revision));
        foreach (var (key, value) in values) {
            if (!PreferenceKeys.Contains(key)) throw new ArgumentException(nameof(values));
            changes[key] = Plist(key is "appTextSize" or "windowsContentTextLevel" ? new NSNumber(int.Parse(value, System.Globalization.CultureInfo.InvariantCulture)) : new NSString(value));
        }
        SalaryDesktop.Core.ReportFiles.Save(JsonSerializer.SerializeToUtf8Bytes(changes), Path.Combine(revision, PendingFile), ".json");
    }

    static string Stamp(string? revision,byte[]? pending)
    {
        var changes = Changes(pending);
        if (changes.Remove("appAppearance"))
            pending = changes.Count == 0 ? null : JsonSerializer.SerializeToUtf8Bytes(changes);
        return (revision??"empty")+"|"+Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(pending??[]));
    }
    public string WorkspaceStamp {
        get { var revision=Active; return Stamp(revision,PendingSettings(revision)); }
    }

    public sealed class WorkspaceValidation : IDisposable
    {
        readonly DirectoryInfo temporary;
        internal string Revision { get; }
        internal WorkspaceValidation(DirectoryInfo temporary,string revision)
        {
            this.temporary=temporary;
            Revision=revision;
        }
        public void Dispose() => temporary.Delete(true);
    }

    string? lastValidatedUpload;
    public WorkspaceValidation? PrepareWorkspace(string archive,bool forInstall,IProgress<string>? progress=null)
    {
        var revision=Active;
        if(revision!=null)CheckRestoredTransfers(Path.Combine(revision,BackupName),archive);
        if(!forInstall){
            using var input=File.OpenRead(archive);
            var digest=Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(input));
            var activeHash=revision==null ? null : Path.Combine(revision,"archive.sha256");
            if(digest==lastValidatedUpload || (File.Exists(activeHash) && digest==File.ReadAllText(activeHash!)))
                return null;
        }
        var root=Directory.CreateTempSubdirectory("payroll-sync-check-");
        try {
            var staging=new Store(root.FullName);
            staging.Import(archive,progress);
            var verified=staging.Active!;
            lastValidatedUpload=File.ReadAllText(Path.Combine(verified,"archive.sha256"));
            return new WorkspaceValidation(root,verified);
        }catch{root.Delete(true);throw;}
    }
    public void ValidateWorkspace(string archive) { using var verified=PrepareWorkspace(archive,false); }

    public string ApplyWorkspace(string archive,string expected,string fallbackTheme="system",WorkspaceValidation? verified=null,bool keepDeviceTheme=true)
    {
        var revision=Active;
        var pending=PendingSettings(revision);
        if(Stamp(revision,pending)!=expected)throw new IOException("تغيّرت البيانات أثناء المزامنة.");
        var theme = keepDeviceTheme ? ReadWorkPreferences().GetValueOrDefault("appAppearance") ?? fallbackTheme : null;
        return Stamp(Install(archive,null,default,true,revision,pending,restoring:true,localTheme:theme,verified:verified),null);
    }
    public string ExportBackup(string destination,IProgress<double>? progress=null) => ExportArchive(destination,forWorkspace:false,progress);
    public string ExportWorkspace(string destination) => ExportArchive(destination,forWorkspace:true);
    private string ExportArchive(string destination,bool forWorkspace,IProgress<double>? progress=null)
    {
        var revision = Active ?? throw new InvalidOperationException("اختر نسخة أولاً.");
        bool NeedsRewrite(byte[]? pending) => forWorkspace
            ? Changes(pending).Keys.Any(key => key != "appAppearance")
            : pending != null;
        bool migrateTrust, migrateApprovals;
        using(var archive=ZipFile.OpenRead(Path.Combine(revision,BackupName))){
            var manifest=ReadJson<System.Text.Json.Nodes.JsonObject>(archive,"manifest.json")!;
            migrateApprovals=(int)manifest["version"]!<BackupReader.ApprovalVersion && (int?)manifest["approvalCount"]>0;
            migrateTrust=archive.GetEntry(BackupReader.TrustFile)==null &&
                (ReadJson<Dictionary<string,byte[]>>(archive,"settings.json")?.ContainsKey(SalaryDesktop.Core.SalaryTrust.SettingsKey) ?? false);
        }
        if (migrateTrust) revision = Rewrite(revision, null, null);
        else if(migrateApprovals || NeedsRewrite(PendingSettings(revision)))
            revision=SaveUnindexedSettings(ReadSnapshot([],null,Path.Combine(revision,BackupName)),new Dictionary<string,byte[]>());
        using var lease = new FileStream(Path.Combine(Root, "import.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        if (Active != revision || NeedsRewrite(PendingSettings(revision))) throw new IOException("تغيّرت الإعدادات أثناء الحفظ. أعد حفظ النسخة.");
        var temp = destination + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try {
            if(progress==null)File.Copy(Archive,temp);
            else{
                using var input=File.OpenRead(Archive);
                using var output=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None);
                var buffer=new byte[128*1024];
                int last=-1,count;
                while((count=input.Read(buffer))>0){
                    output.Write(buffer,0,count);
                    int percent=(int)(100m*input.Position/input.Length);
                    if(last!=percent){progress.Report(percent/100d);last=percent;}
                }
            }
            File.Move(temp, destination, true);
        } finally { File.Delete(temp); }
        return Stamp(revision,null);
    }
}
