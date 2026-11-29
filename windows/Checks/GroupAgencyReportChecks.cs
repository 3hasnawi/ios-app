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
        var first=Entry("جهة أولى",120,raf);
        var second=Entry("جهة ثانية",80,raf);
        var third=Entry("جهة أخرى",45,other);
        A.Deduction Row(string title,int amount)=>new(month,"منتسب تجريبي",title,amount,"ملف ١","رقيب");
        A.BackupSnapshot source=new("","",0,[],[],[Row(first.Title,120),Row(second.Title,80),Row(third.Title,45),
            Row(first.Title,500) with{Month="شهر آخر"},Row(first.Title,500) with{Amount=null,Note="⟦حالة الاستقطاع:موقوف⟧"}],0,[],[],new Dictionary<string,byte[]>());
        A.TransferSnapshot plan=new(month,"","",[second,first,third,third with{Id="payroll|health",Group=raf}],[]);
        var selected=GroupAgencyReport.Sections(source,plan,raf,null,false);
        if(!selected.Select(s=>s.Entry).SequenceEqual([second,first]) || selected.Any(s=>!s.MatchesBook || s.Rows.Length!=1))
            throw new Exception("Mixed groups, months or inactive/payroll rows");
        var rashid=GroupAgencyReport.Sections(source,plan,other,null,false);
        if(rashid.Single().Entry!=third || !rashid.Single().MatchesBook)throw new Exception("Other banks book mismatch");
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
            if(!section.MatchesBook || section.Rows.Single().Amount!=(held?30:90) || section.Rows[0].Reference!=(held?"ملف ب":"ملف أ"))
                throw new Exception("Incorrect frozen portion");
        }
        var longSection=new AgencyBookSection(first with{Amount=12000},Enumerable.Repeat(selected[1].Rows[0],100).ToArray());
        var printable=GroupAgencyReport.StatementFor("قسم تجريبي","تنفيذات مجمعة · كتاب الرافدين",[selected[0],longSection]);
        Directory.CreateDirectory(folder);
        var html=printable.Html();
        if(html.Contains("المجموع العام") || html.Split("class='sum'").Length!=3)throw new Exception("Expected only two agency subtotals");
        File.WriteAllText(Path.Combine(folder,"group-agencies.html"),html);
        Console.WriteLine("PASS group report book isolation, posting order, selected total, mismatch rejection and frozen portions");
    }
}
