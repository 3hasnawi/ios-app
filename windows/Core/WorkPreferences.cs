using System.IO.Compression;
using System.Text.Json;
using Claunia.PropertyList;

namespace AnbarPayroll;

public sealed partial class Store
{
    static readonly string[] PreferenceKeys = ["homePinnedWorkItems", "homeHiddenWorkReports", "appAppearance", "appNumerals", "appTextSize", "windowsContentTextLevel"];
    static readonly HashSet<string> DeviceKeys = [.. PreferenceKeys, "appLanguage", "homePinnedEntityNames", "homeHeadlineDeductions",
        "homeTileLayout", "unifiedRecentSearches", "autoBackupEnabled", "backupSchedule", "bankStatementMonth"];
    string PreferencesPath => Path.Combine(Root,"device-preferences.json");

    Dictionary<string,string> LoadDevicePreferences() =>
        JsonSerializer.Deserialize<Dictionary<string,string>>(File.ReadAllBytes(PreferencesPath))
        ?? throw new InvalidDataException("تعذّرت قراءة إعدادات الجهاز.");

    // تحت قفل المخزن، قبل تبديل النسخة القديمة أو قراءة تفضيلات الجهاز لأول مرة.
    void MigrateDevicePreferences(string? current)
    {
        if(File.Exists(PreferencesPath))return;
        var result=new Dictionary<string,string>();
        if(current is {} revision){
            using var zip=ZipFile.OpenRead(Path.Combine(revision,BackupName));
            var stored=ReadSettings(zip);
            string path=Path.Combine(revision,"portable-settings.json");
            if(File.Exists(path)){
                var changes=JsonSerializer.Deserialize<Dictionary<string,byte[]>>(File.ReadAllBytes(path))
                    ?? throw new InvalidDataException("تعذّرت قراءة التفضيلات السابقة.");
                foreach(var (key,value) in changes)stored[key]=value;
            }
            foreach(var key in PreferenceKeys){
                if(!stored.TryGetValue(key,out var data))continue;
                var value=SalaryDesktop.Core.AccountingPlist.Parse(data);
                if(value is NSString text)result[key]=text.Content;
                if(value is NSNumber number)result[key]=number.ToString();
            }
        }
        SaveDevicePreferences(result);
    }

    void SaveDevicePreferences(Dictionary<string,string> values) =>
        SalaryDesktop.Core.ReportFiles.Save(JsonSerializer.SerializeToUtf8Bytes(values),PreferencesPath,".json");

    public Dictionary<string,string> ReadWorkPreferences()
    {
        if(!File.Exists(PreferencesPath)){
            Directory.CreateDirectory(Root);
            using var lease=new FileStream(Path.Combine(Root,"import.lock"),FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None);
            MigrateDevicePreferences(Active);
        }
        return LoadDevicePreferences();
    }

    public void SaveWorkPreferences(string revision, Dictionary<string,string> values)
    {
        using var lease=new FileStream(Path.Combine(Root,"import.lock"),FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None);
        if(Active!=revision)throw new IOException("تغيّرت النسخة. أعد فتح الإعدادات.");
        MigrateDevicePreferences(revision);
        var preferences=LoadDevicePreferences();
        foreach(var (key,value) in values){
            if(!PreferenceKeys.Contains(key))throw new ArgumentException(nameof(values));
            preferences[key]=value;
        }
        SaveDevicePreferences(preferences);
    }

    static string Stamp(string? revision) => (revision??"empty")+"|"+Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(Array.Empty<byte>()));
    public string WorkspaceStamp => Stamp(Active);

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
            if(digest==lastValidatedUpload)return null;
        }
        return StageWorkspace(archive,progress,default);
    }
    WorkspaceValidation StageWorkspace(string archive,IProgress<string>? progress,CancellationToken token)
    {
        var root=Directory.CreateTempSubdirectory("payroll-sync-check-");
        try {
            var staging=new Store(root.FullName);
            staging.Import(archive,progress,token);
            var verified=staging.Active!;
            lastValidatedUpload=File.ReadAllText(Path.Combine(verified,"archive.sha256"));
            return new WorkspaceValidation(root,verified);
        }catch{root.Delete(true);throw;}
    }
    public void ValidateWorkspace(string archive) { using var verified=PrepareWorkspace(archive,false); }

    public string ApplyWorkspace(string archive,string expected,WorkspaceValidation? verified=null)
    {
        var revision=Active;
        if(Stamp(revision)!=expected)throw new IOException("تغيّرت البيانات أثناء المزامنة.");
        return Stamp(Install(archive,null,default,true,revision,restoring:true,verified:verified));
    }
    public string ExportWorkspace(string destination) => ExportBackup(destination);
    string PortableRevision()
    {
        var revision = Active ?? throw new InvalidOperationException("اختر نسخة أولاً.");
        bool migrateTrust, migrateApprovals, containsPreferences;
        using(var archive=ZipFile.OpenRead(Path.Combine(revision,BackupName))){
            var manifest=ReadJson<System.Text.Json.Nodes.JsonObject>(archive,"manifest.json")!;
            migrateApprovals=(int)manifest["version"]!<BackupReader.ApprovalVersion && (int?)manifest["approvalCount"]>0;
            var settings=ReadSettings(archive);
            if(SalaryDesktop.Core.BankStatementCalculator.FindCorrection(
                settings.GetValueOrDefault(SalaryDesktop.Core.BankStatementCalculator.ManualSettingsKey)) is {} pending)
                throw new InvalidDataException($"راجع المبالغ المضافة في إعدادات كشف البنك لشهر {pending.Month}. {pending.Reason}");
            migrateTrust=archive.GetEntry(BackupReader.TrustFile)==null && settings.ContainsKey(SalaryDesktop.Core.SalaryTrust.SettingsKey);
            containsPreferences=settings.Keys.Any(DeviceKeys.Contains);
        }
        if(migrateTrust)revision=Rewrite(revision,null,null);
        else if(migrateApprovals || containsPreferences)
            revision=SaveUnindexedSettings(ReadSnapshot([],null,Path.Combine(revision,BackupName)),new Dictionary<string,byte[]>());
        return revision;
    }

    // لا تكفي بصمة الحفظ المحلي، إذ يُسمح محلياً بحذف آخر قيد وإبقاء دفتر فارغ.
    string CheckPortable(FileStream file,string revision,CancellationToken token=default)
    {
        var digest=VerifyArchive(file,revision,token);
        if(digest==lastValidatedUpload)return digest;
        using var staged=StageWorkspace(file.Name,null,token);
        if(File.ReadAllText(Path.Combine(staged.Revision,"archive.sha256"))!=digest)
            throw new InvalidDataException("تغيّر ملف النسخة أثناء التحقق.");
        return digest;
    }

    // Keep the verified export open with FileShare.Read until the helper finishes.
    // WorkspaceStamp identifies a local revision, never the SHA of the ZIP itself.
    public string VerifyUpload(FileStream export,string stamp)
    {
        var revision=Active;
        if(revision==null || Stamp(revision)!=stamp)throw new IOException("تغيّرت البيانات أثناء تجهيز النسخة.");
        CheckRestoredTransfers(Path.Combine(revision,BackupName),export.Name);
        return CheckPortable(export,revision).ToLowerInvariant();
    }

    // يمنع مقبض القراءة تعديل الملف أو حذفه حتى يكتمل إرسال نفس النسخة المفحوصة.
    public FileStream OpenWiFiExport(out string stamp,CancellationToken cancellationToken=default)
    {
        var revision=PortableRevision();
        using var lease=new FileStream(Path.Combine(Root,"import.lock"),FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None);
        if(Active!=revision)throw new IOException("تغيّرت البيانات أثناء تجهيز النسخة.");
        var file=File.OpenRead(Path.Combine(revision,BackupName));
        try {
            CheckPortable(file,revision,cancellationToken);
            stamp=Stamp(revision);
            return file;
        }catch{file.Dispose();throw;}
    }

    public string ExportBackup(string destination,IProgress<double>? progress=null)
    {
        var revision=PortableRevision();
        using var lease = new FileStream(Path.Combine(Root, "import.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        if (Active != revision) throw new IOException("تغيّرت الإعدادات أثناء الحفظ. أعد حفظ النسخة.");
        var temp = destination + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try {
            using var input=File.OpenRead(Path.Combine(revision,BackupName));
            using(var output=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
                var buffer=new byte[128*1024];
                using var hash=System.Security.Cryptography.IncrementalHash.CreateHash(System.Security.Cryptography.HashAlgorithmName.SHA256);
                int last=-1,count;
                while((count=input.Read(buffer))>0){
                    output.Write(buffer,0,count);
                    hash.AppendData(buffer,0,count);
                    int percent=(int)(100m*input.Position/input.Length);
                    if(last!=percent){progress?.Report(percent/100d);last=percent;}
                }
                if(Convert.ToHexString(hash.GetHashAndReset())!=File.ReadAllText(Path.Combine(revision,"archive.sha256")))
                    throw new InvalidDataException("تغيّر ملف النسخة. أُوقف التصدير وحُفظ الملف السابق.");
                output.Flush(true);
            }
            using(var staged=File.OpenRead(temp))CheckPortable(staged,revision);
            File.Move(temp, destination, true);
        } finally { File.Delete(temp); }
        return Stamp(revision);
    }
}
