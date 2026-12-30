using System.Text.Json;
using System.Globalization;
using System.Runtime.CompilerServices;

namespace SalaryDesktop.Core;

public sealed record SalaryReviewRow(string Kind, string Name, string Detail, decimal? Before, decimal? After)
{
    // Textual fields (including IBANs) retain their source values for comparison reports.
    public (string Previous,string Current)? ComparedField { get; init; }
    public (string Label,string Number)? DuplicateKey { get; init; }
    public string? FieldNote { get; init; }
}
public sealed record SalaryReviewResult(string Month, string? PreviousMonth, int EmployeeCount, int ExcludedAmbiguous, IReadOnlyList<SalaryReviewRow> Rows, IReadOnlyList<string> Notes)
{
    public string? ComparisonNote { get; init; }

    /// الحالات المشخّصة لصفحة التدقيق (SalaryReviewDiagnosis)؛ Rows تبقى للأعداد في الرئيسية.
    public IReadOnlyList<ReviewIssue> Issues { get; init; } = [];
}

/// مقارنة مبدئية لا تفترض أن الاسمين المتطابقين يعودان للشخص نفسه عند وجود تكرار.
public static class SalaryReview
{
    private static string Key(string text) => PayrollAnalysis.Normalize(text).Replace(" ", "", StringComparison.Ordinal);
    internal static Dictionary<string, string> Details(Employee e)
    {
        try {
            var fields=e.Details is null?new Dictionary<string,string>():JsonSerializer.Deserialize<Dictionary<string,string>>(e.Details)??throw new JsonException();
            if(e.RawColumns!=null){using var doc=JsonDocument.Parse(e.RawColumns);foreach(var (k,v) in doc.RootElement.GetProperty("headers").EnumerateArray().Zip(doc.RootElement.GetProperty("values").EnumerateArray())){
                string name=k.GetString()!;if(name is "عدد الاطفال" or "عدد الأطفال" or "الاطفال" or "مخصصات الأطفال" or "مخصصات الزوجية" or "مخصصات الشهادة" or "التحصيل الدراسي" or "الحالة الزوجية" or "الزوجية" or "الحالة الاجتماعية" or "اسم الشهادة" or "اسم الشهدة" or "الشهادة" or "IBAN" or "توطين المصرف")fields.TryAdd(name,v.GetString()!);
            }}
            return fields;
        }
        catch (JsonException ex) { throw new InvalidDataException("تعذّر قراءة بيانات أحد الرواتب للتدقيق.", ex); }
    }
    public static string Identifier(string value)
    {
        var digits = new System.Text.StringBuilder(value.Length);
        bool nonzero = false;
        foreach (char c in value) {
            if (char.IsWhiteSpace(c)) continue;
            int digit = CharUnicodeInfo.GetDecimalDigitValue(c);
            if (digit < 0) return "";
            digits.Append((char)('0' + digit));
            nonzero |= digit != 0;
        }
        return nonzero ? digits.ToString() : "";
    }
    internal static Dictionary<string, decimal> Items(Employee e)
    {
        try { return e.Items is null ? new() : JsonSerializer.Deserialize<Dictionary<string, decimal>>(e.Items) ?? throw new JsonException(); }
        catch (JsonException ex) { throw new InvalidDataException("تعذّر قراءة بنود أحد الرواتب للتدقيق.", ex); }
    }
    internal static decimal? Value(Dictionary<string, string> details, Dictionary<string, decimal> items, string title)
    {
        var key = PayrollAnalysis.Normalize(title);
        foreach (var (name, text) in details)
        {
            if (PayrollAnalysis.Normalize(name) != key || string.IsNullOrWhiteSpace(text)) continue;
            var normalized = TransferPreparation.NormalizeAccount(text).Replace(",", "", StringComparison.Ordinal).Replace("٬", "", StringComparison.Ordinal).Replace('٫', '.');
            return decimal.TryParse(normalized, NumberStyles.Float, CultureInfo.InvariantCulture, out var parsed) ? parsed : null;
        }
        foreach (var (name, value) in items) if (PayrollAnalysis.Normalize(name) == key) return value;
        return null;
    }
    private static string Rank(string value)
    {
        var s = PayrollAnalysis.Normalize(TransferPreparation.NormalizeAccount(value));
        foreach (var (word, digit) in new[] { ("الاول", "1"), ("اول", "1"), ("الثاني", "2"), ("ثاني", "2"), ("الثالث", "3"), ("ثالث", "3"), ("الرابع", "4"), ("رابع", "4"), ("الخامس", "5"), ("خامس", "5") }) s = s.Replace(word, digit, StringComparison.Ordinal);
        return new string(s.Where(c => !char.IsWhiteSpace(c) && c is not ('.' or '/' or '-')).ToArray());
    }
    /// النتيجة محفوظة لكل نسخة بيانات وشهر وقائمة ملاك (المرجع نفسه)، فالرئيسية وفتح التدقيق لا يعيدان الحساب.
    /// أي تعديل ينشئ BackupSnapshot جديدة فتُحسب من جديد.
    private static readonly ConditionalWeakTable<BackupSnapshot, Dictionary<string, (IReadOnlyList<StaffMember>? Staff, SalaryReviewResult Result)>> Cache = new();
    public static SalaryReviewResult Prepare(BackupSnapshot source, string month, IReadOnlyList<StaffMember>? staff = null)
    {
        var cache = Cache.GetOrCreateValue(source);
        lock (cache) if (cache.TryGetValue(month, out var hit) && ReferenceEquals(hit.Staff, staff)) return hit.Result;
        var computed = Compute(source, month, staff);
        var result = computed with { Issues = SalaryReviewDiagnosis.Build(source, computed) };
        lock (cache) cache[month] = (staff, result);
        return result;
    }
    // Home only needs the original rows. Diagnosis builds the drill-down for the audit screen.
    public static SalaryReviewResult Overview(BackupSnapshot source,string month,IReadOnlyList<StaffMember> staff)
        => Compute(source,month,staff,summary:true);

    private static SalaryReviewResult Compute(BackupSnapshot source, string month, IReadOnlyList<StaffMember>? staff,bool summary=false)
    {
        var key = MonthNames.SortKey(month);
        if (key == 0 || !source.Months.Any(m => m.Name == month)) throw new InvalidDataException("اختر شهراً محفوظاً صالحاً للتدقيق.");
        var current = source.Employees.Where(e => e.Month == month).ToArray();
        if (current.Length == 0) throw new InvalidDataException("لا توجد رواتب للشهر المختار.");
        if (current.Any(e => string.IsNullOrWhiteSpace(Key(e.Name)))) throw new InvalidDataException("يوجد راتب بلا اسم؛ راجع البيانات قبل التدقيق.");
        var rows = new List<SalaryReviewRow>(); var notes = new List<string>();
        var currentGroups = current.GroupBy(e => Key(e.Name)).ToDictionary(g => g.Key, g => g.ToArray(), StringComparer.Ordinal);
        foreach (var group in currentGroups.Values.Where(g => g.Length > 1)) rows.Add(new("أسماء مكررة", group[0].Name, $"الاسم موجود {group.Length} مرات؛ تحقق من الهوية.", null, null));
        foreach (var person in current.Where(e => e.Net is null)) rows.Add(new("صافي ناقص", person.Name, "صافي الراتب غير موجود.", null, null));
        var comparisonFields = new[]{new[]{"عدد الاطفال","عدد الأطفال"},new[]{"مخصصات الأطفال","الاطفال"},new[]{"الحالة الزوجية","الحالة الاجتماعية"},new[]{"مخصصات الزوجية","الزوجية"},new[]{"اسم الشهادة","اسم الشهدة","التحصيل الدراسي"},new[]{"مخصصات الشهادة","الشهادة"}};
        // Preserve the original order and spelling for exact and normalized lookup.
        var required = comparisonFields.SelectMany(x=>x).Concat(new[]{"الاستحقاق","مجموع الاستقطاعات","مجموع استقطاعات المصارف","الرعاية الصحية","IBAN","توطين المصرف","الرقم الموحد"})
            .Select(PayrollAnalysis.Normalize).ToHashSet(StringComparer.Ordinal);
        var keep = new Dictionary<string,bool>(StringComparer.Ordinal);
        Dictionary<string,string> ReviewData(Employee e){
            var data=Details(e);
            if(!summary)return data;
            var compact=new Dictionary<string,string>(StringComparer.Ordinal);
            foreach(var (header,text) in data){
                if(!keep.TryGetValue(header,out var needed)){
                    needed=required.Contains(PayrollAnalysis.Normalize(header));
                    if(keep.Count<2048)keep[header]=needed;
                }
                if(needed)compact.Add(header,text);
            }
            return compact;
        }
        var details = current.Select(e => (Employee: e, Data: ReviewData(e))).ToArray();
        string Iban(Dictionary<string, string> d) => TransferPreparation.NormalizeAccount(d.GetValueOrDefault("IBAN") ?? "");
        var withIban = details.Where(x => Iban(x.Data).Length > 0).ToArray();
        foreach (var row in withIban.Where(x => !TransferPreparation.ValidIban(Iban(x.Data)))) rows.Add(new("IBAN يحتاج مراجعة", row.Employee.Name, "رقم الحساب غير صالح وفق فحص IBAN العراقي.", null, row.Employee.Net) { ComparedField=("", Iban(row.Data)), FieldNote="رقم حساب غير صالح" });
        foreach (var group in withIban.GroupBy(x => Iban(x.Data)).Where(g => g.Select(x => Key(x.Employee.Name)).Distinct(StringComparer.Ordinal).Count() > 1))
            foreach (var row in group) rows.Add(new("IBAN مكرر", row.Employee.Name, "رقم الحساب مستخدم لأكثر من اسم؛ راجع الهوية.", null, row.Employee.Net) { ComparedField=("", group.Key), FieldNote="حساب مشترك بين أكثر من اسم" });
        if (withIban.Length > 0 && withIban.Length * 2 >= current.Length)
            foreach (var row in details.Where(x => Iban(x.Data).Length == 0)) rows.Add(new("IBAN فارغ", row.Employee.Name, "رقم الحساب غير موجود في الراتب.", null, row.Employee.Net) { ComparedField=("", "غير مسجل") });
        if (withIban.Length == 0) notes.Add("لا توجد أرقام IBAN ضمن تفاصيل الرواتب؛ لم يُجرَ فحص الحسابات.");
        {
            const string label = "الرقم الموحد";
            var shared = details.Select(x => (x.Employee, Printed: x.Data.GetValueOrDefault(label) ?? "", Number: Identifier(x.Data.GetValueOrDefault(label) ?? ""))).Where(x => x.Number.Length > 0)
                .GroupBy(x => x.Number).Where(g => g.Select(x => Key(x.Employee.Name)).Distinct(StringComparer.Ordinal).Count() > 1);
            foreach (var group in shared) foreach (var person in group) rows.Add(new("رقم مكرر", person.Employee.Name, label + " مستخدم لأكثر من اسم؛ راجع الهوية.", null, person.Employee.Net) { DuplicateKey=(label,group.Key), ComparedField=("", person.Printed), FieldNote=label+" مستخدم لأكثر من اسم" });
        }
        var activeDeductions = source.Deductions.Where(d => d.Month == month && !PayrollAnalysis.IsInactive(d)).ToArray();
        var byPerson = activeDeductions.Where(d => !TreasuryGuarantee.IsTitle(d.Title))
            .GroupBy(d => Key(d.Name)).ToDictionary(g => g.Key,
                g => g.Any(d => d.Amount == null) ? (decimal?)null : g.Sum(d => d.Amount), StringComparer.Ordinal);
        int incompletePeople = 0;
        var calculations = new List<SalaryReviewRow>(); int calculated = 0, healthFound = 0;
        foreach (var (employee, data) in details)
        {
            var items = Items(employee); var entitlement = Value(data, items, "الاستحقاق"); var deductions = Value(data, items, "مجموع الاستقطاعات");
            if (entitlement is not null && deductions is not null && employee.Net is not null)
            {
                calculated++; var expected = entitlement.Value - deductions.Value;
                if (Math.Abs(expected - employee.Net.Value) >= 1) calculations.Add(new("حساب الصافي", employee.Name, "الاستحقاق ناقص الاستقطاعات لا يساوي الصافي.", expected, employee.Net));
            }
            if (activeDeductions.Length > 0)
            {
                var person = Key(employee.Name);
                var bankAmount = Value(data, items, "مجموع استقطاعات المصارف");
                var entities = byPerson.GetValueOrDefault(person, 0m);
                // Duplicate salaries and deductions without payroll have their own review rows.
                if (currentGroups[person].Length == 1)
                {
                    if (entities is null || (bankAmount is null && entities != 0)) incompletePeople++;
                    else if (bankAmount is decimal expectedBank && Math.Abs(entities.Value - expectedBank) >= 1m)
                        rows.Add(new("مطابقة استقطاعات المنتسبين", employee.Name,
                            "الفرق بين مجموع الجهات واستقطاعات المصارف دون التضمين.", expectedBank, entities));
                }
            }
            var health = Value(data, items, "الرعاية الصحية");
            if (health is not null) { healthFound++; if (health != 0 && health % 3500 != 0) rows.Add(new("الرعاية الصحية", employee.Name, "المبلغ لا يقبل القسمة على ٣٬٥٠٠؛ راجع الاستقطاع.", null, health)); }
        }
        if (calculated == 0) notes.Add("لم تتوفر أعمدة كافية لفحص حساب الصافي.");
        else if ((decimal)calculations.Count / calculated >= .3m) notes.Add("لم يُعتمد فحص حساب الصافي لأن عدداً كبيراً من الصفوف لا يطابق الأعمدة؛ راجع تنسيق الملف.");
        else rows.AddRange(calculations);
        if (healthFound == 0) notes.Add("لم يُعثر على بند الرعاية الصحية لفحصه.");
        if (incompletePeople > 0) notes.Add($"تعذرت مطابقة استقطاعات {incompletePeople} من المنتسبين بسبب نقص مبلغ المصارف أو التنفيذ.");
        foreach (var deduction in activeDeductions.Where(d => !currentGroups.ContainsKey(Key(d.Name)))) rows.Add(new("استقطاع بلا راتب", deduction.Name, deduction.Title, null, deduction.Amount));
        if (activeDeductions.Length == 0) notes.Add("لا توجد استقطاعات فعالة لفحص مطابقتها مع الرواتب.");
        else
        {
            var bank = BankStatementCalculator.Calculate(source, month);
            if (bank.MissingExecutionAmounts > 0) notes.Add("توجد مبالغ استقطاع ناقصة؛ لم تُعتمد مطابقة المجموع.");
            else if (bank.BankDeductions > 0 && Math.Abs(bank.ExecutionDifference) >= 1) rows.Add(new("مجموع الاستقطاعات", "مجموع الشهر", "مجموع الجهات لا يطابق استقطاعات المصارف في الرواتب.", bank.BankDeductions, bank.ExecutionDeductions));
            else if (bank.BankDeductions == 0) notes.Add("لم يتوفر مجموع استقطاعات المصارف للمقارنة مع الجهات.");
        }
        var previousKey = MonthNames.Previous(month); var previousMatches = source.Months.Where(m => MonthNames.SortKey(m.Name) == previousKey).Select(m => m.Name).ToArray();
        string? previous = previousMatches.Length == 1 ? previousMatches[0] : null; int ambiguous = 0;
        string? comparisonNote = null;
        if (previous is null) notes.Add(comparisonNote = previousMatches.Length > 1 ? "توجد أكثر من تسمية للشهر السابق؛ لم تُجرَ المقارنة." : "الشهر السابق غير محفوظ؛ لم تُجرَ المقارنة بين الشهرين.");
        else
        {
            var old = source.Employees.Where(e => e.Month == previous).ToArray();
            if (old.Length == 0) notes.Add(comparisonNote = "لا توجد رواتب في الشهر السابق؛ لم تُجرَ المقارنة بين الشهرين.");
            else
            {
                var oldGroups = old.GroupBy(e => Key(e.Name)).ToDictionary(g => g.Key, g => g.ToArray(), StringComparer.Ordinal);
                var byEmployee = new Dictionary<Employee,Dictionary<string,string>>(ReferenceEqualityComparer.Instance);
                foreach(var pair in details)byEmployee[pair.Employee]=pair.Data;
                void Compare(Employee before, Employee after)
                {
                    if (before.Net is not null && after.Net is not null && before.Net != after.Net) rows.Add(new("تغيّر الصافي", after.Name, "راجع سبب تغير صافي الراتب.", before.Net, after.Net));
                    if (!string.IsNullOrWhiteSpace(before.Rank) && !string.IsNullOrWhiteSpace(after.Rank) && Rank(before.Rank) != Rank(after.Rank)) rows.Add(new("تغيّرت الرتبة", after.Name, before.Rank + " ← " + after.Rank, before.Net, after.Net) { ComparedField=(before.Rank, after.Rank) });
                    if (!string.IsNullOrWhiteSpace(before.Workplace) && !string.IsNullOrWhiteSpace(after.Workplace) && PayrollAnalysis.Normalize(before.Workplace) != PayrollAnalysis.Normalize(after.Workplace)) rows.Add(new("تغيّر محل العمل", after.Name, before.Workplace + " ← " + after.Workplace, before.Net, after.Net) { ComparedField=(before.Workplace, after.Workplace) });
                    var previousDetails=ReviewData(before);var currentDetails=byEmployee[after];
                    var oldIban=Iban(previousDetails);var newIban=Iban(currentDetails);
                    var oldBank=previousDetails.GetValueOrDefault("توطين المصرف","");var newBank=currentDetails.GetValueOrDefault("توطين المصرف","");
                    if(oldIban!=newIban||PayrollAnalysis.Normalize(oldBank)!=PayrollAnalysis.Normalize(newBank))
                        rows.Add(new("تغيّر الحساب",after.Name,$"السابق {oldBank} {oldIban} — الجديد {newBank} {newIban}",null,null) { ComparedField=((oldBank.Trim()+"\n"+oldIban).Trim(), (newBank.Trim()+"\n"+newIban).Trim()) });
                    foreach(var fields in comparisonFields){
                        string? Read(Dictionary<string,string> data){
                            foreach(var label in fields)if(data.TryGetValue(label,out var value))return value;
                            return data.FirstOrDefault(x=>fields.Any(f=>PayrollAnalysis.Normalize(f)==PayrollAnalysis.Normalize(x.Key))).Value;
                        }
                        var was=Read(previousDetails)??"";var now=Read(currentDetails)??"";
                        if(was!=now)rows.Add(new(fields[0],after.Name,$"السابق {was} — الجديد {now}",null,null) { ComparedField=(was, now) });
                    }
                }
                foreach (var (keyName, nowRows) in currentGroups)
                {
                    if (!oldGroups.TryGetValue(keyName, out var priorRows)) {
                        foreach (var row in nowRows) rows.Add(new("جديد في الرواتب", row.Name, row.Workplace, null, row.Net));
                        continue;
                    }
                    if (priorRows.Length == 1 && nowRows.Length == 1) { Compare(priorRows[0], nowRows[0]); continue; }
                    // A repeated name is only comparable for IDs unique on both sides.
                    var prior = priorRows.ToLookup(e => Identifier(ReviewData(e).GetValueOrDefault("الرقم الموحد") ?? ""));
                    int pairs = 0;
                    foreach (var group in nowRows.GroupBy(e => Identifier(byEmployee[e].GetValueOrDefault("الرقم الموحد") ?? ""))) {
                        if (group.Key.Length == 0 || group.Count() != 1 || prior[group.Key].Count() != 1) continue;
                        Compare(prior[group.Key].Single(), group.Single());
                        pairs++;
                    }
                    if (pairs != nowRows.Length || pairs != priorRows.Length) ambiguous++;
                }
                foreach (var (keyName, priorRows) in oldGroups)
                    if (!currentGroups.ContainsKey(keyName))
                        foreach (var row in priorRows) rows.Add(new("خارج من الرواتب", row.Name, row.Workplace, row.Net, null));
                if (ambiguous > 0) notes.Add($"تعذّرت مقارنة بعض سجلات {ambiguous} اسم مكرر لغياب رقم موحّد فريد في الشهرين.");
            }
        }
        if (staff is not null && staff.Count != source.StaffCount) throw new InvalidDataException("عدد سجلات الملاك لا يطابق النسخة؛ لم تُجرَ المطابقة.");
        if (staff is null || staff.Count == 0) notes.Add("لا توجد سجلات ملاك متاحة؛ لم تُجرَ مطابقة الملاك.");
        else
        {
            var indexed = staff.Select((member, index) => (member, index)).ToArray();
            var staffNames = indexed.GroupBy(x => Key(x.member.Name)).ToDictionary(g => g.Key, g => g.Select(x => x.index).ToArray(), StringComparer.Ordinal);
            var matched = new HashSet<int>();
            int skipped = 0;
            foreach (var employee in current)
            {
                if (!staffNames.TryGetValue(Key(employee.Name), out var indices)) {
                    rows.Add(new("راتب بلا ملاك", employee.Name, employee.Workplace, null, employee.Net));
                    continue;
                }
                matched.UnionWith(indices);
                if (indices.Length != 1) { skipped++; continue; }
                var member = staff[indices[0]];
                if (!string.IsNullOrWhiteSpace(employee.Rank) && !string.IsNullOrWhiteSpace(member.Rank) && Rank(employee.Rank) != Rank(member.Rank))
                    rows.Add(new("رتبة مختلفة عن الملاك", employee.Name, "الرواتب: " + employee.Rank + " · الملاك: " + member.Rank, null, employee.Net) { ComparedField=(member.Rank, employee.Rank) });
            }
            string[] inactive = ["تقاعد", "احاله", "وفاه", "متوفي", "شهيد", "استشهد", "فصل", "مفصول", "استقاله", "مستقيل", "ترقين", "طي قيد", "منقول", "نقل خارج", "انهاء خدمه", "منتهي"];
            foreach (var (member, index) in indexed)
            {
                var status = PayrollAnalysis.Normalize(member.Status);
                if (!matched.Contains(index) && !inactive.Any(status.Contains)) rows.Add(new("ملاك بلا راتب", member.Name, string.Join(" · ", new[] { member.Rank, member.Status, member.Workplace }.Where(x => !string.IsNullOrWhiteSpace(x))), null, null));
            }
            if (skipped > 0) notes.Add($"لم تُقارن رتبة {skipped:N0} سجل راتب لتكرّر الاسم في الملاك.");
        }
        notes.Add("هذه فحوص أولية؛ بعض تفاصيل التدقيق لم تكتمل بعد.");
        return new(month, previous, current.Length, ambiguous, rows.OrderBy(r => r.Kind, StringComparer.Ordinal).ThenBy(r => r.Name, StringComparer.Ordinal).ToArray(), notes) { ComparisonNote = comparisonNote };
    }
}
