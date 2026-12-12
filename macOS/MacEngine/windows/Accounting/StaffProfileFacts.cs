namespace SalaryDesktop.Core;

public sealed record StaffProfileFacts(string Status, bool HighlightStatus, string DateLabel, string Date,
    string Mother, string Spouse, string Workplace, IReadOnlyList<StaffField> OtherFields)
{
    public static StaffProfileFacts Read(StaffMember member)
    {
        var fields = StaffRecords.Sections(member).SelectMany(section => section.Fields)
            .Where(field => !string.IsNullOrWhiteSpace(field.Value)).ToArray();
        static string Key(string text) => PersonProfiles.Key(text.Replace("_", " ").Replace("/", " "));
        var lookup = fields.ToLookup(field => Key(field.Label));
        var displayed = new HashSet<StaffField>();
        string Value(string fallback, params string[] labels)
        {
            var matches = labels.SelectMany(label => lookup[Key(label)]).ToArray();
            var value = string.IsNullOrWhiteSpace(fallback) ? matches.FirstOrDefault()?.Value.Trim() ?? "" : fallback.Trim();
            foreach (var field in matches.Where(f => f.Value.Trim() == value)) displayed.Add(field);
            return value;
        }

        string status = Value(member.Status, "الحالة الوظيفية", "حالة المنتسب", "حالة العمل");
        string mother = Value(member.Mother, "اسم الام الكامل", "اسم الام", "اسم الوالدة");
        string spouse = Value("", "اسم الزوجة/ الزوج", "اسم الزوجة", "اسم الزوجة الكامل", "اسم الزوج");
        if (spouse is "-" or "—" or "0" or "٠" or "لا يوجد" or "غير متوفر" or "غير مسجل") spouse = "";
        string label = "تاريخ الحالة";
        string[] dates = [];
        bool critical = false;
        string normalized = PayrollAnalysis.Normalize(status);
        if (normalized.StartsWith("هارب", StringComparison.Ordinal) || normalized is "الهروب" or "هروب" or "هروب من الخدمه" or "فار من الخدمه") {
            label = "تاريخ الهروب";
            dates = [label, "تاريخ هروبه", "تاريخ الهروب من الخدمة", "تاريخ وقوع الهروب"];
            critical = true;
        } else if (normalized.StartsWith("متقاعد", StringComparison.Ordinal) || normalized is "تقاعد" or "التقاعد" ||
                   (normalized.StartsWith("محال", StringComparison.Ordinal) || normalized.StartsWith("احاله ", StringComparison.Ordinal)) && normalized.Contains("تقاعد")) {
            label = "تاريخ الإحالة إلى التقاعد";
            dates = [label, "تاريخ الاحالة على التقاعد", "تاريخ الاحالة للتقاعد", "تاريخ احالته الى التقاعد", "تاريخ التقاعد", "تاريخ الإحالة"];
            critical = true;
        } else if (normalized.StartsWith("متوف", StringComparison.Ordinal) || normalized is "وفاه" or "الوفاه") {
            label = "تاريخ الوفاة";
            dates = [label, "تاريخ وفاته"];
        } else if (normalized.StartsWith("مستقيل", StringComparison.Ordinal) || normalized is "استقاله" or "الاستقاله") {
            label = "تاريخ الاستقالة";
            dates = [label, "تاريخ قبول الاستقالة"];
        }
        string date = status.Length == 0 ? "" : Value("", [.. dates, "تاريخ الحالة الوظيفية", "تاريخ حالة المنتسب", "تاريخ الحالة"]);
        string workplace = Value("", "محل العمل", "مكان العمل");
        if (workplace.Length == 0) workplace = member.Workplace.Trim();
        if (workplace.Length > 0) Value(workplace, "القسم", "المديرية");
        if (!string.IsNullOrWhiteSpace(member.Rank)) Value(member.Rank, "الرتبة");
        if (!string.IsNullOrWhiteSpace(member.Stat)) Value(member.Stat, "الرقم الإحصائي");
        if (!string.IsNullOrWhiteSpace(member.Unified)) Value(member.Unified, "الرقم الموحد");
        return new(status, critical, label, date, mother, spouse, workplace, fields.Where(f => !displayed.Contains(f)).ToArray());
    }
}
