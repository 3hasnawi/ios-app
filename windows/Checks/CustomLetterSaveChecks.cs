using AnbarPayroll;
using A=SalaryDesktop.Core;

static class CustomLetterSaveChecks
{
    public static void Run()
    {
        var dir=Directory.CreateTempSubdirectory();
        try{
            const string month="تشرين الثاني 2026";
            var store=new Store(dir.FullName);
            store.ApplyExcel(new(month,[new(month,"اسم تجريبي","موظف","قسم",1000,null,TrustCashChecks.Card,null)],[],[]),null);
            var book=new A.LetterTemplate{Title="كشف حساب",Body="النص الأول"};
            var other=new A.LetterTemplate{Title="كتاب ثان",Body="نص آخر"};
            var opened=store.SaveLetterTemplate(store.Snapshot(),null,book);
            store.SaveLetterTemplate(opened,null,other);
            var edit=book with{Body="النص المعدل"};
            var saved=store.SaveLetterTemplate(opened,null,edit);
            var library=Store.LetterLibrary(store.Snapshot());
            if(library.Count!=2 || library.Single(x=>x.Id==book.Id).Body!=edit.Body ||
                library.Single(x=>x.Id==other.Id).Body!=other.Body)throw new Exception("Lost letter edit");
            void RejectStale(){
                var before=store.Active;
                try{store.SaveLetterTemplate(opened,null,book);throw new Exception("Stale edit accepted");}
                catch(IOException){}
                if(store.Active!=before)throw new Exception("Archive changed on conflict");
            }
            RejectStale();
            store.SaveLetterTemplate(saved,null,edit,true);
            RejectStale();
            var linked=book with{TransferLink=new("جهة تجريبية","فرع",null),Account="12345",Footer="أول"};
            var start=store.SaveLetterTemplate(store.Snapshot(),null,linked);
            store.SaveLetterTemplate(start,null,linked with{Id=Guid.NewGuid(),Footer="جديد"});
            try{store.SaveLetterTemplate(start,null,linked);throw new Exception("Changed defaults overwritten");}
            catch(IOException ex) when(ex.Message.Contains("المستفيد")){}
            Console.WriteLine("PASS custom letter save across unrelated edits, concurrent change, deletion and beneficiary conflict");
        }finally{dir.Delete(true);}
    }
}
