using System.Globalization;
using System.Text.Json;

namespace SalaryDesktop.Core;

public sealed record ProfileLine(string Title, string Value, decimal? Amount = null, string Note = "");
public sealed record ProfileMonth(string Month, IReadOnlyList<Employee> Employees, IReadOnlyList<Deduction> Deductions)
{
    public Employee? Employee => Employees.Count == 1 ? Employees[0] : null;
    public bool Ambiguous => Employees.Count > 1;
}
public sealed record PayrollIdentity(string? Number, string? NumberMonth, IReadOnlyList<ProfileLine> Changes);
public sealed record PersonProfile(string Key, string Name, IReadOnlyList<ProfileMonth> Months, StaffMember? Staff);
public sealed record Payslip(IReadOnlyList<ProfileLine> Allowances, ProfileLine? Gross, IReadOnlyList<ProfileLine> Deductions, ProfileLine? TotalDeductions,
    IReadOnlyList<ProfileLine> EntityDeductions, IReadOnlyList<ProfileLine> Info, decimal? Net);
public sealed record ProfileChange(string Title, string Before, string After, string Difference);
public sealed record DeductionHistoryRow(string Month, string Title, decimal? Amount, string Note);
public sealed record SearchPerson(string Key, string Name, string Rank, string Workplace, string LatestMonth, string Unified, string Stat, string Mother);

/// ملف المنتسب: كل ما يخصه في الأشهر المحفوظة، مربوطاً بالاسم الموحّد بلا مسافات مثل الآيفون.
public static class PersonProfiles
{
    public static string Key(string name) => PayrollAnalysis.Normalize(name).Replace(" ", "", StringComparison.Ordinal);

    private static readonly string[] AllowanceKeys = ["الاسمي", "عدد العلاوات", "الخطورة", "الارزاق", "الاستثنائية", "الاطفال", "الزوجية", "الشهادة", "منصب", "مخصصات صنف", "نسبة الصنف", "جامعية", "مخصصات نقل", "مؤقتة", "اضافية", "مخصصات اخرى", "لقب علمي", "نسبة من الاسمي"];
    private static readonly string[] CountKeys = ["عدد العلاوات", "نسبة الصنف", "نسبة من الاسمي"];
    private static readonly string[] DeductionKeys = ["توقيفات تقاعدية", "الرعاية الصحية", "صندوق الشهداء", "نشاط صحي", "نشاط رياضي", "الضريبة", "تضمين", "ايراد نهائي", "تامين صحي", "حماية الاجتماعية", "رسم طابع", "مجموع استقطاعات المصارف", "% استقطاع 3"];
    private static readonly (string Name, string Amount)[] Pairs = [("اسم الاستقطاع", "مبلغ الاستقطاع"), ("2اسم الاستقطاع", "2مبلغ الاستقطاع"), ("اسم استقطاع المؤقته", "استقطاع مؤقت")];
    private static readonly string[] InfoKeys = ["الدرجة الوظيفية", "الرقم الوظيفي", "الرقم الموحد", "رقم الضمان الصحي", "طريقة الدفع", "توطين المصرف", "IBAN", "اسم الوكالة", "اسم المديرية", "NO_markaz", "اسم الشهادة", "اسم الشهدة", "اسم المنصب", "اسم الصنف", "اسم المخصصات الاخرى", "اسم اللقب العلمي", "ملاحظات عامه", "ملاحظات"];

    public static Dictionary<string, string> Details(Employee employee)
    {
        if (employee.Details is null || employee.Details.Length == 0) return new(StringComparer.Ordinal);
        try { return JsonSerializer.Deserialize<Dictionary<string, string>>(employee.Details) ?? new(StringComparer.Ordinal); }
        catch (JsonException ex) { throw new InvalidDataException("تعذّر قراءة تفاصيل راتب المنتسب.", ex); }
    }

    public static string PayrollNumber(Employee employee) =>
        MonthNames.SortKey(employee.Month) < 202612 ? "" :
        SalaryReview.Identifier(Details(employee).GetValueOrDefault("الرقم الموحد") ?? "");

    // اختلاف كتابة الشهر لا يجعل صفّي الراتب سجلين صالحين للربط.
    public static ProfileMonth[] GroupMonths(IEnumerable<Employee> payroll, IEnumerable<Deduction> deductions)
    {
        static string Period(string name) => MonthNames.SortKey(name) is > 0 and var key
            ? key.ToString(CultureInfo.InvariantCulture) : name;
        var pay = payroll.ToLookup(e => Period(e.Month));
        var cuts = deductions.ToLookup(e => Period(e.Month));
        return pay.Select(g => g.Key).Union(cuts.Select(g => g.Key)).Select(key => {
            var rows = pay[key].ToArray();
            return new ProfileMonth(rows.FirstOrDefault()?.Month ?? cuts[key].First().Month, rows, cuts[key].ToArray());
        }).OrderByDescending(m => MonthNames.SortKey(m.Month)).ToArray();
    }

    public static PayrollIdentity Identity(IEnumerable<ProfileMonth> months)
    {
        var trusted = months.Where(m => m.Employee != null)
            .Select(m => new ProfileLine(m.Month, PayrollNumber(m.Employee!)))
            .Where(p => p.Value.Length > 0).OrderByDescending(p => MonthNames.SortKey(p.Title)).ToArray();
        if (trusted.Select(p => p.Value).Distinct().Skip(1).Any()) return new(null, null, trusted);
        return new(trusted.FirstOrDefault()?.Value, trusted.FirstOrDefault()?.Title, []);
    }

    public static PersonProfile Build(BackupSnapshot source, string name, IReadOnlyList<StaffMember>? staff)
    {
        var key = Key(name);
        if (key.Length == 0) throw new InvalidDataException("اسم المنتسب فارغ.");
        var months = GroupMonths(source.Employees.Where(e => Key(e.Name) == key),
            source.Deductions.Where(d => Key(d.Name) == key));
        var members = staff?.Where(s => Key(s.Name) == key).Take(2).ToArray();
        var member = members is { Length: 1 } && !months.Any(m => m.Ambiguous) ? members[0] : null;
        var display = months.SelectMany(m => m.Employees).Select(e => e.Name).FirstOrDefault() ?? member?.Name ?? months.SelectMany(m => m.Deductions).Select(d => d.Name).FirstOrDefault() ?? name;
        return new PersonProfile(key, display, months, member);
    }

    public static decimal? Amount(string value)
    {
        var digits = string.Concat(value.Trim().Select(c => c is >= '٠' and <= '٩' ? (char)('0' + c - '٠') : c is '٬' or ',' ? '\0' : c is '٫' ? '.' : c).Where(c => c != '\0'));
        return decimal.TryParse(digits, NumberStyles.Number, CultureInfo.InvariantCulture, out var amount) ? amount : null;
    }
    private static string Display(string value) => Amount(value) is { } amount && !value.Contains('%') ? ReportSheet.Money(amount) : value;

    public static Payslip Payslip(ProfileMonth month)
    {
        if (month.Ambiguous) throw new InvalidDataException("تكرّر الاسم في هذا الشهر. لا يمكن إسناد الاستقطاعات إلى راتب محدد.");
        var employee = month.Employee;
        var details = employee is null ? new Dictionary<string, string>(StringComparer.Ordinal) : Details(employee);
        string? Get(string key) => details.FirstOrDefault(p => PayrollAnalysis.Normalize(p.Key) == PayrollAnalysis.Normalize(key)).Value;
        var allowances = AllowanceKeys.Select(k => (k, v: Get(k))).Where(p => !string.IsNullOrWhiteSpace(p.v))
            .Select(p => new ProfileLine(p.k, CountKeys.Contains(p.k) ? p.v! : Display(p.v!), CountKeys.Contains(p.k) ? null : Amount(p.v!))).ToList();
        var deductions = DeductionKeys.Select(k => (k, v: Get(k))).Where(p => !string.IsNullOrWhiteSpace(p.v))
            .Select(p => new ProfileLine(p.k, Display(p.v!), Amount(p.v!))).ToList();
        foreach (var (nameKey, amountKey) in Pairs)
            if (Get(amountKey) is { Length: > 0 } value) deductions.Add(new ProfileLine(Get(nameKey) is { Length: > 0 } label ? label : amountKey, Display(value), Amount(value)));
        var gross = Get("الاستحقاق") is { Length: > 0 } g ? new ProfileLine("الاستحقاق", Display(g), Amount(g)) : null;
        var total = Get("مجموع الاستقطاعات") is { Length: > 0 } t ? new ProfileLine("مجموع الاستقطاعات", Display(t), Amount(t)) : null;
        var entities = month.Deductions.Select(d =>
        {
            var inactive = PayrollAnalysis.IsInactive(d);
            var note = d.Note; var end = note.IndexOf('⟧');
            if (inactive && end >= 0) note = note["⟦حالة الاستقطاع:".Length..end] + note[(end + 1)..];
            return new ProfileLine(d.Title, d.Amount is { } a ? ReportSheet.Money(a) : "غير محتسب", d.Amount, note.Trim());
        }).ToArray();
        var info = InfoKeys.Select(k => (k, v: k == "الرقم الموحد" && employee != null ? PayrollNumber(employee) : Get(k))).Where(p => !string.IsNullOrWhiteSpace(p.v)).Select(p => new ProfileLine(p.k == "NO_markaz" ? "المركز" : p.k, p.v!)).ToArray();
        return new Payslip(allowances, gross, deductions, total, entities, info, employee?.Net);
    }

    /// الشهر السابق مباشرة الموجود في ملف المنتسب.
    public static ProfileMonth? Previous(PersonProfile profile, string month)
    {
        var key = MonthNames.SortKey(month);
        return profile.Months.Where(m => MonthNames.SortKey(m.Month) < key).OrderByDescending(m => MonthNames.SortKey(m.Month)).FirstOrDefault();
    }

    public static IReadOnlyList<ProfileChange> Changes(PersonProfile profile, string month)
    {
        var current = profile.Months.FirstOrDefault(m => m.Month == month); var previous = Previous(profile, month);
        if (current is null || previous is null || current.Ambiguous || previous.Ambiguous) return [];
        var result = new List<ProfileChange>();
        string Money(decimal? v) => v is { } a ? ReportSheet.Money(a) : "—";
        string Diff(decimal? a, decimal? b) => a is { } x && b is { } y ? (y - x > 0 ? "+" : "") + ReportSheet.Money(y - x) : "";
        var before = previous.Employee; var after = current.Employee;
        if (before?.Net != after?.Net) result.Add(new("صافي الراتب", Money(before?.Net), Money(after?.Net), Diff(before?.Net, after?.Net)));
        if (before is not null && after is not null)
        {
            if (before.Rank != after.Rank) result.Add(new("الرتبة", before.Rank, after.Rank, "ترفيع أو تعديل"));
            if (before.Workplace != after.Workplace) result.Add(new("محل العمل", before.Workplace, after.Workplace, "نقل"));
            var a = Details(before); var b = Details(after);
            foreach (var k in new[] { "IBAN", "طريقة الدفع", "الدرجة الوظيفية" })
                if (a.GetValueOrDefault(k, "") != b.GetValueOrDefault(k, "")) result.Add(new(k, a.GetValueOrDefault(k, "—"), b.GetValueOrDefault(k, "—"), "تغيّر"));
            foreach (var k in AllowanceKeys.Concat(DeductionKeys).Concat(["الاستحقاق", "مجموع الاستقطاعات"]).Except(CountKeys))
            {
                var x = a.TryGetValue(k, out var va) ? Amount(va) : null; var y = b.TryGetValue(k, out var vb) ? Amount(vb) : null;
                if ((x ?? 0) != (y ?? 0)) result.Add(new(k, Money(x), Money(y), Diff(x ?? 0, y ?? 0)));
            }
        }
        var old = previous.Deductions.Where(d => !PayrollAnalysis.IsInactive(d)).GroupBy(d => d.Title).ToDictionary(g => g.Key, g => g.Sum(d => d.Amount ?? 0));
        var now = current.Deductions.Where(d => !PayrollAnalysis.IsInactive(d)).GroupBy(d => d.Title).ToDictionary(g => g.Key, g => g.Sum(d => d.Amount ?? 0));
        foreach (var title in old.Keys.Union(now.Keys).Order(StringComparer.Ordinal))
        {
            var x = old.GetValueOrDefault(title); var y = now.GetValueOrDefault(title);
            if (!old.ContainsKey(title)) result.Add(new("استقطاع جديد: " + title, "—", Money(y), "+" + Money(y)));
            else if (!now.ContainsKey(title)) result.Add(new("توقف الاستقطاع: " + title, Money(x), "—", Money(-x)));
            else if (x != y) result.Add(new("تغيّر الاستقطاع: " + title, Money(x), Money(y), Diff(x, y)));
        }
        return result;
    }

    public static IReadOnlyList<DeductionHistoryRow> History(PersonProfile profile) =>
        profile.Months.Where(m => !m.Ambiguous).SelectMany(m => m.Deductions.Select(d => new DeductionHistoryRow(m.Month, d.Title, PayrollAnalysis.IsInactive(d) ? null : d.Amount, d.Note.StartsWith("⟦", StringComparison.Ordinal) && d.Note.IndexOf('⟧') is var end and > 0 ? d.Note["⟦حالة الاستقطاع:".Length..end] + d.Note[(end + 1)..] : d.Note))).ToArray();

    /// فهرس البحث الشامل: آخر شهر لكل منتسب من الرواتب، ثم من لا رواتب لهم من الملاك.
    public static IReadOnlyList<SearchPerson> SearchIndex(BackupSnapshot source, IReadOnlyList<StaffMember>? staff)
    {
        var people = new Dictionary<string, SearchPerson>(StringComparer.Ordinal);
        var staffByKey = (staff ?? []).GroupBy(m => Key(m.Name)).Where(g => g.Count() == 1)
            .ToDictionary(g => g.Key, g => g.Single(), StringComparer.Ordinal);
        foreach (var group in source.Employees.GroupBy(e => Key(e.Name)).Where(g => g.Key.Length > 0))
        {
            var months = GroupMonths(group, []);
            var latest = months[0];
            var employee = latest.Employee;
            staffByKey.TryGetValue(group.Key, out var member);
            people[group.Key] = new SearchPerson(group.Key, latest.Employees[0].Name, employee?.Rank ?? "",
                employee?.Workplace ?? "", latest.Month, Identity(months).Number ?? "", member?.Stat ?? "", member?.Mother ?? "");
        }
        foreach (var (key, member) in staffByKey)
            if (!people.ContainsKey(key)) people[key] = new SearchPerson(key, member.Name, member.Rank, member.Workplace, "", "", member.Stat, member.Mother);
        return people.Values.ToArray();
    }
}
