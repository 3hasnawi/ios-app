using System.Text.Json;
using Claunia.PropertyList;

namespace SalaryDesktop.Core;

public sealed record GroupLetterSettings(string Header, string Number, string First, string Second, string Third, string Footer, string? BodyMonth, int? OutgoingMonth, int SignatureOffset, string? BodyTemplate, string? FoodContractReference = null, LetterTemplate? Template = null);
public sealed record LetterDates(string Outgoing,string Committee)
{
    public static LetterDates Resolve(GroupLetterSettings style,DateTimeOffset? issuedAt=null){
        var day=BankReconciliation.BaghdadDay(issuedAt??DateTimeOffset.UtcNow);
        string MonthDate(int month)=>AdaptiveLetterPdf.Eastern(FormattableString.Invariant($" / {month} / {day.Year}"));
        var outgoing=LetterTemplate.FormatDate(style.Template?.OutgoingDate,MonthDate(style.OutgoingMonth??day.Month));
        return new(outgoing,LetterTemplate.FormatDate(style.Template?.CommitteeDate,MonthDate(day.Month)));
    }
    public static int BodyKey(string dataMonth,string? displayMonth){
        int key=MonthNames.SortKey(string.IsNullOrWhiteSpace(displayMonth)?dataMonth:displayMonth.Replace('/',' '));
        if(key==0)throw new InvalidDataException("أدخل شهر المتن والسنة.");
        return key;
    }

}
public static class GroupLetterSettingsReader
{
    public sealed record Committee(string First,string Second,string Third){
        public string First {get;init;} = LetterTemplate.SignerLines(First);
        public string Second {get;init;} = LetterTemplate.SignerLines(Second);
        public string Third {get;init;} = LetterTemplate.SignerLines(Third);
        public GroupLetterSettings Apply(GroupLetterSettings style)=>style with{
            First=First,Second=Second,Third=Third,
            Template=style.Template is {} t?t with{FirstSigner=First,SecondSigner=Second,ThirdSigner=Third}:null};
    }
    public static Committee? BankCommittee(BackupSnapshot snapshot){
        if(!snapshot.SettingsPlists.TryGetValue("transferLetterCustomizations",out var plist))return null;
        if(AccountingPlist.Parse(plist) is not NSData data || data.Bytes.Length==0)return null;
        using var doc=JsonDocument.Parse(data.Bytes);
        return doc.RootElement.TryGetProperty("bankCommittee",out var names)
            ? names.Deserialize<Committee>(LetterTemplate.Json):null;
    }
    public static GroupLetterSettings Read(BackupSnapshot snapshot, TransferGroup group)
    {
        var id = group switch { TransferGroup.Rafidain => "rafidain_group", TransferGroup.OtherBanks => "other_banks_group", _ => throw new InvalidDataException("المجموعة غير صالحة للكتاب.") };
        return Read(snapshot, id);
    }
    public static GroupLetterSettings Read(BackupSnapshot snapshot, string id)
    {
        var saved=ReadStored(snapshot,id);
        var header=LetterTemplate.CompleteHeading(saved.Header);
        return saved with{
            Header=header, First=LetterTemplate.SignerLines(saved.First), Second=LetterTemplate.SignerLines(saved.Second),
            Third=LetterTemplate.SignerLines(saved.Third), Template=saved.Template is {} t ? t with{Header=header} : null};
    }
    static GroupLetterSettings ReadStored(BackupSnapshot snapshot, string id)
    {
        if (id is not ("rafidain_group" or "other_banks_group" or "food_company" or "food_tax" or "tax_social" or "contracts" or "cash_salary" or "ramadi" or "housing" or "water" or "rafidain_anbar" or "treasury_schools" or "treasury_guarantee")) throw new InvalidDataException("نوع الكتاب غير صالح.");
        if (!snapshot.SettingsPlists.TryGetValue("transferLetterCustomizations", out var plist)) return new("", "", "", "", "", "", null, null, 0, null);
        try
        {
            if (AccountingPlist.Parse(plist) is not NSData data) throw new InvalidDataException("صيغة تخصيص الكتب غير صالحة.");
            if (data.Bytes.Length == 0) return new("", "", "", "", "", "", null, null, 0, null);
            using var doc = JsonDocument.Parse(data.Bytes); var root = doc.RootElement;
            var common = root.GetProperty("common");
            JsonElement? item = root.TryGetProperty("individual", out var all) && all.TryGetProperty(id, out var found) ? found : null;
            GroupLetterSettings WithDefaults(GroupLetterSettings style){
                if(item is {} custom && custom.TryGetProperty("manualCommittee",out var manual) && manual.ValueKind==JsonValueKind.True)return style;
                return root.TryGetProperty("bankCommittee",out var names) && names.Deserialize<Committee>(LetterTemplate.Json) is {} committee
                    ? committee.Apply(style):style;
            }
            string? Value(JsonElement element, string key) => element.TryGetProperty(key, out var v) && v.ValueKind != JsonValueKind.Null ? v.GetString() : null;
            string? Effective(string key) => (item is { } x ? Value(x, key) : null) ?? Value(common, key);
            int? offset = item is { } o && o.TryGetProperty("signatureOffset", out var ov) && ov.ValueKind != JsonValueKind.Null ? ov.GetInt32() : common.TryGetProperty("signatureOffset", out var cv) && cv.ValueKind != JsonValueKind.Null ? cv.GetInt32() : null;
            var outgoing = Effective("outgoingMonth"); int? parsed = null;
            if (!string.IsNullOrWhiteSpace(outgoing))
            {
                var digits = TransferPreparation.NormalizeAccount(outgoing);
                if (!int.TryParse(digits, out var n) || n is < 1 or > 12) throw new InvalidDataException("شهر الصادر المحفوظ غير صالح.");
                parsed = n;
            }
            JsonElement template;
            if(item is {} specific&&specific.TryGetProperty("letterTemplate",out template)&&template.ValueKind==JsonValueKind.Object||
                common.TryGetProperty("letterTemplate",out template)&&template.ValueKind==JsonValueKind.Object){
                var formatted=new GroupLetterSettings(Value(template,"header")??"",Value(template,"number")??"",Value(template,"firstSigner")??"",Value(template,"secondSigner")??"",Value(template,"thirdSigner")??"",Value(template,"footer")??"",Effective("bodyMonth"),parsed,template.TryGetProperty("signatureVerticalOffset",out var pos)&&pos.ValueKind==JsonValueKind.Number?pos.GetInt32():0,Value(template,"body"),Value(common,"foodContractReference"));
                return WithDefaults(formatted with { Template = template.Deserialize<LetterTemplate>(LetterTemplate.Json) });
            }
            return WithDefaults(new(Effective("header") ?? "", Value(common, "fixedNumber") ?? "", Effective("committeeFirst") ?? "", Effective("committeeSecond") ?? "", Effective("committeeThird") ?? "", Effective("footer") ?? "", Effective("bodyMonth"), parsed, offset ?? 0, Effective("bodyTemplate"), Value(common, "foodContractReference")));
        }
        catch (Exception ex) when (ex is JsonException or ArgumentException or InvalidOperationException or KeyNotFoundException or FormatException)
        { throw new InvalidDataException("تعذّر قراءة تخصيصات الكتب من النسخة.", ex); }
    }
    public static string? FoodContract(BackupSnapshot snapshot)
    {
        if (!snapshot.SettingsPlists.TryGetValue("transferLetterCustomizations", out var plist)) return null;
        try
        {
            if (AccountingPlist.Parse(plist) is not NSData data) throw new InvalidDataException("صيغة تخصيص الكتب غير صالحة.");
            if (data.Bytes.Length == 0) return null;
            using var doc = JsonDocument.Parse(data.Bytes);
            var common = doc.RootElement.GetProperty("common");
            return common.TryGetProperty("foodContractReference", out var value) && value.ValueKind != JsonValueKind.Null ? value.GetString() : null;
        }
        catch (Exception ex) when (ex is JsonException or ArgumentException or InvalidOperationException or KeyNotFoundException)
        { throw new InvalidDataException("تعذّر قراءة رقم عقد الإطعام.", ex); }
    }
}
