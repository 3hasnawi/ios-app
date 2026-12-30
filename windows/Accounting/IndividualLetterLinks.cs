using System.Text.Json;
using Claunia.PropertyList;

namespace SalaryDesktop.Core;

public sealed record IndividualLetterLink(string Title, string? AccountKey, string? Iban, string? LocalAccount,[property:System.Text.Json.Serialization.JsonIgnore(Condition=System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)] bool? Inactive=null);

public static class IndividualLetterLinks
{
    private static readonly JsonSerializerOptions Options = new() { PropertyNameCaseInsensitive = true, PropertyNamingPolicy = JsonNamingPolicy.CamelCase };
    public static IndividualLetterLink FromEntry(TransferEntry entry) => new(PayrollAnalysis.Normalize(entry.Title),
        entry.Account is null ? null : PayrollAnalysis.Normalize(entry.Account.Entity),
        entry.Account is null ? null : TransferPreparation.NormalizeAccount(entry.Account.Iban),
        entry.Account?.LocalAccount is null ? null : TransferPreparation.NormalizeAccount(entry.Account.LocalAccount));
    public static Dictionary<string, IndividualLetterLink> Read(BackupSnapshot snapshot)
    {
        if (!snapshot.SettingsPlists.TryGetValue("transferLetterEntityLinks", out var plist)) return new(StringComparer.Ordinal);
        try
        {
            if (AccountingPlist.Parse(plist) is not NSData data) throw new InvalidDataException("صيغة ربط الكتب غير صالحة.");
            if (data.Bytes.Length == 0) return new(StringComparer.Ordinal);
            var result = JsonSerializer.Deserialize<Dictionary<string, IndividualLetterLink>>(data.Bytes, Options) ?? throw new JsonException();
            if (result.Count > 1000 || result.Any(p => p.Value is null || string.IsNullOrWhiteSpace(p.Value.Title) || p.Key.Length > 100 || p.Value.Title.Length > 1000)) throw new InvalidDataException("روابط الكتب غير صالحة.");
            return result;
        }
        catch (Exception ex) when (ex is JsonException or ArgumentException or IndexOutOfRangeException or OverflowException)
        { throw new InvalidDataException("تعذّر قراءة روابط الكتب المحفوظة.", ex); }
    }
    public static TransferEntry? Resolve(BackupSnapshot snapshot, string id, IReadOnlyList<TransferEntry> candidates, Func<string?>? referenceAccount = null)
    {
        if (id is not ("housing" or "water" or "ramadi" or "rafidain_anbar")) return null;
        var eligible = candidates.Where(e => e.Group == TransferGroup.Anbar && e.Id.StartsWith("deduction|", StringComparison.Ordinal)
            && (id == "rafidain_anbar" ? TransferPreparation.IsDirectAnbar(e.Title) : e.Account != null));
        string? Account(TransferEntry entry) => entry.Account is null ? null : id == "ramadi"
            ? TransferPreparation.NormalizeAccount(entry.Account.Iban) : TransferPreparation.LocalAccount(entry.Account);
        var links = Read(snapshot);
        if (links.TryGetValue(id, out var link))
        {
            if(link.Inactive==true)return null;
            var exact = eligible.Where(e => FromEntry(e) == (link with{Inactive=null})).Take(2).ToArray();
            if (exact.Length > 0) return exact.Length == 1 ? exact[0] : null;
            if (id == "rafidain_anbar" || IndividualAccountCustomization.Read(snapshot,id) is not {} custom) return null;
            var prior = id == "ramadi" ? link.Iban : link.LocalAccount ??
                (link.Iban != null && TransferPreparation.ValidIban(link.Iban) ? TransferPreparation.NormalizeAccount(link.Iban)[^15..] : null);
            if (prior == null || (custom.Original != prior && custom.Original != custom.Value)) return null;
            eligible = eligible.Where(e => FromEntry(e).Title == link.Title && FromEntry(e).AccountKey == link.AccountKey
                && custom.Source == e.Title && Account(e) == TransferPreparation.NormalizeAccount(custom.Value));
        }
        else if (id != "rafidain_anbar")
        {
            var reference = referenceAccount?.Invoke();
            if (string.IsNullOrEmpty(reference)) return null;
            eligible = eligible.Where(e => Account(e) == reference);
        }
        var matches = eligible.Take(2).ToArray();
        return matches.Length == 1 ? matches[0] : null;
    }
    public static byte[] Encode(Dictionary<string, IndividualLetterLink> links)
    {
        using var memory = new MemoryStream(); PropertyListParser.SaveAsBinary(new NSData(JsonSerializer.SerializeToUtf8Bytes(links, Options)), memory); return memory.ToArray();
    }
}
