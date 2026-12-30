using AnbarPayroll;
using A=SalaryDesktop.Core;
static partial class UnifiedChecks
{
    static void Letters(string root,Action<bool,string> check){
        var store=new Store(Path.Combine(root,"links"),true);
        const string m="كانون الأول 2026",n="كانون الثاني 2027";
        A.ExecutionAccount old=new("جهة تجريبية",AccountingTests.Iban("RAFB",52),"مصرف الرافدين / فرع الأنبار","RAFBIQBA111",null);
        var other=old with{Branch="مصرف الرافدين / فرع تجريبي",Iban=AccountingTests.Iban("RAFB",53)};
        void Import(string month,int value)=>store.ApplyExcel(new(month,[],[new(month,"منتسب",old.Entity,value,"","شرطي")],[]),store.Active);
        Import(m,3000);
        var links=new Dictionary<string,string>{{"deduction|"+A.PayrollAnalysis.Normalize(old.Entity),A.PayrollAnalysis.Normalize(old.Entity)}};
        Store.AccountEdit[] edits=[new(null,old)];
        check(Reject(()=>store.SaveAccountEdits(store.Snapshot(m),edits,links))&&store.Snapshot().Accounts.Count==0,"beneficiary link requires existing payer");
        var payer=AccountingTests.Iban("RAFB",65);
        store.SaveBankStatementSettings(store.Snapshot(m),m,null,"الدافع",payer);
        store.SaveAccountEdits(store.Snapshot(m),edits,links);
        var s=store.Snapshot(m);var plan=A.TransferPreparation.Prepare(s,m);var entry=plan.Entries.Single();
        var t=new A.LetterTemplate{Title="كتاب مشترك",Body=A.LetterTemplate.LinkedBody,Account=old.Iban,Recipient="عنوان يدوي",Attachments="مرفقات اختبار",
            TransferLink=new(old.Entity,old.Branch,entry.Id),FirstSigner="توقيع تجريبي"};
        store.SaveLetterTemplate(s,null,t);
        s=store.Snapshot(m);
        check(Reject(()=>store.LinkIndividual(s,"housing",entry,plan.Entries)) && Store.LinkedBooks(s,entry,plan.Entries).Count==1,"second book needs explicit replacement");
        store.LinkIndividual(s,"housing",entry,plan.Entries,true);
        s=store.Snapshot(m);
        var later=t with{Id=Guid.NewGuid()};
        store.SaveLetterTemplate(s,null,later);
        s=store.Snapshot(m);
        check(Reject(()=>Store.RequireExclusive(s,entry,plan)) && Store.LinkedBooks(s,entry,plan.Entries).Count==2,"existing conflict blocks affected export");
        store.ChooseLetter(s,entry,plan.Entries,later.Id.ToString());
        s=store.Snapshot(m);
        check(Store.LetterLibrary(s).Single(x=>x.Id==t.Id).TransferLink!.Inactive==true &&
            A.IndividualLetterLinks.Resolve(s,"housing",plan.Entries,()=>old.Iban[^15..])==null,"inactive survives and suppresses Word fallback");
        var excel=Path.Combine(root,"accounts.xlsx");
        using(var book=new ClosedXML.Excel.XLWorkbook()){
            var sheet=book.AddWorksheet("الحسابات");sheet.Cell(1,1).Value="الجهة المستفيدة";sheet.Cell(1,2).Value="IBAN";
            sheet.Cell(2,1).Value=old.Entity;sheet.Cell(2,2).Value=other.Iban;book.SaveAs(excel);
        }
        var edit=Store.AccountWorkbook(s,excel).Single();
        check(edit.After==old with{Iban=other.Iban} && Store.AccountReview(s,[edit]).Contains(t.Title),"account import retains omitted fields and previews linked templates");
        store.SaveDirectoryAccount(s,old,other);
        var changed=store.Snapshot(m);
        var grouped=A.TransferPreparation.Prepare(changed,m);
        var saved=Store.LetterLibrary(changed).Single(x=>x.Id==later.Id);
        check(saved.Recipient==t.Recipient && saved.Attachments==t.Attachments && saved.Account==other.Iban &&
            saved.TransferLink!.IndividualOnly==true && !A.TemplateLetterPdf.MatchesBeneficiary(saved,grouped.Entries.Single()) &&
            A.TransferPreparation.Payer(changed).Iban==payer,"group migration keeps manual fields, payer and template without duplicate");
        store.SaveDirectoryAccount(changed,other,old);
        Import(n,6500);
        var restored=new Store(Path.Combine(root,"link-return"));restored.Import(store.Archive);
        var fresh=restored.Snapshot(n);var next=A.TransferPreparation.Prepare(fresh,n);
        var active=Store.LetterLibrary(fresh).Single(x=>x.Id==later.Id);
        check(A.TemplateLetterPdf.LinkedEntry(active,n,next).Amount==6500 && Store.LinkedBooks(fresh,next.Entries.Single(),next.Entries).Single().Id==later.Id.ToString(),"ZIP return to individual uses 6500 instead of 3000 and exactly one template");
    }
}