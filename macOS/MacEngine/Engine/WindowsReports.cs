using AnbarPayroll;
using A=SalaryDesktop.Core;
using System.Text.Json;

static class WindowsReports {
    internal static A.ReportAssets Fonts(){
        const string path="/System/Library/Fonts/Supplemental/";
        return new(File.ReadAllBytes(path+"Arial.ttf"),File.ReadAllBytes(path+"Arial Bold.ttf"),null);
    }
    internal static byte[] Logo(){
        using var stream=typeof(WindowsReports).Assembly.GetManifestResourceStream("IraqEmblem.png")!;
        using var bytes=new MemoryStream();
        stream.CopyTo(bytes);
        return bytes.ToArray();
    }
    public static object Make(Store store,string dir,string kind,string month,string name,string compare,string entity,string mode=""){
        string FileAt(string ext)=>Path.Combine(dir,"report."+ext);
        object Pdf(byte[] bytes,Func<byte[]>? excel=null){
            File.WriteAllBytes(FileAt("pdf"),bytes);
            if(excel!=null && mode!="preview")File.WriteAllBytes(FileAt("xlsx"),excel());
            return new {landscape=false,hasExcel=excel!=null};
        }
        object Print(Statement statement){
            if(mode!="excel")File.WriteAllText(FileAt("html"),statement.Html());
            if(mode!="preview")statement.Excel(FileAt("xlsx"));
            return new {landscape=statement.Landscape,hasExcel=true};
        }
        string header=store.Metadata("header") is {Length:>0} h?h:"قيادة شرطة محافظة الانبار";
        var now=DateTime.Now;
        if(kind=="annual"){
            int year=int.Parse(compare);
            return Print(store.PersonStatement(name,entity,"",year*100+1,year*100+12,header));
        }
        if(kind=="agencies")
            return Print(Statement.Entities(store.Find(new Filters(Agency:entity)).Where(d=>d.Month==month && (entity==""||d.Agency==entity)),header,true));
        if(kind is "salary" or "staff"){
            var source=store.PersonSnapshot(name);
            if(kind=="staff")return Pdf(A.StaffReportPdf.Generate(Store.StaffForPerson(source,name).Single(),Fonts(),Logo(),now));
            var m=A.PersonProfiles.Build(source,name,null).Months.Single(m=>m.Month==month);
            if(m.Ambiguous||m.Employee==null)throw new InvalidDataException("راجع تطابق اسم المنتسب في هذا الشهر.");
            return Pdf(A.SalaryReportPdf.Generate([A.SalaryReports.Make(m,true,false)],Fonts(),Logo(),now));
        }
        if(kind is "contractMonth" or "contractYear" or "contractStats"){
            var source=store.ContractYearSnapshot(month);
            if(kind=="contractMonth")return Print(WorkReports.ApprovedContractList(source,month));
            if(kind=="contractYear")return Print(store.ApprovedContractYear(source,int.Parse(compare)));
            return Print(store.ContractStatistics(source,compare==""?null:int.Parse(compare)));
        }
        if(kind=="contractHistory"){
            var snap=store.Snapshot(month);
            var archive=ContractArchive.Read(snap.SettingsPlists.GetValueOrDefault(ContractArchive.Key));
            return Print(WorkReports.ArchivedContractList(snap,month,archive.Approvals[month][int.Parse(compare)]));
        }
        if(kind=="contracts")return Print(WorkReports.ContractGuarantee(store.ContractYearSnapshot(month),month));
        var s=kind=="variance"?store.Snapshot(compare,month):store.Snapshot(month);
        if(!s.Employees.Any(e=>e.Month==month))throw new InvalidDataException("لا توجد رواتب لهذا الشهر.");
        switch(kind){
            case "bank":return Print(WorkReports.MonthlyBank(A.MonthlyBankReport.Sheet(s,A.BankStatementCalculator.Calculate(s,month))));
            case "command":return Print(WorkReports.Command(s,month));
            case "funding":return Print(WorkReports.Expenses(s,month));
            case "variance":return Print(WorkReports.ExpenseVariance(s,compare,month,false));
            case "food":{
                var rows=A.FoodContractReport.RowsForMonth(s,month).ToArray();
                if(rows.Length==0)throw new InvalidDataException("لا توجد قيود للإطعام.");
                var notes=FoodContractNotes.Read(s);
                var note=notes.GetValueOrDefault(FoodContractNotes.LeaveField(month,rows[0].Item),A.FoodContractReport.DefaultLeaveNote);
                var size=FoodContractNotes.LeaveSize(notes,month,rows[0].Item);
                rows=rows.Select(r=>r with {CustomNote=notes.GetValueOrDefault(FoodContractNotes.Field(month,r))}).ToArray();
                return Pdf(A.FoodContractReport.Pdf(rows,A.ReportSheet.HeaderFor(s),month,Fonts(),now,note,size),
                    ()=>A.FoodContractReport.Excel(rows,A.FoodContractReport.Title(s,month),note,size));
            }
            case "health":case "fund":{
                bool health=kind=="health";
                var items=s.Employees.Where(e=>e.Month==month).SelectMany(e=>e.Items==null?[]:JsonSerializer.Deserialize<Dictionary<string,decimal>>(e.Items)!.Keys.AsEnumerable())
                    .Distinct().Where(t=>health?A.HealthCareReport.Applies(t):A.FundReport.Applies(t)).ToArray();
                if(items.Length==0)throw new InvalidDataException("لم يُعثر على بند لهذا الكشف في رواتب الشهر.");
                if(items.Length>1&&!items.Contains(entity))return new {items};
                var item=items.Length==1?items[0]:entity;
                if(health){
                    var data=A.HealthCareReport.Build(s,month,item);
                    var title=A.HealthCareReport.Title(s,month,false);
                    var other=A.HealthCareReport.Title(s,month,true);
                    return Pdf(A.HealthCareReport.Pdf(data,title,other,Fonts(),now),()=>A.HealthCareReport.Excel(data,title,other));
                }
                var fund=A.FundReport.Summary(s,month,item);
                var caption=A.FundReport.Title(s,month);
                return Pdf(A.FundReport.Pdf(fund,caption,Fonts(),now),()=>A.FundReport.Excel(fund,caption));
            }
            default:throw new InvalidDataException();
        }
    }
}
