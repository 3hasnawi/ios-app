using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;
using Claunia.PropertyList;

namespace SalaryDesktop.Core;

// صيغة JSON نفسها في الآيفون داخل قيمة بيانات plist في settings.json.
public sealed record SalaryTrustPayment(string Id, long Amount, string BookNumber, string BookDate, string Note);
public sealed record SalaryTrustEntry(string Id, string Name, string Rank, string Workplace, int Year, int Month,
    long Amount, string CaseStatus, string Note, string ImportedStatus, bool LegacyPaid, bool ReviewPending, IReadOnlyList<SalaryTrustPayment> Payments, IReadOnlyList<string>? BookIds = null, string? ImportedPaymentDate = null, bool? LocallyManaged = null, bool? AutomaticCash = null, bool? CashDetached = null,
    string? CashUnifiedId = null, IReadOnlyList<string>? NameReviewIds = null);
// A complete payroll import records even an empty list. Never put disbursements in this snapshot.
public sealed record SalaryCashMonth(int Period, IReadOnlyList<SalaryTrustEntry> Rows);
public sealed record SalaryTrustCancellation(string EntryId, string Name, int Year, int Month,
    SalaryTrustPayment Payment, string CancelledOn, string Reason, bool Legacy, string? ImportedPaymentDate);
public sealed record SalaryTrustLedger(int Version, IReadOnlyList<SalaryTrustEntry> Entries, bool OpeningImported,
    IReadOnlyList<SalaryCashMonth>? CashMonths = null, IReadOnlyList<SalaryTrustCancellation>? CancelledPayments = null);
public enum SalaryTrustFilter { All, Unfinished, Unpaid, Partial, Paid, Review }

public static class SalaryTrust
{
    public const string SettingsKey = "salaryTrustLedgerV1";
    public const long Maximum = 9_007_199_254_740_991;
    public const int FirstCashMonth = 202611;
    private static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };
    public static SalaryTrustLedger Empty => new(1, [], false);

    public static void Validate(SalaryTrustLedger ledger)
    {
        if (ledger.Version is not (1 or 2) || ledger.Entries is null) throw new InvalidDataException("دفتر الأمانات غير صالح أو من إصدار أحدث.");
        if (ledger.CashMonths is { } months) {
            var periods=new HashSet<int>();
            foreach(var m in months)
                if(m.Period<FirstCashMonth || m.Period>220012 || m.Period%100 is <1 or >12 || !periods.Add(m.Period) ||
                    m.Rows.Any(r=>r.Year!=m.Period/100 || r.Month!=m.Period%100 || r.Payments.Count!=0 || r.LegacyPaid || r.ReviewPending ||
                        r.CashDetached==true || r.BookIds is {Count:>0}))
                    throw new InvalidDataException("قائمة تحويل الأمانات غير صالحة.");
            Validate(new(1,months.SelectMany(m=>m.Rows).ToArray(),false));
        }
        var ids = new HashSet<Guid>(); var payments = new HashSet<Guid>(); var keys = new HashSet<string>(StringComparer.Ordinal);
        foreach (var c in ledger.CancelledPayments ?? []) {
            if (!Guid.TryParse(c.EntryId,out _) || string.IsNullOrWhiteSpace(c.Name) || c.Name.Length>300 ||
                c.Year is <1900 or >2200 || c.Month is <1 or >12 || c.CancelledOn==null || !ValidDate(c.CancelledOn) ||
                string.IsNullOrWhiteSpace(c.Reason) || c.Reason.Length>500 || c.ImportedPaymentDate?.Length>300 ||
                c.Payment is not {} p || !Guid.TryParse(p.Id,out var pid) || !payments.Add(pid) ||
                p.Amount is <=0 or >Maximum || p.BookNumber is null or {Length:>150} || p.Note is null or {Length:>2000} ||
                p.BookDate==null || (p.BookDate!="" && !ValidDate(p.BookDate)))
                throw new InvalidDataException("سجل إلغاء الصرف غير صالح أو مكرر.");
        }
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
        if(ledger.Entries.Any(e=>e.NameReviewIds!=null)){
            var available=ledger.Entries.Where(e=>e.CashDetached==true && Paid(e)>0)
                .Select(e=>(e.Year,e.Month,e.Id)).ToHashSet();
            foreach(var e in ledger.Entries)if(e.NameReviewIds is {} matched &&
                (!e.ReviewPending || e.CashDetached==true || matched.Count==0 || matched.Distinct().Count()!=matched.Count ||
                 matched.Any(id=>!available.Contains((e.Year,e.Month,id)))))
                throw new InvalidDataException("ارتباط مراجعة اسم الأمانة غير صالح.");
        }
    }
    public static string Key(SalaryTrustEntry entry) => $"{entry.Year}-{entry.Month}|{PersonProfiles.Key(entry.Name)}";

    public static bool CanDelete(SalaryTrustEntry e) =>
        e.NameReviewIds==null && !e.LegacyPaid && e.Payments.Count == 0 && e.BookIds is not { Count: > 0 };

    public static SalaryTrustLedger CancelPayment(SalaryTrustLedger ledger,string entryId,string paymentId,string reason)
    {
        Validate(ledger);
        reason = reason.Trim();
        if(reason.Length is 0 or >500) throw new InvalidDataException("اكتب سبب الإلغاء بحدود ٥٠٠ حرف.");
        var e = ledger.Entries.SingleOrDefault(x=>x.Id==entryId) ?? throw new InvalidDataException("تغيّر القيد.");
        var original = e.LegacyPaid && paymentId=="legacy"
            ? new SalaryTrustPayment(Guid.NewGuid().ToString(),e.Amount,"","","")
            : e.Payments.SingleOrDefault(p=>p.Id==paymentId) ?? throw new InvalidDataException("الحركة غير موجودة أو أُلغيت سابقاً.");
        var date = TimeZoneInfo.ConvertTimeBySystemTimeZoneId(DateTime.UtcNow,"Asia/Baghdad").ToString("yyyy-MM-dd",CultureInfo.InvariantCulture);
        var record = new SalaryTrustCancellation(e.Id,e.Name,e.Year,e.Month,original,date,reason,e.LegacyPaid,
            e.LegacyPaid ? e.ImportedPaymentDate : null);
        e = e with { LocallyManaged=true, LegacyPaid=false, ImportedPaymentDate=e.LegacyPaid ? null : e.ImportedPaymentDate,
            Payments=e.Payments.Where(p=>p.Id!=paymentId).ToArray() };
        if(e.CashDetached==true && ledger.CashMonths?.FirstOrDefault(m=>m.Period==e.Year*100+e.Month)?.Rows
            .FirstOrDefault(r=>r.Id==e.Id) is {} row && Paid(e)<=row.Amount)
            e=e with {Amount=row.Amount,Name=row.Name,Rank=row.Rank,Workplace=row.Workplace,CaseStatus=row.CaseStatus,CashDetached=null};
        var result=ledger with {Entries=ledger.Entries.Select(x=>x.Id==entryId?e:x).ToArray(),
            CancelledPayments=(ledger.CancelledPayments??[]).Append(record).ToArray()};
        if(Paid(e)==0)result=ReleaseCandidate(result,e.Id);
        Validate(result);
        return result;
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

    // Similarity is only a reason to pause the new payment. A human confirms identity.
    static bool PossibleCorrection(SalaryTrustEntry old,SalaryTrustEntry fresh){
        if(old.CashUnifiedId is {Length:>0} id && id.Any(c=>c!='0') && id==fresh.CashUnifiedId)return true;
        var a=PayrollAnalysis.Normalize(old.Name).Split(' ',StringSplitOptions.RemoveEmptyEntries);
        var b=PayrollAnalysis.Normalize(fresh.Name).Split(' ',StringSplitOptions.RemoveEmptyEntries);
        if(a.Length>b.Length)(a,b)=(b,a);
        if(a.Length<2 || b.Length-a.Length>1)return false;
        if(a.Length!=b.Length){
            int j=0;
            foreach(var word in b)if(j<a.Length && a[j]==word)j++;
            if(j==a.Length)return true;
        }else if(a.Length>=4 && a.Zip(b).Count(p=>p.First!=p.Second)==1)return true;
        string x=string.Concat(a),y=string.Concat(b);
        if(x.Length>y.Length)(x,y)=(y,x);
        if(y.Length-x.Length>1 || x.Length<5)return false;
        int i=0;
        while(i<x.Length && x[i]==y[i])i++;
        if(i==x.Length)return true;
        if(x.Length<y.Length)return x[i..]==y[(i+1)..];
        return x[(i+1)..]==y[(i+1)..] || i+1<x.Length && x[i]==y[i+1] && x[i+1]==y[i] && x[(i+2)..]==y[(i+2)..];
    }

    static SalaryTrustLedger ReleaseCandidate(SalaryTrustLedger ledger,string id){
        return ledger with {Entries=ledger.Entries.Select(e=>{
            if(e.NameReviewIds is not {} ids || !ids.Contains(id))return e;
            var left=ids.Where(s=>s!=id).ToArray();
            return e with {NameReviewIds=left.Length==0?null:left,ReviewPending=left.Length>0};
        }).ToArray()};
    }

    public static SalaryTrustLedger ResolveName(SalaryTrustLedger ledger,string newId,string? oldId){
        Validate(ledger);
        var stale=new InvalidDataException("تغيّرت مراجعة الاسم. افتح أمانات الشهر مجدداً.");
        var fresh=ledger.Entries.SingleOrDefault(e=>e.Id==newId)??throw stale;
        if(fresh.NameReviewIds is not {} ids)throw stale;
        SalaryTrustLedger result;
        if(oldId==null){
            result=ledger with {Entries=ledger.Entries.Select(e=>e.Id!=newId?e:e with {ReviewPending=false,NameReviewIds=null}).ToArray()};
        }else{
            var old=ledger.Entries.SingleOrDefault(e=>e.Id==oldId)??throw stale;
            var month=ledger.CashMonths?.SingleOrDefault(m=>m.Period==fresh.Year*100+fresh.Month)??throw stale;
            if(!ids.Contains(oldId) || !month.Rows.Any(e=>e.Id==newId && Key(e)==Key(fresh) && e.Amount==fresh.Amount))throw stale;
            var books=(old.BookIds??[]).Concat(fresh.BookIds??[]).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
            var merged=old with {Name=fresh.Name,Rank=fresh.Rank,Workplace=fresh.Workplace,LocallyManaged=true,
                CashUnifiedId=fresh.CashUnifiedId??old.CashUnifiedId,
                CaseStatus=fresh.CaseStatus.Length>0?fresh.CaseStatus:old.CaseStatus,
                Note=string.Join("\n",new[]{old.Note,fresh.Note}.Where(n=>n.Length>0).Distinct()),
                BookIds=books.Length>0?books:old.BookIds};
            if(Paid(old)<=fresh.Amount && (!old.LegacyPaid || old.Amount==fresh.Amount))
                merged=merged with {Amount=fresh.Amount,CashDetached=null};
            result=ledger with {
                Entries=ledger.Entries.Where(e=>e.Id!=newId).Select(e=>e.Id==oldId?merged:e).ToArray(),
                CashMonths=ledger.CashMonths!.Select(m=>m.Period!=month.Period?m:m with {
                    Rows=m.Rows.Select(r=>r.Id==newId?r with {Id=oldId}:r).ToArray()}).ToArray()};
            result=ReleaseCandidate(result,oldId);
        }
        Validate(result);
        return result;
    }

    public static SalaryTrustLedger AddPayrollCash(SalaryTrustLedger ledger, int period, IEnumerable<Employee> employees)
    {
        if (period < FirstCashMonth) return ledger;
        var previous = ledger.Entries.ToDictionary(Key);
        var seen = new HashSet<string>();
        var names = new HashSet<string>();
        var repeated = new HashSet<string>();
        var cash = new List<SalaryTrustEntry>();
        var updated = new Dictionary<string,SalaryTrustEntry>();
        foreach (var person in employees)
        {
            if(MonthNames.SortKey(person.Month.Replace('/', ' ').Replace('.', ' '))!=period) throw new InvalidDataException("لا يطابق شهر صف الرواتب شهر الاستيراد.");
            var name=PersonProfiles.Key(person.Name);
            if(!names.Add(name)) repeated.Add(name);
            var details = person.Details == null ? null : JsonSerializer.Deserialize<Dictionary<string,string>>(person.Details);
            if (!CashMethod(details?.GetValueOrDefault("طريقة الدفع") ?? "",person.Net)) continue;
            var amount=person.Net!.Value;
            string? unified=details?.GetValueOrDefault("الرقم الموحد") is {} raw ?
                string.Concat(raw.Select(CharUnicodeInfo.GetDecimalDigitValue).Where(x=>x>=0).Select(x=>(char)('0'+x))):null;
            if(unified?.Any(c=>c!='0')!=true) unified=null;
            var entry = new SalaryTrustEntry(Guid.NewGuid().ToString(), person.Name, person.Rank, person.Workplace,
                period / 100, period % 100, (long)amount, CashSalaryListPreparation.CaseStatus(person) ?? "",
                "", "", false, false, [], LocallyManaged:true, AutomaticCash:true, CashUnifiedId:unified);
            var key = Key(entry);
            if (!seen.Add(key)) throw new InvalidDataException("توجد قيود كاش مكررة في الشهر.");
            if (previous.TryGetValue(key, out var prior)) {
                entry=entry with { Id=prior.Id };
                prior=prior with { CashUnifiedId=unified??prior.CashUnifiedId };
                // An imported paid flag has no independent amount. Keep its original value on conflict.
                updated[key]=Paid(prior)>entry.Amount || (prior.LegacyPaid && prior.Amount!=entry.Amount)
                    ? prior with {CashDetached=true}
                    : prior with {Name=entry.Name, Rank=entry.Rank, Workplace=entry.Workplace, Amount=entry.Amount,
                        CaseStatus=entry.CaseStatus, CashDetached=null};
            } else updated[key]=entry;
            cash.Add(entry);
        }
        if (repeated.Any(name => seen.Contains($"{period/100}-{period%100}|{name}")))
            throw new InvalidDataException("تكرر اسم منتسب كاش ضمن رواتب الشهر. راجع الاسم قبل الاستيراد.");
        if(names.Count==0)return ledger;
        var missingPaid=ledger.Entries.Where(e=>e.Year*100+e.Month==period && Paid(e)>0 && !seen.Contains(Key(e))).ToArray();
        foreach(var row in cash){
            var key=Key(row);
            var target=updated[key];
            if(Paid(target)>0 || previous.TryGetValue(key,out var prior) && target.NameReviewIds==null &&
                (prior.CashDetached!=true || target.ReviewPending))continue;
            var ids=missingPaid.Where(old=>target.NameReviewIds?.Contains(old.Id)==true ||
                PossibleCorrection(old,row)).Select(old=>old.Id).ToArray();
            if(ids.Length>0 || target.NameReviewIds!=null)
                updated[key]=target with {NameReviewIds=ids.Length==0?null:ids,ReviewPending=ids.Length>0};
        }
        var retained=new List<SalaryTrustEntry>();
        foreach(var e in ledger.Entries){
            if(e.Year*100+e.Month!=period) retained.Add(e);
            else if(updated.Remove(Key(e),out var next)) retained.Add(next);
            else {
                var prior=e.NameReviewIds!=null?e with {NameReviewIds=null,ReviewPending=false}:e;
                if(prior.AutomaticCash!=true || !CanReconcileCash(prior))retained.Add(prior with {CashDetached=true});
            }
        }
        retained.AddRange(updated.Values);
        var months=(ledger.CashMonths??[]).Where(m=>m.Period!=period).Append(new(period,cash)).OrderBy(m=>m.Period).ToArray();
        var result=ledger with {Entries=retained,CashMonths=months};
        if(ledger.Entries.SequenceEqual(retained) && ledger.CashMonths?.FirstOrDefault(m=>m.Period==period) is { } priorMonth &&
           priorMonth.Rows.SequenceEqual(cash)) return ledger;
        Validate(result);
        return result;
    }

    public static SalaryTrustLedger ReplaceSpreadsheet(SalaryTrustLedger incoming, SalaryTrustLedger old)
    {
        var previous = old.Entries.ToDictionary(Key);
        bool Managed(SalaryTrustEntry e) => e.LocallyManaged == true || !CanDelete(e);
        var rows = new List<SalaryTrustEntry>();
        foreach (var entry in incoming.Entries) {
            if (previous.Remove(Key(entry), out var prior))
                rows.Add(Managed(prior) ? prior with { LocallyManaged = true } : entry with { Id = prior.Id, BookIds = prior.BookIds });
            else rows.Add(entry);
        }
        rows.AddRange(previous.Values.Where(Managed).Select(e => e with { LocallyManaged = true }));
        var result = incoming with { Entries = rows, CashMonths = old.CashMonths, CancelledPayments = old.CancelledPayments };
        Validate(result);
        return result;
    }

    /// تاريخ ميلادي مدني yyyy-MM-dd بين 1900 و2200 (مطابق لـ validDate في الآيفون).
    public static bool ValidDate(string text) =>
        text.Length == 10 && DateOnly.TryParseExact(text, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date) && date.Year is >= 1900 and <= 2200;

    /// مرشح حالة الصرف (مطابق لـ PaymentFilter في الآيفون).
    public static readonly (SalaryTrustFilter Filter, string Title)[] Filters =
        [(SalaryTrustFilter.All, "كل الحالات"), (SalaryTrustFilter.Unfinished, "غير مكتمل"), (SalaryTrustFilter.Unpaid, "غير مصروف"),
         (SalaryTrustFilter.Partial, "مصروف جزئياً"), (SalaryTrustFilter.Paid, "مصروف بالكامل"), (SalaryTrustFilter.Review, "للمراجعة")];
    public static string FilterTitle(SalaryTrustFilter filter) => Filters.First(f => f.Filter == filter).Title;
    public static bool Includes(SalaryTrustFilter filter, SalaryTrustEntry e)
    {
        if (filter == SalaryTrustFilter.All) return true;
        if (e.ReviewPending) return filter == SalaryTrustFilter.Review;
        return filter switch
        {
            SalaryTrustFilter.Unfinished => Remaining(e) > 0,
            SalaryTrustFilter.Unpaid => Paid(e) == 0,
            SalaryTrustFilter.Partial => Paid(e) > 0 && Remaining(e) > 0,
            SalaryTrustFilter.Paid => Remaining(e) == 0,
            _ => false,
        };
    }
    public static string PaymentStatus(SalaryTrustEntry e) =>
        e.CashDetached==true ? "خارج الرصيد للمراجعة" : e.ReviewPending ? "للمراجعة" : Remaining(e) == 0 ? "مصروف بالكامل" : Paid(e) > 0 ? "مصروف جزئياً" : "غير مصروف";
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
    public static long Remaining(SalaryTrustEntry e) => e.CashDetached==true || e.NameReviewIds!=null ? 0 : e.Amount - Paid(e);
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
