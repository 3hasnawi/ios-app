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
            var leaveField=FoodContractNotes.LeaveField(month,first.Item);
            var updated=store.SaveFoodContractNotes(snapshot,new Dictionary<string,string>{[field]="",[leaveField]="نص اختباري",[FoodContractNotes.LeaveSizeField(month,first.Item)]="18"});
            var receiver=new Store(Path.Combine(folder.FullName,"receiver"));
            receiver.Import(updated.SourcePath);
            var values=FoodContractNotes.Read(receiver.Snapshot(month));
            if(FoodContractNotes.LeaveSize(values,month,first.Item)!=18 || FoodContractNotes.LeaveSize(values,"شهر آخر",first.Item)!=10 ||
               values[field]!="" || values[leaveField]!="نص اختباري" || values.ContainsKey(FoodContractNotes.LeaveField("شهر آخر",first.Item)) || values.ContainsKey(FoodContractNotes.Field("شهر آخر",first)) ||
               values.ContainsKey(FoodContractNotes.Field(month,groups[1])) || (first with {CustomNote=""}).Notes!="" ||
               !field.EndsWith("\u001f6000",StringComparison.Ordinal) || first.People[0].Note!=detail.Rows[0][3])
                throw new Exception("Food note edit scope, backup or payroll source mismatch");
        } finally {Directory.Delete(folder.FullName,true);}
        foreach(var text in new[]{A.FoodContractReport.DefaultLeaveNote,"نص اختباري",""}){
            using var archive=new ZipArchive(new MemoryStream(A.FoodContractReport.Excel(groups,month,text)));
            using var stream=archive.GetEntry("xl/worksheets/sheet1.xml")!.Open();
            var rows=XDocument.Load(stream).Descendants().Where(e=>e.Name.LocalName=="row").ToArray();
            var company=Array.FindIndex(rows,r=>r.Value.Contains("صافي حصة شركة عراق الجوال"));
            if(company<0 || (text=="" ? company!=rows.Length-1 : company!=rows.Length-2 || rows[^1].Value!=text))
                throw new Exception("Leave note must follow the company share and respect an empty override");
        }
        foreach(var size in new[]{8,10,18}){
            using var bytes=new MemoryStream(A.FoodContractReport.Excel(groups,month,A.FoodContractReport.DefaultLeaveNote,size));
            using var archive=new ZipArchive(bytes);
            using var sheet=archive.GetEntry("xl/worksheets/sheet1.xml")!.Open();
            var cell=XDocument.Load(sheet).Descendants().Last(e=>e.Name.LocalName=="c");
            using var styles=archive.GetEntry("xl/styles.xml")!.Open();
            var styleSheet=XDocument.Load(styles);
            var xf=styleSheet.Descendants().Single(e=>e.Name.LocalName=="cellXfs").Elements().ElementAt((int)cell.Attribute("s")!);
            var font=styleSheet.Descendants().Single(e=>e.Name.LocalName=="fonts").Elements().ElementAt((int)xf.Attribute("fontId")!);
            if((int)font.Elements().Single(e=>e.Name.LocalName=="sz").Attribute("val")! != size ||
               !font.Elements().Any(e=>e.Name.LocalName=="b"))throw new Exception("Wrong leave note font in Excel");
        }
        using var zip = new ZipArchive(new MemoryStream(A.FoodContractReport.Excel(groups, month)));
        using var input = zip.GetEntry("xl/worksheets/sheet1.xml")!.Open();
        var cells = XDocument.Load(input).Descendants().Where(c => c.Name.LocalName == "c").ToDictionary(c => (string)c.Attribute("r")!);
        var firstShare = groups.Count + 7;
        var shareFormulas = new[] { $"D{groups.Count + 3}", $"ROUND(E{firstShare}*0.03,0)",
            $"E{firstShare}-E{firstShare + 1}", $"ROUND(E{firstShare + 2}*0.018,0)", $"E{firstShare + 2}-E{firstShare + 3}" };
        for (int i = 0; i < shareFormulas.Length; i++)
            if (cells[$"E{firstShare+i}"].Elements().Single(e => e.Name.LocalName == "f").Value != shareFormulas[i])
                throw new Exception("Company share formula does not match the compact worksheet layout");
        if (cells["E2"].Value != "ملاحظات التسوية" || cells["E3"].Value != first.Notes || cells["D3"].Elements().Single(e => e.Name.LocalName == "f").Value != "B3*C3" ||
            cells["D3"].Elements().Single(e => e.Name.LocalName == "v").Value != "210000")
            throw new Exception("Food contract workbook notes or numeric total mismatch");
    }
}
