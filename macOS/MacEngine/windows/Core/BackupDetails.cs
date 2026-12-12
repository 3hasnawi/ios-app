using System.IO.Compression;
using System.Text.Json;
using SalaryDesktop.Core;

namespace AnbarPayroll;

public sealed record BackupDetails(long Total, DateTimeOffset? Created, DateTimeOffset? Imported,
    long Payroll, long Deductions, long Staff, long Books, long Accounts, long Refunds, long Months,
    long Settings, long? Trust, long TrustBeforeCompression, long Other)
{
    internal const string ImportReceipt = "backup-imported-at.json";

    public static BackupDetails Read(string revision)
    {
        using var file = File.OpenRead(Path.Combine(revision, Store.BackupName));
        using var zip = new ZipArchive(file, ZipArchiveMode.Read);
        long Size(string name) => zip.GetEntry(name)?.CompressedLength ?? 0;
        long payroll = Size("employees.jsonl") + Size("payroll-headers.json");
        long deductions = Size("deductions.jsonl"), staff = Size("staff.jsonl"), months = Size("months.jsonl");
        long books = zip.Entries.Where(e => e.FullName.StartsWith("books/", StringComparison.Ordinal)).Sum(e => e.CompressedLength);
        long accounts = Size("accounts.jsonl"), refunds = Size("refunds.jsonl"), settings = Size("settings.json") + Size(BackupSettings.Index) + zip.Entries.Where(e=>e.FullName.StartsWith(BackupSettings.Prefix,StringComparison.Ordinal)).Sum(e=>e.CompressedLength);
        long? storedTrust = zip.GetEntry(BackupReader.TrustFile)?.CompressedLength;
        long trust = 0;
        using (var stream = zip.GetEntry("settings.json")!.Open())
        using (var json = JsonDocument.Parse(stream))
            if (json.RootElement.TryGetProperty(SalaryTrust.SettingsKey, out var value))
                trust = value.GetBytesFromBase64().LongLength;
        if(zip.GetEntry(BackupReader.TrustFile)?.Length==0 && zip.GetEntry(BackupSettings.Index) is {} index){
            using var partsStream=index.Open();
            var parts=JsonSerializer.Deserialize<List<BackupSettings.Part>>(partsStream,new JsonSerializerOptions(JsonSerializerDefaults.Web))!;
            for(int i=0;i<parts.Count;i++){
                var part=parts[i];
                if(part.Kind!="setting" || part.Key!=SalaryTrust.SettingsKey)continue;
                trust=part.Size;
                int chunks=1+(part.Size-1)/BackupSettings.Chunk;
                if(part.Size<=0 || chunks>zip.Entries.Count)throw new InvalidDataException();
                for(int j=0;j<chunks;j++){
                    var member=zip.GetEntry(BackupSettings.Name(i,j))??throw new InvalidDataException();
                    settings-=member.CompressedLength;
                    storedTrust+=member.CompressedLength;
                }
            }
        }
        using var manifestStream = zip.GetEntry("manifest.json")!.Open();
        using var manifest = JsonDocument.Parse(manifestStream);
        var created = manifest.RootElement.TryGetProperty("createdAt", out var date) && date.TryGetDouble(out var seconds)
            ? BackupSnapshot.IosDate(seconds) : null;
        var receipt = Path.Combine(revision, ImportReceipt);
        DateTimeOffset? imported = File.Exists(receipt) ? JsonSerializer.Deserialize<DateTimeOffset>(File.ReadAllText(receipt)) : null;
        return new(file.Length, created, imported, payroll, deductions, staff, books, accounts, refunds, months, settings, storedTrust, trust,
            file.Length - payroll - deductions - staff - books - accounts - refunds - months - settings - (storedTrust ?? 0));
    }
}
