using System.IO.Compression;
using AnbarPayroll;
using System.Text.Json;
using System.Xml.Linq;
using A = SalaryDesktop.Core;

static class FoodContractChecks
{
    internal static void Run()
    {
        const string month = "شهر اختباري", item = "شركة عراق الجوال";
        var employees = Enumerable.Range(0, 38).Select(i =>
        {
            var note = i switch { 0 => "إجازة مرضية", 1 => "  إجازة   مرضية  ", 2 or 35 => "تنسيب", _ => "" };
            var items = JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string, decimal> { [item] = i == 35 ? 30000 : i == 36 ? 0 : 6000 });
            var fallback = i switch { 3 or 4 => "  تسوية   سابقة ", 1 => "قيمة احتياطية", _ => "" };
            var raw = JsonSerializer.SerializeToUtf8Bytes(new { headers = new[] { "اسم الاستقطاع", "اسم الاستقطاع ٢", "ملاحظات التسوية" },
                values = new[] { "غير معني", fallback, i == 3 ? "  " : note } });
            var details = new Dictionary<string, string>();
            if (i is 1 or 4) details["2اسم الاستقطاع"] = fallback;
            if (i == 2) details["ملاحظات التسوية"] = note;
            return new A.Employee(i == 37 ? "شهر آخر" : month, "منتسب تجريبي", "", $"قسم {i}", 0,
                items, JsonSerializer.SerializeToUtf8Bytes(details), i is 2 or 4 ? null : raw);
        }).ToArray();
        var source = new A.BackupSnapshot("", "", 1, [], employees, [], 0, [], [], new Dictionary<string, byte[]>());
        var groups = A.FoodContractReport.Rows(source, month, item);
        var first = groups.First();
        if (groups.Count != 2 || first.Amount != 6000 || first.Count != 35 || first.Total != 210000 ||
            first.Notes != "إجازة مرضية، تسوية سابقة، تنسيب" || groups[1].Notes != "تنسيب" ||
            first.People.Single(p => p.Workplace == "قسم 3").Note != "تسوية سابقة" ||
            first.People.Single(p => p.Workplace == "قسم 4").Note != "تسوية سابقة" ||
            first.People.Single(p => p.Workplace == "قسم 5").Note != "" ||
            first.People.Single(p => p.Workplace == "قسم 1").Note != "إجازة مرضية")
            throw new Exception("Food contract settlement grouping or payroll source mismatch");
        var detail = A.FoodContractReport.SubscriberSheet("جهة تجريبية", month, first);
        if (detail.Rows.Count != first.Count || detail.Amounts.Sum() != first.Total ||
            !detail.Rows.Any(r => r[2] == "قسم 2" && r[3] == "تنسيب"))
            throw new Exception("Food contract subscriber list mismatch");
        var folder=Directory.CreateTempSubdirectory("food-notes-");
        try {
            var store=new Store(Path.Combine(folder.FullName,"first"));
            store.ApplyExcel(new(month,employees.Where(e=>e.Month==month).ToList(),[],[]),store.Active);
            var snapshot=store.Snapshot(month);
            string field=FoodContractNotes.Field(month, first);
            var updated=store.SaveFoodContractNotes(snapshot,new Dictionary<string,string>{[field]=""});
            var receiver=new Store(Path.Combine(folder.FullName,"receiver"));
            receiver.Import(updated.SourcePath);
            var values=FoodContractNotes.Read(receiver.Snapshot(month));
            if(values[field]!="" || values.ContainsKey(FoodContractNotes.Field("شهر آخر",first)) ||
               values.ContainsKey(FoodContractNotes.Field(month,groups[1])) || (first with {CustomNote=""}).Notes!="" ||
               !field.EndsWith("\u001f6000",StringComparison.Ordinal) || first.People[0].Note!=detail.Rows[0][3])
                throw new Exception("Food note edit scope, backup or payroll source mismatch");
        } finally {Directory.Delete(folder.FullName,true);}
        using var zip = new ZipArchive(new MemoryStream(A.FoodContractReport.Excel(groups, month)));
        using var input = zip.GetEntry("xl/worksheets/sheet1.xml")!.Open();
        var cells = XDocument.Load(input).Descendants().Where(c => c.Name.LocalName == "c").ToDictionary(c => (string)c.Attribute("r")!);
        if (cells["E2"].Value != "ملاحظات" || cells["E3"].Value != first.Notes || cells["D3"].Elements().Single(e => e.Name.LocalName == "f").Value != "B3*C3" ||
            cells["D3"].Elements().Single(e => e.Name.LocalName == "v").Value != "210000")
            throw new Exception("Food contract workbook notes or numeric total mismatch");
    }
}
