using AnbarPayroll;
using A=SalaryDesktop.Core;
using System.Text.Json;
using Claunia.PropertyList;
static partial class UnifiedChecks
{
    static void Resplit(string root,Action<bool,string> check){
        const string m="كانون الأول 2026",marker="current|group|otherBanks";
        var s=new Store(Path.Combine(root,"staged-contract"),true);
        A.ExecutionAccount account=new("مصرف الرشيد",AccountingTests.Iban("RDBA",86),"مصرف الرشيد","RDBAIQBA111",null);
        A.Employee Row(string name,int amount,bool contract)=>new(m,name,contract?"عقود":"شرطي","قسم",50000,
            JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,decimal>{{"شركة عراق الجوال",0}}),
            JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string,string>{
                {"مجموع استقطاعات المصارف",amount.ToString()},{"طريقة الدفع","بطاقة"},{"صندوق الشهداء","0"},{"الرعاية الصحية","0"},
                {"نشاط رياضي","0"},{"ضريبة","0"},{"الحماية الاجتماعية","0"},{"الاسمي","50000"},{"توقيفات تقاعدية","1000"}}),null);
        A.PayrollImportPreview Data(int amount){
            var rows=new[]{Row("أول",8000,false),Row("ثان",amount,amount>0)};
            return new(m,rows,rows.Where(x=>x.Name=="أول"||amount>0).Select(e=>new A.Deduction(m,e.Name,account.Entity,e.Name=="أول"?8000:amount,"",e.Rank)).ToArray(),[]);
        }
        s.ApplyExcel(Data(2000),null);
        s.SaveAccounts(s.Snapshot(m),"دافع تجريبي",AccountingTests.Iban("RAFB",68),[account]);
        var original=Store.PrepareBatch(s.Snapshot(m),m);
        s.UpdateBatch(s.Snapshot(m),m,original);
        check(original.Guarantee==7000 && original.Held==9000 && original.Plan(false).Entries.Single().Amount==8000,"initial split 8000 + deferred 2000 and guarantee 7000");
        s.ApplyExcel(Data(4000) with{Employees=[]},s.Active);
        check(Reject(()=>s.LetterTransfers(s.Snapshot(m),m)),"cuts first blocks stale split");
        s.ApplyExcel(Data(4000) with{Deductions=[]},s.Active);
        var refreshed=Store.ActiveBatch(s.Snapshot(m),m)!;
        check(refreshed.Held==11000 && refreshed.Guarantee==7000 && refreshed.Id!=original.Id &&
            A.GroupLetterPreparation.Prepare(s.LetterTransfers(s.Snapshot(m),m),A.TransferGroup.OtherBanks,new(2026,12,30)).Total==8000,"retry refreshes split 8000 + deferred 4000 and guarantee 7000, CSV ready");
        s.UpdateBatch(s.Snapshot(m),m,prepared:marker,date:DateTime.UtcNow);
        var revised=account with{Iban=AccountingTests.Iban("RDBA",92)};
        s.SaveDirectoryAccount(s.Snapshot(),account,revised);
        var updated=s.Snapshot(m);
        var active=Store.ActiveBatch(updated,m)!;
        check(active.Id!=refreshed.Id && active.Plan(true).Entries.Single().Account==revised &&
            Store.CancelledContracts(updated).Any(x=>x.Id==refreshed.Id && x.Prepared==1),"IBAN change regenerates both stages and archives preparation");
        s.UpdateBatch(updated,m,prepared:marker,date:DateTime.UtcNow);
        var copy=new Store(Path.Combine(root,"protected-split"));copy.Import(s.Archive);
        var records=Store.ContractRecords(copy.Snapshot());
        var record=records.Single(r=>!r.ContainsKey("cancelledAt"));
        ((NSDictionary)record["confirmed"])[marker]=((NSDictionary)record["prepared"])[marker];
        copy.SaveContractRecords(copy.Snapshot(),records);
        copy.ApplyExcel(Data(0),copy.Active);
        check(Store.ActiveBatch(copy.Snapshot(),m)?.Id==active.Id && Reject(()=>copy.UpdateBatch(copy.Snapshot(),m)) &&
            Reject(()=>copy.LetterTransfers(copy.Snapshot(),m)),"confirmed execution survives and prevents repeat");
        s.ApplyExcel(Data(0),s.Active);
        check(Store.ActiveBatch(s.Snapshot(),m)==null && Store.CancelledContracts(s.Snapshot()).Count==2,"zero deferred returns to inclusive transfer");
    }
}