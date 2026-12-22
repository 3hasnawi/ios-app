namespace SalaryDesktop.Core;

public sealed record StaffProfileFacts(string Status, bool HighlightStatus, string DateLabel, string Date,
    string Mother, string Spouse, string Workplace, IReadOnlyList<StaffField> OtherFields)
{
    public enum ServiceState { Other, Current, Absent, Retired, Dismissed, Deceased, Resigned }

    // Classify only a roster status, never a person's name, a note or a deduction.
    public static ServiceState Classify(string status)
    {
        string key=PayrollAnalysis.Normalize(status);
        bool Starts(string term)=>key.StartsWith(term,StringComparison.Ordinal);
        if (Starts("هارب") || Starts("هروب") || key is "الهارب" or "الهروب" || Starts("فار من الخدمه"))
            return ServiceState.Absent;
        if (Starts("متقاعد") || Starts("تقاعد") || key is "التقاعد" or "المتقاعد" ||
            (Starts("محال") || Starts("احاله")) && key.Contains("تقاعد"))return ServiceState.Retired;
        if (key is "طرد" or "الطرد" or "مطرود" or "مطروده" or "المطرود" or "المطروده" or "تم طرده" or "تم طردها" ||
            Starts("طرد ") || Starts("الطرد ") || Starts("مطرود ") || Starts("مطروده ") || Starts("المطرود ") ||
            Starts("تم طرده ") || Starts("تم طردها "))return ServiceState.Dismissed;
        if (Starts("متوف") || Starts("المتوف") || key is "وفاه" or "الوفاه" or "توفي")return ServiceState.Deceased;
        if (Starts("مستقيل") || Starts("استقاله") || key is "الاستقاله" or "المستقيل")return ServiceState.Resigned;
        if (Starts("مستمر") || key is "بالخدمه" or "علي راس الخدمه")return ServiceState.Current;
        return ServiceState.Other;
    }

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

        string status = Value(member.Status, "الحالة الوظيفية", "حالة المنتسب", "حالة العمل", "حالة الخدمة");
        string mother = Value(member.Mother, "اسم الام الكامل", "اسم الام", "اسم الوالدة");
        string spouse = Value("", "اسم الزوجة/ الزوج", "اسم الزوجة", "اسم الزوجة الكامل", "اسم الزوج");
        if (spouse is "-" or "—" or "0" or "٠" or "لا يوجد" or "غير متوفر" or "غير مسجل") spouse = "";
        string label = "تاريخ الحالة";
        string[] dates = [];
        bool critical = false;
        var state=Classify(status);
        if (state == ServiceState.Dismissed) {
            label = "تاريخ الطرد";
            dates = [label, "تاريخ طرده", "تاريخ الطرد من الخدمة"];
            critical = true;
        } else if (state == ServiceState.Absent) {
            label = "تاريخ الهروب";
            dates = [label, "تاريخ هروبه", "تاريخ الهروب من الخدمة", "تاريخ وقوع الهروب"];
            critical = true;
        } else if (state == ServiceState.Retired) {
            label = "تاريخ الإحالة إلى التقاعد";
            dates = [label, "تاريخ الاحالة على التقاعد", "تاريخ الاحالة للتقاعد", "تاريخ احالته الى التقاعد", "تاريخ التقاعد", "تاريخ الإحالة"];
            critical = true;
        } else if (state == ServiceState.Deceased) {
            label = "تاريخ الوفاة";
            dates = [label, "تاريخ وفاته"];
        } else if (state == ServiceState.Resigned) {
            label = "تاريخ الاستقالة";
            dates = [label, "تاريخ قبول الاستقالة"];
        }
        string date = status.Length == 0 ? "" : Value("", [.. dates, "تاريخ الحالة الوظيفية", "تاريخ حالة المنتسب", "تاريخ الحالة", "تاريخ حالة الخدمة"]);
        string workplace = Value("", "محل العمل", "مكان العمل");
        if (workplace.Length == 0) workplace = member.Workplace.Trim();
        if (workplace.Length > 0) Value(workplace, "القسم", "المديرية");
        if (!string.IsNullOrWhiteSpace(member.Rank)) Value(member.Rank, "الرتبة");
        if (!string.IsNullOrWhiteSpace(member.Stat)) Value(member.Stat, "الرقم الإحصائي");
        if (!string.IsNullOrWhiteSpace(member.Unified)) Value(member.Unified, "الرقم الموحد");
        return new(status, critical, label, date, mother, spouse, workplace, fields.Where(f => !displayed.Contains(f)).ToArray());
    }
}
