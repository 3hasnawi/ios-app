using AnbarPayroll;
using A = SalaryDesktop.Core;

static class BookCoverageChecks
{
    public static void Run(Action<bool,string> check)
    {
        const string month="تشرين الثاني 2026";
        var breakdown=new Dictionary<string,decimal>{
            ["صندوق شهداء الشرطة"]=0,["الرعاية الصحية"]=0,["النشاط الرياضي"]=0,
            ["الضريبة"]=0,["الحماية الاجتماعية"]=0,["شركة عراق الجوال"]=0};
        var bank=new A.BankSummary(month,120,800,0,0,0,100,100,2,0,0,0,0,0,breakdown,new(10,20,30),[],[]);
        A.TransferEntry Entry(string title,string local)=>new("deduction|"+title,month,title,50,1,0,
            new(title,"","الرافدين / فرع الأنبار","",local),A.TransferGroup.Anbar,null,false);
        var a=Entry("جهة تجريبية أ","000000000000031");
        var b=Entry("جهة تجريبية ب","000000000000032");
        var live=new A.TransferSnapshot(month,"","",[a,b],[]);
        var links=new Dictionary<string,string[]>{{a.Id,["كتاب أ"]},{b.Id,["كتاب ب"]}};
        BookCoverage Match(ContractBatch? batch=null,bool stale=false)=>BookCoverage.Calculate(bank,live,batch,true,stale,links);

        var all=Match();
        check(all.Complete && all.Required==220 && all.Covered==220 && all.Rows.Single(r=>r.Key=="cash_salary").Current==120,
            "cash included, card and three manual amounts excluded");
        var treasury=Match();
        treasury.AddTreasuryItem("treasury_schools","كتاب تجريبي","بند أ",20);
        treasury.AddTreasuryItem("treasury_schools","كتاب تجريبي","بند ب",30);
        check(treasury.Required==220 && treasury.Covered==270 && treasury.Excess==50,"treasury items increase allocation independently of bank basis");
        links.Remove(b.Id);
        check(!Match().Complete && Match().Missing==50,"unlinked source remains uncovered");
        links[a.Id]=["كتاب أ","كتاب ب"];
        var offset=Match();
        check(!offset.Complete && offset.Required==offset.Covered && offset.Missing==50 && offset.Excess==50 &&
            offset.Rows.Count(r=>r.NeedsReview)==2,"one missing and one duplicate do not cancel");
        SplitPart Part(A.TransferEntry item,int n)=>new(
            new(new("deductions",month,item.Title,2,50),item.Account,"anbar",0,null,null,false),
            [new(n,"أ","رتبة","",30,"",item.Title,"أ")],[new(n+1,"ب","رتبة","",20,"",item.Title,"ب")]);
        var batch=new ContractBatch("test",month,0,0,new(){["contractRetirement"]=0m},"","",[],[Part(a,1),Part(b,3)]);
        var split=Match(batch);
        check(split.Complete && split.Rows.Single(r=>r.Key==a.Id).Current==30 &&
            split.Rows.Single(r=>r.Key==a.Id).Deferred==20,"frozen books cover current and deferred shares once");
        check(!Match(batch,true).Complete,"stale split cannot show complete");
    }
}
