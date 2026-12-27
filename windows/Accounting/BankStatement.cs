using System.Collections.Concurrent;
using System.Globalization;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.Json.Nodes;
using Claunia.PropertyList;

namespace SalaryDesktop.Core;

public sealed record BankManualAmounts(decimal AccumulatedLeave, decimal EmployeeRewards, decimal SingleList)
{
    public decimal Total => AccumulatedLeave + EmployeeRewards + SingleList;
    public void ValidateForSave()
    {
        Validate();
        static void Whole(decimal amount,string label)
        {
            if (decimal.Truncate(amount)!=amount) throw new InvalidDataException($"راجع {label}، أدخل المبلغ بالدينار دون كسور.");
        }
        Whole(AccumulatedLeave,"الإجازات المتراكمة");
        Whole(EmployeeRewards,"مكافآت المنتسبين");
        Whole(SingleList,"مجموع البنود المضافة");
        if (Total > SalaryTrust.Maximum)
            throw new InvalidDataException("مجموع المبالغ اليدوية أكبر من الحد المسموح.");
    }
    internal void Validate()
    {
        const decimal limit = 9_007_199_254_740_991m;
        if (AccumulatedLeave is < 0 or > limit || EmployeeRewards is < 0 or > limit || SingleList is < 0 or > limit)
            throw new InvalidDataException("أحد المبالغ اليدوية خارج الحدود المقبولة.");
    }
}
public sealed record BankAddition(Guid Id, string Title, decimal Amount, string Category = "")
{
    // Older reconciliation entries use the source "single" within their own month.
    public static readonly Guid LegacyId = Guid.Parse("4ecf55c9-47bb-4286-a79c-81efcf8db7fa");
    public string SourceKey => Id == LegacyId ? "single" : "custom|" + Id.ToString("N");
    public string Label => Category.Length == 0 ? Title : Category + " · " + Title;
    public void Validate()
    {
        if (Id == Guid.Empty || string.IsNullOrWhiteSpace(Title) || Title.Length > 80 ||
            Title.Any(char.IsControl) || Title.Trim() != Title || string.IsNullOrWhiteSpace(PayrollAnalysis.Normalize(Title)))
            throw new InvalidDataException("أدخل عنواناً واضحاً للبند من سطر واحد حتى ٨٠ حرفاً.");
        if (Category == null || Category.Length > 40 || Category.Any(char.IsControl) || Category.Trim() != Category)
            throw new InvalidDataException("راجع تصنيف البند، الحد الأعلى ٤٠ حرفاً.");
        if (Amount <= 0 || Amount > SalaryTrust.Maximum || Amount != decimal.Truncate(Amount))
            throw new InvalidDataException("أدخل مبلغاً موجباً بالدينار دون كسور.");
    }
}

public sealed record BankSummary(string Month, decimal Cash, decimal Card, decimal Unclassified, int UnclassifiedCount,
    int MissingNet, decimal BankDeductions, decimal ExecutionDeductions, int ExecutionCount, int MissingExecutionAmounts,
    decimal ContractNominal, decimal ContractRetirement, int ContractCount, int MissingContractNominal,
    IReadOnlyDictionary<string, decimal> Breakdown, BankManualAmounts Manual, IReadOnlyList<string> Warnings, IReadOnlyList<string> TransferWarnings)
{
    public decimal? FoodPayrollTotal { get; init; }
    public TreasuryGuarantee Treasury { get; init; } = TreasuryGuarantee.Empty;
    public decimal Net => Cash + Card + Unclassified;
    public decimal ContractNominalShare => decimal.Ceiling(ContractNominal * 0.12m);
    public ContractOverride? ManualContractOverride { get; init; }
    public decimal CalculatedContractContribution => ContractNominalShare + ContractRetirement;
    public bool ContractOverrideStale => ManualContractOverride is { } manual && !manual.Matches(this);
    public decimal? ApprovedContractTotal => ManualContractOverride is { } manual && manual.Matches(this) ? manual.Total : null;
    public int UnreviewedContractNominal => ApprovedContractTotal.HasValue ? 0 : MissingContractNominal;
    public decimal ContractContribution => ApprovedContractTotal ?? CalculatedContractContribution;
    public IReadOnlyList<BankAddition> Additions { get; init; } = [];
    public decimal BankTotal => Net + BankDeductions + Treasury.Total + Breakdown.Values.Sum() + ContractContribution + Manual.Total;
    public decimal BankExecution => ExecutionDeductions - Treasury.Total;
    public decimal ExecutionDifference => BankDeductions - BankExecution;
    public bool ExecutionMatched => Treasury.Error == null && ExecutionCount > 0 && MissingExecutionAmounts == 0 && Math.Abs(ExecutionDifference) < 1m;
}

public static class BankStatementCalculator
{
    private sealed record RawColumns([property: JsonRequired] string[] Headers, [property: JsonRequired] string[] Values);
    private sealed record ManualData([property: JsonRequired] decimal AccumulatedLeave, [property: JsonRequired] decimal EmployeeRewards, [property: JsonRequired] decimal SingleList, BankAddition[]? CustomItems = null);
    private static readonly JsonSerializerOptions JsonOptions = new() { PropertyNameCaseInsensitive = true };
    private static readonly string[] Labels = ["صندوق شهداء الشرطة", "الرعاية الصحية", "النشاط الرياضي", "الضريبة", "الحماية الاجتماعية", "شركة عراق الجوال"];
    private static readonly (string[] Keys, string Label)[] Sources = [
        (["صندوق الشهداء", "صندوق شهداء الشرطة"], "صندوق شهداء الشرطة"),
        (["الرعاية الصحية", "رعاية صحية"], "الرعاية الصحية"),
        (["نشاط رياضي", "النشاط الرياضي"], "النشاط الرياضي"),
        (["الضريبة", "ضريبة"], "الضريبة"),
        (["حماية الاجتماعية", "الحماية الاجتماعية"], "الحماية الاجتماعية")];

    // الأداء: كانت أسماء الأعمدة الثابتة تُوحَّد ملايين المرات لعشرات آلاف الموظفين؛ تُوحَّد الآن مرة واحدة،
    // وأسماء الأعمدة والرتب وطرق الدفع المتكررة تُحفظ موحّدة في ذاكرة مؤقتة.
    private static readonly ConcurrentDictionary<string, string> KeyCache = new(StringComparer.Ordinal);
    private static string Key(string text)
    {
        if (KeyCache.TryGetValue(text, out var cached)) return cached;
        var value = PayrollAnalysis.Normalize(text);
        if (KeyCache.Count < 50_000) KeyCache[text] = value;
        return value;
    }
    private static readonly string BankKey = PayrollAnalysis.Normalize("مجموع استقطاعات المصارف"), NominalKey = PayrollAnalysis.Normalize("الاسمي"),
        RetirementKey = PayrollAnalysis.Normalize("توقيفات تقاعدية"), RetirementAltKey = PayrollAnalysis.Normalize("التوقيفات التقاعدية"),
        FoodKey = PayrollAnalysis.Normalize("الجوال"), ContractsKey = PayrollAnalysis.Normalize("عقود");
    private static readonly HashSet<string> SourceKeys = Sources.SelectMany(s => s.Keys).Select(PayrollAnalysis.Normalize).ToHashSet(StringComparer.Ordinal);
    private static bool Tracked(string key) => key.Contains(FoodKey, StringComparison.Ordinal) || SourceKeys.Contains(key) || key == NominalKey || key == RetirementKey || key == RetirementAltKey || key == BankKey;
    /// النتيجة محفوظة لكل نسخة بيانات وشهر: أي تعديل ينشئ نسخة بيانات جديدة فيُعاد الحساب، والعودة إلى القسم لا تعيده.
    private static readonly ConditionalWeakTable<BackupSnapshot, ConcurrentDictionary<string, BankSummary>> Results = new();

    private static Dictionary<string, T> ReadObject<T>(byte[]? bytes, string name)
    {
        if (bytes is null) return new(StringComparer.Ordinal);
        try { return JsonSerializer.Deserialize<Dictionary<string, T>>(bytes, JsonOptions) ?? throw new JsonException(); }
        catch (JsonException ex) { throw new InvalidDataException($"تعذّر قراءة {name} من النسخة؛ أوقفت العملية.", ex); }
    }
    private static decimal? ParseAmount(string value)
    {
        var buffer = new System.Text.StringBuilder(value.Length);
        foreach (var c in value.Trim())
        {
            if (char.IsWhiteSpace(c) || c is ',' or '٬') continue;
            if (c is >= '٠' and <= '٩') buffer.Append((char)('0' + c - '٠'));
            else if (c is >= '۰' and <= '۹') buffer.Append((char)('0' + c - '۰'));
            else buffer.Append(c == '٫' ? '.' : c);
        }
        return decimal.TryParse(buffer.ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var amount) ? amount : null;
    }
    private static decimal? FindAmount(Dictionary<string, string> details, Dictionary<string, decimal> items, string[] keys)
    {
        foreach (var key in keys)
        {
            if (details.TryGetValue(key, out var text) && ParseAmount(text) is { } direct) return direct;
            if (items.TryGetValue(key, out var value)) return value;
            var normalized = Key(key);
            foreach (var pair in details) if (Key(pair.Key) == normalized && ParseAmount(pair.Value) is { } parsed) return parsed;
            foreach (var pair in items) if (Key(pair.Key) == normalized) return pair.Value;
        }
        return null;
    }
    public const string ManualSettingsKey = "bankStatementManualAmounts";

    private static byte[]? ManualJson(BackupSnapshot snapshot) =>
        ManualJson(snapshot.SettingsPlists.GetValueOrDefault(ManualSettingsKey));

    private static byte[]? ManualJson(byte[]? plist)
    {
        if (plist == null) return null;
        if (AccountingPlist.Parse(plist) is not NSData bytes) throw new InvalidDataException("المبالغ اليدوية ليست بالصيغة المتوقعة.");
        return bytes.Bytes.Length == 0 ? null : bytes.Bytes;
    }

    // singleList stays the aggregate for older clients. The detailed rows replace it on screen.
    public static decimal AdditionTotal(IReadOnlyList<BankAddition> items)
    {
        var ids = new HashSet<Guid>();
        decimal total = 0;
        foreach (var item in items)
        {
            if (item == null || !ids.Add(item.Id)) throw new InvalidDataException("بيانات البند المضاف مفقودة أو مكررة.");
            item.Validate();
            total += item.Amount;
        }
        if (total > SalaryTrust.Maximum) throw new InvalidDataException("مجموع البنود المضافة أكبر من الحد المسموح.");
        return total;
    }

    private static (BankManualAmounts Manual, BankAddition[] Items) ReadManual(BackupSnapshot snapshot, string month)
    {
        var all = ReadObject<ManualData>(ManualJson(snapshot), "المبالغ اليدوية");
        if (!all.TryGetValue(month, out var entry)) return (new(0, 0, 0), []);
        return ReadEntry(entry);
    }

    // Older Windows versions accepted fractional dinars. Keep the original readable
    // for correction, but never send an incompatible month to another device.
    public sealed record PendingCorrection(string Month, BankManualAmounts Amounts, BankAddition[] Items, string Reason);
    public static PendingCorrection? FindCorrection(byte[]? plist)
    {
        foreach (var (month, entry) in ReadObject<ManualData>(ManualJson(plist), "المبالغ اليدوية"))
        {
            var (amounts, items) = ReadEntry(entry);
            try { amounts.ValidateForSave(); }
            catch (InvalidDataException ex) { return new(month, amounts, items, ex.Message); }
        }
        return null;
    }

    public static void ValidatePortableAmounts(byte[]? plist)
    {
        if (FindCorrection(plist) is {} pending)
            throw new InvalidDataException($"راجع المبالغ المضافة في إعدادات كشف البنك لشهر {pending.Month}. {pending.Reason}");
    }

    private static (BankManualAmounts Manual, BankAddition[] Items) ReadEntry(ManualData entry)
    {
        if (entry == null) throw new InvalidDataException("تعذّرت قراءة المبالغ اليدوية للشهر.");
        var amounts = new BankManualAmounts(entry.AccumulatedLeave, entry.EmployeeRewards, entry.SingleList);
        amounts.Validate();
        if (entry.CustomItems is { } items)
        {
            if (AdditionTotal(items) != entry.SingleList) throw new InvalidDataException("مجموع البنود المضافة لا يطابق المبلغ المحفوظ.");
            return (amounts, items);
        }
        return (amounts, entry.SingleList == 0 ? [] : [new(BankAddition.LegacyId, "قائمة مفردة", entry.SingleList)]);
    }

    public static BankManualAmounts Manual(BackupSnapshot snapshot, string month) => ReadManual(snapshot, month).Manual;

    public static byte[] UpdatedManualJson(BackupSnapshot snapshot, string month, BankManualAmounts amounts,
        IReadOnlyList<BankAddition>? items = null)
    {
        // A manual entry may outlive its payroll month. Only permit correcting
        // an existing incompatible entry, never creating one for an absent month.
        if (!snapshot.Months.Any(m => m.Name == month) && FindCorrection(snapshot.SettingsPlists.GetValueOrDefault(ManualSettingsKey))?.Month != month)
            throw new InvalidDataException("الشهر غير موجود في النسخة.");
        amounts.ValidateForSave();
        var previous = ReadManual(snapshot, month);
        var raw = ManualJson(snapshot);
        var months = raw == null ? new JsonObject() : JsonNode.Parse(raw)!.AsObject();
        var row = new JsonObject(new JsonNodeOptions { PropertyNameCaseInsensitive = true });
        if (months[month] is JsonObject old)
            foreach (var field in old) row.Add(field.Key, field.Value?.DeepClone());
        row["accumulatedLeave"] = amounts.AccumulatedLeave;
        row["employeeRewards"] = amounts.EmployeeRewards;
        row["singleList"] = amounts.SingleList;
        if (items != null)
        {
            if (AdditionTotal(items) != amounts.SingleList) throw new InvalidDataException("راجع مجموع البنود المضافة.");
            var existing = (row["customItems"] as JsonArray)?.ToDictionary(x => x!["id"]!.GetValue<Guid>());
            var list = new JsonArray();
            foreach (var item in items)
            {
                var node = existing?.GetValueOrDefault(item.Id)?.DeepClone().AsObject() ?? new JsonObject();
                node["id"] = item.Id;
                node["title"] = item.Title;
                node["category"] = item.Category;
                node["amount"] = item.Amount;
                list.Add(node);
            }
            if (list.Count == 0) row.Remove("customItems");
            else row["customItems"] = list;
        }
        else if (row.ContainsKey("customItems") && previous.Manual.SingleList != amounts.SingleList)
            throw new InvalidDataException("عدّل البنود من تبويب المبالغ المضافة.");
        months[month] = row;
        return JsonSerializer.SerializeToUtf8Bytes(months);
    }

    public static BankSummary Calculate(BackupSnapshot snapshot, string month) => Results.GetOrCreateValue(snapshot).GetOrAdd(month, m => Compute(snapshot, m));
    public sealed record ContributionRow(string Rank, string Name, string Workplace, decimal? Nominal, decimal? Retirement)
    {
        public decimal? Share => Nominal * 0.12m;
        public bool InvalidAmount { get; init; }
        public bool HasAmount => InvalidAmount || (Nominal ?? 0)!=0 || (Retirement ?? 0)!=0;
        public decimal? RawTotal => !HasAmount || InvalidAmount || Nominal is <0 || Retirement is <0 ? null : (Share ?? 0)+(Retirement ?? 0);
        // Use the ledger's fils precision per person. A deduction is a hard lower bound.
        public decimal? Total => RawTotal is {} raw
            ? Math.Max(decimal.Round(raw,3,MidpointRounding.AwayFromZero),decimal.Ceiling((Retirement??0)*1000)/1000)
            : null;
    }

    public static (BankSummary Bank, List<ContributionRow> People) ContractList(BackupSnapshot snapshot, string month)
    {
        var people = new List<ContributionRow>();
        var bank = Compute(snapshot, month, people);
        return (bank, people);
    }

    private static BankSummary Compute(BackupSnapshot snapshot, string month, List<ContributionRow>? contractPeople = null)
    {
        if (!snapshot.Months.Any(m => m.Name == month)) throw new InvalidDataException("الشهر غير موجود في النسخة.");
        var breakdown = Labels.ToDictionary(x => x, _ => 0m, StringComparer.Ordinal);
        decimal cash = 0, card = 0, unclassified = 0, bank = 0, nominal = 0, retirement = 0, execution = 0;
        int unclassifiedCount = 0, missingNet = 0, contractCount = 0, missingNominal = 0, executionCount = 0, missingExecution = 0;
        var observed = new HashSet<string>(StringComparer.Ordinal);
        var invalid = new HashSet<string>(StringComparer.Ordinal);
        var foodObserved = false;
        bool hasFoodAmount = false;
        var peopleCount = 0;
        var guarantees = snapshot.Deductions.Where(d=>d.Month==month && !PayrollAnalysis.IsInactive(d) &&
            TreasuryGuarantee.IsTitle(d.Title)).ToArray();
        var guaranteePay = new List<(string Name,decimal Amount,decimal Bank)>();
        bool badGuarantee = false;
        foreach (var employee in snapshot.Employees.Where(x => x.Month == month))
        {
            peopleCount++;
            var details = ReadObject<string>(employee.Details, "تفاصيل الراتب");
            var items = ReadObject<decimal>(employee.Items, "بنود الراتب");
            if (details.Any(p => p.Value is null)) throw new InvalidDataException("تحتوي تفاصيل الراتب على قيمة غير صالحة.");
            foreach (var key in details.Keys) observed.Add(Key(key));
            foreach (var key in items.Keys) observed.Add(Key(key));
            if (employee.RawColumns is { } rawBytes)
            {
                RawColumns raw;
                try { raw = JsonSerializer.Deserialize<RawColumns>(rawBytes, JsonOptions) ?? throw new JsonException(); }
                catch (JsonException ex) { throw new InvalidDataException("تعذّر قراءة أعمدة الراتب الأصلية.", ex); }
                if (raw.Headers is null || raw.Values is null || raw.Headers.Length != raw.Values.Length ||
                    raw.Headers.Any(x => x is null) || raw.Values.Any(x => x is null)) throw new InvalidDataException("أعمدة الراتب الأصلية غير صالحة.");
                for (int i = 0; i < raw.Headers.Length; i++)
                {
                    var key = Key(raw.Headers[i]);
                    observed.Add(key);
                    foodObserved |= key.Contains(FoodKey, StringComparison.Ordinal);
                    if (Tracked(key) && !string.IsNullOrWhiteSpace(raw.Values[i]))
                    {
                        var number = ParseAmount(raw.Values[i]);
                        if (number is null || number < 0 || number != decimal.Truncate(number.Value)) invalid.Add(raw.Headers[i]);
                    }
                }
            }
            foreach (var pair in details.Where(p => !string.IsNullOrWhiteSpace(p.Value)))
            {
                var label = Key(pair.Key);
                if (SourceKeys.Contains(label) || label == BankKey || label == NominalKey || label == RetirementKey || label == RetirementAltKey)
                {
                    var number = ParseAmount(pair.Value);
                    if (number is null || number < 0 || number != decimal.Truncate(number.Value)) invalid.Add(pair.Key);
                }
            }
            if (employee.Net is { } net)
            {
                var payment = Key(details.GetValueOrDefault("طريقة الدفع", ""));
                if (payment.Contains("بطاق", StringComparison.Ordinal) || payment.Contains("كارت", StringComparison.Ordinal) || payment.Contains("ماستر", StringComparison.Ordinal)) card += net;
                else if (payment.Contains("كاش", StringComparison.Ordinal) || payment.Contains("نقد", StringComparison.Ordinal)) cash += net;
                else { unclassified += net; unclassifiedCount++; }
            }
            else missingNet++;
            var individualBank=FindAmount(details, items, ["مجموع استقطاعات المصارف"]) ?? 0m;
            bank+=individualBank;
            if(guarantees.Length>0){
                decimal? column=null,itemValue=null;
                foreach(var pair in details){
                    if(Key(pair.Key) is not ("تضمين" or "التضمين") || string.IsNullOrWhiteSpace(pair.Value))continue;
                    if(column!=null || ParseAmount(pair.Value) is not decimal value)badGuarantee=true;
                    else column=value;
                }
                foreach(var pair in items){
                    if(Key(pair.Key) is not ("تضمين" or "التضمين"))continue;
                    if(itemValue!=null || column.HasValue && column!=pair.Value)badGuarantee=true;
                    itemValue=pair.Value;
                }
                decimal amount=column??itemValue??0;
                if(amount!=0)guaranteePay.Add((employee.Name,amount,individualBank));
            }
            if (Key(employee.Rank) == ContractsKey)
            {
                contractCount++;
                var value = FindAmount(details, items, ["الاسمي"]);
                if (value is null) missingNominal++; else nominal += value.Value;
                var withheld = FindAmount(details, items, ["توقيفات تقاعدية", "التوقيفات التقاعدية"]);
                retirement += withheld ?? 0m;
                if(contractPeople!=null){
                    bool invalidAmount=details.Any(p=>!string.IsNullOrWhiteSpace(p.Value) &&
                        ((value==null && Key(p.Key)==NominalKey) ||
                         (withheld==null && (Key(p.Key)==RetirementKey || Key(p.Key)==RetirementAltKey))));
                    var row=new ContributionRow(employee.Rank,employee.Name,employee.Workplace,value,withheld){InvalidAmount=invalidAmount};
                    if(row.HasAmount)contractPeople.Add(row);
                }
            }
            foreach (var (keys, label) in Sources) breakdown[label] += FindAmount(details, items, keys) ?? 0m;
            foreach (var item in items)
            {
                var key = Key(item.Key);
                if (Tracked(key) && (item.Value < 0 || item.Value != decimal.Truncate(item.Value))) invalid.Add(item.Key);
                if (key.Contains(FoodKey, StringComparison.Ordinal)) { foodObserved = true; hasFoodAmount = true; breakdown["شركة عراق الجوال"] += item.Value; }
            }
        }
        foreach (var entry in snapshot.Deductions.Where(d => d.Month == month && !PayrollAnalysis.IsInactive(d)))
        {
            executionCount++;
            if (entry.Amount is { } amount) execution += amount; else missingExecution++;
        }
        var warnings = new List<string>();
        var transferWarnings = new List<string>();
        var (manual, additions) = ReadManual(snapshot, month);
        var summary = new BankSummary(month, cash, card, unclassified, unclassifiedCount, missingNet, bank, execution, executionCount,
            missingExecution, nominal, retirement, contractCount, missingNominal, breakdown, manual, warnings, transferWarnings)
            { Additions = additions, ManualContractOverride = ContractOverrides.Read(snapshot, month), FoodPayrollTotal = hasFoodAmount ? breakdown["شركة عراق الجوال"] : null,
              Treasury=TreasuryGuarantee.Match(guarantees,guaranteePay,badGuarantee,snapshot,month) };
        if(summary.Treasury.Error is {} error)warnings.Add(error);
        if (missingNet > 0) warnings.Add($"{missingNet} منتسب بلا صافي راتب.");
        if (unclassifiedCount > 0) warnings.Add($"{unclassifiedCount} منتسب بلا طريقة دفع مصنفة.");
        if (summary.UnreviewedContractNominal > 0) warnings.Add($"{missingNominal} عقد بلا اسمي؛ حصة 12% غير مكتملة.");
        if (missingExecution > 0) warnings.Add($"{missingExecution} قيد تنفيذ بلا مبلغ.");
        if (peopleCount == 0) transferWarnings.Add("لا توجد رواتب للشهر المختار.");
        if (invalid.Count > 0) transferWarnings.Add("قيم غير صالحة في: " + string.Join("، ", invalid.Order(StringComparer.Ordinal)));
        if (!observed.Contains(PayrollAnalysis.Normalize("مجموع استقطاعات المصارف"))) transferWarnings.Add("لم يُعثر على عمود مجموع استقطاعات المصارف ضمن البيانات المحفوظة.");
        foreach (var (keys, label) in Sources)
            if (!keys.Any(k => observed.Contains(PayrollAnalysis.Normalize(k)))) transferWarnings.Add($"لم يُعثر على مصدر {label} ضمن البيانات المحفوظة.");
        if (!foodObserved) transferWarnings.Add("لم يُعثر على بند شركة عراق الجوال ضمن بنود الرواتب المحفوظة.");
        if (contractCount > 0 && !(summary.ApprovedContractTotal.HasValue && missingNominal == contractCount) && !observed.Contains(PayrollAnalysis.Normalize("الاسمي"))) transferWarnings.Add("لم يُعثر على عمود اسمي العقود.");
        if (contractCount > 0 && !observed.Contains(PayrollAnalysis.Normalize("توقيفات تقاعدية")) && !observed.Contains(PayrollAnalysis.Normalize("التوقيفات التقاعدية"))) transferWarnings.Add("لم يُعثر على عمود توقيفات العقود.");
        warnings.AddRange(transferWarnings);
        if (summary.ContractOverrideStale) warnings.Add("تغير أساس العقود بعد التعديل اليدوي؛ راجع المبلغ قبل التصدير.");
        return summary;
    }
}
