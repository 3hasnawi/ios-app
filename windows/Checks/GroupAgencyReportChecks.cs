using AnbarPayroll;
using A=SalaryDesktop.Core;

static class GroupAgencyReportChecks
{
    public static void Run(string folder)
    {
        const string month="تشرين الثاني 2026";
        var raf=A.TransferGroup.Rafidain;
        var other=A.TransferGroup.OtherBanks;
        A.TransferEntry Entry(string title,decimal amount,A.TransferGroup group)=>new("deduction|"+title,month,title,amount,1,0,null,group,null,false);
        var first=Entry("مديرية تنفيذ تجريبية",120,raf);
        var second=Entry("مصرف تجريبي",80,raf);
        var third=Entry("جهة أخرى",45,other);
        A.Deduction Row(string title,int amount)=>new(month,"منتسب تجريبي",title,amount,"ملف ١","رقيب");
        A.BackupSnapshot source=new("","",0,[],[],[Row(first.Title,120),Row(second.Title,80),Row(third.Title,45),
            Row(first.Title,500) with{Month="شهر آخر"},Row(first.Title,500) with{Amount=null,Note="⟦حالة الاستقطاع:موقوف⟧"}],0,[],[],new Dictionary<string,byte[]>());
        A.TransferSnapshot plan=new(month,"","",[second,first,third,third with{Id="payroll|health",Group=raf}],[]);
        var selected=GroupAgencyReport.Sections(source,plan,raf,null,false);
        if(!selected.Select(s=>s.Entry).SequenceEqual([second,first]) || selected.Any(s=>!s.CanExport || s.Rows.Length!=1))
            throw new Exception("Mixed groups, months or inactive/payroll rows");
        var rashid=GroupAgencyReport.Sections(source,plan,other,null,false);
        if(rashid.Single().Entry!=third || !rashid.Single().CanExport)throw new Exception("Other banks book mismatch");
        var report=GroupAgencyReport.StatementFor("قسم تجريبي","كتاب الرافدين",[selected[1]]);
        if(report.Sheets.Single().Total!=120 || report.Sheets[0].Name!=first.Title)throw new Exception("Selection changed");
        var mismatch=GroupAgencyReport.Sections(source,plan with{Entries=[first with{Amount=121}]},raf,null,false);
        try{GroupAgencyReport.StatementFor("","",mismatch);throw new Exception("Accepted mismatched agency");}catch(InvalidDataException){}
        var part=new SplitPart(new(new("deductions",month,first.Title,2,120),null,"rafidain",0,null,null,false),
            [new(1,"اسم حالي","رقيب","",90,"ملف أ",first.Title,"current")],
            [new(2,"اسم مؤجل","عقد","",30,"ملف ب",first.Title,"held")]);
        ContractBatch batch=new("demo",month,0,0,new(),"","",[],[part]);
        foreach(bool held in new[]{false,true}){
            var section=GroupAgencyReport.Sections(source,batch.Plan(held),raf,batch,held).Single();
            if(!section.CanExport || section.Rows.Single().Amount!=(held?30:90) || section.Rows[0].Reference!=(held?"ملف ب":"ملف أ"))
                throw new Exception("Incorrect frozen portion");
        }
        // A deductions-only store has no payroll, routing information or transfer books.
        var ledger=new Store(Path.Combine(folder,"directorate-ledger"));
        const string previous="تشرين الأول 2026",office="مديرية التنفيذ الثانية";
        ledger.ApplyExcel(new(previous,[],[Row(first.Title,999) with{Month=previous}],[]),null);
        ledger.ApplyExcel(new(month,[],[
            Row(first.Title,120),Row(first.Title,30) with{Name="عقد تجريبي",Rank="عقود"},
            Row(office,45),Row("مديرية تنفيذ غير مرتبطة",15),Row("مديرية شؤون أخرى",60),
            Row("مصرف تجريبي",80),Row("جهة أخرى",500),
            Row("مديرية تنفيذ متوقفة",1) with{Amount=null,Note="⟦حالة الاستقطاع:موقوف⟧"}],[]),ledger.Active);
        var revision=ledger.Active;
        var offices=GroupAgencyReport.AllDirectorates(ledger,month);
        if(offices.Length!=3 || !offices.Select(x=>x.Title).ToHashSet().SetEquals([first.Title,office,"مديرية تنفيذ غير مرتبطة"]) ||
            offices.Sum(x=>x.DetailTotal)!=210 || offices.Any(x=>!x.CanExport || x.Entry!=null) ||
            GroupAgencyReport.AllDirectorates(ledger,previous).Single().DetailTotal!=999 ||
            GroupAgencyReport.AllDirectorates(ledger,"كانون الأول 2026").Length!=0)
            throw new Exception("Expected only the selected month's active directorate deductions");
        var allReport=GroupAgencyReport.StatementFor("اختبار","كل مديريات التنفيذ",offices);
        var bytes=allReport.ExcelBytes();
        File.WriteAllBytes(Path.Combine(folder,"all-directorates.xlsx"),bytes);
        using(var excel=new ClosedXML.Excel.XLWorkbook(new MemoryStream(bytes))){
            if(excel.Worksheets.Count!=3 || excel.Worksheet(first.Title).Cell("D6").GetDouble()!=150)
                throw new Exception("Expected one worksheet per directorate with all monthly deductions");
            foreach(var item in offices){
                var tab=excel.Worksheet(item.Title);
                if(!tab.RightToLeft || tab.Cell("E4").GetString()!="ملف ١" ||
                    tab.Cell(4+item.Rows.Length,4).GetValue<decimal>()!=item.DetailTotal ||
                    !tab.Cell("A2").GetString().Contains(item.Title))
                    throw new Exception("Workbook lost a title, reference or amount");
            }
        }
        if(ledger.Active!=revision)throw new Exception("Report changed the original ledger");
        var incomplete=new AgencyBookSection(office,month,[new("رقيب","ناقص",null,"")]);
        try{GroupAgencyReport.StatementFor("","",[incomplete]);throw new Exception("Missing amounts were exported");}
        catch(InvalidDataException){}
        Console.WriteLine("PASS monthly directorates from deductions alone, independent worksheets, sums, references and exclusions");
        var longSection=new AgencyBookSection(first with{Amount=12000},Enumerable.Repeat(selected[1].Rows[0],100).ToArray());
        var printable=GroupAgencyReport.StatementFor("قسم تجريبي","تنفيذات مجمعة · كتاب الرافدين",[selected[0],longSection]);
        if(printable.Sheets[0].Columns.Length!=4 || printable.Sheets[1].Columns.Length!=5 ||
           printable.Sheets[1].Rows[^1][4] as string!="ملف ١" || selected[0].Rows[0].Reference!="ملف ١")
            throw new Exception("Grouped agency reference visibility");
        var mixed=Statement.Entities(new[]{first,second}.Select(e=>new Deduction(month,202611,"منتسب تجريبي","رقيب",e.Title,"ملف ١",e.Amount,"")),"قسم تجريبي",true);
        var bank=mixed.Sheets.Single(s=>s.Name==second.Title);
        if(!mixed.Sheets[0].ExecutionSummary || mixed.Sheets[0].Total!=200 || bank.ExecutionSummary ||
           bank.Columns.Length!=4 || bank.Rows.Single().Length!=4 || bank.Total!=80 ||
           mixed.Sheets.Single(s=>s.Name==first.Title).Rows.Single()[4] as string!="ملف ١")
            throw new Exception("Agency details and summary must remain distinct");
        Directory.CreateDirectory(folder);
        var workbook=Path.Combine(folder,"reference-columns.xlsx");
        mixed.Excel(workbook);
        using(var book=new ClosedXML.Excel.XLWorkbook(workbook)){
            var detail=book.Worksheet(second.Title);
            if(detail.Cell("C4").GetString()!="منتسب تجريبي" || detail.Cell("C5").HasFormula ||
               detail.Cell("D5").GetDouble()!=80 || book.Worksheet(1).Cell("C6").GetDouble()!=2)
                throw new Exception("Invalid detail or summary formulas");
        }
        var html=printable.Html();
        if(html.Contains("المجموع العام") || html.Split("class='sum'").Length!=3)throw new Exception("Expected only two agency subtotals");
        File.WriteAllText(Path.Combine(folder,"group-agencies.html"),html);
        Console.WriteLine("PASS group report book isolation, posting order, selected total, mismatch rejection and frozen portions");
    }
}
