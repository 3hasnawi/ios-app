using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;
using Claunia.PropertyList;

namespace SalaryDesktop.Core;

// صيغة JSON نفسها في الآيفون داخل قيمة بيانات plist في settings.json.
public sealed record SalaryTrustPayment(string Id, long Amount, string BookNumber, string BookDate, string Note);
public sealed record SalaryTrustEntry(string Id, string Name, string Rank, string Workplace, int Year, int Month,
    long Amount, string CaseStatus, string Note, string ImportedStatus, bool LegacyPaid, bool ReviewPending, IReadOnlyList<SalaryTrustPayment> Payments, IReadOnlyList<string>? BookIds = null, string? ImportedPaymentDate = null, bool? LocallyManaged = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? AutomaticCash = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] bool? CashDetached = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? CashUnifiedId = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string[]? NameReviewIds = null);
public sealed record SalaryTrustLedger(int Version, IReadOnlyList<SalaryTrustEntry> Entries, bool OpeningImported,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] CashMonth[]? CashMonths = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] CancelledPayment[]? CancelledPayments = null);
public enum SalaryTrustFilter { All, Unpaid, Partial, Paid }

public static partial class SalaryTrust
{
    public const string SettingsKey = "salaryTrustLedgerV1";
    public const long Maximum = 9_007_199_254_740_991;
    public const int FirstCashMonth = 202611;
    private static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };
    public static SalaryTrustLedger Empty => new(1, [], false);

    public static void Validate(SalaryTrustLedger ledger)
    {
        if (ledger.Version is not (1 or 2) || ledger.Entries is null) throw new InvalidDataException("دفتر الأمانات غير صالح أو من إصدار أحدث.");
        var ids = new HashSet<Guid>(); var payments = new HashSet<Guid>(); var keys = new HashSet<string>(StringComparer.Ordinal);
        long total = 0;
        foreach (var e in ledger.Entries)
        {
            if (!Guid.TryParse(e.Id, out var id) || !ids.Add(id) || string.IsNullOrWhiteSpace(e.Name) || e.Name.Length > 300 ||
                e.Rank is null || e.Rank.Length > 150 || e.Workplace is null || e.Workplace.Length > 300 ||
                e.CaseStatus is null || e.CaseStatus.Length > 2000 || e.Note is null || e.Note.Length > 2000 || e.ImportedStatus is null || e.ImportedStatus.Length > 300 ||
                e.Year is < 1900 or > 2200 || e.Month is < 1 or > 12 || e.Amount is <= 0 or > Maximum || e.Payments is null ||
                !keys.Add($"{e.Year}-{e.Month}|{PersonProfiles.Key(e.Name)}") || (e.LegacyPaid && e.Payments.Count != 0) || (e.ReviewPending && (e.LegacyPaid || e.Payments.Count != 0)))
                throw new InvalidDataException("سجل أمانة غير صالح أو مكرر؛ لم تُحفظ التغييرات.");
            if(e.ImportedPaymentDate?.Length>300)throw new InvalidDataException("تاريخ صرف الأمانة طويل.");
            if(ledger.Version==2 && e.LocallyManaged != true){
                var key=PersonProfiles.Key(e.ImportedStatus);bool paidState=new[]{"صرف","مصروف","مصروف بالكامل","تم الصرف"}.Select(PersonProfiles.Key).Contains(key);
                bool unpaid=new[]{"","غير مصروف","لم يصرف","لم يتم الصرف"}.Select(PersonProfiles.Key).Contains(key);
                if(e.Payments.Count!=0||e.LegacyPaid!=paidState||e.ReviewPending!=( !unpaid && !paidState))throw new InvalidDataException("حالة الأمانة لا تطابق ملف الاستيراد.");
            }
            var books = new HashSet<Guid>();
            if (e.BookIds is { Count: > 100 } || (e.BookIds is not null && e.BookIds.Any(x => !Guid.TryParse(x, out var bookId) || !books.Add(bookId))))
                throw new InvalidDataException("روابط كتب الأمانة غير صالحة أو مكررة.");
            long paid = 0;
            foreach (var p in e.Payments)
            {
                // رقم الكتاب وتاريخه اختياريان ومستقلان (مثل الآيفون): السلسلة الفارغة تعني أن المعلومة غير متوفرة.
                if (!Guid.TryParse(p.Id, out var paymentId) || !payments.Add(paymentId) || p.Amount <= 0 || p.Amount > e.Amount ||
                    p.BookNumber is null || p.BookNumber.Length > 150 || p.Note is null || p.Note.Length > 2000 ||
                    p.BookDate is null || !(p.BookDate.Length == 0 || ValidDate(p.BookDate)) || paid > e.Amount - p.Amount)
                    throw new InvalidDataException("دفعة الصرف غير صالحة أو تتجاوز الرصيد.");
                paid += p.Amount;
            }
            if (total > Maximum - e.Amount) throw new InvalidDataException("مجموع الأمانات يتجاوز الحد المدعوم.");
            total += e.Amount;
        }
        ValidateHistory(ledger,payments);
    }
    public static string Key(SalaryTrustEntry entry) => $"{entry.Year}-{entry.Month}|{PersonProfiles.Key(entry.Name)}";

    // Historical corrections may change the month only. A payroll month has its own cash source.
    public static int[] CorrectionMonths(SalaryTrustLedger ledger, SalaryTrustEntry entry)
    {
        if (entry.Year * 100 + entry.Month >= FirstCashMonth) return [];
        var name = PersonProfiles.Key(entry.Name);
        var occupied = ledger.Entries.Where(e => e.Year == entry.Year && PersonProfiles.Key(e.Name) == name)
            .Select(e => e.Month).ToHashSet();
        return Enumerable.Range(1, 12).Where(m => entry.Year * 100 + m < FirstCashMonth && !occupied.Contains(m)).ToArray();
    }

    public static bool CanReconcileCash(SalaryTrustEntry e) =>
        e.AutomaticCash!=false && e.LocallyManaged==true && !e.LegacyPaid && !e.ReviewPending && e.Payments.Count==0 &&
        e.BookIds is not {Count:>0} && string.IsNullOrWhiteSpace(e.Note) && string.IsNullOrWhiteSpace(e.CaseStatus) && string.IsNullOrWhiteSpace(e.ImportedStatus) &&
        string.IsNullOrWhiteSpace(e.ImportedPaymentDate);

    // A zero net generates no liability. Any other row must be classifiable.
    public static bool CashMethod(string payment, decimal? amount)
    {
        if (amount == 0) return false;
        var method=PayrollAnalysis.Normalize(payment);
        bool cash=method.Contains("كاش") || method.Contains("نقد");
        bool card=method.Contains("بطاق") || method.Contains("كارت") || method.Contains("ماستر");
        if (cash == card || amount is null or < 0 or > Maximum || decimal.Truncate(amount.Value)!=amount)
            throw new InvalidDataException("راجع طريقة الدفع وصافي الراتب قبل مطابقة الأمانات.");
        return cash;
    }

    public static SalaryTrustLedger AddPayrollCash(SalaryTrustLedger ledger, int period, IEnumerable<Employee> employees)
    {
        if (period < FirstCashMonth) return ledger;
        var seen = new HashSet<string>();
        var labels = new HashSet<string>();
        var names = new HashSet<string>();
        var repeated = new HashSet<string>();
        var additions = new List<SalaryTrustEntry>();
        foreach (var person in employees)
        {
            if(labels.Add(person.Month) && MonthNames.SortKey(person.Month.Replace('/',' ').Replace('.',' '))!=period)
                throw new InvalidDataException("شهر الراتب لا يطابق شهر الأمانات.");
            var name=PersonProfiles.Key(person.Name);
            if(!names.Add(name)) repeated.Add(name);
            var details = person.Details == null ? null : JsonSerializer.Deserialize<Dictionary<string,string>>(person.Details);
            if (!CashMethod(details?.GetValueOrDefault("طريقة الدفع") ?? "",person.Net)) continue;
            var amount=person.Net!.Value;
            var entry = new SalaryTrustEntry(Guid.NewGuid().ToString(), person.Name, person.Rank, person.Workplace,
                period / 100, period % 100, (long)amount, CashSalaryListPreparation.CaseStatus(person) ?? "",
                "", "", false, false, [], LocallyManaged:true, AutomaticCash:true);
            var uid=SalaryReview.Identifier(details?.GetValueOrDefault("الرقم الموحد")??"");
            if(uid.Length>0)entry=entry with{CashUnifiedId=uid};
            var key = Key(entry);
            if (!seen.Add(key)) throw new InvalidDataException("توجد قيود كاش مكررة في الشهر.");
            additions.Add(entry);
        }
        if (repeated.Any(name => seen.Contains($"{period/100}-{period%100}|{name}")))
            throw new InvalidDataException("تكرر اسم منتسب كاش ضمن رواتب الشهر. راجع الاسم قبل الاستيراد.");
        if(names.Count==0)return ledger;
        return Reconcile(ledger,period,additions);
    }

    public static SalaryTrustLedger ReplaceSpreadsheet(SalaryTrustLedger incoming, SalaryTrustLedger old)
    {
        var previous = old.Entries.ToDictionary(Key);
        bool Managed(SalaryTrustEntry e) => e.LocallyManaged == true || e.Payments.Count > 0 || e.LegacyPaid || e.CashDetached==true || e.BookIds is {Count:>0};
        var rows = new List<SalaryTrustEntry>();
        foreach (var incomingEntry in incoming.Entries) {
            var entry = incomingEntry with { AutomaticCash = false };
            if (previous.Remove(Key(entry), out var prior))
                rows.Add(Managed(prior) ? prior with { LocallyManaged = true } : entry with { Id = prior.Id, BookIds = prior.BookIds });
            else rows.Add(entry);
        }
        rows.AddRange(previous.Values.Where(Managed).Select(e => e with { LocallyManaged = true }));
        var result = incoming with { Entries = rows, CashMonths=old.CashMonths,CancelledPayments=old.CancelledPayments };
        Validate(result);
        return result;
    }

    /// تاريخ ميلادي مدني yyyy-MM-dd بين 1900 و2200 (مطابق لـ validDate في الآيفون).
    public static bool ValidDate(string text) =>
        text.Length == 10 && DateOnly.TryParseExact(text, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date) && date.Year is >= 1900 and <= 2200;

    public static readonly (SalaryTrustFilter Filter, string Title)[] Filters =
        [(SalaryTrustFilter.Paid, "مصروف"), (SalaryTrustFilter.Unpaid, "غير مصروف"), (SalaryTrustFilter.Partial, "مصروف جزئياً")];
    public static string FilterTitle(SalaryTrustFilter filter) =>
        filter == SalaryTrustFilter.All ? "كل الحالات" : Filters.First(f => f.Filter == filter).Title;
    public static string PaymentStatus(SalaryTrustEntry e) =>
        e.CashDetached==true ? "خارج الرصيد" : e.ReviewPending ? "للمراجعة" : Remaining(e) == 0 ? "مصروف بالكامل" : Paid(e) > 0 ? "مصروف جزئياً" : "غير مصروف";
    /// المتبقي المؤكد: يستبعد قيود المراجعة.
    public static long Outstanding(IEnumerable<SalaryTrustEntry> entries) => entries.Where(e => !e.ReviewPending).Sum(Remaining);
    public static string MonthLabel(int year, int month) => month is >= 1 and <= 12 ? $"{EmployeeDeductions.MonthTitles[month - 1]} {year.ToString(CultureInfo.InvariantCulture)}" : "—";

    /// ربط مجموعة بكتاب واحد لا يسجل صرفاً؛ يُرفض الطلب كله عند غياب أي قيد.
    public static SalaryTrustLedger Link(SalaryTrustLedger ledger, Guid bookId, IReadOnlySet<string> ids)
    {
        Validate(ledger);
        if (bookId == Guid.Empty || ids.Count == 0 || !ids.IsSubsetOf(ledger.Entries.Select(e => e.Id).ToHashSet(StringComparer.Ordinal)))
            throw new InvalidDataException("تغيّرت القيود؛ أعد اختيارها.");
        var result = ledger with { Entries = ledger.Entries.Select(entry => {
            if (!ids.Contains(entry.Id)) return entry;
            var links = (entry.BookIds ?? []).ToList();
            if (!links.Any(id => Guid.TryParse(id, out var parsed) && parsed == bookId)) links.Add(bookId.ToString());
            return entry with { BookIds = links };
        }).ToArray() };
        Validate(result); return result;
    }
    public static void ValidateBooks(SalaryTrustLedger ledger, IReadOnlyCollection<ArchiveBook> available)
    {
        var ids = available.Select(x => x.Id).ToHashSet();
        if (ledger.Entries.SelectMany(e => e.BookIds ?? []).Any(id => !Guid.TryParse(id, out var bookId) || !ids.Contains(bookId)))
            throw new InvalidDataException("كتاب مرتبط بأحد قيود الأمانات غير موجود في الأرشيف؛ لم تُحفظ النسخة.");
    }
    public static string PaymentDates(SalaryTrustEntry e) => string.Join("، ", new[]{e.ImportedPaymentDate}.Concat(e.Payments.Select(p=>p.BookDate)).Where(x=>!string.IsNullOrWhiteSpace(x)).Distinct());
    public static long Paid(SalaryTrustEntry e) => e.LegacyPaid ? e.Amount : e.Payments.Sum(p => p.Amount);
    public static long Remaining(SalaryTrustEntry e) => e.CashDetached==true || e.ReviewPending ? 0 : Math.Max(0,e.Amount - Paid(e));
    public static byte[] Encode(SalaryTrustLedger ledger) { Validate(ledger); return JsonSerializer.SerializeToUtf8Bytes(ledger, Json); }
    public static SalaryTrustLedger Decode(byte[] bytes)
    {
        if (bytes.Length == 0) return Empty;
        try { var ledger = JsonSerializer.Deserialize<SalaryTrustLedger>(bytes, Json) ?? throw new JsonException(); Validate(ledger); return ledger; }
        catch (Exception ex) when (ex is JsonException or ArgumentException or NullReferenceException or OverflowException)
        { throw new InvalidDataException("تعذّر قراءة دفتر الأمانات؛ لم تتغير البيانات.", ex); }
    }
    public static SalaryTrustLedger ReadFromBackup(BackupSnapshot snapshot)
    {
        if (!snapshot.SettingsPlists.TryGetValue(SettingsKey, out var plist)) return Empty;
        try
        {
            if (AccountingPlist.Parse(plist) is not NSData data) throw new InvalidDataException("صيغة دفتر الأمانات غير صالحة.");
            var ledger = Decode(data.Bytes); ValidateBooks(ledger, snapshot.Books); return ledger;
        }
        catch (Exception ex) when (ex is not InvalidDataException) { throw new InvalidDataException("تعذّر قراءة دفتر الأمانات.", ex); }
    }
    public static byte[] Plist(SalaryTrustLedger ledger)
    {
        using var stream = new MemoryStream(); PropertyListParser.SaveAsBinary(new NSData(Encode(ledger)), stream); return stream.ToArray();
    }
}
